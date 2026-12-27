import Foundation
import JarvisCore
import Testing
@testable import Sessions

extension Tag { @Tag static var live: Self }

/// A made-up home folder with a fake `claude` that prints made-up JSON.
struct FakeHome {
    let home: URL
    let claude: URL
    let now = Date(timeIntervalSince1970: 1_798_200_000)

    /// One script for every test: macOS takes half a second to check each new program.
    /// It finds its made-up data beside the link it was started through.
    static let script = Result<URL, any Error> {
        let url = FileManager.default.temporaryDirectory.appending(path: "jarvis-fake-claude-\(UUID().uuidString)")
        try "#!/bin/sh\nd=$(dirname \"$0\")\necho run >> \"$d/runs\"\ncat \"$d/agents.json\"\n"
            .write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        atexit_b { try? FileManager.default.removeItem(at: url) }
        return url
    }

    init() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "jarvis-sessions-\(UUID().uuidString)")
        claude = home.appending(path: "claude")
        for folder in [".claude/sessions", ".claude/projects/-made-up-ledger-api"] {
            try FileManager.default.createDirectory(at: home.appending(path: folder), withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(at: claude, withDestinationURL: Self.script.get())
        try agents([])
    }

    func remove() { try? FileManager.default.removeItem(at: home) }
    var reader: SessionReader { SessionReader(claude: claude, home: home) }
    var runs: Int { ((try? String(contentsOf: home.appending(path: "runs"), encoding: .utf8)) ?? "").split(separator: "\n").count }

    func agents(_ list: [[String: Any]]) throws {
        try JSONSerialization.data(withJSONObject: list).write(to: home.appending(path: "agents.json"), options: .atomic)
    }

    static func entry(_ id: String, pid: Int = 1, _ more: [String: Any] = [:]) -> [String: Any] {
        ["pid": pid, "cwd": "/made/up/ledger-api", "kind": "interactive", "sessionId": id, "startedAt": 1_798_000_000_000]
            .merging(more) { $1 }
    }

    func updated(pid: Int, id: String, ago: TimeInterval) throws {
        let ms = Int((now.timeIntervalSince1970 - ago) * 1000)
        try JSONSerialization.data(withJSONObject: ["sessionId": id, "statusUpdatedAt": ms])
            .write(to: home.appending(path: ".claude/sessions/\(pid).json"))
    }

    func conversation(_ id: String) -> URL { home.appending(path: ".claude/projects/-made-up-ledger-api/\(id).jsonl") }
    func write(_ text: String, to id: String) throws { try text.write(to: conversation(id), atomically: true, encoding: .utf8) }
}

func line(_ blocks: [[String: Any]], type: String = "assistant", sidechain: Bool = false) -> String {
    let object: [String: Any] = ["type": type, "isSidechain": sidechain, "message": ["content": blocks]]
    return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
}
func text(_ s: String) -> [String: Any] { ["type": "text", "text": s] }
func tool(_ name: String, _ input: [String: Any] = [:]) -> [String: Any] { ["type": "tool_use", "name": name, "input": input] }

@Test(arguments: [
    (["status": "busy"], SessionState.working), (["state": "working"], .working),
    (["status": "waiting"], .needsYou), (["state": "blocked"], .needsYou),
    (["state": "done"], .finished), (["status": "idle"], .finished),
    (["state": "stopped"], .quiet), (["state": "failed"], .failed),
    (["state": "failed", "status": "idle"], .failed), (["state": "stopped", "status": "idle"], .quiet),
    (["status": "something new"], .quiet), ([:], .quiet),
]) func mapsEveryState(claude: [String: String], expected: SessionState) async throws {
    let fake = try FakeHome(); defer { fake.remove() }
    try fake.agents([FakeHome.entry("a", claude)])
    try fake.updated(pid: 1, id: "a", ago: 60)
    let facts = try await fake.reader.read(now: fake.now)
    #expect(facts.map(\.state) == [expected])
    #expect((facts[0].waitingFor != nil) == (expected == .needsYou))
}

@Test(arguments: [
    ("permission prompt", "permission to continue"), ("input needed", "an answer from you"),
    ("sandbox request", "permission to reach outside its sandbox"), ("worker request", "an answer for one of its helpers"),
    ("dialog open", "you to close a dialog"), ("something else", "you"),
]) func saysWhatItWaitsFor(raw: String, spoken: String) async throws {
    let fake = try FakeHome(); defer { fake.remove() }
    try fake.agents([FakeHome.entry("a", ["status": "waiting", "waitingFor": raw])])
    #expect(try await fake.reader.read(now: fake.now).first?.waitingFor == spoken)
}

@Test(arguments: [
    ("Bash", ["description": "Run the tests"], "Run the tests"), ("Bash", [:], "Running a command"),
    ("Edit", ["file_path": "/made/up/retry.py"], "Editing retry.py"), ("Write", ["file_path": "/made/up/a.md"], "Editing a.md"),
    ("Read", ["file_path": "/made/up/b.txt"], "Reading b.txt"), ("Grep", [:], "Searching the code"),
    ("Glob", [:], "Searching the code"), ("Agent", [:], "Working with a helper"),
    ("WebSearch", [:], "Looking something up"), ("WebFetch", [:], "Looking something up"), ("Skill", [:], "Using Skill"),
]) func namesTheLastStep(name: String, input: [String: String], doing: String) {
    #expect(TailReader.describe(tool: name, input: input) == doing)
}

@Test func fillsInTheFacts() async throws {
    let fake = try FakeHome(); defer { fake.remove() }
    try fake.agents([FakeHome.entry("a", pid: 7, ["name": "Made-up title", "status": "busy"]), FakeHome.entry("b", pid: 8)])
    try fake.updated(pid: 7, id: "a", ago: 90)
    try fake.write(line([text(String(repeating: "w", count: 700))]) + "\n"
        + line([tool("Bash", ["description": String(repeating: "d", count: 200)])]) + "\n", to: "a")
    try fake.write("", to: "b")
    let written = fake.now.addingTimeInterval(-120)
    try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: fake.conversation("b").path)

    let facts = try await fake.reader.read(now: fake.now)
    #expect(facts.map(\.id) == ["a", "b"])
    #expect(facts[0].title == "Made-up title" && facts[1].title == "ledger-api")
    #expect(facts[0].project == "ledger-api" && facts[0].folder == "/made/up/ledger-api")
    #expect(facts[0].since == fake.now.addingTimeInterval(-90))
    #expect(abs(facts[1].since.timeIntervalSince(written)) < 1)   // no session file: the conversation's date
    #expect(facts[0].doing?.count == 80 && facts[0].lastWords?.count == 600)
}

@Test func readsOnlyTheEnd() async throws {
    let fake = try FakeHome(); defer { fake.remove() }
    try fake.agents([FakeHome.entry("a")])
    let file = fake.conversation("a")
    #expect(FileManager.default.createFile(atPath: file.path, contents: nil))
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: 400_000_000)
    try handle.seekToEnd()
    let tail = "\n" + line([text("Looking.")]) + "\n" + line([tool("Grep")]) + "\n"
        + line([tool("Read", ["file_path": "/made/up/ledger.py"])]) + "\n"
    try handle.write(contentsOf: Data(tail.utf8))
    try handle.close()

    let clock = ContinuousClock()
    var found = TailReader.Tail()
    let took = clock.measure { found = TailReader.read(file) }
    #expect(found.doing == "Reading ledger.py" && found.lastWords == "Looking.")
    #expect(took < .milliseconds(100))
    #expect(try await fake.reader.read(now: fake.now).first?.doing == "Reading ledger.py")
}

@Test func growsTheWindow() throws {
    let fake = try FakeHome(); defer { fake.remove() }
    let step = line([tool("Grep")]) + "\n"
    func big(_ bytes: Int) -> String { line([text(String(repeating: "x", count: bytes))], type: "user") + "\n" }

    // A 1 MB last line with no step anywhere: every window is tried, then it gives up.
    try fake.write(big(1 << 20), to: "a")
    var tail = TailReader.read(fake.conversation("a"))
    #expect(tail.windows == [256 << 10, 1 << 20, 4 << 20] && tail.doing == nil)

    // The same line after a step: the largest window reaches it.
    try fake.write(step + big(1 << 20), to: "a")
    tail = TailReader.read(fake.conversation("a"))
    #expect(tail.windows.count == 3 && tail.doing == "Searching the code")

    // Too far back: never reads more than 4 MB.
    try fake.write(step + big(5 << 20), to: "a")
    tail = TailReader.read(fake.conversation("a"))
    #expect(tail.windows == [256 << 10, 1 << 20, 4 << 20] && tail.doing == nil)
}

@Test func survivesHalfWrittenLines() throws {
    let fake = try FakeHome(); defer { fake.remove() }
    let cut = String(line([tool("Glob")]).dropFirst(20))
    let unfinished = String(line([tool("WebFetch")]).dropLast(5))
    try fake.write([cut, line([tool("Edit", ["file_path": "/made/up/x.py"])]), unfinished].joined(separator: "\n"), to: "a")
    #expect(TailReader.read(fake.conversation("a")).doing == "Editing x.py")
    // Whole JSON but no line ending yet is still unfinished.
    try fake.write(line([tool("Grep")]) + "\n" + line([tool("WebFetch")]), to: "a")
    #expect(TailReader.read(fake.conversation("a")).doing == "Searching the code")
}

@Test func ignoresHelpers() throws {
    let fake = try FakeHome(); defer { fake.remove() }
    try fake.write(line([text("Mine."), tool("Grep")]) + "\n"
        + line([text("Helper words."), tool("WebFetch")], sidechain: true) + "\n", to: "a")
    let tail = TailReader.read(fake.conversation("a"))
    #expect(tail.doing == "Searching the code" && tail.lastWords == "Mine.")
}

@Test func idleTurnsQuietAfterSixHours() async throws {
    let fake = try FakeHome(); defer { fake.remove() }
    try fake.agents([FakeHome.entry("a", pid: 1, ["status": "idle"]), FakeHome.entry("b", pid: 2, ["status": "idle"])])
    try fake.updated(pid: 1, id: "a", ago: 5 * 3600 + 59 * 60)
    try fake.updated(pid: 2, id: "b", ago: 6 * 3600 + 60)
    #expect(try await fake.reader.read(now: fake.now).map(\.state) == [.finished, .quiet])
}

@Test func claudeMissing() async throws {
    let fake = try FakeHome(); defer { fake.remove() }
    for claude in [nil, fake.home.appending(path: "nothing-here")] {
        await #expect(throws: SessionError.claudeNotFound) {
            try await SessionReader(claude: claude, home: fake.home).read(now: fake.now)
        }
    }
}

@Test func nonsenseIsUnreadable() async throws {
    let fake = try FakeHome(); defer { fake.remove() }
    try "not json".write(to: fake.home.appending(path: "agents.json"), atomically: true, encoding: .utf8)
    await #expect(throws: SessionError.unreadable) { try await fake.reader.read(now: fake.now) }
}

@Test(.timeLimit(.minutes(1))) func sendsOnlyChanges() async throws {
    let fake = try FakeHome(); defer { fake.remove() }
    try fake.agents([FakeHome.entry("a", ["status": "busy"])])
    try fake.updated(pid: 1, id: "a", ago: 5)
    let watcher = SessionWatcher(reader: fake.reader, every: .milliseconds(20))
    var updates = await watcher.updates().makeAsyncIterator()
    #expect(await updates.next()?.first?.state == .working)
    while fake.runs < 4 { try await Task.sleep(for: .milliseconds(10)) }
    try fake.agents([FakeHome.entry("a", ["status": "waiting"])])
    // Had any of the identical readings been sent, it would be next in line.
    #expect(await updates.next()?.first?.state == .needsYou)
}

@Test func neverOpensKeys() async throws {
    let fake = try FakeHome(); defer { fake.remove() }
    let key = fake.home.appending(path: ".claude/sessions/123.key")
    #expect(FileManager.default.createFile(atPath: key.path, contents: Data("made-up".utf8), attributes: [.posixPermissions: 0]))
    try fake.agents([FakeHome.entry("a", pid: 123, ["status": "busy"])])
    try fake.updated(pid: 123, id: "a", ago: 5)
    #expect(try await fake.reader.read(now: fake.now).count == 1)
}

/// Reads the real sessions. Prints only counts, states and timings.
@Test(.tags(.live), .enabled(if: ProcessInfo.processInfo.environment["JARVIS_LIVE"] == "1"))
func live() async throws {
    let home = URL(filePath: NSHomeDirectory())
    let claude = try #require(Shell.findClaude(home: home))
    let raw = try await Shell.run(claude, ["agents", "--json"])
    let expected = (try? JSONSerialization.jsonObject(with: raw.out) as? [Any])?.count ?? -1
    let clock = ContinuousClock()
    let start = clock.now
    let facts = try await SessionReader(claude: claude, home: home).read(now: Date())
    let took = clock.now - start
    let states = Dictionary(grouping: facts, by: \.state.rawValue).mapValues(\.count).sorted { $0.key < $1.key }
    print("LIVE count=\(facts.count) claude=\(expected) states=\(states.map { "\($0.key):\($0.value)" })",
          "withDoing=\(facts.filter { $0.doing != nil }.count) withLastWords=\(facts.filter { $0.lastWords != nil }.count)",
          "took=\(took)")
    #expect(facts.count == expected)
}
