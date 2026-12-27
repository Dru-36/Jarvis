import Foundation
import JarvisCore

/// Reads one of the owner's git projects. It only asks git for facts, and every call turns off
/// the options that would let git run a program the project itself supplies or write to `.git`.
public struct ProjectReader: Sendable {
    private static let git = URL(filePath: "/usr/bin/git")
    /// Files at least this big are not counted line by line.
    private static let largeFile = 1_000_000

    public init() {}

    /// Nil when the folder is missing or is not a git project.
    public func read(folder: String) async throws -> ProjectFact? {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
            return nil
        }

        async let top = run(folder, ["rev-parse", "--show-toplevel"])
        guard let noFilters = try await filtersOff(folder) else { return nil }
        let status = try await run(folder, noFilters + ["status", "--ignore-submodules=dirty", "--porcelain=v2", "--branch", "-z", "--untracked-files=normal"])
        guard status.code == 0 else { return nil }
        let parsed = Self.parseStatus(status.out)
        // Git names files from the top of the project, even when asked about a folder inside it.
        let topResult = try await top
        guard topResult.code == 0 else { return nil }
        let root = String(decoding: topResult.out.dropLast(), as: UTF8.self)

        // Without a first commit there is nothing to compare with, so only the status counts.
        var counts: [String: (added: Int, removed: Int)] = [:]
        var recent: [String] = []
        if parsed.hasCommits {
            let diff = try await run(folder, noFilters + ["diff", "HEAD", "--ignore-submodules=dirty",
                                                            "--numstat", "-z", "--no-ext-diff", "--no-textconv"])
            if diff.code == 0 { counts = Self.parseNumstat(diff.out) }
            let log = try await run(folder, ["log", "-3", "--format=%s", "--no-show-signature"])
            if log.code == 0 {
                recent = String(decoding: log.out, as: UTF8.self)
                    .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            }
        }

        let changes = parsed.entries.map { entry -> FileChange in
            if let count = counts[entry.path] {
                return FileChange(path: entry.path, added: count.added, removed: count.removed, isNew: entry.isNew)
            }
            let added = entry.isNew ? Self.lineCount(folder: root, path: entry.path) : 0
            return FileChange(path: entry.path, added: added, removed: 0, isNew: entry.isNew)
        }

        return ProjectFact(folder: folder, name: URL(filePath: folder).lastPathComponent,
                           branch: parsed.branch, changes: changes, recent: recent)
    }

    /// Every call starts with the same guard options, so no project can plant a program that runs.
    private func run(_ folder: String, _ args: [String]) async throws -> ShellResult {
        try await Shell.run(Self.git, ["-C", folder, "--no-optional-locks", "--no-lazy-fetch",
                                       "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"] + args)
    }

    /// Options that turn off every content filter, because git runs those programs even for `status`.
    /// Nil when a filter's name can't be passed safely; the project is then not read at all.
    private func filtersOff(_ folder: String) async throws -> [String]? {
        let found = try await run(folder, ["config", "--name-only", "-z", "--get-regexp", #"^filter\..*\.(clean|process)$"#])
        guard found.code == 0 || found.code == 1 else { return nil }    // 1 means there are none
        var options: [String] = []
        for key in Set(Self.records(found.out)) {
            guard !key.contains("="), let dot = key.lastIndex(of: ".") else { return nil }
            let name = key[..<dot]
            options += ["-c", "\(name).clean=", "-c", "\(name).process=", "-c", "\(name).required=false"]
        }
        return options
    }

    private struct Entry {
        var path: String
        var isNew: Bool
    }

    private struct Status {
        var branch: String?
        var hasCommits: Bool
        var entries: [Entry]
    }

    /// Porcelain v2 with -z: each record ends in a NUL. A renamed file is followed by its old name.
    private static func parseStatus(_ data: Data) -> Status {
        var status = Status(branch: nil, hasCommits: true, entries: [])
        let records = records(data)
        var index = 0
        while index < records.count {
            let record = records[index]
            index += 1
            if record.hasPrefix("# branch.head ") {
                let head = String(record.dropFirst("# branch.head ".count))
                status.branch = head == "(detached)" ? nil : head
            } else if record.hasPrefix("# branch.oid ") {
                status.hasCommits = !record.hasPrefix("# branch.oid (initial)")
            } else if record.hasPrefix("1 ") {
                // "1 XY sub mH mI mW hH hI path"
                let fields = record.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                status.entries.append(entry(xy: fields[1], path: String(fields[8])))
            } else if record.hasPrefix("2 ") {
                // "2 XY sub mH mI mW hH hI score path", then the old name in the next record.
                let fields = record.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
                index += 1
                status.entries.append(entry(xy: fields[1], path: String(fields[9])))
            } else if record.hasPrefix("u ") {
                // "u XY sub m1 m2 m3 mW h1 h2 h3 path"
                let fields = record.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                status.entries.append(Entry(path: String(fields[10]), isNew: false))
            } else if record.hasPrefix("? ") {
                status.entries.append(Entry(path: String(record.dropFirst(2)), isNew: true))
            }
            // Anything else (ignored files, headers we do not use) is not a change.
        }
        return status
    }

    private static func entry(xy: Substring, path: String) -> Entry {
        // Added in the index, or added with intent-to-add: the file is new to the project.
        let isNew = xy.hasPrefix("A") || xy.dropFirst().hasPrefix("A")
        return Entry(path: path, isNew: isNew)
    }

    /// Numstat with -z: "added<TAB>removed<TAB>path" per record. A rename is "added<TAB>removed<TAB>"
    /// followed by the old and the new name. Binary files show "-", which counts as zero.
    private static func parseNumstat(_ data: Data) -> [String: (added: Int, removed: Int)] {
        var counts: [String: (added: Int, removed: Int)] = [:]
        let records = records(data)
        var index = 0
        while index < records.count {
            let fields = records[index].split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            index += 1
            guard fields.count == 3 else { continue }
            var path = String(fields[2])
            if path.isEmpty, index + 1 < records.count {
                path = records[index + 1]
                index += 2
            }
            counts[path] = (Int(fields[0]) ?? 0, Int(fields[1]) ?? 0)
        }
        return counts
    }

    private static func records(_ data: Data) -> [String] {
        data.split(separator: 0, omittingEmptySubsequences: true).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Lines in a new file that is a plain file under the size limit. A symbolic link is refused
    /// by O_NOFOLLOW, and a pipe or device is refused by fstat, so a project cannot make this read
    /// anything else, or block on it.
    private static func lineCount(folder: String, path: String) -> Int {
        let fd = open((folder as NSString).appendingPathComponent(path), O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return 0 }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size < largeFile else { return 0 }

        // Sized to the file, so that a folder of tiny files does not zero 64 KB for each one.
        var buffer = [UInt8](repeating: 0, count: max(1, min(Int(info.st_size), 65_536)))
        var newlines = 0, total = 0, last: UInt8?
        while true {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            total += n
            if total > largeFile { return 0 }
            for byte in buffer[0..<n] where byte == 0x0A { newlines += 1 }
            last = buffer[n - 1]
        }
        return newlines + (last == nil || last == 0x0A ? 0 : 1)
    }
}
