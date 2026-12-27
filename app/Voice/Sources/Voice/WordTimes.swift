import JarvisCore

/// When each word of a spoken line starts and ends, for the display.
public enum WordTimes {
    /// `sounds` has one mark for each entry in `durations`, which counts that sound's frames.
    /// A space marks a gap between words. `seconds` is the length of the audio.
    public static func words(text: String, sounds: String, durations: [Double], seconds: Double) -> [SpokenWord] {
        let words = split(text)
        let total = durations.reduce(0, +)
        // Scalars, not characters: the voice counts each mark on a sound by itself.
        let marks = Array(sounds.unicodeScalars)
        guard total > 0, durations.count == marks.count else { return byLength(text: text, seconds: seconds) }

        let frame = seconds / total
        var frames = 0.0
        var groups: [(start: Double, end: Double)] = []
        var start: Double?, end = 0.0
        for (i, mark) in (marks + [" "]).enumerated() {
            if mark == " " {
                if let start { groups.append((start * frame, min(end * frame, seconds))) }
                start = nil
            } else if mark.properties.isAlphabetic {
                // Punctuation on its own is not a word, and a pause after a word is not part of it.
                if start == nil { start = frames }
                end = frames + durations[i]
            }
            if i < durations.count { frames += durations[i] }
        }
        guard groups.count == words.count else { return byLength(text: text, seconds: seconds) }
        return zip(words, groups).map { SpokenWord(text: $0, start: $1.start, end: $1.end) }
    }

    /// Shares the time out by how long each word is, for when the sounds don't line up with the words.
    public static func byLength(text: String, seconds: Double) -> [SpokenWord] {
        let words = split(text)
        let total = Double(words.reduce(0) { $0 + $1.count })
        var done = 0
        return words.map { word in
            let start = seconds * Double(done) / total
            done += word.count
            return SpokenWord(text: word, start: start, end: seconds * Double(done) / total)
        }
    }

    private static func split(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }
}
