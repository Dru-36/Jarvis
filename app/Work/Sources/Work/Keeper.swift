import CryptoKit
import Foundation

/// Copies of every file as it was before Claude edited it, so that a task can be undone. Only the last task's.
final class Keeper {
    struct Entry: Codable { var path: String; var copy: String?; var after: String? }       // no copy: the file is new
    struct Record: Codable { var project: String; var root: String; var entries: [Entry]; var undone = false }

    private let place: URL
    private(set) var record: Record

    /// Takes up the last task's copies, if there are any.
    init?(at place: URL) {
        guard let data = try? Data(contentsOf: place.appending(path: "record.json")), let record = try? JSONDecoder().decode(Record.self, from: data) else { return nil }
        self.place = place
        self.record = record
    }

    /// Starts a new task and forgets the copies of the one before.
    init(new project: String, root: String, at place: URL) throws {
        self.place = place
        record = Record(project: project, root: root, entries: [])
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try save()
    }

    /// Before an edit. When this fails, the edit may not happen.
    func keep(_ path: String) throws {
        if record.entries.contains(where: { $0.path == path }) { return }
        var entry = Entry(path: path)
        var info = stat()
        if lstat(path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadUnsupportedScheme) }
            let name = UUID().uuidString
            try FileManager.default.copyItem(atPath: path, toPath: place.appending(path: name).path)
            entry.copy = name
        }
        record.entries.append(entry)
        try save()
    }

    /// Before the task goes on: a file the owner has edited meanwhile is theirs. If Claude edits it again, their version is kept.
    func resume() {
        let mine = record.entries.filter { print($0.path) == $0.after }      // not removeAll: print reads the record too
        record.entries = mine
        record.undone = false
        try? save()
    }

    /// Whether Claude has edited a file that decides what the tests run.
    var changedScript: Bool { record.entries.contains { RiskCheck.isScript(($0.path as NSString).lastPathComponent) } }

    /// At the end of the task: what each file is like now, to notice later edits by the owner.
    func finish() {
        for i in record.entries.indices { record.entries[i].after = print(record.entries[i].path) }
        try? save()
    }

    /// How many files are different from before.
    var changed: Int {
        record.entries.filter { entry in
            isInPlace(entry.path) && print(entry.path) != entry.copy.flatMap { Self.print(place.appending(path: $0).path) }
        }.count
    }

    /// Puts the files back. One that was edited after the task stays as it is, and is named.
    func undo() -> (back: Int, left: [String]) {
        var back = 0, left: [String] = []
        for (i, entry) in record.entries.enumerated() {
            // A folder on the way may have become a link to somewhere else since.
            guard isInPlace(entry.path) else { left.append((entry.path as NSString).lastPathComponent); continue }
            let now = print(entry.path), before = entry.copy.flatMap { Self.print(place.appending(path: $0).path) }
            if now == before { continue }
            guard now == entry.after else { left.append((entry.path as NSString).lastPathComponent); continue }
            do {
                if let copy = entry.copy {
                    let data = try Data(contentsOf: place.appending(path: copy))
                    if now == nil { try FileManager.default.copyItem(at: place.appending(path: copy), to: URL(filePath: entry.path)) }
                    else { try data.write(to: URL(filePath: entry.path)) }
                } else {
                    // A new file is moved here, not erased.
                    try FileManager.default.moveItem(atPath: entry.path, toPath: place.appending(path: "new-\(i)-\(UUID().uuidString.prefix(4))").path)
                }
                back += 1
            } catch { left.append((entry.path as NSString).lastPathComponent) }
        }
        record.undone = left.isEmpty
        try? save()
        return (back, left)
    }

    private func save() throws {
        let file = place.appending(path: "record.json")
        try JSONEncoder().encode(record).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private func isInPlace(_ path: String) -> Bool { RiskCheck.real(path) == path && path.hasPrefix(record.root + "/") }
    private func print(_ path: String) -> String? { isInPlace(path) ? Self.print(path) : nil }

    private static func print(_ path: String) -> String? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, let data = FileManager.default.contents(atPath: path) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
