import Foundation
import JarvisCore

public enum SessionError: Error, Sendable { case claudeNotFound, unreadable }

/// Reads the owner's Claude Code sessions. It only ever reads, and it opens nothing but
/// `sessions/<pid>.json` and the end of each session's conversation file.
public struct SessionReader: Sendable {
    private let claude: URL?
    private let home: URL

    public init(claude: URL?, home: URL) {
        self.claude = claude
        self.home = home
    }

    public func read(now: Date) async throws -> [SessionFact] {
        let entries = try await list()
        let projects = (try? FileManager.default.contentsOfDirectory(
            at: home.appending(path: ".claude/projects"), includingPropertiesForKeys: nil)) ?? []
        return entries
            .compactMap { fact($0, projects: projects, now: now) }
            .sorted { ($0.started, $0.fact.id) < ($1.started, $1.fact.id) }   // a steady order
            .map(\.fact)
    }

    private func list() async throws -> [[String: Any]] {
        guard let claude else { throw SessionError.claudeNotFound }
        let result: ShellResult
        do {
            result = try await Shell.run(claude, ["agents", "--json"])
        } catch ShellError.notFound {
            throw SessionError.claudeNotFound
        } catch {
            throw SessionError.unreadable
        }
        guard result.code == 0,
              let list = try? JSONSerialization.jsonObject(with: result.out) as? [[String: Any]]
        else { throw SessionError.unreadable }
        return list
    }

    private func fact(_ entry: [String: Any], projects: [URL], now: Date) -> (started: Double, fact: SessionFact)? {
        // The id becomes a file name, so it must not be able to point anywhere else.
        guard let id = entry["sessionId"] as? String, !id.isEmpty, !id.contains("/") else { return nil }
        let folder = entry["cwd"] as? String ?? ""
        let project = folder.isEmpty ? "" : (folder as NSString).lastPathComponent
        let name = (entry["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let started = (entry["startedAt"] as? NSNumber)?.doubleValue

        let conversation = newestConversation(id, in: projects)
        let since = statusUpdated(entry["pid"] as? Int, id: id)
            ?? conversation?.changed
            ?? started.map { Date(timeIntervalSince1970: $0 / 1000) }
            ?? now
        let state = Self.state(status: entry["status"] as? String, state: entry["state"] as? String,
                               idleFor: now.timeIntervalSince(since))
        let tail = conversation.map { TailReader.read($0.file) }

        return (started ?? 0, SessionFact(
            id: id, folder: folder, project: project, title: name.isEmpty ? project : name,
            state: state, since: since, doing: tail?.doing,
            waitingFor: state == .needsYou ? Self.spoken(waitingFor: entry["waitingFor"] as? String) : nil,
            lastWords: tail?.lastWords))
    }

    private static func state(status: String?, state: String?, idleFor: TimeInterval) -> SessionState {
        if status == "waiting" { return .needsYou }
        if status == "busy" || state == "working" { return .working }
        switch state {
        case "blocked": return .needsYou
        case "failed": return .failed
        case "done": return .finished
        case "stopped": return .quiet
        default: break
        }
        if status == "idle" { return idleFor < 6 * 3600 ? .finished : .quiet }
        return .quiet
    }

    private static func spoken(waitingFor raw: String?) -> String {
        let said = (raw ?? "").lowercased().replacingOccurrences(of: "_", with: " ")
        let known = [
            ("permission prompt", "permission to continue"),
            ("input needed", "an answer from you"),
            ("sandbox request", "permission to reach outside its sandbox"),
            ("worker request", "an answer for one of its helpers"),
            ("dialog open", "you to close a dialog"),
        ]
        return known.first { said.hasPrefix($0.0) }?.1 ?? "you"
    }

    private func statusUpdated(_ pid: Int?, id: String) -> Date? {
        guard let pid,
              let data = try? Data(contentsOf: home.appending(path: ".claude/sessions/\(pid).json")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["sessionId"] as? String == id,
              let ms = object["statusUpdatedAt"] as? NSNumber
        else { return nil }
        return Date(timeIntervalSince1970: ms.doubleValue / 1000)
    }

    private func newestConversation(_ id: String, in projects: [URL]) -> (file: URL, changed: Date)? {
        projects.compactMap { folder -> (file: URL, changed: Date)? in
            let file = folder.appending(path: "\(id).jsonl")
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let changed = attributes[.modificationDate] as? Date
            else { return nil }
            return (file, changed)
        }
        .max { $0.changed < $1.changed }
    }
}
