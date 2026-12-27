import JarvisCore

/// Finds which session a few heard words name.
enum NameMatch {
    /// What was heard, with every name replaced by "X".
    struct Result {
        var words: [String]
        var session: SessionFact?   // nil when nothing, or more than one name, was said
        var folders: Set<String> = []       // every project the name fits
    }

    private static let notNames: Set<String> = ["api", "web", "app", "the"]
    /// Ordinary words: never taken from a title, and never matched with a wrong letter.
    private static let ordinary: Set<String> = [
        "about", "also", "back", "been", "change", "changes", "come", "coming", "does", "done", "down", "each",
        "file", "files", "find", "finish", "from", "gone", "good", "have", "here", "into", "just", "know", "last",
        "like", "look", "made", "make", "more", "most", "much", "need", "needs", "news", "next", "only", "open",
        "over", "page", "project", "really", "running", "same", "session", "show", "some", "status", "still",
        "sure", "take", "tell", "test", "tests", "than", "that", "them", "then", "there", "they", "thing", "this",
        "time", "very", "want", "well", "were", "what", "when", "where", "will", "with", "work", "working", "your",
    ]

    static func find(_ words: [String], in sessions: [SessionFact]) -> Result {
        let names = sessions.map { (session: $0, parts: parts($0.project), title: parts($0.title)) }
        var marked = [Bool](repeating: false, count: words.count)
        var hits: [[SessionFact]] = Array(repeating: [], count: words.count)

        for name in names {
            let keys = name.parts.filter(distinctive)
                + name.title.filter { distinctive($0) && !ordinary.contains($0) }
            let whole = name.parts.joined()
            for i in words.indices {
                if keys.contains(where: { matches(words[i], $0) })
                    || (whole.count >= 3 && !notNames.contains(whole) && words[i] == whole) {
                    hits[i].append(name.session)
                }
                // "trip planner" heard as "tripplanner", or "ledger" as "led ger".
                if i + 1 < words.count, whole.count >= 4, words[i] + words[i + 1] == whole {
                    hits[i].append(name.session)
                    hits[i + 1].append(name.session)
                }
            }
        }
        for i in words.indices where !hits[i].isEmpty { marked[i] = true }
        // "Kai's shop" for "kite shop", "viper bot" for "vyapar bot": no word fits, but together they sound like one name.
        if !marked.contains(true), let (range, session) = bySound(words, in: sessions) {
            for i in range { marked[i] = true; hits[i].append(session) }
        }

        // Take in the rest of the name: the "lab" of "home lab", the "api" of "ledger api".
        for i in words.indices where !hits[i].isEmpty {
            let ids = Set(hits[i].map(\.id))
            let own = Set(names.filter { ids.contains($0.session.id) }.flatMap { $0.parts + $0.title.filter(distinctive) })
            for step in [1, -1] {
                var j = i + step
                while words.indices.contains(j), own.contains(words[j]), !ordinary.contains(words[j]) {
                    marked[j] = true
                    j += step
                }
            }
        }

        // "Pipe shop" or "kite shock" for "kite shop": beside a word that fits, in the right place, a near miss is the name too.
        for i in words.indices where !hits[i].isEmpty {
            for name in names where hits[i].contains(where: { $0.id == name.session.id }) {
                for (k, part) in name.parts.enumerated() where matches(words[i], part) {
                    for step in [1, -1] where words.indices.contains(i + step) && name.parts.indices.contains(k + step) {
                        let (heard, meant) = (words[i + step], name.parts[k + step])
                        if min(heard.count, meant.count) >= 4, !ordinary.contains(heard), distance(heard, meant) <= 2 || distance(sound(heard), sound(meant)) <= 1 { marked[i + step] = true }
                    }
                }
            }
        }

        var out: [String] = []
        var spans: [[[SessionFact]]] = []      // for each name said, the sessions that each of its words fits
        for i in words.indices {
            if !marked[i] { out.append(words[i]); continue }
            if out.last != "X" { out.append("X"); spans.append([]) }
            if !hits[i].isEmpty { spans[spans.count - 1].append(hits[i]) }
        }
        // "ledger" and a word from its title are one session, when only that one fits both.
        let all = fitting(spans.flatMap { $0 })
        let found = spans.count == 1 ? best(all.isEmpty ? spans[0].flatMap { $0 } : all) : all.count == 1 ? all[0] : nil
        var fits = all.isEmpty ? spans.flatMap { $0 }.flatMap { $0 } : all
        if let found { fits += sessions.filter { $0.project == found.project } }
        return Result(words: out, session: found, folders: Set(fits.map(\.folder)))
    }

    /// Only when one project fits and no other does.
    private static func bySound(_ words: [String], in sessions: [SessionFact]) -> (ClosedRange<Int>, SessionFact)? {
        var found: [(off: Int, range: ClosedRange<Int>, project: String)] = []
        for project in Set(sessions.map(\.project)) {
            let name = parts(project), whole = name.joined(), sound = Self.sound(whole)
            guard sound.count >= 4 else { continue }
            for from in words.indices {
                for to in from..<min(words.count, from + name.count + 2) {
                    let heard = words[from...to]
                    guard !ordinary.contains(heard.first!), !ordinary.contains(heard.last!), heard.contains(where: { $0.count >= 4 }) || heard.count > 1 else { continue }
                    let said = heard.joined()
                    guard abs(said.count - whole.count) <= 3, said.first.map({ sound.first == Self.sound(String($0)).first }) == true else { continue }
                    let off = distance(Self.sound(said), sound)
                    if off <= (sound.count >= 6 ? 1 : 0) { found.append((off, from...to, project)) }
                }
            }
        }
        guard let least = found.map(\.off).min() else { return nil }
        let good = found.filter { $0.off == least }
        guard Set(good.map(\.project)).count == 1, let widest = good.max(by: { $0.range.count < $1.range.count }),
              let session = best(sessions.filter { $0.project == widest.project }) else { return nil }
        return (widest.range, session)
    }

    /// The consonants, alike ones as one letter. A first vowel counts too.
    static func sound(_ word: String) -> String {
        var out = ""
        for (i, c) in word.replacingOccurrences(of: "sh", with: "x").replacingOccurrences(of: "ch", with: "x").replacingOccurrences(of: "ph", with: "f").enumerated() {
            let s: Character? = switch c {
            case "b", "p": "p"
            case "f", "v": "f"
            case "c", "k", "q", "g": "k"
            case "d", "t": "t"
            case "s", "z": "s"
            case "m", "n": "n"
            case "j", "x", "l", "r": c
            case "a", "e", "i", "o", "u": i == 0 ? "a" : nil
            default: c.isNumber ? c : nil
            }
            if let s, out.last != s { out.append(s) }
        }
        return out
    }

    /// The sessions that every one of the words fits.
    private static func fitting(_ words: [[SessionFact]]) -> [SessionFact] {
        var seen = Set<String>()
        return (words.first ?? []).filter { s in
            seen.insert(s.id).inserted && words.allSatisfy { $0.contains { $0.id == s.id } }
        }
    }

    /// The one that needs you, then the most recent.
    static func best(_ sessions: [SessionFact]) -> SessionFact? {
        sessions.max { a, b in
            let (x, y) = (a.state == .needsYou, b.state == .needsYou)
            return x == y ? a.since < b.since : y
        }
    }

    private static func parts(_ name: String) -> [String] {
        name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func distinctive(_ word: String) -> Bool { word.count >= 4 && !notNames.contains(word) }

    private static func matches(_ heard: String, _ name: String) -> Bool {
        if heard == name { return true }
        if ordinary.contains(heard) || heard.count < 3 { return false }
        return distance(heard, name) <= (name.count >= 8 ? 2 : 1)
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if abs(a.count - b.count) > 2 { return 3 }
        var row = Array(0...b.count)
        for i in a.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let next = min(row[j] + 1, row[j + 1] + 1, diagonal + (a[i] == b[j] ? 0 : 1))
                diagonal = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }
}
