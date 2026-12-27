import Foundation

public enum Speech {
    /// Turns written text into something that can be said out loud: no markup, links,
    /// code blocks or emoji, file paths as plain names, and no longer than `limit`.
    public static func clean(_ text: String, limit: Int = 300) -> String {
        var s = text
        s = replace(s, #"(?s)```.*?(```|$)"#, " ")
        s = replace(s, #"!?\[([^\]]*)\]\([^)]*\)"#, "$1")
        s = replace(s, #"(?i)\b(https?://|www\.)[^\s<>()`"']*[^\s<>()`"'.,;:!?*\]]"#, "a link")
        s = rewrite(s, #"`([^`\n]*)`"#) { isPath($0) ? name(of: $0) : $0 }
        // Paths written without backticks. They need a slash or underscore, so "Node.js" stays.
        s = rewrite(s, #"(?<![\w.~/-])(~?/?(?:[\w.-]+/)+[\w-]+(?:\.[\w-]+)*\.(?:\#(extensions))|\w+_\w+\.(?:\#(extensions)))(?![\w/])"#) { name(of: $0) }
        s = replace(s, #"</?[A-Za-z!][^<>]*>"#, " ")
        s = replace(s, #"(?m)^[ \t]*(#{1,6}[ \t]+|>[ \t]?|[-*+•][ \t]+|\|?[ \t]*:?-{3,}[-:| \t]*$)"#, "")
        s = replace(s, #"\*+|~~|`|(?<![A-Za-z0-9])_+|_+(?![A-Za-z0-9])"#, "")
        s = replace(s, #"[_|<>]"#, " ")
        s = replace(s, #"\s*[\u2014\u2013]\s*"#, ", ")
        s = String(String.UnicodeScalarView(s.unicodeScalars.filter(isSpeakable)))
        s = replace(s, #"\s+"#, " ")
        s = replace(s, #" ([.,;:!?])(?= |$)"#, "$1")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // Text written in sentences gets its last sentence closed too.
        if let last = s.last, last.isLetter || last.isNumber,
           s.range(of: #"[.!?] "#, options: .regularExpression) != nil {
            s += "."
        }
        return shorten(s, to: limit)
    }

    private static let extensions = "py|js|ts|tsx|jsx|swift|md|json|yaml|yml|toml|txt|sh|rb|go|rs|java|kt|c|h|cpp|css|html|sql|lock|plist|jsonl|csv"

    private static func isPath(_ s: String) -> Bool {
        !s.contains(" ") && s.range(of: #"^[^()=]*(/[\w.-]+|\.(\#(extensions)))/?$"#, options: .regularExpression) != nil
    }

    private static func name(of path: String) -> String {
        let last = (path as NSString).lastPathComponent
        let stem = (last as NSString).deletingPathExtension
        return (stem.isEmpty ? last : stem).replacingOccurrences(of: "_", with: " ")
    }

    private static func isSpeakable(_ u: Unicode.Scalar) -> Bool {
        let p = u.properties
        // Digits, # and * count as emoji to Unicode, hence the lower bound.
        if p.isEmojiPresentation || (p.isEmoji && u.value > 0xFF) || p.isEmojiModifier { return false }
        switch u.value {
        case 0xFE00...0xFE0F, 0x20E3, 0xE0000...0xE007F: return false      // emoji joiners and variants
        case 0x200B, 0x202A...0x202E, 0x2066...0x2069: return false        // hidden direction overrides
        default: return p.generalCategory != .control || p.isWhitespace
        }
    }

    private static func shorten(_ text: String, to limit: Int) -> String {
        // One letter can carry millions of accents and still count as one character.
        let (most, tooBig) = max(0, limit).multipliedReportingOverflow(by: 4)
        let s = tooBig ? text : String(String.UnicodeScalarView(text.unicodeScalars.prefix(most)))
        guard s.count > limit else { return s }
        guard limit > 0 else { return "" }
        // One extra character shows whether the cut falls at the end of a sentence or word.
        let head = String(s.prefix(limit + 1))
        // Greedy, so this reaches the last sentence end. Regular expressions ignore `.backwards`.
        if let end = head.range(of: #"(?s)^.*[.!?](?= )"#, options: .regularExpression) {
            return String(head[..<end.upperBound])
        }
        let short = head.prefix(limit - 1)
        let words = short.lastIndex(of: " ").map { short[..<$0] } ?? short
        return words.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:")) + "."
    }

    private static func replace(_ s: String, _ pattern: String, _ with: String) -> String {
        s.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
    }

    private static func rewrite(_ s: String, _ pattern: String, _ change: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        let whole = s as NSString
        var out = s as NSString
        for match in regex.matches(in: s, range: NSRange(location: 0, length: whole.length)).reversed() {
            let group = match.numberOfRanges > 1 ? match.range(at: 1) : match.range
            out = out.replacingCharacters(in: match.range, with: change(whole.substring(with: group))) as NSString
        }
        return out as String
    }
}
