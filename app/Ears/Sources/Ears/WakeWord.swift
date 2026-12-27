import Foundation

/// "Hey Jarvis" in what was said.
public enum WakeWord {
    private static let near: Set<String> = ["hey", "hay", "heya", "h"]              // the recogniser sometimes writes only "H"
    private static let polite: Set<String> = ["hi", "hello", "ok", "okay"]          // these call him only as the first word
    private static let names: Set<String> = ["jarvis", "jarves", "jervis", "javis", "jarvas", "jarvish"]
    /// How "Jarvis" was misheard in the recordings, believed only after "hey" at the very start.
    private static let misheard = [["jar", "vis"], ["job", "is"]]

    /// What follows it, or nil when he wasn't called. "Hey Jarvis, what's running?" gives "what's running?".
    public static func rest(of said: String) -> String? { find(said, anywhere: true) }

    /// The question without his name in front. "They say hey Jarvis to it" stays as it is.
    public static func without(_ said: String) -> String { find(said, anywhere: false) ?? said }

    private static func find(_ said: String, anywhere: Bool) -> String? {
        let words = said.ranges(of: /[\p{L}\p{N}'’]+/), text = words.map { said[$0].lowercased() }
        for at in text.indices.dropLast() where at == 0 || anywhere {
            let hey = near.contains(text[at])
            guard hey || at == 0 && polite.contains(text[at]) else { continue }
            let after = text[(at + 1)...]
            var end: Int?
            if names.contains(after.first!) { end = at + 1 }
            else if at == 0, hey, let name = misheard.first(where: { after.starts(with: $0) }) { end = at + name.count }
            guard let end else { continue }
            guard end + 1 < words.count else { return "" }
            return String(said[words[end + 1].lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }
}
