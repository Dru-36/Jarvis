import Foundation

/// When it becomes Jarvis's turn: after a phrase like "go on", or when a sentence sounds finished and it stays quiet.
/// Somebody who asked to think out loud is only finished after the phrase.
public enum HandOver {
    /// Say nothing by themselves, so they are left out of the question.
    private static let signals = ["go on", "go ahead", "let me know", "over to you", "your turn"]
    /// Also ask for something, so they stay in it.
    private static let questions = [
        "let me know what you think", "tell me what you think", "what do you think", "what do you reckon", "what are your thoughts",
        "any thoughts",
    ]
    /// "I want to go on" and "they'll let me know" are not said to him.
    private static let before: Set<String> = [
        "to", "will", "would", "can", "cant", "could", "should", "may", "might", "must", "wont", "dont", "didnt", "did", "not", "cannot",
        "i", "we", "they", "he", "she", "ill", "well", "theyll", "youll", "itll", "hell", "shell",
    ]
    private static let polite: Set<String> = ["jarvis", "sir", "please", "now", "then"]
    private static let leaving: Set<String> = [
        "thats all", "that is all", "thatll be all", "that will be all", "thats it", "thats enough", "enough", "goodbye", "good bye", "bye",
        "bye bye", "stop", "stop listening", "stop it", "go away", "dismissed", "you can go",
    ]

    public static func isDone(_ said: String) -> Bool { ending(words(said), in: said) != nil }

    /// The sentence breaks off. Only its words tell: the recogniser puts a full stop after everything.
    public static func isUnfinished(_ said: String) -> Bool {
        let all = words(said).map(\.text)
        guard let last = all.last else { return true }
        if said.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(",") { return true }
        let end = all.suffix(4).joined(separator: " ")
        if holding.contains(where: { end == $0 || end.hasSuffix(" " + $0) }) { return true }
        if last == "so" { return !["think", "hope", "guess", "say", "said", "suppose", "or", "and"].contains(all.dropLast().last ?? "") }
        // "What is it made of?" is whole, "it is made of" is not.
        return open.contains(last) || prepositions.contains(last) && !isQuestion(said)
    }
    private static let holding = ["wait", "hold on", "hang on", "one moment", "one second", "just a moment", "just a second", "give me a moment", "give me a second", "let me think", "let me see"]
    private static let open: Set<String> = [
        "and", "but", "or", "because", "cause", "if", "while", "although", "though", "unless", "until", "whether", "than", "which", "whose", "whenever",
        "the", "a", "an", "my", "your", "our", "their", "every", "some", "very", "um", "uh", "erm", "er", "hmm",
        "i", "im", "ive", "ill", "id", "we", "weve", "were", "they", "theyre", "youre", "hes", "shes", "whats", "thats", "theres", "lets", "gonna", "wanna",
    ]
    private static let prepositions: Set<String> = ["to", "of", "for", "with", "from", "at", "by", "into", "as", "between", "without", "is", "are", "was"]

    /// "Let me think out loud": from there on only "go on" ends it. `alone`: nothing else was said yet.
    public static func thinksAloud(_ said: String) -> (yes: Bool, alone: Bool) {
        var all = words(said).map(\.text)
        while let first = all.first, openers.contains(first) || first == "right" || first == "alright" { all.removeFirst() }
        let text = all.joined(separator: " ")
        let phrase = #"^(just )?((let me|i want to|i need to|id like to|im going to|i just want to|can i|may i) )?(just )?((think|talk|thinking)( (this|it|something))? (out loud|aloud|through)|(ramble|brainstorm)( (out loud|aloud))?)( (for )?(a |one )?(bit|moment|minute|second))?\b|^(just )?(hear me out|bear with me)\b"#
        guard let found = text.range(of: phrase, options: .regularExpression) else { return (false, false) }
        let rest = text[found.upperBound...].split(separator: " ").filter { !polite.contains(String($0)) && $0 != "ok" && $0 != "okay" }
        // "Thinking out loud is good for you" speaks about it.
        if text.hasPrefix("think"), let next = rest.first, ["is", "helps", "makes", "can", "was"].contains(next) { return (false, false) }
        return (true, rest.isEmpty)
    }

    /// One plain question or request, which needs no closing phrase. "What if we..." is the start of an idea.
    public static func isQuestion(_ said: String) -> Bool {
        var words = words(said).map(\.text)
        guard words.count <= 25 else { return false }
        while let first = words.first, openers.contains(first) { words.removeFirst() }
        guard words.count >= 2 else { return false }
        let start = words.prefix(2).joined(separator: " ")
        if ideas.contains(start) { return false }
        if asking.contains(words[0]) || requests.contains(start) { return true }
        return said.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
    }

    /// The answer to "Shall I answer?"
    public static func isYes(_ said: String) -> Bool {
        let words = words(said).map(\.text).filter { !polite.contains($0) }
        return yes.contains(words.joined(separator: " "))
    }

    /// What was said, without a closing "go on".
    public static func question(in said: String) -> String {
        let words = words(said)
        guard let end = ending(words, in: said), end.isSignal, end.at > 0 else { return said }
        return said[..<words[end.at].range.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " \n\t,;:-"))
    }

    /// "That's all" and the like, with nothing else said.
    public static func isLeaving(_ said: String) -> Bool {
        var words = words(said).map(\.text).filter { !polite.contains($0) }
        while let first = words.first, ["ok", "okay", "thanks", "right", "no"].contains(first) { words.removeFirst() }
        if words.starts(with: ["thank", "you"]) { words.removeFirst(2) }
        return leaving.contains(words.joined(separator: " "))
    }

    private static let openers: Set<String> = ["jarvis", "hey", "hi", "hello", "ok", "okay", "so", "and", "well", "um", "uh", "sir", "please", "now"]
    private static let asking: Set<String> = [
        "what", "whats", "how", "hows", "why", "who", "whos", "which", "where", "wheres", "when", "is", "are", "was", "were", "does", "do", "did",
        "can", "could", "would", "will", "should", "has", "have", "any", "am",
    ]
    private static let requests: Set<String> = ["tell me", "give me", "show me", "explain the", "explain how", "explain why", "explain what", "catch me", "update me"]
    private static let ideas: Set<String> = [
        "what if", "what i", "what im", "what we", "whats interesting", "how i", "how about", "when i", "when im", "when we", "when you", "when the", "when a",
        "when someone", "when people", "where i", "where we", "why i", "which is", "which means", "who knows", "have a", "have to", "do you",
    ]
    private static let yes: Set<String> = [
        "yes", "yes yes", "yeah", "yep", "yup", "sure", "ok", "okay", "of course", "yes you can", "you can", "you may", "yes you may", "yes answer",
        "answer", "yes go on", "please do", "do", "yes do", "yes answer me", "write it down", "yes write it down", "yes write that down", "yes thats all",
    ]

    private typealias Word = (text: String, range: Range<String.Index>)

    private static func words(_ said: String) -> [Word] {
        said.ranges(of: /[\p{L}\p{N}'’]+/).map {
            (said[$0].lowercased().filter { $0 != "'" && $0 != "’" }, $0)
        }.filter { !$0.0.isEmpty }
    }

    /// Where the closing phrase starts, counted in words.
    private static func ending(_ all: [Word], in said: String) -> (at: Int, isSignal: Bool)? {
        var words = all.map(\.text)
        while let last = words.last, polite.contains(last) { words.removeLast() }
        func start(_ phrase: String) -> Int? {
            let p = phrase.split(separator: " ").map(String.init)
            return words.suffix(p.count).elementsEqual(p) ? words.count - p.count : nil
        }
        for phrase in questions { if let at = start(phrase) { return (at, false) } }
        for phrase in signals {
            guard let at = start(phrase) else { continue }
            // "I would if we could. Go on." A comma or a full stop starts something new.
            if at == 0 || !before.contains(words[at - 1])
                || said[all[at - 1].range.upperBound..<all[at].range.lowerBound].contains(where: \.isPunctuation) { return (at, true) }
        }
        return nil
    }
}
