import CoreGraphics
import Foundation

public enum DisplayMessage: Equatable, Sendable {
    case sessions([SessionFact]), listening, level(Float), heard(String), thinking(claude: Bool, by: String? = nil, doing: String? = nil)
    case speaking(Reply, Spoken, loudness: [Float]), news(String), idle
    case view(small: Bool)      // work mode: a slim strip over the owner's work

    /// The exact text the page receives. Dates are milliseconds since 1970. Missing values are left out.
    public func json() -> String {
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? #"{"type":"idle"}"#
    }

    private var object: [String: Any] {
        switch self {
        case .sessions(let list):
            return ["type": "sessions", "list": list.map(Self.row)]
        case .listening:
            return ["type": "listening"]
        case .level(let value):
            return ["type": "level", "value": Self.number(value)]
        case .heard(let text):
            return ["type": "heard", "text": text]
        case .thinking(let claude, let by, let doing):
            var out: [String: Any] = ["type": "thinking", "claude": claude]
            out["by"] = by
            out["doing"] = doing
            return out
        case .speaking(let reply, let spoken, let loudness):
            var out: [String: Any] = [
                "type": "speaking",
                "text": reply.say,
                "words": spoken.words.map {
                    ["text": $0.text, "start": Self.number($0.start), "end": Self.number($0.end)] as [String: Any]
                },
                "loudness": loudness.map(Self.number),
                "claude": reply.usedClaude,
                "panel": Self.panel(reply.panel),
            ]
            out["about"] = reply.about
            out["by"] = reply.by
            out["note"] = reply.note
            if !reply.choices.isEmpty { out["choices"] = reply.choices }
            return out
        case .news(let text):
            return ["type": "news", "text": text]
        case .idle:
            return ["type": "idle"]
        case .view(let small):
            return ["type": "view", "small": small]
        }
    }

    // JSON has no infinity or NaN, and writing one would crash.
    private static func number(_ value: Double) -> Double { value.isFinite ? value : 0 }
    // Through text, so that 0.42 stays 0.42 and does not become 0.41999998688697815.
    private static func number(_ value: Float) -> Double { value.isFinite ? Double("\(value)") ?? 0 : 0 }
    private static func milliseconds(_ date: Date) -> Int { Int((date.timeIntervalSince1970 * 1000).rounded()) }

    private static func row(_ s: SessionFact) -> [String: Any] {
        var out: [String: Any] = [
            "id": s.id, "project": s.project, "title": s.title,
            "state": s.state.rawValue, "since": milliseconds(s.since),
        ]
        out["doing"] = s.doing
        return out
    }

    private static func panel(_ panel: Panel) -> [String: Any] {
        switch panel {
        case .none:
            return ["kind": "none"]
        case .overview:
            return ["kind": "overview"]
        case .session(let s, let p):
            var session = row(s)
            session["folder"] = s.folder
            session["waitingFor"] = s.waitingFor
            session["lastWords"] = s.lastWords
            var out: [String: Any] = ["kind": "session", "session": session]
            if let p { out["project"] = project(p) }
            return out
        case .approval(let a):
            var approval: [String: Any] = [
                "id": a.id, "folder": a.folder, "project": a.project, "tool": a.tool,
                "exact": a.exact, "asked": milliseconds(a.asked),
            ]
            approval["claim"] = a.claim
            approval["note"] = a.note
            switch a.risk {
            case .normal: approval["risk"] = ["level": "normal"]
            case .high(let say): approval["risk"] = ["level": "high", "say": say]
            }
            return ["kind": "approval", "approval": approval]
        }
    }

    private static func project(_ p: ProjectFact) -> [String: Any] {
        var out: [String: Any] = [
            "folder": p.folder, "name": p.name, "recent": p.recent,
            "changes": p.changes.map {
                ["path": $0.path, "added": $0.added, "removed": $0.removed, "isNew": $0.isNew] as [String: Any]
            },
        ]
        out["branch"] = p.branch
        return out
    }
}

public enum DisplayEvent: Equatable, Sendable {
    case stop, click(approve: Bool, id: String), shape([CGRect])

    private struct Wire: Decodable {
        var type: String
        var approve: Bool?
        var id: String?
        var rects: [[Double]]?
    }

    /// Nil for anything that is not exactly one of the three messages the page may send.
    public init?(json: String) {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(json.utf8)) else { return nil }
        switch wire.type {
        case "stop":
            self = .stop
        case "click":
            guard let approve = wire.approve, let id = wire.id else { return nil }
            self = .click(approve: approve, id: id)
        case "shape":
            guard let rects = wire.rects, rects.allSatisfy({ $0.count == 4 }) else { return nil }
            self = .shape(rects.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) })
        default:
            return nil
        }
    }
}
