import Foundation
import JarvisCore

/// Turns words as they arrive into finished, cleaned sentences, no more than `limit` characters in all.
struct Sentences {
    private let limit = 500       // room for four short sentences about an idea
    private var text = ""
    private(set) var spoken = 0   // characters handed out, counting one space between sentences
    private(set) var isFull = false

    private mutating func nextSentence() -> String? {
        guard let found = text.range(of: #"[.!?]+["'”’)\]*`]*(?=\s)"#, options: .regularExpression) else { return nil }
        // A code block is kept whole, so that cleaning can leave all of it out.
        var upTo = found.upperBound
        if text[..<upTo].components(separatedBy: "```").count.isMultiple(of: 2) {
            guard let close = text.range(of: "```", range: upTo..<text.endIndex) else { return nil }
            upTo = close.upperBound
        }
        let sentence = String(text[..<upTo])
        text.removeSubrange(..<upTo)
        return sentence
    }

    mutating func add(_ more: String) -> [String] {
        text += more
        var sentences: [String] = []
        while !isFull, let sentence = nextSentence() { hand(sentence, to: &sentences) }
        return sentences
    }

    /// After at least one finished sentence, the rest stops in the middle of one.
    var isOpen: Bool {
        guard spoken > 0, let last = text.trimmingCharacters(in: CharacterSet(charactersIn: " \n\r\t*_`")).last else { return false }
        return last.isLetter || last.isNumber || last == ","
    }

    /// Nothing more comes: what is left is a sentence too.
    mutating func flush() -> [String] {
        var sentences: [String] = []
        if !isFull { hand(text, to: &sentences) }
        text = ""
        return sentences
    }

    private mutating func hand(_ raw: String, to sentences: inout [String]) {
        // Long enough to see that it is too long. Not `.max`: `Speech.clean` multiplies it, which would overflow.
        var clean = Speech.clean(raw, limit: 100_000)
        guard clean.contains(where: { $0.isLetter || $0.isNumber }) else { return }
        let gap = spoken == 0 ? 0 : 1
        if spoken + gap + clean.count > limit {
            isFull = true
            if spoken > 0 { return }
            clean = Speech.clean(raw, limit: limit)    // one very long sentence: cut it at a word
        }
        spoken += gap + clean.count
        sentences.append(clean)
    }
}
