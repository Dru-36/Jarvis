import Foundation
import JarvisCore

/// Which questions may go to Gemini. Google may read what is sent there, so any doubt means no.
public struct General: Equatable, Sendable {
    public var question: String
    public var strong: Bool         // "think harder"
    public var byName: Bool         // the owner said "ask Gemini", which overrules every doubt

    /// `itself`: the owner lets him choose Gemini without being told. `follows`: the last answer came from there.
    public static func find(_ heard: String, sessions: [SessionFact], itself: Bool, follows: Bool) -> General? {
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rest = after(#"((hey|hi|ok|okay|jarvis|sir|please|now|so|and|can you|could you|let's|lets)[\s,]+)*(ask|use)\s+(gemini|gemeni|geminy|jemini|jiminy|gemma nye)\b"#, in: text) {
            var question = after(#"(to|and|about|for|if|whether|instead)\b"#, in: rest, keep: ["about", "if", "whether"]) ?? rest
            guard question.contains(where: \.isLetter) else { return nil }
            let harder = withoutHarder(question)
            question = harder ?? question
            if question.lowercased().hasPrefix("about ") { question = "Tell me " + question }
            return General(question: capital(question), strong: harder != nil, byName: true)
        }
        guard itself else { return nil }
        let harder = withoutHarder(text), question = harder ?? text
        guard isGeneral(question, sessions: sessions, follows: follows) else { return nil }
        return General(question: capital(question), strong: harder != nil, byName: false)
    }

    private static func isGeneral(_ question: String, sessions: [SessionFact], follows: Bool) -> Bool {
        var words = tokens(question)
        while let first = words.first, ["hey", "jarvis", "ok", "okay", "so", "and", "please", "well", "now", "sir", "but", "um", "uh"].contains(first) { words.removeFirst() }
        for polite in [["can", "you"], ["could", "you"]] where words.starts(with: polite) { words.removeFirst(2) }
        for start in [["tell", "me"], ["explain", "to", "me"], ["remind", "me"]] where words.starts(with: start) {
            words = [start[0]] + words.dropFirst(start.count)
        }
        guard (follows ? 1 : 3)...25 ~= words.count, asking.contains(words[0]) else { return false }
        if words[0] == "tell", !["about", "what", "how", "why", "who", "when", "where", "which"].contains(words.dropFirst().first ?? "") { return false }
        let all = Set(words)
        guard all.isDisjoint(with: personal), all.isDisjoint(with: work) else { return false }
        // "Why is that?" means the last answer. It goes where that came from.
        if !all.isDisjoint(with: pointing), !follows { return false }
        // Any word of a session's name, or one that sounds like it, may be about that session.
        if NameMatch.find(words, in: sessions).session != nil { return false }
        let names = Set(sessions.flatMap { tokens($0.project.replacingOccurrences(of: "[-_]", with: " ", options: .regularExpression)) + tokens($0.title) })
            .subtracting(small)
        return !words.contains { word in names.contains { near(word, $0) } }
    }

    private static let asking: Set<String> = ["what", "whats", "how", "hows", "why", "whys", "who", "whos", "when", "where", "wheres", "which", "is", "are", "was", "were",
                                              "does", "do", "did", "can", "could", "will", "would", "explain", "define", "describe", "tell"]
    private static let personal: Set<String> = [
        "i", "im", "ive", "id", "ill", "me", "my", "mine", "myself", "we", "were", "weve", "our", "ours", "us", "you", "your", "youre", "yours",
        "he", "she", "him", "her", "his", "hers", "wife", "husband", "boss", "client", "clients", "customer", "customers", "company", "team", "colleague", "salary",
        "password", "secret", "confidential",
    ]
    private static let work: Set<String> = [
        "session", "sessions", "project", "projects", "repo", "repository", "branch", "branches", "commit", "commits", "commited", "committed", "pull", "merge", "deploy", "deployed", "file", "files", "folder",
        "bug", "tests", "build", "running", "finished", "waiting", "failed", "failing", "changed", "approve", "approval", "claude", "jarvis", "terminal", "task", "tasks", "app", "codebase", "code",
    ]
    private static let pointing: Set<String> = ["it", "its", "this", "that", "thats", "these", "those", "they", "them", "their", "there", "one", "ones"]
    private static let small: Set<String> = ["the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "with", "is", "it", "at", "by", "from"]

    private static func tokens(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "['’]", with: "", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The same word, or one letter off in a word of four letters or more: he mishears names.
    private static func near(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard min(a.count, b.count) >= 4, abs(a.count - b.count) <= 1 else { return false }
        let x = Array(a), y = Array(b)
        var start = 0, end = 0
        while start < min(x.count, y.count), x[start] == y[start] { start += 1 }
        while end < min(x.count, y.count) - start, x[x.count - 1 - end] == y[y.count - 1 - end] { end += 1 }
        return max(x.count, y.count) - start - end <= 1
    }

    private static func withoutHarder(_ text: String) -> String? {
        after(#"((jarvis|please|ok|okay|so)[\s,]+)*think (really |very )?(hard|harder|deeply|deeper|carefully)( about)?( this| it)?\b"#, in: text)
            .flatMap { $0.contains(where: \.isLetter) ? $0 : nil }
    }

    /// The rest of the text when it starts with `pattern`.
    private static func after(_ pattern: String, in text: String, keep: [String] = []) -> String? {
        guard let found = text.range(of: "^(\(pattern))", options: [.regularExpression, .caseInsensitive]) else { return nil }
        if keep.contains(text[found].lowercased()) { return text }
        return String(text[found.upperBound...].drop { " \n\t,.:;-".contains($0) })
    }
    private static func capital(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
}
