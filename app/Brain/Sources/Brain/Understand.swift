import Foundation
import JarvisCore

public struct TalkContext: Sendable {
    public var lastSession: String?
    public var pending: ApprovalRequest?

    public init(lastSession: String?, pending: ApprovalRequest?) {
        self.lastSession = lastSession
        self.pending = pending
    }
}

/// Rules only. Each rule has to fit the whole sentence; anything else is a question for Claude.
public enum Understand {
    public static func question(_ heard: String, sessions: [SessionFact], context: TalkContext) -> Question {
        let asked = heard.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t\"")).hasSuffix("?")
        var words = split(heard).filter { !["jarvis", "sir", "um", "uh", "erm"].contains($0) }
        let said = words.joined(separator: " ")

        if full(said, stopping) { return .stop }
        if let answer = answer(said, asked: asked, pending: context.pending) { return answer }

        if let view = workMode(said) { return .workMode(view) }
        if let clock = clock(said) { return .clock(clock) }

        // Openers and trailers that change nothing.
        var greeted = false, polite = false
        while let opener = openers.first(where: { starts(words, with: $0) }) {
            if opener.hasSuffix("morning") { greeted = true }
            if requests.contains(opener) { polite = true }
            words.removeFirst(opener.split(separator: " ").count)
            // "Can you tell me what's running" is the question that follows.
            if starts(words, with: "tell me whats") || starts(words, with: "tell me if") { words.removeFirst(2) }
        }
        // Before "today" and "now" are cut off.
        let core = words.joined(separator: " ")
        if let view = workMode(core) { return .workMode(view) }
        if let clock = clock(core) { return .clock(clock) }
        while let trailer = trailers.first(where: { ends(words, with: $0) }) {
            if trailer.hasSuffix("you") { polite = true }
            words.removeLast(trailer.split(separator: " ").count)
        }
        if words.isEmpty { return greeted ? .overview : .ask(heard, session: nil) }

        let name = NameMatch.find(words, in: sessions)
        // Thinking aloud: "build an app that..." is an idea here, no order, and "it" is the idea, not a session.
        let placed = full(name.words.prefix(2).joined(separator: " "), "(in|on) X")          // "In kite shop, ..."
        if words.count > (placed ? 80 : thinkingAloud) { return .ask(heard, session: name.session?.id) }
        let last = sessions.first { $0.id == context.lastSession }
        let refersBack = words.contains { ["it", "its", "there", "that", "this", "them", "they"].contains($0) }
        let meant = name.session ?? (name.words.contains("X") || !refersBack ? nil : last)

        var text = name.words.joined(separator: " ")
        text = text.replacingOccurrences(of: #"\bthe X\b"#, with: "X", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\bX (one|thing|project|session|stuff|work)\b"#, with: "X",
                                         options: .regularExpression)

        // Work never goes to one of two projects by a guess.
        if isWork(text, asked: asked, polite: polite) { return .work(heard, session: name.folders.count > 1 ? nil : meant?.id) }

        if changeForms.contains(where: { full(text, $0) }),
           let s = name.session ?? (name.words.contains("X") ? nil : last) {
            return .changes(session: s.id)
        }
        if needsForms.contains(where: { full(text, $0) }) { return .needsMe }
        if statusForms.contains(where: { full(text, $0) }) {
            // With no name, "it" has to mean the session we were just talking about.
            if let s = name.session ?? (name.words.contains("X") ? nil : last) { return .status(session: s.id) }
        }
        if overviewForms.contains(where: { full(text, $0) }) { return .overview }
        return .ask(heard, session: meant?.id)
    }

    private static let thinkingAloud = 25       // words

    /// Two open projects in different folders that he would call by the same name: no words can tell them apart.
    public static func isTwice(_ said: String, sessions: [SessionFact]) -> Bool {
        let folders = NameMatch.find(split(said), in: sessions).folders
        return folders.count > 1 && Set(sessions.filter { folders.contains($0.folder) }.map(Answer.spokenName)).count == 1
    }

    /// The project named in an answer to "Which project?", and nothing when none or more than one fits.
    public static func project(in said: String, sessions: [SessionFact]) -> SessionFact? {
        let name = NameMatch.find(split(said), in: sessions)
        return name.folders.count == 1 ? name.session : nil
    }

    // MARK: Yes, no and stop

    private static let stopping =
        #"(ok |okay )?(stop|stop it|stop talking|stop listening|quiet|be quiet|hush|shush|shut up|enough|thats enough)( please| now| thanks| thank you)?"#

    private static let yes: Set<String> = [
        "yes", "yes please", "yeah", "yep", "go ahead", "yes go ahead", "go ahead please", "please go ahead",
        "approve", "approve it", "yes approve it", "approved", "do it", "yes do it", "go for it", "allow it",
    ]
    private static let no: Set<String> = [
        "no", "nope", "no thanks", "no thank you", "leave it", "no leave it", "dont", "no dont", "do not",
        "dont do it", "dont do that", "not now", "not yet", "refuse", "refuse it", "deny", "deny it", "reject it",
        "cancel", "cancel it", "drop it", "forget it", "never mind", "nevermind",
    ]

    private static func answer(_ said: String, asked: Bool, pending: ApprovalRequest?) -> Question? {
        // A question is never a yes.
        if !asked, yes.contains(said) { return .approve }
        if !asked, case .high(let word)? = pending?.risk, said == "approve \(word)" { return .approve }
        if no.contains(said) { return .refuse }
        guard pending != nil, !asked else { return nil }
        if full(said, #"(no|nope|dont|do not|leave it|not yet)\b.*"#) { return .refuse }
        if full(said, #"(yes|yeah|yep|go ahead|approve it|do it|ok|okay)\b.*\b(but|first|not|wait|instead|after|before)\b.*"#) {
            return .refuse
        }
        return nil
    }

    // MARK: Work mode, and the time

    private static func workMode(_ said: String) -> Bool? {
        let work = "(the )?work(ing)? ?mode", end = "( please| now| again| for now)*"
        if full(said, "(leave|exit|quit|end|stop|close|finish|get out of|go out of|come out of|turn off|switch off) \(work)\(end)") { return false }
        if full(said, "((turn|switch) )?\(work) off\(end)") { return false }
        if full(said, "((get|go|switch|change|come|move|jump) )?(back )?((in|into|in to|to) )?(the |your )?(normal|full|usual|regular|big) (mode|view|screen|size)\(end)") { return false }
        if full(said, "((get|go|switch|change|come|move|jump) )?(back )?((in|into|in to|to|on) )?\(work)( on)?\(end)") { return true }
        if full(said, "(start|enter|open|activate|begin|use|turn on|switch on|turn) \(work)( on)?\(end)") { return true }
        return nil
    }

    private static func clock(_ said: String) -> Clock? {
        let ask = "((whats|what is|tell me|give me|do you know|do you have|have you got) )?(the )?(current |exact |right )?", end = "( (is it|it is))?( right now| now| today| please| here)*"
        if full(said, "\(ask)(time and( the)? (date|day)|(date|day) and( the)? time)\(end)") { return .both }
        if full(said, "\(ask)time\(end)|((tell me|do you know) )?what( is the)? time( is it| it is| do you have)?\(end)") { return .time }
        if full(said, "((whats|what is|tell me|give me) )?(the date (of )?)?tomorrows? ?(date|day)?|(what|which) (day|date) is( it)? tomorrow|what is the date tomorrow") { return .day(1) }
        if full(said, "(what|which) (day|date) was( it)? yesterday|((whats|what is|what was|tell me) )?yesterdays (date|day)") { return .day(-1) }
        if full(said, "\(ask)(todays )?(date|day)\(end)|((tell me|do you know) )?(what|which) (day|date|day of the week|month|year)( is it| it is| is today| are we in)?\(end)|(whats|what is) today") { return .date }
        return nil
    }

    // MARK: Trimming

    private static let requests = [
        "can you", "could you", "would you", "will you", "please", "i want you to", "i need you to",
        "id like you to", "lets", "go and", "go ahead and",
    ]
    private static let openers = requests + [
        "good morning", "morning", "hey", "hi", "hello", "ok", "okay", "so", "and", "also", "then", "alright",
        "right", "now", "well", "no",
    ]
    private static let trailers = [
        "please", "would you", "will you", "can you", "could you", "for me please", "thanks", "thank you",
        "right now", "today", "at the moment", "now", "then",
    ]

    // MARK: Forms. "X" stands for a session's name, "R" for a name or a word like "it".

    private static func r(_ pattern: String) -> String {
        pattern.replacingOccurrences(of: "R", with: "(X|it|that|that one|this one|there)")
    }

    private static let workVerbs =
        "fix|tidy|clean|add|remove|delete|drop|update|upgrade|rename|refactor|rewrite|write|create|make|run|rerun|commit|push|deploy|replace|improve|convert|simplify|sort out|set up|generate|correct|repair|merge|install|build|implement|change|revert|undo|bump|migrate|format|lint|document|start|restart|kill|stop|open|move|finish|continue|resume"

    private static func isWork(_ text: String, asked: Bool, polite: Bool) -> Bool {
        if asked && !polite && !full(text, #"((in|on) )?X (please|can you|could you|would you) .+"#) { return false }
        let rest = text.replacingOccurrences(of: #"^((in|on) )?X ((please|can you|could you|would you|i want you to|i need you to|id like you to|go and) )*"#, with: "", options: .regularExpression)
        guard full(rest, "(\(workVerbs))( .+)?") else { return false }
        // "Build is failing" and "update on ledger" report or ask; they give no order.
        return !full(rest, #"\w+ (is|was|are|were|has|have|had|on|in|of|status|history|log|sessions?|time|results?|failed|failing|passed|finished|done)\b.*"#)
            && !full(rest, #"(update (me|us)|run (me )?through|make (any )?sense)\b.*"#)
    }

    private static let changeForms: [String] = [
        r("what (did|has) R (touch|touched|change|changed|edit|edited|modify|modified)( (in|on) X)?"),
        r("what (files )?(did|has|have) (you |claude )?(touch|touched|change|changed|edit|edited|modify|modified)( (in|on) R)?"),
        r("(what|which) files (did|has) R (touch|touched|change|changed|edit|edited|modify|modified)( (in|on) X)?"),
        r("(what|which) files (are |were |have been |have )?(different|changed|modified|edited|touched)( (in|on) R)?"),
        r("(what|whats) (is |has )?(different|changed|new)( (in|on) R)"),
        r("what( has)? changed( (in|on) R)?"),
        r("(are there |is there )?(any |the )?changes( (in|to|on) R)?"),
        r("(whats|what are|show me|give me) (the )?changes( (in|to|on) R)?"),
        r("what changes (are there )?(in|to|on) R"),
        r("how many files (have |were )?changed( (in|on) R)?"),
        r("(did|has) (anything|any files) change[d]?( (in|on) R)?"),
        "X changes",
    ]

    private static let needsForms: [String] = [
        "(does|do|is) (anything|anyone|anybody|any of them|something|someone) (need|needing) (me|my attention|my approval|permission)",
        "(is|are) (anyone|anything|something|someone|any of them) (stuck|blocked|waiting)( (on|for) me)?",
        "what are you waiting (for|on)", "(whats|what is) waiting (for|on) me", "(whos|who is) waiting (for|on) me",
        "what do you need( from me)?",
        "do you need (me|anything|something)( from me)?",
        "(is there )?anything (for me|that needs me|need me|needs me|waiting|waiting (for|on) me)",
        "(is there )?anything i (need to|should) (do|approve|look at)",
        "(who|what) needs (me|my attention|my approval)", "(is )?anyone waiting( (for|on) me)?",
    ]

    private static let statusForms: [String] = [
        r("(whats|what is) (happening|going on) (in|with|on|at) R"),
        r("(hows|how is) R( (coming|coming along|going|doing|getting on|looking|progressing))?"),
        r("how (far along is|about) R"), r("(wheres|where is) R( (at|up to))?"),
        r("where are we (with|on|at with) R"),
        r("(did|has) R (ever )?(finish|finished)( yet)?"),
        r("is R (done|finished|ready|stuck|waiting|waiting (for|on) me|still (working|running|going))( yet)?"),
        r("what does R (need|want)( from me)?"), r("does R need (me|anything|something)"),
        r("(whats )?(the )?status (of|on) R"), "X status",
        r("(whats|what is) R (doing|up to)"),
        r("(any )?(news|update) (on|from|about) R"),
        r("(update me|give me (a|an) update|tell me|check) (on|about) R"),
        r("what about R"), "X",
        r("(whats|what is) R waiting (for|on)"), r("(whats|what has|what is) R been (doing|up to)"),
        r("how long has R been (running|working|waiting|going)"), r("(whats )?(the )?latest (on|with|from) R"),
        r("if R is (done|finished|ready|stuck|still (working|running|going))( yet)?"),
        "X (hows|how is) it( (coming|coming along|going|doing))?",
    ]

    private static let overviewForms: [String] = [
        "(whats|what is) (running|going on|happening|new)", "where are we( at)?", "where do we stand",
        "give me (the |a |an )?(rundown|summary|overview|status|update|status update)",
        "(hows|how is) (everything|it all|it)( going| looking)?", "(status|status report|rundown|overview)",
        "(whats|what is|hows|how is) (everyone|everybody) (doing|up to)", "catch me up", "what did i miss",
        "update me", "(whats|what is) (the )?(status|latest)", "any (updates|news)",
    ]

    // MARK: Words

    private static func split(_ heard: String) -> [String] {
        heard.lowercased()
            .replacingOccurrences(of: "[\u{2019}']", with: "", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func full(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
    }

    private static func starts(_ words: [String], with phrase: String) -> Bool {
        let p = phrase.split(separator: " ").map(String.init)
        return words.count >= p.count && Array(words.prefix(p.count)) == p
    }

    private static func ends(_ words: [String], with phrase: String) -> Bool {
        let p = phrase.split(separator: " ").map(String.init)
        return words.count >= p.count && Array(words.suffix(p.count)) == p
    }
}
