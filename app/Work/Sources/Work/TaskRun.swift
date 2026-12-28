import Foundation
import JarvisCore
import Synchronization

/// One `claude` process that works on a task. A thread of its own reads what it does and ends it.
final class TaskRun: Sendable {
    enum Event: Sendable { case doing(String), ended(words: String?, ok: Bool) }
    private struct State { var stopped = false; var ended = false; var waiting: [CheckedContinuation<Void, Never>] = [] }
    private let state = Mutex(State())

    init(_ program: URL, _ args: [String], folder: String, input: String, mark: String, extra: [String: String] = [:], tell: @escaping @Sendable (Event) -> Void) throws {
        let process = Process()
        process.executableURL = program
        process.arguments = args
        process.environment = Self.environment.merging(extra) { $1 }.merging([Self.markName: mark]) { $1 }
        process.currentDirectoryURL = URL(filePath: folder, directoryHint: .isDirectory)
        let inPipe = Pipe(), outPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        Alive.add(process.processIdentifier)
        let toClaude = inPipe.fileHandleForWriting
        _ = fcntl(toClaude.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? toClaude.write(contentsOf: Data(input.utf8))       // a spoken sentence always fits the pipe
        try? toClaude.close()
        Thread.detachNewThread { self.serve(process, outPipe.fileHandleForReading, mark, tell) }
    }

    /// Tools that a login item's short PATH would miss. And Claude has to wait as long as the owner may take.
    private static var environment: [String: String] {
        var all = Shell.cleanEnvironment
        all["PATH"] = (all["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin:\(all["HOME"] ?? "")/.local/bin"
        all["MCP_TOOL_TIMEOUT"] = "900000"
        return all
    }

    func stop() { state.withLock { $0.stopped = true } }

    func ended() async {
        await withCheckedContinuation { continuation in
            let already = state.withLock { if !$0.ended { $0.waiting.append(continuation) }; return $0.ended }
            if already { continuation.resume() }
        }
    }

    private func serve(_ process: Process, _ output: FileHandle, _ mark: String, _ tell: @Sendable (Event) -> Void) {
        let pid = process.processIdentifier
        var rest = Data(), buffer = [UInt8](repeating: 0, count: 65_536), words: String?, ok = false
        var started: [pid_t: Child] = [:]
        reading: while !state.withLock({ $0.stopped }) {
            var fd = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&fd, 1, 50) > 0
            // What has left its parent would be missed at the end, and has no business going on.
            for child in Self.family(of: pid) { started[child.pid] = child }
            for child in started.values {
                if !child.isSame { started[child.pid] = nil }
                else if child.isAlone { for one in Self.family(of: child.pid) + [child] where one.isSame { kill(one.pid, SIGKILL) } }
            }
            guard ready else { continue }
            let n = read(output.fileDescriptor, &buffer, buffer.count)
            if n < 0, errno == EINTR { continue }
            if n <= 0 { break }
            rest.append(contentsOf: buffer[0..<n])
            while let end = rest.firstIndex(of: 10) {
                let line = rest[rest.startIndex..<end]
                rest = Data(rest[(end + 1)...])
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                if let what = Self.step(object) { tell(.doing(what)) }
                if object["type"] as? String == "result" {
                    words = object["result"] as? String
                    ok = object["is_error"] as? Bool == false && object["subtype"] as? String == "success"
                    break reading
                }
            }
        }
        // Everything it started goes with it, also what it left running in the background.
        var all = Self.family(of: pid) + started.values
        all += started.values.flatMap { Self.family(of: $0.pid) }
        if words != nil { for _ in 0..<100 where process.isRunning { usleep(10_000) } }
        if process.isRunning { kill(pid, SIGTERM) }
        for _ in 0..<150 where process.isRunning { usleep(10_000) }
        if process.isRunning { kill(pid, SIGKILL) }
        for child in all where child.isSame { kill(child.pid, SIGKILL) }
        for _ in 0..<200 where process.isRunning || all.contains(where: \.isSame) { usleep(10_000) }
        Self.sweep(mark)
        Alive.remove(pid)
        tell(.ended(words: words, ok: ok))
        let waiting = state.withLock { state in
            state.ended = true
            defer { state.waiting = [] }
            return state.waiting
        }
        for one in waiting { one.resume() }
    }

    /// "Edit retry.py", for "how is the task going?"
    private static func step(_ object: [String: Any]) -> String? {
        guard object["type"] as? String == "assistant", let message = object["message"] as? [String: Any], let parts = message["content"] as? [[String: Any]],
              let use = parts.last(where: { $0["type"] as? String == "tool_use" }), let input = use["input"] as? [String: Any] else { return nil }
        let file = ((input["file_path"] as? String ?? "") as NSString).lastPathComponent
        switch use["name"] as? String {
        case "Bash": return input["description"] as? String ?? "Run a command"
        case "Edit", "Write": return "Edit \(file)"
        case "Read": return "Read \(file)"
        case "Grep", "Glob": return "Search the project"
        default: return nil
        }
    }

    // MARK: Processes

    private struct Child { var pid: pid_t; var began: UInt64; var isSame: Bool { TaskRun.began(pid) == began }
        var isAlone: Bool { TaskRun.info(pid)?.pbi_ppid == 1 } }

    private static func info(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 ? info : nil
    }
    private static func began(_ pid: pid_t) -> UInt64? { info(pid).map { $0.pbi_start_tvsec * 1_000_000 + $0.pbi_start_tvusec } }

    private static let markName = "JARVIS_TASK"

    /// Ends every program that carries this mark in its environment: all that a task from this place ever started, even after a crash.
    /// macOS hides the environment of its own programs, so this comes on top of following the children.
    static func sweep(_ mark: String) {
        var pids = [pid_t](repeating: 0, count: 8192)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)), wanted = Array("\(markName)=\(mark)\0".utf8)
        for pid in pids.prefix(max(0, Int(n))) where pid > 1 && pid != getpid() && info(pid)?.pbi_uid == getuid() {
            var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
            guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 0 else { continue }
            var bytes = [UInt8](repeating: 0, count: size)
            guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0 else { continue }
            // Whole entries only, so that a text that merely mentions it is no match.
            if Data(bytes.prefix(size)).range(of: Data([0] + wanted)) != nil { kill(pid, SIGKILL) }
        }
    }

    private static func family(of pid: pid_t) -> [Child] {
        var found: [Child] = [], ask = [pid]
        while let parent = ask.popLast(), found.count < 500 {
            var pids = [pid_t](repeating: 0, count: 256)
            let n = proc_listchildpids(parent, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
            for child in pids.prefix(max(0, Int(n))) where child > 0 {
                if let began = began(child) { found.append(Child(pid: child, began: began)); ask.append(child) }
            }
        }
        return found
    }

    /// So that a task never outlives him when he quits.
    enum Alive {
        private static let pids = Mutex<Set<pid_t>>([])
        private static let atQuit: Void = { atexit { for pid in Alive.pids.withLock({ $0 }) { for c in TaskRun.family(of: pid) { kill(c.pid, SIGKILL) }; kill(pid, SIGKILL) } } }()
        static func add(_ pid: pid_t) { _ = atQuit; pids.withLock { _ = $0.insert(pid) } }
        static func remove(_ pid: pid_t) { pids.withLock { _ = $0.remove(pid) } }
        static var all: Set<pid_t> { pids.withLock { $0 } }
    }
}
