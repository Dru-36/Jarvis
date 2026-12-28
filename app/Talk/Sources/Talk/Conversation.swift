import Foundation
import JarvisCore

/// Who is talking and what happens next. It only turns events into effects: no sound, windows or waiting.
/// One tap of the talk key opens a conversation. He greets, listens until it is handed to him, answers and listens again.
/// Effects must be carried out in the order given.
public struct Conversation: Sendable {
    public enum Mode: Equatable, Sendable { case idle, listening, thinking, speaking }

    public enum Event: Sendable {
        case tap                    // the talk key: opens a conversation, or ends it
        case called(talking: Bool)  // "Hey Jarvis": he greets, or listens at once when the question is already coming
        case yourTurn               // a closing "go on", Space, or a click on his words: whoever has the turn gives it up
        case paused(String)         // a sentence sounds finished: he starts on it, and still listens
        case wentOn(String)         // but the owner wasn't done: everything heard in this recording
        case quiet                  // the owner has said nothing for a long time
        case partial(String), heard(String), hearingFailed
        case reply(Reply, turn: Int, last: Bool), replyFailed(turn: Int), voice(Spoken, turn: Int), voiceFailed(turn: Int)
        case finishedSpeaking(turn: Int), escape, news(Reply)
        case say(Reply)             // something that needs the owner: said as soon as nobody is talking, and then he listens
        case unsay(String)          // the approval with this id no longer waits
        case byHand                 // the talk key while he asks for an approval: listen from the start
        case over                   // he came for something that is settled now: he goes by himself
        case settled                // his question was answered without words, by a click: news waits no longer
        case lastWord               // after this answer he doesn't listen again
    }

    public enum Effect: Equatable, Sendable {
        case appear, leave          // the display, at once
        case openMicrophone, closeMicrophone, dropRecording, hush, warmUpClaude, cancelThinking
        case think(String, turn: Int), makeVoice(Reply, turn: Int), play(Spoken, turn: Int), show(DisplayMessage)
    }

    public private(set) var turn = 0

    public var mode: Mode {
        if listening { return .listening }
        if awaitingWords { return .thinking }
        guard let answer else { return .idle }
        return answer.playing ? .speaking : .thinking
    }

    /// What is being said in this turn: sentences waiting for a voice, one being made, one ready, one playing.
    private struct Answer: Sendable {
        var waiting: [Reply] = []
        var making: Reply?
        var ready: (reply: Reply, spoken: Spoken)?
        var playing = false
        var complete = false        // no more sentences will come
        var spoke = false
        var asked = false           // the last thing said waits for the owner's answer
    }

    public private(set) var open = false                // he listens again after each answer
    private var listening = false
    private var awaitingWords = false       // the microphone is closed and the recording is still being read
    public private(set) var overhears = false       // he thinks, and the microphone is still open until he speaks
    private var kept = ""                   // said in this turn, in recordings that have ended
    public var said: String { join(kept, words) }
    private var words = ""                  // said so far in this one
    private var broken = 0                  // recordings in a row that ended by themselves with nothing said
    public private(set) var reminded = false        // he has asked "Shall I answer?" in this turn
    private var greeted: Int
    private var turnAsks = true             // the greeting asks nothing in particular
    private var answer: Answer?
    private var heldNews: [Reply] = []
    private var urgent: Reply?              // comes before news, and before he listens again

    public static let usualOffer = "Shall I answer"
    public var offer = usualOffer           // what he asks after a long silence

    private static let secondsPerLetter = 0.06
    private static let noClaude = "I can't reach Claude just now. I can still tell you what's running."

    /// What he calls the owner, or nil for nothing. It can be changed at any time.
    public var address: String?

    private func named(_ text: String, _ end: String) -> String { text + (address.map { ", \($0)" } ?? "") + end }

    private var greeting: String {
        switch greeted % 4 {
        case 0: named("What do you need", "?")
        case 1: named("What are we solving", "?")
        case 2: address == nil ? "Yes?" : named("Yes", "?")
        default: named("What's on your mind", "?")
        }
    }

    /// `greeting` is where in his list of greetings he starts.
    public init(address: String? = "sir", greeting: Int = 0) {
        self.address = address
        greeted = max(0, greeting % 4)
    }

    public mutating func on(_ event: Event, now: Date) -> [Effect] {
        switch event {
        case .tap:
            if open { return leave() }
            let closing = stopOverhearing()
            startTurn()
            open = true
            defer { greeted += 1 }
            turnAsks = false
            return closing + [.hush, .cancelThinking, .appear, .warmUpClaude] + say(greeting)

        case .called(let talking):
            if open { return [] }
            guard talking else { return on(.tap, now: now) }
            let closing = stopOverhearing()
            startTurn()
            open = true
            return closing + [.hush, .cancelThinking, .appear] + listen()

        case .yourTurn:
            if listening {
                listening = false
                awaitingWords = true
                return [.closeMicrophone]
            }
            guard answer != nil else { return [] }
            // Space just after he began to think means "that was all", not "never mind".
            if overhears { return stopOverhearing() }
            startTurn()
            return [.hush, .cancelThinking] + (open ? listen() : [.show(.idle)])

        case .paused(let text):
            guard listening else { return [] }
            let said = join(kept, text)
            if said.isEmpty { return [] }
            listening = false
            overhears = true
            words = text
            let question = HandOver.question(in: said)
            answer = Answer()
            return [.show(.heard(question)), .show(.thinking(claude: false)), .think(question, turn: turn)]

        case .wentOn(let text):
            guard overhears else { return [] }
            turn += 1               // nothing from the answer that had begun may come through
            overhears = false
            answer = nil
            listening = true
            words = text
            return [.hush, .cancelThinking, .warmUpClaude, .show(.listening), .show(.heard(join(kept, text)))]

        case .quiet:
            guard listening else { return [] }
            let said = join(kept, words)
            if said.isEmpty || reminded { return goes() }
            // An idea half told is kept.
            kept = said
            words = ""
            listening = false
            reminded = true
            return [.dropRecording] + say(named(offer, "?"))

        case .partial(let text):
            guard listening || awaitingWords else { return [] }
            words = text
            broken = 0
            return [.show(.heard(join(kept, text)))]

        case .heard(let text):
            guard listening || awaitingWords else { return [] }
            let said = reminded && HandOver.isYes(text) ? kept : join(kept, text)
            if listening {          // another microphone, perhaps: carry on where it stopped
                broken += 1
                if broken > 3 { return on(.hearingFailed, now: now) }
                kept = said
                words = ""
                return [.openMicrophone]
            }
            awaitingWords = false
            if HandOver.isLeaving(said) { return goes() }
            if said.isEmpty { return listen() }
            (kept, words, reminded) = ("", "", false)
            let question = HandOver.question(in: said)
            answer = Answer()
            return [.show(.heard(question)), .show(.thinking(claude: false)), .think(question, turn: turn)]

        case .hearingFailed:
            guard listening || awaitingWords else { return [] }
            startTurn()
            open = false            // or he would try again for ever
            return [.dropRecording] + say(named("I can't hear you just now", "."))

        case .reply(let reply, let from, let last):
            guard from == turn, answer?.complete == false else { return [] }
            if !reply.say.isEmpty { answer?.waiting.append(reply) }
            if last { answer?.complete = true }
            return advance()

        case .replyFailed(let from):
            guard from == turn, answer?.complete == false else { return [] }
            answer?.waiting.append(Self.line(Self.noClaude))
            answer?.complete = true
            return advance()

        case .voice(let spoken, let from):
            guard from == turn, let reply = answer?.making else { return [] }
            answer?.making = nil
            answer?.ready = (reply, spoken)
            return advance()

        case .voiceFailed(let from):
            guard from == turn, let reply = answer?.making else { return [] }
            answer?.making = nil
            answer?.ready = (reply, Self.silent(reply.say))
            return advance()

        case .finishedSpeaking(let from):
            guard from == turn, answer?.playing == true else { return [] }
            answer?.playing = false
            return advance()

        case .escape:
            return leave()

        case .over:
            return goes()

        case .settled:
            guard listening, join(kept, words).isEmpty, !heldNews.isEmpty else { return [] }
            return [.hush, .cancelThinking, .dropRecording] + tellNews()

        case .news(let reply):
            guard !reply.say.isEmpty else { return [] }
            heldNews = Array((heldNews + [reply]).suffix(2))
            return mode == .idle ? tellNews() : []

        case .say(let reply):
            urgent = reply
            return mode == .idle || listening && join(kept, words).isEmpty ? sayUrgent() : []

        case .unsay(let id):
            if case .approval(let request)? = urgent?.panel, request.id == id { urgent = nil }
            return []

        case .byHand:
            guard open else { return [] }
            startTurn()
            return [.hush, .cancelThinking, .dropRecording] + listen()

        case .lastWord:
            if answer != nil { open = false }
            return []
        }
    }

    /// Forgets everything about the current turn, so that nothing late from it can be used.
    private mutating func startTurn() {
        turn += 1
        turnAsks = true
        listening = false
        awaitingWords = false
        overhears = false
        (kept, words, broken, reminded) = ("", "", 0, false)
        answer = nil
    }

    private mutating func stopOverhearing() -> [Effect] {
        guard overhears else { return [] }
        overhears = false
        (kept, words, broken, reminded) = ("", "", 0, false)
        return [.dropRecording]
    }

    private mutating func leave() -> [Effect] {
        startTurn()
        open = false
        urgent = nil
        return [.hush, .cancelThinking, .dropRecording, .show(.idle), .leave]
    }

    /// News about this that he hasn't told yet, for a caption. He won't tell it any more.
    public mutating func takeNews(about id: String) -> [Reply] {
        defer { heldNews.removeAll { $0.about == id } }
        return heldNews.filter { $0.about == id }
    }

    /// He goes by himself, not sent away: news he was holding back is told now, or it would be lost.
    private mutating func goes() -> [Effect] { leave() + (heldNews.isEmpty ? [] : tellNews()) }

    /// The owner's turn. What was said before a reminder stays.
    private mutating func listen() -> [Effect] {
        turn += 1
        turnAsks = true
        listening = true
        return [.openMicrophone, .warmUpClaude, .show(.listening)]
    }

    private func join(_ a: String, _ b: String) -> String {
        [a, b].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// One line of his own, in the current turn.
    private mutating func say(_ text: String) -> [Effect] {
        answer = Answer(waiting: [Self.line(text)], complete: true)
        return advance()
    }

    private mutating func sayUrgent() -> [Effect] {
        startTurn()
        answer = Answer(waiting: [urgent].compactMap { $0 }, complete: true)
        urgent = nil
        let before: [Effect] = open ? [] : [.appear]
        open = true
        return before + [.hush, .cancelThinking, .dropRecording] + advance()
    }

    private mutating func tellNews() -> [Effect] {
        startTurn()
        answer = Answer(waiting: [heldNews.removeFirst()], complete: true)
        return advance()
    }

    /// Plays what is ready, asks for the next voice, and ends the turn when nothing is left.
    private mutating func advance() -> [Effect] {
        guard var now = answer else { return [] }
        var effects: [Effect] = []
        if !now.playing, let (reply, spoken) = now.ready {
            effects += stopOverhearing()        // or he would hear himself
            now.ready = nil
            now.playing = true
            now.spoke = true
            if case .approval = reply.panel { now.asked = true } else { now.asked = turnAsks && reply.say.hasSuffix("?") }
            // The app fills in the loudness and shows this when the sound starts.
            effects += [.show(.speaking(reply, spoken, loudness: [])), .play(spoken, turn: turn)]
        }
        if now.making == nil, now.ready == nil, !now.waiting.isEmpty {
            let next = now.waiting.removeFirst()
            now.making = next
            effects.append(.makeVoice(next, turn: turn))
        }
        answer = now
        guard now.complete, !now.playing, now.making == nil, now.ready == nil, now.waiting.isEmpty else {
            return effects
        }
        answer = nil
        effects += stopOverhearing()
        if urgent != nil { return effects + sayUrgent() }
        // An answer with nothing to say means "stop", so held news stays held.
        if now.spoke && !now.asked && !heldNews.isEmpty && kept.isEmpty { return effects + tellNews() }
        return effects + (open ? listen() : [.show(.idle)])
    }

    private static func line(_ text: String) -> Reply {
        Reply(say: text, panel: .none, usedClaude: false)
    }

    /// Stands in for a voice that failed: no sound, and the words light up at a reading pace.
    private static func silent(_ text: String) -> Spoken {
        var words: [SpokenWord] = []
        for word in text.split(whereSeparator: \.isWhitespace) {
            let start = text.distance(from: text.startIndex, to: word.startIndex)
            words.append(SpokenWord(text: String(word), start: Double(start) * secondsPerLetter,
                                    end: Double(start + word.count) * secondsPerLetter))
        }
        return Spoken(wav: Data(), words: words, seconds: Double(text.count) * secondsPerLetter)
    }
}
