import Foundation
import JarvisCore

/// Decides what is worth saying without being asked: work that finished, failed, or waits for the owner.
public struct Announcer: Sendable {
    private struct Seen: Sendable { var state: SessionState; var began: Date?; var owed = false }
    private var seen: [String: Seen]?           // nil before the first reading

    /// Shorter work finishes while the owner is still looking at it.
    static let longWork: TimeInterval = 120
    /// A question answered sooner than this was seen without his help.
    static let patience: TimeInterval = 20

    public init() {}

    /// A session has just started to wait. Ask again in a few seconds, even when nothing changes.
    public var isWaiting: Bool { seen?.values.contains { $0.owed } == true }

    /// Compares with the reading before. Each change is said once. The first reading says nothing.
    public mutating func news(_ sessions: [SessionFact], now: Date) -> Reply? {
        guard let before = seen else {
            seen = Dictionary(sessions.map { ($0.id, Seen(state: $0.state, began: $0.state == .working ? $0.since : nil)) }, uniquingKeysWith: { a, _ in a })
            return nil
        }
        var after: [String: Seen] = [:], finished: [SessionFact] = [], failed: [SessionFact] = [], waiting: [SessionFact] = []
        for s in sessions where after[s.id] == nil {
            let old = before[s.id]
            var mine = old ?? Seen(state: .quiet)
            if s.state != mine.state {
                mine.state = s.state
                mine.owed = s.state == .needsYou
                switch s.state {
                case .working: if old?.state != .needsYou || mine.began == nil { mine.began = s.since }
                case .needsYou: break           // still the same piece of work
                case .finished:
                    if let began = mine.began, s.since.timeIntervalSince(began) >= Self.longWork { finished.append(s) }
                    mine.began = nil
                case .failed:
                    if old != nil { failed.append(s) }
                    mine.began = nil
                case .quiet: mine.began = nil
                }
            }
            if mine.owed, now.timeIntervalSince(s.since) >= Self.patience {
                mine.owed = false
                waiting.append(s)
            }
            after[s.id] = mine
        }
        seen = after

        let all = finished + failed + waiting
        guard let first = waiting.first ?? failed.first ?? finished.first else { return nil }
        if all.count == 1, let what = first.waitingFor, !waiting.isEmpty {
            return Reply(say: Speech.clean("\(Answer.name(first)) needs \(what)."), about: first.id, panel: .session(first, nil), usedClaude: false)
        }
        let parts = [Self.part(finished, "has finished", "have finished"), Self.part(failed, "has failed", "have failed"),
                     Self.part(waiting, "needs you", "need you")].compactMap { $0 }
        let text = parts.count < 2 ? parts[0] : parts.dropLast().joined(separator: ", ") + ", and " + parts.last!
        return Reply(say: Speech.clean(text.prefix(1).uppercased() + text.dropFirst() + "."), about: first.id,
                     panel: all.count == 1 ? .session(first, nil) : .overview, usedClaude: false)
    }

    /// Two are named, more are counted.
    private static func part(_ sessions: [SessionFact], _ one: String, _ more: String) -> String? {
        var names: [String] = []
        for s in sessions where !names.contains(Answer.name(s)) { names.append(Answer.name(s)) }
        switch names.count {
        case 0: return nil
        case 1: return "\(names[0]) \(one)"
        case 2: return "\(names[0]) and \(names[1]) \(more)"
        default: return "\(Answer.number(names.count)) projects \(more)"
        }
    }
}
