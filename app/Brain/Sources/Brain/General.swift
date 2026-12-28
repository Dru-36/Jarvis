import Foundation
import JarvisCore

/// Which questions may go to a free model, and which model the owner named. The free ones are other companies' computers, so any doubt means no.
public struct General: Equatable, Sendable {
    public enum Who: String, Sendable, CaseIterable { case cloudflare, gemini, groq, claude }
    public var who: Who
    public var question: String
    public var strong: Bool         // "think harder"

    /// "Ask Gemini ...". Naming one overrules every doubt.
    public static func named(_ heard: String) -> General? {
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        for who in Who.allCases {
            guard let rest = after(opener + (who == .claude ? "ask" : "(ask|use)") + #"\s+(\#(sounds[who]!))\b"#, in: text) else { continue }
            var question = after(#"(to|and|about|for|if|whether|instead)\b"#, in: rest, keep: ["about", "if", "whether"]) ?? rest
            if General.harder(question) == "" { return nil }
            let harder = withoutHarder(question)
            question = harder ?? question
            guard question.contains(where: \.isLetter) else { return nil }
            if question.lowercased().hasPrefix("about ") { question = "Tell me " + question }
            return General(who: who, question: capital(question), strong: harder != nil)
        }
        return nil
    }
    private static let opener = #"((hey|hi|ok|okay|jarvis|sir|please|now|so|and|can you|could you|let's|lets)[\s,]+)*"#
    // As the recogniser may write them. "Use cloud storage" is no order for Claude.
    private static let sounds: [Who: String] = [
        .cloudflare: "cloud ?flare|cloud ?flair", .gemini: "gemini|gemeni|geminy|jemini|jiminy|gemma nye",
        .groq: "groq|grok|grock|groc|grog", .claude: "claude|claud|clawed|cloud",
    ]

    /// "Think harder" and what about. Empty when it means the last question.
    public static func harder(_ heard: String) -> String? {
        guard let rest = after(opener + #"think (really |very |a bit |a little )?(hard|harder|deeply|deeper|carefully)( about)?( this| that| it)?\b"#, in: heard.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return rest.contains(where: \.isLetter) ? capital(rest) : ""
    }

    /// So plain that no judge is needed: one of a few forms about the world at large. "The checkout" or "the doctor" could be
    /// the owner's own, and an unknown name too, so neither fits.
    public static func isSimple(_ heard: String, sessions: [SessionFact]) -> Bool {
        guard isGeneral(heard, sessions: sessions, follows: false) else { return false }
        let all = Set(tokens(heard))
        guard all.isDisjoint(with: changing), all.isDisjoint(with: weighing) else { return false }
        let start = opener + #"(can you |could you )?(tell me |explain( to me)? )?"#
        guard let rest = after(start, in: heard.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        let text = rest.trimmingCharacters(in: CharacterSet(charactersIn: " ?.!")).replacingOccurrences(of: "\u{2019}", with: "'")
        let first = String(text.prefix(1)).lowercased() + text.dropFirst()
        // A thing: up to four words, no name in capitals, except an abbreviation.
        let thing = #"([a-z][a-z-]*|[A-Z]{2,5})( ([a-z][a-z-]*|[A-Z]{2,5})){0,3}"#
        let named = #"[A-Za-z][A-Za-z' -]{1,40}"#           // names are the point of these questions
        return [
            #"(what is|what's|what are) (an? )?(?!the |this |that )\#(thing)( in simple (words|terms))?"#,
            #"(what is|what's) the (meaning|definition|difference|opposite|chemical symbol|boiling point|freezing point|speed) (of|between) (?!the )\#(thing)( (and|of) \#(thing))?"#,
            #"(what is|what's) the (capital|currency|population|largest city|highest mountain|longest river) of \#(named)"#,
            #"(what does|what do) (?!the )\#(thing) (mean|stand for|do)"#, #"define (the word )?\#(thing)"#,
            #"who (wrote|invented|discovered|painted|composed|founded|directed) \#(named)"#,
            #"(?i)when (did|was|were) (the )?(world war \#(named)|(first|second) world war|french revolution|cold war|roman empire|berlin wall|moon landing)( \w+){0,2}"#,
            #"how (does|do) (an? )?(?!the )\#(thing) (work|form|fly|swim|sleep|breathe|grow)"#,
            #"how many [a-z]+ (are|is) (there )?in (a|an|one) [a-z]+( [a-z]+)?"#,
            #"how (far|far away|big|old|hot|large) is the (moon|sun|earth|universe|milky way)( away)?"#,
            #"(is|are) (an? )?[a-z]+ (an? )?(fruit|vegetable|mammal|mammals|bird|birds|fish|insect|insects|metal|planet|planets|gas|liquid|reptile|reptiles)"#,
            #"why (is the sky blue|is the sea salty|do cats purr|does bread rise|do leaves change colou?r( in autumn)?)"#,
        ].contains { first.range(of: "^(?:\($0))$", options: .regularExpression) != nil }
    }
    private static let changing: Set<String> = [     // the right answer isn't the same next month
        "today", "tonight", "tomorrow", "yesterday", "now", "current", "currently", "latest", "newest", "recent", "recently", "news", "price", "prices", "cost", "costs", "weather",
        "forecast", "rain", "score", "scores", "stock", "stocks", "rate", "rates", "president", "minister", "ceo", "champion", "year", "month", "week",
    ]
    private static let weighing: Set<String> = [     // no short answer, or one where a mistake matters
        "best", "better", "worse", "should", "compare", "versus", "vs", "prove", "strategy", "evidence", "argument", "arguments", "safe", "safely", "dose", "dosage", "medicine", "tablets",
        "drug", "drugs", "symptom", "symptoms", "disease", "treatment", "invest", "investment", "legal", "law", "tax", "suicide", "overdose",
    ]

    /// Nothing in it points to the owner, their people or their work.
    public static func isGeneral(_ heard: String, sessions: [SessionFact], follows: Bool) -> Bool {
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        return isGeneral(asked: withoutHarder(text) ?? text, sessions: sessions, follows: follows)
    }
    private static func isGeneral(asked question: String, sessions: [SessionFact], follows: Bool) -> Bool {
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
