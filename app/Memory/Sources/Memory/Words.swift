import Foundation

/// Plain search: words, compared without capitals, accents and plurals.
enum Words {
    static func all(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
            .replacingOccurrences(of: #"['’]s\b"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "['’]", with: "", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }.map { stem(String($0)) }
    }
    static func stem(_ w: String) -> String {
        guard w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us"), !w.hasSuffix("is") else { return w }
        return w.hasSuffix("ies") && w.count > 4 ? w.dropLast(3) + "y" : String(w.dropLast())
    }

    /// The words that say what a sentence is about.
    static func subject(_ text: String) -> [String] {
        var seen = Set<String>()
        return all(text).filter { !small.contains($0) && ($0.count > 1 || $0.first!.isNumber) && seen.insert($0).inserted }
    }

    /// Say little by themselves: "the garden app" is about the garden.
    static let vague = Set("app application project idea thing stuff note plan website site work new old".split(separator: " ").map { stem(String($0)) })

    static let small = Set("""
        a about above actually after again against ago all almost along already also although always am an and another any anybody anyone anything are arent around as ask asked at away back
        be became because been before began being below best better between both but by call called came can cant cannot come could couldnt day days did didnt different do does doesnt doing done dont
        down during each either else enough even ever every everyone everything exactly far few find first for found from gave get gets getting give go goes going gone gonna good got great had happen
        happened happens hard has hasnt have havent having he hell help her here hers hey hi him his hold how however i id if ill im in instead into is isnt it itd itll its ive just keep kind knew know known
        last later least left less let lets like little long look looking lot made make makes making many matter may maybe me mean means might mind mine more most much must my myself near need needs
        never next no nobody none nor not nothing now of off often ok okay old on once one ones only onto or other others our ours out over own part people perhaps place please point possible probably
        put question quite rather really reason remember right said same say says saying see seem seems seen set shall she should shouldnt show since sir so some somebody someone something sometimes soon
        still such sure take taken talk tell than thank thanks that thats the their them then there theres these they theyre thing things think thinking this those though thought through time times to today
        together told tomorrow tonight too took try trying turn two under understand until up upon us use used using usually very want wants was wasnt way ways we well went were werent weve what whatever
        whats when where whether which while who whole whom whose why will wise with within without wont word words work working world would wouldnt wrong yes yesterday yet you youd youll your youre yours
        youve jarvis claude explain between answer idea kindly
        """.split(whereSeparator: \.isWhitespace).map { stem(String($0)) })
}

/// "Yesterday", "last week", "in March", "on 3 March".
enum When {
    static func find(_ text: String, now: Date) -> (days: Range<Date>, rest: String)? {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        func day(_ n: Int, from d: Date) -> Date { calendar.date(byAdding: .day, value: n, to: d)! }
        func cut(_ pattern: String) -> (String, [String])? {
            guard let regex = try? NSRegularExpression(pattern: #"(?i)\b(?:\#(pattern))\b"#),
                  let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let r = Range(m.range, in: text) else { return nil }
            let groups = (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
            return (text.replacingCharacters(in: r, with: " "), groups)
        }
        if let (rest, _) = cut("(?:earlier )?today|this morning|this afternoon") { return (today..<day(1, from: today), rest) }
        if let (rest, _) = cut("yesterday") { return (day(-1, from: today)..<today, rest) }
        if let week = calendar.dateInterval(of: .weekOfYear, for: now) {
            if let (rest, _) = cut("this week") { return (week.start..<week.end, rest) }
            if let (rest, _) = cut("last week") { return (day(-7, from: week.start)..<week.start, rest) }
        }
        let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        let any = months.joined(separator: "|"), number = #"(\d{1,2})(?:st|nd|rd|th)?"#
        func month(_ name: String) -> Int { months.firstIndex(of: name.lowercased())! + 1 }
        func dated(_ d: Int, _ m: Int) -> Range<Date>? {
            var c = calendar.dateComponents([.year], from: now)
            c.month = m; c.day = d
            guard let first = calendar.date(from: c), calendar.component(.month, from: first) == m else { return nil }
            let start = first > now ? calendar.date(byAdding: .year, value: -1, to: first)! : first
            return start..<day(1, from: start)
        }
        if let (rest, g) = cut(#"(?:on )?(?:the )?\#(number) (?:of )?(\#(any))"#), let range = dated(Int(g[0])!, month(g[1])) { return (range, rest) }
        if let (rest, g) = cut(#"(?:on )?(\#(any)) (?:the )?\#(number)"#), let range = dated(Int(g[1])!, month(g[0])) { return (range, rest) }
        if let (rest, g) = cut(#"(?:in|during|last) (\#(any))"#), let first = dated(1, month(g[0])) {
            return (first.lowerBound..<calendar.date(byAdding: .month, value: 1, to: first.lowerBound)!, rest)
        }
        return nil
    }
}

/// The owner's words, turned round so that Jarvis can say them back.
public enum Turned {
    public static func round(_ text: String) -> String? {
        // "Remember that you ..." can't be turned without a guess.
        guard text.range(of: #"(?i)\b(you|your|yours|you're|you've|you'll|yourself)\b"#, options: .regularExpression) == nil else { return nil }
        var s = text.replacingOccurrences(of: "’", with: "'")
        for (from, to) in [(#"I am"#, "you are"), (#"am I"#, "are you"), (#"I was"#, "you were"), (#"was I"#, "were you"), (#"I'm"#, "you're"), (#"I've"#, "you've"), (#"I'll"#, "you'll"), (#"I'd"#, "you'd"),
                           (#"myself"#, "yourself"), (#"mine"#, "yours"), (#"my"#, "your"), (#"me"#, "you"), (#"I"#, "you")] {
            s = s.replacingOccurrences(of: #"(?i)(?<![\w'])\#(from)(?![\w'])"#, with: to, options: .regularExpression)
        }
        // A sentence of its own begins with a capital.
        return Order.capital(s)
    }
}
