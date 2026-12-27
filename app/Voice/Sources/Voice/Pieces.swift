import JarvisCore

/// Cuts a long sentence where a speaker would breathe. In one piece, a sentence of 90 letters or more leaves the
/// voice's fast path: it takes three times as long and up to 1,035 MB of memory for a moment.
public enum Pieces {
    static let most = 80
    private static let least = 12
    private static let breath: Set<String> = ["and", "but", "so", "or", "because", "which", "while", "that", "where", "when", "after",
                                              "before", "until", "if", "with", "from", "for", "to", "in", "on", "at"]

    /// The same words in the same order. A sentence with no good place to cut stays whole.
    public static func cut(_ text: String) -> [String] {
        var pieces: [String] = [], short: [String] = []
        for sentence in sentences(text.split(whereSeparator: \.isWhitespace).map(String.init)) {
            let parts = halves(sentence)
            if parts.count == 1 { short.append(parts[0]); continue }       // short sentences stay together, as before
            if !short.isEmpty { pieces.append(short.joined(separator: " ")); short = [] }
            pieces += parts
        }
        if !short.isEmpty { pieces.append(short.joined(separator: " ")) }
        return pieces
    }

    private static func sentences(_ words: [String]) -> [[String]] {
        words.reduce(into: [[]]) { all, word in
            all[all.count - 1].append(word)
            if let last = word.last(where: { !"\"')”’".contains($0) }), ".!?".contains(last) { all.append([]) }
        }.filter { !$0.isEmpty }
    }

    private static func halves(_ words: [String]) -> [String] {
        let whole = words.joined(separator: " ")
        guard whole.count > most else { return [whole] }
        func nearestTheMiddle(_ fits: (Int) -> Bool) -> Int? {
            words.indices.dropFirst().filter { i in
                fits(i) && length(words[..<i]) >= least && length(words[i...]) >= least
            }.min { abs(length(words[..<$0]) * 2 - whole.count) < abs(length(words[..<$1]) * 2 - whole.count) }
        }
        guard let at = nearestTheMiddle({ ",;:".contains(words[$0 - 1].last!) })
                ?? nearestTheMiddle({ breath.contains(words[$0].lowercased()) }) else { return [whole] }
        return halves(Array(words[..<at])) + halves(Array(words[at...]))
    }

    private static func length(_ words: ArraySlice<String>) -> Int { words.reduce(words.count - 1) { $0 + $1.count } }

    /// Joins two pieces with one short pause: how much of the quiet to leave out at the start and the end of a piece.
    public static func quiet(_ samples: [Float], rate: Int = 24_000) -> (start: Int, end: Int) {
        guard let first = samples.firstIndex(where: { abs($0) > 0.004 }), let last = samples.lastIndex(where: { abs($0) > 0.004 })
        else { return (0, 0) }
        return (max(0, first - rate / 50), max(0, samples.count - 1 - last - rate / 6))
    }
}
