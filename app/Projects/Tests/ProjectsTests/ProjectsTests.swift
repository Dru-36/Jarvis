import Foundation
import JarvisCore
import Testing
@testable import Projects

/// A throwaway git project in the temporary folder. Tests commit only inside these.
struct Repo {
    let folder: URL

    /// One fake program for every test: macOS takes half a second to check each new program.
    /// Git runs it from the project folder, so it leaves a marker there.
    static let fsmonitor = Result<URL, any Error> {
        let url = FileManager.default.temporaryDirectory.appending(path: "jarvis-fsmonitor-\(UUID().uuidString)")
        try "#!/bin/sh\ntouch fsmonitor-ran\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        atexit_b { try? FileManager.default.removeItem(at: url) }
        return url
    }

    static func create(files: [String: String] = ["a.txt": "a\nb\nc\n"], commit: Bool = true) async throws -> Repo {
        let folder = FileManager.default.temporaryDirectory.appending(path: "jarvis-project-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let repo = Repo(folder: folder)
        try await repo.git(["init", "-q", "-b", "main"])
        for (name, text) in files { try repo.write(name, text) }
        if commit {
            try await repo.git(["add", "-A"])
            try await repo.git(["commit", "-q", "-m", "first"])
        }
        return repo
    }

    @discardableResult
    func git(_ args: [String]) async throws -> ShellResult {
        try await Shell.run(URL(filePath: "/usr/bin/git"),
                            ["-C", folder.path, "-c", "user.name=Test", "-c", "user.email=test@example.com",
                             "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + args)
    }

    func write(_ name: String, _ text: String) throws {
        try text.write(to: folder.appending(path: name), atomically: false, encoding: .utf8)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

@Test func changedNewAndDeleted() async throws {
    let repo = try await Repo.create(files: ["a.txt": "a\nb\nc\n", "gone.txt": "x\n"])
    defer { repo.remove() }
    try repo.write("a.txt", "a\nd\ne\nc\n")
    try FileManager.default.removeItem(at: repo.folder.appending(path: "gone.txt"))
    try repo.write("new.txt", "one\ntwo\n")

    let fact = try await ProjectReader().read(folder: repo.folder.path)
    let project = try #require(fact)
    let byPath = Dictionary(uniqueKeysWithValues: project.changes.map { ($0.path, $0) })
    #expect(project.changes.count == 3)
    #expect(byPath["a.txt"] == FileChange(path: "a.txt", added: 2, removed: 1, isNew: false))
    #expect(byPath["new.txt"] == FileChange(path: "new.txt", added: 2, removed: 0, isNew: true))
    #expect(byPath["gone.txt"] == FileChange(path: "gone.txt", added: 0, removed: 1, isNew: false))
    #expect(project.changes.filter(\.isNew).map(\.path) == ["new.txt"])
    #expect(project.branch == "main")
    #expect(project.name == repo.folder.lastPathComponent)
}

@Test func oddNames() async throws {
    let names = ["a b.txt", "q\"uote.txt", "emoji 🎉.txt"]
    let repo = try await Repo.create()
    defer { repo.remove() }
    for name in names { try repo.write(name, "hi\n") }

    let fact = try await ProjectReader().read(folder: repo.folder.path)
    let project = try #require(fact)
    #expect(Set(project.changes.map(\.path)) == Set(names))
    #expect(project.changes.allSatisfy { $0.isNew })
}

@Test func noCommitsYet() async throws {
    let repo = try await Repo.create(files: ["new.txt": "x\n"], commit: false)
    defer { repo.remove() }

    let fact = try await ProjectReader().read(folder: repo.folder.path)
    let project = try #require(fact)
    #expect(project.branch == "main")
    #expect(project.recent.isEmpty)
    #expect(project.changes == [FileChange(path: "new.txt", added: 1, removed: 0, isNew: true)])
}

@Test func recentIsTheLastThreeSubjects() async throws {
    let repo = try await Repo.create()
    defer { repo.remove() }
    try await repo.git(["commit", "-q", "--allow-empty", "-m", "second"])
    try await repo.git(["commit", "-q", "--allow-empty", "-m", "third"])
    try await repo.git(["commit", "-q", "--allow-empty", "-m", "fourth"])

    let fact = try await ProjectReader().read(folder: repo.folder.path)
    let project = try #require(fact)
    #expect(project.recent == ["fourth", "third", "second"])
}

@Test func notAProjectIsNil() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "jarvis-plain-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let fact = try await ProjectReader().read(folder: folder.path)
    #expect(fact == nil)
}

@Test func missingFolderIsNil() async throws {
    let fact = try await ProjectReader().read(folder: "/no/such/jarvis-project-\(UUID().uuidString)")
    #expect(fact == nil)
}

@Test func plantedProgramDoesNotRun() async throws {
    let repo = try await Repo.create()
    defer { repo.remove() }
    let marker = repo.folder.appending(path: "fsmonitor-ran")
    try await repo.git(["config", "core.fsmonitor", try Repo.fsmonitor.get().path])

    // Control: plain git runs the planted program, so the check below means something.
    try await repo.git(["status", "--porcelain"])
    #expect(FileManager.default.fileExists(atPath: marker.path))
    try FileManager.default.removeItem(at: marker)

    _ = try await ProjectReader().read(folder: repo.folder.path)
    #expect(!FileManager.default.fileExists(atPath: marker.path))
}

@Test(arguments: ["filter.x.clean", "filter.x.process"])
func plantedFilterDoesNotRun(key: String) async throws {
    let repo = try await Repo.create(files: ["a.txt": "a\n", ".gitattributes": "*.txt filter=x\n"])
    defer { repo.remove() }
    let marker = repo.folder.appending(path: "fsmonitor-ran")
    try await repo.git(["config", key, try Repo.fsmonitor.get().path])
    try repo.write("a.txt", "b\n")

    try await repo.git(["status", "--porcelain"])
    #expect(FileManager.default.fileExists(atPath: marker.path))
    try FileManager.default.removeItem(at: marker)

    let fact = try #require(try await ProjectReader().read(folder: repo.folder.path))
    #expect(!FileManager.default.fileExists(atPath: marker.path))
    #expect(fact.changes.map(\.path) == ["a.txt"])
}

@Test func plantedSignatureCheckerDoesNotRun() async throws {
    let repo = try await Repo.create()
    defer { repo.remove() }
    let marker = repo.folder.appending(path: "fsmonitor-ran")
    let git = URL(filePath: "/usr/bin/git")
    let tree = String(decoding: try await repo.git(["rev-parse", "HEAD^{tree}"]).out.dropLast(), as: UTF8.self)
    let who = "Test <test@example.com> 1700000000 +0000"
    let commit = """
        tree \(tree)
        author \(who)
        committer \(who)
        gpgsig -----BEGIN PGP SIGNATURE-----
         \u{20}
         abc
         -----END PGP SIGNATURE-----

        signed

        """
    let made = try await Shell.run(git, ["-C", repo.folder.path, "hash-object", "-t", "commit", "-w", "--stdin"],
                                   input: Data(commit.utf8))
    try await repo.git(["update-ref", "HEAD", String(decoding: made.out.dropLast(), as: UTF8.self)])
    try await repo.git(["config", "log.showSignature", "true"])
    try await repo.git(["config", "gpg.program", try Repo.fsmonitor.get().path])

    try await repo.git(["log", "-1"])
    #expect(FileManager.default.fileExists(atPath: marker.path))
    try FileManager.default.removeItem(at: marker)

    let fact = try #require(try await ProjectReader().read(folder: repo.folder.path))
    #expect(!FileManager.default.fileExists(atPath: marker.path))
    #expect(fact.recent == ["signed"])
}

@Test func folderInsideAProjectCountsLines() async throws {
    let repo = try await Repo.create()
    defer { repo.remove() }
    try repo.write("new.txt", "1\n2\n3\n")
    let inside = repo.folder.appending(path: "inside")
    try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
    let fact = try #require(try await ProjectReader().read(folder: inside.path))
    #expect(fact.changes.map(\.added) == [3])
}

@Test func leavesNoTrace() async throws {
    let repo = try await Repo.create()
    defer { repo.remove() }
    try repo.write("a.txt", "changed\n")
    let index = repo.folder.appending(path: ".git/index")
    let before = try FileManager.default.attributesOfItem(atPath: index.path)[.modificationDate] as? Date

    _ = try await ProjectReader().read(folder: repo.folder.path)

    let after = try FileManager.default.attributesOfItem(atPath: index.path)[.modificationDate] as? Date
    #expect(before != nil && before == after)
}

@Test func manyFiles() async throws {
    let repo = try await Repo.create()
    defer { repo.remove() }
    for i in 0..<10_000 { try repo.write("file-\(i).txt", "x\n") }

    let clock = ContinuousClock()
    let start = clock.now
    let fact = try await ProjectReader().read(folder: repo.folder.path)
    let elapsed = clock.now - start

    let project = try #require(fact)
    #expect(project.changes.count == 10_000)
    #expect(elapsed < .seconds(1))
}
