import Foundation

/// What the owner may ask of his notes. Nothing is written without one of these, so any doubt means it is no order.
public enum Order: Equatable, Sendable {
    public enum Place: Equatable, Sendable { case inbox, about, hidden }    // hidden: the Private folder, never for Claude
    case remember(String, Place)
    case note(String, hidden: Bool)             // a longer one, with a file of its own; empty when only announced
    case recall(String, sure: Bool)             // sure: he was asked about the notes, not about the world
    case aboutOwner
    case forgetLast
    case forget(String)

    public static func find(_ heard: String) -> Order? {
        var text = heard.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "’", with: "'")
        let asked = text.hasSuffix("?")
        text = after(#"((hey|hi|ok|okay|jarvis|sir|please|now|so|and|well|um|uh|also)[\s,.]+)+"#, in: text) ?? text
        var polite = false
        if let rest = after(#"(can|could|would|will) you (please |also )?|i('d| would) like you to |i (want|need) you to |please "#, in: text) { text = rest; polite = true }

        if let rest = after(#"(make|take|write|start|add) (me )?(a |another )?(new |quick |long )?(private )?note\b(?![ -]?(taking|taker|app|pad|book))( for me| privately)?|new note\b"#, in: text) {
            if asked && !polite { return nil }
            let hidden = heard.range(of: #"(?i)^\W*(\w+\W+){0,9}?(private note|note privately)\b"#, options: .regularExpression) != nil
            // "A note that ..." is one thing to remember. "A note: ..." is as long as he likes.
            if let one = after(#"that "#, in: rest) { return keep(one, hidden ? .hidden : .inbox) }
            if after(#"(to|in|on) (the|my|your) "#, in: rest) != nil { return nil }
            return .note(ended(after(#"(of this|as follows|down)\b"#, in: rest) ?? rest), hidden: hidden)
        }
        if let rest = after(#"(write|note|jot|take) (this|that|the following) down\b"#, in: text), !asked || polite {
            return .note(ended(rest), hidden: false)
        }
        if let rest = after(#"(add|put|write) (this |that )?(to|on|in|into) (the |my |your )?["“]?about me["”]?( page| note)?\b"#, in: text), !asked || polite {
            return keep(after(#"that "#, in: rest) ?? rest, .about)
        }
        if let rest = after(#"always (remember|keep in mind) that "#, in: text) { return keep(rest, .about) }
        if let rest = after(#"remember (this )?about me\b( that\b)?"#, in: text), !asked || polite { return keep(rest, .about) }
        if let rest = after(#"(remember|note|keep in mind|write down|jot down|don't forget|do not forget)( privately| in private)( that)?\b"#, in: text), !asked || polite {
            return keep(rest, .hidden)
        }
        if let rest = after(#"(remember|don't forget|do not forget|keep in mind|write down|jot down|note( down)?)( for me| for later)*( this)?(\s*:| that\b)"#, in: text) {
            guard !asked || polite, !isMemory(rest) else { return nil }
            return keep(rest, .inbox)
        }
        // "Remember to call the plumber."
        if let rest = after(#"(remember|don't forget|do not forget) (?=to \w)"#, in: text), !asked || polite { return keep(rest, .inbox) }
        // "Remember my sister is allergic to nuts." There has to be a whole statement.
        if let rest = after(#"remember,? (?=(my|the|our|i|i'm|i've|we|we're) )"#, in: text), !asked || polite, !isMemory(rest),
           rest.range(of: #"(?i)^\S+ (\S+ ){0,6}?(is|isn't|are|aren't|has|have|needs?|wants?|likes?|prefers?|loves?|hates?|starts?|ends?|costs?|lives?|works?|am|don't|doesn't|can't|must|should)\b|^(i'm|i've|we're) "#, options: .regularExpression) != nil {
            return keep(rest, .inbox)
        }

        let undo = tidy(text)
        if ["forget that", "forget that one", "undo that", "scratch that", "strike that", "forget what i just said", "forget the last one", "forget that note", "delete that note",
            "remove that note", "undo that note", "forget the last note", "delete the last note", "remove the last note", "take that back"].contains(undo) { return .forgetLast }
        if let rest = after(#"(forget|delete|remove|erase) (what|everything|all|anything|the things?) (that )?(i|i've|i have) (just )?(said|told you|tell you|wrote|noted)( to you)? (about|on) "#, in: text)
            ?? after(#"(forget|delete|remove|erase) (the|my|your|all my|all the|all|any) notes? (about|on) "#, in: text)
            ?? after(#"forget (that|about) (?=\S+ \S+)"#, in: text) {
            let what = ended(rest)
            return (!asked || polite) && !pointsAway(what) ? .forget(what) : nil
        }

        if ["what do you know about me", "what do you remember about me", "what have i told you about me", "tell me what you know about me", "what's on my about me page",
            "read me my about me page", "read my about me page"].map(tidy).contains(undo) { return .aboutOwner }
        if let rest = after(#"(tell me )?what do(es)? (my|your) notes? say (about|on) |what(('s| is) in| do you have in| have you got in) (my|your|the) notes (about|on) "#, in: text)
            ?? after(#"(find|read|show|tell|give)( me)? (my|your|the|any|all my)( private)? notes? (about|on|for|from) "#, in: text)
            ?? after(#"(tell me )?what (did|have) i (say|said|tell you|told you|note|noted|write|written|write down|written down|save|saved|keep|kept|ask you to remember|asked you to remember)( to you)?( down)?( about| on| regarding)? "#, in: text)
            ?? after(#"(do i have|have i got|are there|do you have) (a|any) notes? (about|on) "#, in: text) {
            return look(rest, sure: true)
        }
        if let rest = after(#"(tell me )?what (do you|you) (know|remember|have) (about|on) "#, in: text) { return look(rest, sure: false) }
        return nil
    }

    /// The answer to "Shall I take it out?" Nil when it is neither.
    public static func isYes(_ heard: String) -> Bool? {
        guard !heard.contains("?") else { return nil }
        let said = tidy(heard)
        func full(_ p: String) -> Bool { said.range(of: "^(\(p))$", options: .regularExpression) != nil }
        if full(#"(yes|yeah|yep|yes please|sure|ok|okay|go ahead|do it|please do|(yes |yeah |ok |okay |please )*(take|remove|delete|forget) (it|them|that|all of them|both)( out)?( please)?|yes (go ahead|do it|do|you may|all of them|both))"#) {
            // By itself "forget it" also means "never mind".
            return ["forget it", "forget that", "please forget it", "ok forget it", "okay forget it", "ok forget that", "okay forget that"].contains(said) ? nil : true
        }
        if full(#"(no|nope|no thanks|no thank you|never mind|nevermind|leave (it|them)|keep (it|them)|(no )+(leave|keep|don't|dont).*|don't|dont|not (now|yet)|cancel|stop)"#) { return false }
        return nil
    }

    /// Passwords and card numbers don't belong in ordinary files.
    public static func isSecret(_ text: String) -> Bool {
        let words = #"(password|passcode|passphrase|pass code|pass phrase|p\.?i\.?n\.?|cvv|cvc|security code|card number|card's number|account number|iban|api key|secret key|private key|recovery code|recovery key|seed phrase|login code)"#
        if text.range(of: #"(?i)\b\#(words)s?( (code|number))?( (for|to|of|on|at|in)\b[^.!?]{1,60}?)?(\s*[:=]|\s+(is|are|was|will be|equals)\b(?! (wrong|broken|too|not|in|on|kept|stored|with|due|weak|old|expired|expiring|missing|lost)\b))"#, options: .regularExpression) != nil { return true }
        // Twelve digits or more in a row, however they are grouped.
        return text.range(of: #"(\d[ \-]?){12,}"#, options: .regularExpression) != nil
    }

    // MARK: Helpers

    private static func keep(_ raw: String, _ place: Place) -> Order? {
        var text = ended(raw), place = place
        if let end = text.range(of: #"(?i)[,.;]?\s+((and|but) )?(please )?(keep (this|it|that) private|(this|it|that)('s| is) private)\.?$"#, options: .regularExpression) {
            text = String(text[..<end.lowerBound])
            place = .hidden
        }
        guard text.split(whereSeparator: \.isWhitespace).count >= 2, text.contains(where: \.isLetter) else { return nil }
        return .remember(capital(text), place)
    }

    private static func look(_ raw: String, sure: Bool) -> Order? {
        let what = ended(raw).trimmingCharacters(in: CharacterSet(charactersIn: "?!. "))
        if !sure, pointsAway(what) { return nil }
        return what.contains(where: { $0.isLetter || $0.isNumber }) ? .recall(what, sure: sure) : nil
    }

    /// "Remember that day in Goa" looks back. It tells him nothing.
    private static func isMemory(_ text: String) -> Bool {
        text.range(of: #"(?i)^((the|my|our) )?((first|last|old|other|one|whole|funny|great|terrible|awful) )*(day|days|time|times|night|evening|morning|afternoon|week|weekend|summer|winter|year|moment|one|guy|man|woman|person|girl|boy|movie|film|song|show|episode|scene|book|thing|stuff|idea|conversation|chat|talk|meeting|place|restaurant|trip|holiday|app|project|site|website|video|game)( (that|when|where|who|which|we|i|you|he|she|they|from|in|at|with|on|about|of)\b.*)?[.!?]*$"#, options: .regularExpression) != nil
    }

    /// "It" and the like: the thing just talked about, which is no subject to look for.
    private static func pointsAway(_ text: String) -> Bool {
        ["it", "this", "that", "them", "these", "those", "him", "her", "you", "yourself", "us", "everything", "it all"].contains(tidy(text))
    }

    /// Without the closing words of someone who has finished dictating.
    static func ended(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?i)(?<=[.,;!?\s])\s*(that's (all|it)|that is (all|it)|that'll be all|end of (the )?note|end note)( thanks| thank you|,? sir|,? jarvis)?[.!]?\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \n\t,:;-"))
    }
    /// The owner is dictating a note and has said that this was all of it.
    public static func isDictated(_ text: String) -> Bool {
        guard case .note(let words, _)? = find(text), !words.isEmpty else { return false }
        return ended(text) != text.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t,:;-"))
    }

    private static func tidy(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "['’]", with: "", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !["jarvis", "sir"].contains($0) }.joined(separator: " ")
    }
    static func capital(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    private static func after(_ pattern: String, in text: String) -> String? {
        guard let found = text.range(of: "^(\(pattern))", options: [.regularExpression, .caseInsensitive]), !found.isEmpty else { return nil }
        return String(text[found.upperBound...].drop { " \n\t,.:;-".contains($0) })
    }
}
