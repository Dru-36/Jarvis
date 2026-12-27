import Foundation
import JarvisCore
import Synchronization

public enum DeskError: Error, Sendable { case noSocket }

/// Where every step that needs a decision waits. The gate asks here, through a socket only this user can open.
/// Whatever goes wrong, the answer is no.
final class Desk: Sendable {
    enum Event: Sendable { case asks(ApprovalRequest, [Kind]), gone(id: String, expired: Bool) }

    /// The task whose steps are decided here. Without one, everything is refused.
    struct Job: Sendable { var folder: String; var project: String; var token: String; var keep: @Sendable (String) -> Bool; var changedScript: @Sendable () -> Bool = { false } }

    private struct Waiting { var decision: Decision? }
    private struct State { var job: Job?; var waiting: [String: Waiting] = [:]; var closed = false }
    private let state = Mutex(State())
    private let patience: Duration
    private let listener: Int32
    private let path: String
    let events: AsyncStream<Event>
    private let out: AsyncStream<Event>.Continuation

    init(socket path: String, patience: Duration = .seconds(600)) throws {
        self.path = path
        self.patience = patience
        (events, out) = AsyncStream.makeStream(of: Event.self)
        unlink(path)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0, var address = Self.address(path) else { throw DeskError.noSocket }
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        let old = umask(0o177)
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        umask(old)
        guard bound == 0, chmod(path, 0o600) == 0, Darwin.listen(listener, 16) == 0 else { Darwin.close(listener); throw DeskError.noSocket }
        Thread.detachNewThread { [self] in accepting() }
    }

    func close() {
        state.withLock { $0.closed = true; $0.job = nil }
        shutdown(listener, SHUT_RDWR)
        Darwin.close(listener)
        unlink(path)
        out.finish()
    }

    /// Nil ends the task: whatever still waits is refused.
    func work(on job: Job?) { state.withLock { $0.job = job } }

    func decide(_ id: String, _ decision: Decision) {
        state.withLock { if $0.waiting[id]?.decision == nil { $0.waiting[id]?.decision = decision } }
    }

    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    private func accepting() {
        while !state.withLock({ $0.closed }) {
            let caller = accept(listener, nil, nil)
            if caller < 0 { if errno == EINTR || errno == ECONNABORTED { continue }; return }
            var on: Int32 = 1
            setsockopt(caller, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(caller, F_SETFD, FD_CLOEXEC)
            var user: uid_t = 0, group: gid_t = 0
            guard getpeereid(caller, &user, &group) == 0, user == getuid() else { Darwin.close(caller); continue }
            Thread.detachNewThread { [self] in serve(caller); Darwin.close(caller) }
        }
    }

    private func serve(_ caller: Int32) {
        guard let line = Self.line(from: caller),
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let token = object["token"] as? String, let tool = object["tool"] as? String, let input = object["input"] as? [String: Any],
              let job = state.withLock({ $0.job }), Self.same(token, job.token) else { return Self.answer(caller, .deny("Not allowed."), nil) }

        var kinds: [Kind]
        // Only the path that was judged is sent back, never the one that was asked for.
        var approved = input
        let real = (input["file_path"] as? String).flatMap { RiskCheck.real($0.hasPrefix("/") ? $0 : job.folder + "/" + $0) }
        if let real { approved["file_path"] = real }
        switch RiskCheck.verdict(tool: tool, input: input, folder: job.folder) {
        case .never: return Self.answer(caller, .deny("Jarvis doesn't allow this tool."), nil)
        case .free:
            if tool == "Edit" || tool == "Write" {
                guard let real, job.keep(real) else {
                    return Self.answer(caller, .deny("Jarvis could not keep a copy of the file, so it may not be changed."), nil)
                }
            }
            return Self.answer(caller, .allow, approved)
        case .ask(let found): kinds = found
        }

        var notes: [String] = []
        if tool == "Bash" {
            let command = input["command"] as? String ?? ""
            if !["ls", "git"].contains(command.split(separator: " ").first ?? ""), job.changedScript() { kinds = (kinds + [.script]).sorted() }
            let lifts = kinds.lifts(single: RiskCheck.isSingle(command), asked: RiskCheck.asksToLeave(input))
            approved["dangerouslyDisableSandbox"] = lifts ? true : nil
            if lifts { notes.append("Runs without protection: it can reach all your files and the internet.") }
            if input["run_in_background"] != nil { notes.append("Keeps running in the background.") }
        } else if let real, let path = input["file_path"] as? String, path != real { notes.append("The real file is \(real)") }
        if input["replace_all"] as? Bool == true { notes.append("Changes every place where the old text is found.") }
        for key in input.keys.sorted() where !["command", "description", "dangerouslyDisableSandbox", "run_in_background", "timeout", "file_path", "path", "old_string", "new_string",
                                                "content", "replace_all", "pattern", "glob"].contains(key) { notes.append("\(key): \(input[key]!)") }
        let id = UUID().uuidString
        let request = ApprovalRequest(id: id, folder: job.folder, project: job.project, tool: tool, exact: Self.exact(tool, input),
                                      claim: (input["description"] as? String).map { Speech.clean($0) },
                                      risk: kinds.first.map { .high(say: $0.word) } ?? .normal, asked: Date(), note: notes.isEmpty ? nil : notes.joined(separator: " "))
        guard let kept = try? JSONSerialization.data(withJSONObject: approved) else { return Self.answer(caller, .deny("Not allowed."), nil) }
        state.withLock { $0.waiting[id] = Waiting() }
        out.yield(.asks(request, kinds))

        let deadline = ContinuousClock.now + patience
        var decision: Decision?, expired = false
        while decision == nil {
            var fd = pollfd(fd: caller, events: Int16(POLLIN), revents: 0)
            if poll(&fd, 1, 50) > 0 { break }               // it hung up, or talks out of turn: nobody is there to be told yes
            let (made, current) = state.withLock { ($0.waiting[id]?.decision, $0.job?.token) }
            if current != job.token { decision = .deny("The task was stopped.") }
            else if let made { decision = made }
            else if ContinuousClock.now >= deadline { expired = true; decision = .deny("The owner did not answer. Stop here.") }
        }
        state.withLock { $0.waiting[id] = nil }
        if decision == .allow, tool == "Edit" || tool == "Write" {
            // Still the same place as when it was shown?
            if let real, RiskCheck.real(real) != real || !job.keep(real) { decision = .deny("Jarvis could not keep a copy of the file.") }
        }
        if let decision { Self.answer(caller, decision, decision == .allow ? (try? JSONSerialization.jsonObject(with: kept)) as? [String: Any] : nil) }
        out.yield(.gone(id: id, expired: expired))
    }

    /// Everything the owner has to see, in full.
    private static func exact(_ tool: String, _ input: [String: Any]) -> String {
        let path = input["file_path"] as? String ?? input["path"] as? String ?? ""
        switch tool {
        case "Bash": return input["command"] as? String ?? ""
        case "Edit": return "\(path)\n\nOld:\n\(input["old_string"] as? String ?? "")\n\nNew:\n\(input["new_string"] as? String ?? "")"
        case "Write": return "\(path)\n\n\(input["content"] as? String ?? "")"
        default: return ([tool, path] + ["pattern", "glob"].compactMap { input[$0] as? String }).filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        let a = Array(a.utf8), b = Array(b.utf8)
        return !b.isEmpty && a.count == b.count && zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func answer(_ caller: Int32, _ decision: Decision, _ input: [String: Any]?) {
        var reply: [String: Any] = ["behavior": "deny", "message": "Not allowed."]
        if decision == .allow, let input { reply = ["behavior": "allow", "updatedInput": input] }
        else if case .deny(let why) = decision { reply["message"] = why }
        guard var data = try? JSONSerialization.data(withJSONObject: reply) else { return }
        data.append(10)
        data.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let n = write(caller, bytes.baseAddress! + done, bytes.count - done)
                if n <= 0 { if n < 0, errno == EINTR { continue }; return }
                done += n
            }
        }
    }

    /// One line, at most 8 MB, within ten seconds.
    private static func line(from caller: Int32) -> Data? {
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        let deadline = ContinuousClock.now + .seconds(10)
        while data.count < 8_000_000, ContinuousClock.now < deadline {
            var fd = pollfd(fd: caller, events: Int16(POLLIN), revents: 0)
            guard poll(&fd, 1, 200) > 0 else { continue }
            let n = read(caller, &buffer, buffer.count)
            if n < 0, errno == EINTR { continue }
            if n <= 0 { return nil }
            data.append(contentsOf: buffer[0..<n])
            if data.last == 10 { return data }
        }
        return nil
    }
}
