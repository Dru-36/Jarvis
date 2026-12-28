import Foundation
import JarvisCore
import Synchronization
import Testing
@testable import Work

let gateProgram = Bundle.allBundles.map { $0.bundleURL.deletingLastPathComponent().appending(path: "jarvis-gate") }
    .first { FileManager.default.isExecutableFile(atPath: $0.path) } ?? URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../.build/debug/jarvis-gate").standardized

final class Seen: Sendable {
    private let list = Mutex<[WorkEvent]>([])
    init(_ events: AsyncStream<WorkEvent>) { Task { for await e in events { list.withLock { $0.append(e) } } } }
    var all: [WorkEvent] { list.withLock { $0 } }
    var asked: [(request: ApprovalRequest, saying: String)] { all.compactMap { if case .asks(let r, let s) = $0 { (r, s) } else { nil } } }
    var gone: [(String, Bool)] { all.compactMap { if case .gone(let i, let e) = $0 { (i, e) } else { nil } } }
    var ended: [Ending] { all.compactMap { if case .ended(let e) = $0 { e } else { nil } } }
}

func until(_ what: String, _ test: () async -> Bool) async {
    for _ in 0..<800 { if await test() { return }; try? await Task.sleep(for: .milliseconds(10)) }
    Issue.record("waited 8 seconds for nothing: \(what)")
}

/// Plays Claude: starts the real gate, asks what the script says, does what is allowed, as the real one would.
private let fake = #"""
#!/usr/bin/python3
import json, os, subprocess, sys
a = sys.argv[1:]
open(os.environ["TMPDIR"] + "/args-NAME", "w").write(json.dumps(a))
get = lambda k: a[a.index(k) + 1]
said = sys.stdin.read()
g = json.load(open(get("--mcp-config")))["mcpServers"]["gate"]
p = subprocess.Popen([g["command"]], env={**os.environ, **g["env"]}, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
n = 0
def call(method, params):
    global n; n += 1
    p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": n, "method": method, "params": params}) + "\n"); p.stdin.flush()
    return json.loads(p.stdout.readline())["result"]
call("initialize", {"protocolVersion": "x"}); call("tools/list", {})
def ask(tool, **i):
    print(json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": tool, "input": i}]}}), flush=True)
    return json.loads(call("tools/call", {"name": "approve", "arguments": {"tool_name": tool, "input": i}})["content"][0]["text"])
def put(path, text):
    r = ask("Write", file_path=os.path.abspath(path), content=text)
    if r["behavior"] == "allow": open(r["updatedInput"]["file_path"], "w").write(text)
    return r
def run(c, **k):
    r = ask("Bash", command=c, description="Runs it", **k)
    if r["behavior"] == "allow": subprocess.run(r["updatedInput"]["command"], shell=True)
    return r
BODY
print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "result": "All **done**. " + said}), flush=True)
"""#

private struct Rig {
    let at: Place, worker: Worker, seen: Seen, name = String(UUID().uuidString.prefix(6))
    init(_ body: String, patience: Duration = .seconds(20), halfHour: Duration = .seconds(1800), hidden: [String] = []) throws {
        at = try Place()
        let claude = at.base.appending(path: "claude")
        try fake.replacingOccurrences(of: "NAME", with: name).replacingOccurrences(of: "BODY", with: body).write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        let home = at.base.appending(path: "home")
        try FileManager.default.createDirectory(at: home.appending(path: ".claude"), withIntermediateDirectories: true)
        try "Never commit.".write(to: home.appending(path: ".claude/CLAUDE.md"), atomically: true, encoding: .utf8)
        worker = Worker(claude: claude, gate: gateProgram, place: at.base.appending(path: "t"), home: home, hidden: hidden.map { [at] in at.base.appending(path: $0) }, patience: patience, halfHour: halfHour)
        seen = Seen(worker.events)
    }
    func start(_ text: String = "Fix it") async throws { try await worker.start(text, folder: at.project, project: "kite-shop") }
    func text(_ file: String) -> String? { try? String(contentsOfFile: at.project + "/" + file, encoding: .utf8) }
    func end() async { await worker.shutDown(); at.clean() }
    var args: [String] { (try? JSONDecoder().decode([String].self, from: Data(contentsOf: URL(filePath: NSTemporaryDirectory() + "/args-\(name)")))) ?? [] }
}

@Suite(.serialized) struct WorkerTests {
    @Test func editsAreFreeARefusedDeleteLeavesTheFile() async throws {
        let rig = try Rig("put('notes.txt', 'hello')\nrun('rm old.txt')")
        try await rig.start()
        await until("the question") { rig.seen.asked.count == 1 }
        let one = rig.seen.asked[0]
        #expect(rig.text("notes.txt") == "hello")
        #expect(one.request.exact == "rm old.txt" && one.request.risk == .high(say: "delete") && one.request.claim == "Runs it" && one.request.project == "kite-shop")
        #expect(one.saying == "It wants to delete something: rm old.txt")
        #expect(await rig.worker.isBusy)
        await rig.worker.decide(one.request.id, allow: false)
        await until("the end") { rig.seen.ended.count == 1 }
        #expect(rig.text("old.txt") == "old\n")
        #expect(rig.seen.ended[0] == Ending(how: .done, words: "All done. Fix it.", files: 1, committed: nil))
        #expect(rig.seen.gone.count == 1 && !rig.seen.gone[0].1)
        // And back again.
        #expect(await rig.worker.canUndo == "kite-shop")
        #expect(await rig.worker.undo() == Worker.Undone(project: "kite-shop", back: 1, left: []))
        #expect(rig.text("notes.txt") == "hi\n")
        #expect(await rig.worker.canUndo == nil)
        await rig.end()
    }

    @Test func aYesRunsExactlyThatAndOnlyOnce() async throws {
        let rig = try Rig("run('rm old.txt')\nrun('rm notes.txt')")
        try await rig.start()
        await until("the question") { rig.seen.asked.count == 1 }
        let id = rig.seen.asked[0].request.id
        await rig.worker.decide("made-up", allow: true)
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.text("old.txt") != nil)
        await rig.worker.decide(id, allow: true)
        await rig.worker.decide(id, allow: true)
        await until("the second question") { rig.seen.asked.count == 2 }
        #expect(rig.text("old.txt") == nil)
        await rig.worker.decide(id, allow: true)
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.text("notes.txt") != nil)
        await rig.end()
        #expect(rig.text("notes.txt") == nil || rig.seen.ended.first?.how == .stopped)
    }

    @Test func theSandboxOpensOnlyForWhatWasApproved() async throws {
        let rig = try Rig("a = run('npm test')\nb = run('curl x')\nc = run('npm test', dangerouslyDisableSandbox=True)\nd = run('rm x')\nsaid = json.dumps([x['updatedInput'].get('dangerouslyDisableSandbox') for x in (a, b, c, d)])".replacingOccurrences(of: "subprocess.run", with: "str"))
        try await rig.start()
        for n in 1...4 {
            await until("question \(n)") { rig.seen.asked.count == n }
            await rig.worker.decide(rig.seen.asked[n - 1].request.id, allow: true)
        }
        await until("the end") { rig.seen.ended.count == 1 }
        #expect(rig.seen.ended[0].words.contains("null, true, true, null"), "\(rig.seen.ended[0].words)")
        #expect(rig.seen.asked[0].request.risk == .normal && rig.seen.asked[0].saying == "It wants to run: npm test. May it")
        #expect(rig.seen.asked[2].request.risk == .high(say: "outside"))
        // The owner is told when nothing protects.
        #expect(rig.seen.asked.map { $0.request.note?.contains("without protection") == true } == [false, true, true, false])
        #expect(rig.seen.asked[1].saying.contains("without the sandbox") && !rig.seen.asked[3].saying.contains("sandbox"))
        await rig.end()
    }

    @Test func noAnswerMeansNoAndItCanCarryOn() async throws {
        let rig = try Rig("if '--resume' in a: put('notes.txt', 'carried on')\nelse: put('notes.txt', 'first'); run('rm old.txt'); import time; time.sleep(30)", patience: .milliseconds(300))
        try await rig.start()
        await until("the end") { rig.seen.ended.count == 1 }
        #expect(rig.seen.ended[0].how == .unanswered && rig.text("old.txt") != nil && rig.seen.gone.first?.1 == true)
        #expect(await rig.worker.canCarryOn == "kite-shop")
        try await rig.worker.carryOn()
        await until("the second end") { rig.seen.ended.count == 2 }
        #expect(rig.seen.ended[1].how == .done && rig.text("notes.txt") == "carried on")
        // Undo goes back to before the first part.
        _ = await rig.worker.undo()
        #expect(rig.text("notes.txt") == "hi\n")
        await rig.end()
    }

    @Test func stopEndsEverything() async throws {
        let rig = try Rig("subprocess.Popen(['/bin/sleep', '47']); run('rm old.txt'); import time; time.sleep(47)")
        try await rig.start()
        await until("the question") { rig.seen.asked.count == 1 }
        #expect(TaskRun.Alive.all.count == 1)
        await rig.worker.stop()
        await until("the end") { rig.seen.ended.count == 1 }
        #expect(rig.seen.ended[0].how == .stopped && rig.text("old.txt") != nil && TaskRun.Alive.all.isEmpty)
        let left = try await Shell.run(URL(filePath: "/usr/bin/pgrep"), ["-f", "sleep 47"])
        #expect(left.out.isEmpty)
        await rig.end()
    }

    @Test func whenClaudeDiesTheQuestionGoes() async throws {
        let rig = try Rig("import threading, time\nthreading.Timer(.4, lambda: (p.kill(), os._exit(1))).start()\nrun('rm old.txt')")
        try await rig.start()
        await until("the end") { rig.seen.ended.count == 1 && rig.seen.gone.count == 1 }
        #expect(rig.seen.ended[0].how == .failed)
        await rig.worker.decide(rig.seen.asked[0].request.id, allow: true)
        #expect(rig.text("old.txt") != nil)
        await rig.end()
    }

    @Test func forgedRequestsGetNothing() async throws {
        let rig = try Rig("run('rm old.txt')")
        try await rig.start()
        await until("the question") { rig.seen.asked.count == 1 }
        for line in [#"{"token":"wrong","tool":"Edit","input":{"file_path":"notes.txt"}}"#, #"{"token":"","tool":"Edit","input":{"file_path":"notes.txt"}}"#, #"{"tool":"Edit","input":{}}"#, "nonsense", "[]"] {
            #expect(talk(rig.at.base.path + "/t/desk", line)?.contains(#""deny""#) == true, "\(line)")
        }
        #expect(rig.seen.asked.count == 1)
        var info = stat()
        #expect(stat(rig.at.base.path + "/t/desk", &info) == 0 && info.st_mode & 0o777 == 0o600)
        #expect(stat(rig.at.base.path + "/t", &info) == 0 && info.st_mode & 0o777 == 0o700)
        #expect(stat(rig.at.base.path + "/t/gate.json", &info) == 0 && info.st_mode & 0o777 == 0o600)
        await rig.end()
    }

    @Test func aScriptItChangedNeedsTheHand() async throws {
        let rig = try Rig("put('package.json', '{}')\nrun('npm test')")
        try await rig.start()
        await until("the question") { rig.seen.asked.count == 1 }
        #expect(rig.seen.asked[0].request.risk != .normal && rig.seen.asked[0].saying.contains("a script it has just changed"), "\(rig.seen.asked[0])")
        await rig.worker.decide(rig.seen.asked[0].request.id, allow: false)
        await until("the end") { rig.seen.ended.count == 1 }
        await rig.end()
    }

    @Test func undoNeverFollowsAFolderThatBecameALink() async throws {
        let rig = try Rig("os.makedirs('sub', exist_ok=True); put('sub/file.txt', 'by Claude')")
        try FileManager.default.createDirectory(atPath: rig.at.project + "/sub", withIntermediateDirectories: true)
        try "before".write(toFile: rig.at.project + "/sub/file.txt", atomically: true, encoding: .utf8)
        try await rig.start()
        await until("the end") { rig.seen.ended.count == 1 }
        try FileManager.default.moveItem(atPath: rig.at.project + "/sub", toPath: rig.at.project + "/was")
        try "by Claude".write(toFile: rig.at.beside + "/file.txt", atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: rig.at.project + "/sub", withDestinationPath: rig.at.beside)
        let done = await rig.worker.undo()
        #expect(done == nil || done?.back == 0)
        #expect(try String(contentsOfFile: rig.at.beside + "/file.txt", encoding: .utf8) == "by Claude")
        await rig.end()
    }

    @Test func theOwnersEditBeforeCarryingOnIsWhatUndoGoesBackTo() async throws {
        let rig = try Rig("put('notes.txt', 'second' if '--resume' in a else 'first')\nif '--resume' not in a: put('old.txt', 'x'); os._exit(1)")
        try await rig.start()
        await until("the end") { rig.seen.ended.count == 1 }
        try "mine".write(toFile: rig.at.project + "/notes.txt", atomically: true, encoding: .utf8)
        try await rig.worker.carryOn()
        await until("the second end") { rig.seen.ended.count == 2 }
        #expect(rig.text("notes.txt") == "second")
        _ = await rig.worker.undo()
        #expect(rig.text("notes.txt") == "mine" && rig.text("old.txt") == "old\n")
        await rig.end()
    }

    /// Two programs that leave their parent: one that Jarvis sees go, and one that was there before he started.
    @Test func nothingOutlivesTheTask() async throws {
        let rig = try Rig("""
        code = 'import os,time,sys\\nif os.fork(): sys.exit()\\nos.setsid()\\nif os.fork(): sys.exit()\\ntime.sleep(53)'
        q = subprocess.Popen([sys.executable, '-c', code]); q.wait()
        subprocess.Popen(['/bin/sleep', '59'], start_new_session=True)
        run('rm old.txt'); import time; time.sleep(53)
        """)
        try await rig.start()
        await until("the question") { rig.seen.asked.count == 1 }
        await rig.worker.stop()
        await until("the end") { rig.seen.ended.count == 1 }
        for what in ["time.sleep.53", "sleep 59"] {
            let left = try await Shell.run(URL(filePath: "/usr/bin/pgrep"), ["-f", what])
            #expect(left.out.isEmpty, "\(what)")
        }
        await rig.end()
    }

    /// After a forced quit nobody follows the children any more: the next start ends them, and nobody else's.
    @Test func whatACrashLeftIsEndedAtTheNextStart() throws {
        let at = try Place(); defer { at.clean() }
        let place = at.base.appending(path: "t")
        func program(_ mark: String) throws -> Process {
            let p = Process()
            p.executableURL = gateProgram
            p.environment = ["JARVIS_TASK": mark, "JARVIS_DESK": "/nowhere", "JARVIS_TOKEN": "x"]
            p.standardInput = Pipe()
            try p.run()
            return p
        }
        let left = try program(place.path), other = try program(place.path + "/other")
        defer { other.terminate() }
        usleep(300_000)
        #expect(left.isRunning && other.isRunning)
        _ = Worker(claude: nil, gate: gateProgram, place: place, home: at.base, hidden: [], own: [])
        for _ in 0..<100 where left.isRunning { usleep(10_000) }
        #expect(!left.isRunning && other.isRunning)
    }

    @Test func aRulesFileThatLeadsToAKeyIsNotRead() async throws {
        let rig = try Rig("pass")
        try "KEY=zebra".write(toFile: rig.at.project + "/.env", atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: rig.at.project + "/CLAUDE.md", withDestinationPath: rig.at.project + "/.env")
        try await rig.start()
        await until("the end") { rig.seen.ended.count == 1 }
        #expect(!rig.args.isEmpty && !rig.args.joined().contains("zebra"))
        await rig.end()
    }

    @Test func withoutHisDeskTheGateSaysNo() async throws {
        let ask = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"approve","arguments":{"tool_name":"Bash","input":{"command":"ls"}}}}"# + "\n"
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = gateProgram
        process.environment = ["JARVIS_DESK": "/nowhere/desk", "JARVIS_TOKEN": "x"]
        (process.standardInput, process.standardOutput) = (input, output)
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data(ask.utf8))
        let answer = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        try input.fileHandleForWriting.close()
        #expect(answer.contains("deny") && !answer.contains(#"\"allow\""#))
    }

    @Test func theExactArguments() async throws {
        let rig = try Rig("pass", hidden: ["Second Brain"])
        try "KEY=1".write(toFile: rig.at.project + "/.env", atomically: true, encoding: .utf8)
        try await rig.start("--dangerously-skip-permissions")
        await until("the end") { rig.seen.ended.count == 1 }
        let args = rig.args
        #expect(!args.contains("--dangerously-skip-permissions") && rig.seen.ended[0].words.contains("dangerously"))     // it is said, not a flag
        for pair in [["--permission-mode", "manual"], ["--tools", "Read,Grep,Glob,Edit,Write,Bash"], ["--permission-prompt-tool", "mcp__gate__approve"], ["--setting-sources", ""]] {
            #expect(args.firstIndex(of: pair[0]).map { args[$0 + 1] } == pair[1])
        }
        #expect(args.contains("--strict-mcp-config") && args[args.firstIndex(of: "--append-system-prompt")! + 1].contains("Never commit."))
        let s = Worker.settings(hidden: ["/n"], claudeOwn: URL(filePath: "/h"), keys: Worker.keyFiles(in: rig.at.project)!, root: rig.at.project)
        let deny = (s["permissions"] as! [String: Any])["deny"] as! [String], box = s["sandbox"] as! [String: Any]
        #expect(deny.contains("Read(//n/**)") && deny.contains("Edit(//n/**)") && deny.contains("Read(/\(rig.at.project)/.env)"))
        #expect(box["enabled"] as? Bool == true && box["failIfUnavailable"] as? Bool == true && box["autoAllowBashIfSandboxed"] as? Bool == false)
        await rig.end()
    }

    @Test func whereNoTaskMayRun() throws {
        let at = try Place(); defer { at.clean() }
        let home = at.base
        for f in ["Second Brain/Private", "jarvis/Jarvis.app", ".claude", "Library", "code/shop"] { try FileManager.default.createDirectory(at: home.appending(path: f), withIntermediateDirectories: true) }
        let worker = Worker(claude: nil, gate: gateProgram, place: home.appending(path: "Library/x"), home: home, hidden: [home.appending(path: "Second Brain")], own: [home.appending(path: "jarvis/Jarvis.app")])
        for bad in ["", "/Second Brain", "/Second Brain/Private", "/jarvis", "/jarvis/Jarvis.app", "/.claude", "/Library", "/nowhere", "/SECOND BRAIN"] { #expect(!worker.mayWork(in: home.path + bad), "\(bad)") }
        #expect(!worker.mayWork(in: "/") && !worker.mayWork(in: home.deletingLastPathComponent().path))
        #expect(worker.mayWork(in: home.path + "/code/shop") && worker.mayWork(in: at.project))
    }

    @Test func oneAtATimeAndTheOwnersLaterEditStays() async throws {
        let rig = try Rig("put('notes.txt', 'a'); put('new.txt', 'b'); put('old.txt', 'c'); run('npm test')")
        try await rig.start()
        await until("the question") { rig.seen.asked.count == 1 }
        await #expect(throws: WorkError.busy) { try await rig.start() }
        await rig.worker.decide(rig.seen.asked[0].request.id, allow: false)
        await until("the end") { rig.seen.ended.count == 1 }
        try "mine".write(toFile: rig.at.project + "/old.txt", atomically: true, encoding: .utf8)
        #expect(await rig.worker.undo() == Worker.Undone(project: "kite-shop", back: 2, left: ["old.txt"]))
        #expect(rig.text("notes.txt") == "hi\n" && rig.text("new.txt") == nil && rig.text("old.txt") == "mine")
        await rig.end()
    }

    @Test func aLongTaskIsMentionedAndACommitNoticed() async throws {
        let rig = try Rig("import time; time.sleep(.5); open('.git/refs/heads/main', 'w').write('b' * 40)", halfHour: .milliseconds(200))
        try FileManager.default.createDirectory(atPath: rig.at.project + "/.git/refs/heads", withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(toFile: rig.at.project + "/.git/HEAD", atomically: true, encoding: .utf8)
        try await rig.start()
        await until("the end") { rig.seen.ended.count == 1 }
        #expect(rig.seen.all.contains { if case .long(30) = $0 { true } else { false } })
        #expect(rig.seen.ended[0].committed == true)
        await rig.end()
    }

    private func talk(_ path: String, _ line: String) -> String? {
        guard var address = Desk.address(path) else { return nil }
        let s = socket(AF_UNIX, SOCK_STREAM, 0); defer { close(s) }
        guard withUnsafePointer(to: &address, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }) == 0 else { return nil }
        _ = (line + "\n").withCString { write(s, $0, strlen($0)) }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = read(s, &buffer, buffer.count)
        return n > 0 ? String(decoding: buffer[0..<n], as: UTF8.self) : nil
    }
}
