import Foundation
import JarvisCore

public struct Style: Sendable {
    public var address: String?

    public init(address: String? = "sir") { self.address = address }

    func close(_ sentence: String) -> String {
        address.map { "\(sentence), \($0)." } ?? "\(sentence)."
    }
}

public enum Answer {
    /// Nil means: ask Claude. An empty `say` (stop) means: say nothing.
    /// "Ledger api", as he says it.
    public static func spokenName(_ s: SessionFact) -> String { name(s) }

    public static func reply(_ q: Question, sessions: [SessionFact], project: ProjectFact?, now: Date,
                             style: Style) -> Reply? {
        func made(_ text: String, about: String? = nil, _ panel: Panel) -> Reply {
            Reply(say: Speech.clean(text), about: about, panel: panel, usedClaude: false)
        }
        // Facts about another folder say nothing about this session.
        func facts(_ s: SessionFact) -> ProjectFact? { project?.folder == s.folder ? project : nil }

        switch q {
        case .overview:
            if sessions.isEmpty { return made(style.close("Nothing is running"), .overview) }
            return made(overview(sessions, now: now), .overview)

        case .needsMe:
            let waiting = sessions.filter { $0.state == .needsYou }.sorted { $0.since < $1.since }
            guard let first = waiting.first else { return made(style.close("Nothing needs you"), .overview) }
            if waiting.count == 1 {
                let text = "\(name(first)) needs \(first.waitingFor ?? "you"). It has been waiting for \(length(first.since, now))."
                return made(text, about: first.id, .session(first, facts(first)))
            }
            let who = waiting.count <= 3 ? join(unique(waiting)) : "\(number(waiting.count)) sessions"
            let text = "\(who) need you. \(name(first)) has been waiting the longest, for \(length(first.since, now))."
            return made(sentence(text), about: first.id, .overview)

        case .status(let id):
            guard let s = sessions.first(where: { $0.id == id }) else { return nil }
            var text = status(s, now: now)
            if s.state == .finished || s.state == .failed, let p = facts(s), !p.changes.isEmpty {
                text += " \(sentence(files(p.changes.count))) changed."
            }
            let same = sessions.filter { $0.folder == s.folder }.count
            if same > 1 { text += " There are \(number(same)) sessions in \(name(s))." }
            return made(text, about: s.id, .session(s, facts(s)))

        case .changes(let id):
            guard let s = sessions.first(where: { $0.id == id }), let p = facts(s) else { return nil }
            return made(changes(p.changes, in: name(s)), about: s.id, .session(s, p))

        case .approve, .refuse:
            return made(style.close("There's nothing waiting for your approval"), .none)

        case .stop:
            return made("", .none)

        case .workMode(let on):
            return made(on ? "\(style.close("Work mode it is")) Say normal mode when you want me back in full." : style.close("Back to normal"), .none)

        case .clock(let clock):
            return made(style.close(say(clock, now)), .none)

        case .ask, .work:
            return nil
        }
    }

    private static func say(_ clock: Clock, _ now: Date) -> String {
        func text(_ format: String, _ date: Date) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_GB")
            f.amSymbol = "AM"
            f.pmSymbol = "PM"
            f.dateFormat = format
            return f.string(from: date)
        }
        let date = "EEEE, d MMMM yyyy", time = "h:mm a"
        switch clock {
        case .time: return "It's \(text(time, now))"
        case .date: return "It's \(text(date, now))"
        case .both: return "It's \(text(time, now)) on \(text(date, now))"
        case .day(let n):
            let day = Calendar.current.date(byAdding: .day, value: n, to: now) ?? now
            return "\(n > 0 ? "Tomorrow is" : "Yesterday was") \(text("EEEE, d MMMM", day))"
        }
    }

    private static func status(_ s: SessionFact, now: Date) -> String {
        switch s.state {
        case .working:
            var text = "\(name(s)) has been working for \(length(s.since, now))."
            if let doing = s.doing.map({ Speech.clean($0, limit: 80) }), !doing.isEmpty {
                text += " Last step: \(doing.trimmingCharacters(in: CharacterSet(charactersIn: ".!? ")))."
            }
            return text
        case .needsYou:
            return "\(name(s)) needs \(s.waitingFor ?? "you"). It has been waiting for \(length(s.since, now))."
        case .finished:
            return "\(name(s)) finished \(ago(s.since, now))."
        case .quiet:
            return "\(name(s)) \(quiet(s.since, now))."
        case .failed:
            return "\(name(s)) failed \(ago(s.since, now))."
        }
    }

    private static func overview(_ sessions: [SessionFact], now: Date) -> String {
        func those(_ state: SessionState) -> [SessionFact] {
            sessions.filter { $0.state == state }.sorted { $0.since > $1.since }
        }
        let working = those(.working), waiting = those(.needsYou)

        if sessions.count <= 5 {
            var parts: [String] = []
            if !working.isEmpty { parts.append("\(sentence(number(working.count))) \(working.count == 1 ? "is" : "are") working.") }
            parts += those(.finished).map { "\(name($0)) finished \(ago($0.since, now))." }
            parts += those(.failed).map { "\(name($0)) failed \(ago($0.since, now))." }
            parts += those(.quiet).map { "\(name($0)) \(quiet($0.since, now))." }
            if !waiting.isEmpty {
                let who = join(unique(waiting))
                let verb = unique(waiting).count == 1 ? "is" : "are"
                parts.append("\(parts.isEmpty ? who : "And \(who)") \(verb) waiting for you.")
            }
            let text = parts.joined(separator: " ")
            if text.count <= 300 { return text }
        }

        var counts: [String] = []
        func count(_ n: Int, _ one: String, _ more: String) {
            if n > 0 { counts.append("\(number(n)) \(n == 1 ? one : more)") }
        }
        count(working.count, "is working", "are working")
        count(those(.finished).count, "has finished", "have finished")
        count(those(.quiet).count, "is quiet", "are quiet")
        count(those(.failed).count, "has failed", "have failed")
        if waiting.count == 1 { counts.append("\(name(waiting[0])) needs you") }
        else { count(waiting.count, "needs you", "need you") }
        let open = sessions.count == 1 ? "One session is open." : "\(sentence(number(sessions.count))) sessions are open."
        return "\(open) \(sentence(join(counts, comma: true)))."
    }

    private static func changes(_ changes: [FileChange], in project: String) -> String {
        if changes.isEmpty { return "Nothing has changed in \(project) since the last commit." }
        let head = "\(sentence(files(changes.count))) changed in \(project)"
        if changes.count <= 3 { return "\(head): \(join(changes.map { fileName($0.path) }))." }
        let biggest = changes.sorted { $0.added + $0.removed > $1.added + $1.removed }.prefix(2)
        return "\(head). The biggest changes are in \(join(biggest.map { fileName($0.path) }))."
    }

    // MARK: Words

    /// The project's name with spaces and one capital. A session's title is never spoken.
    static func name(_ s: SessionFact) -> String {
        sentence(Speech.clean(s.project.replacingOccurrences(of: "[-_]+", with: " ", options: .regularExpression), limit: 80))
    }

    private static func fileName(_ path: String) -> String {
        let last = (path as NSString).lastPathComponent
        let stem = (last as NSString).deletingPathExtension
        let plain = (stem.isEmpty ? last : stem)
            .replacingOccurrences(of: "[-_]+", with: " ", options: .regularExpression)
        return Speech.clean(plain, limit: 60)
    }

    private static func sentence(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    static func number(_ n: Int) -> String {
        let words = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
        return words.indices.contains(n) ? words[n] : String(n)
    }

    private static func files(_ n: Int) -> String { "\(number(n)) \(n == 1 ? "file" : "files")" }

    private static func length(_ since: Date, _ now: Date) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(since)) / 60)
        let (n, unit) = minutes < 60 ? (minutes, "minute") : minutes < 48 * 60 ? (minutes / 60, "hour") : (minutes / 1440, "day")
        return n == 0 ? "less than a minute" : "\(number(n)) \(unit)\(n == 1 ? "" : "s")"
    }

    private static func ago(_ since: Date, _ now: Date) -> String {
        now.timeIntervalSince(since) < 60 ? "just now" : "\(length(since, now)) ago"
    }

    private static func quiet(_ since: Date, _ now: Date) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: since),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "hasn't moved for \(length(since, now))"
        case 1: return "hasn't moved since yesterday"
        default: return "hasn't moved for \(number(days)) days"
        }
    }

    private static func unique(_ sessions: [SessionFact]) -> [String] {
        var seen: [String] = []
        for s in sessions where !seen.contains(name(s)) { seen.append(name(s)) }
        return seen
    }

    private static func join(_ items: [String], comma: Bool = false) -> String {
        guard let last = items.last, items.count > 1 else { return items.first ?? "" }
        let head = items.dropLast().joined(separator: ", ")
        return head + (comma && items.count > 2 ? ", and " : " and ") + last
    }
}
