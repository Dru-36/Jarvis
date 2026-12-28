import Foundation
import JarvisCore
import Testing
@testable import Talk

private let now = Date(timeIntervalSince1970: 1_798_200_000)
private let cannotHear = "I can't hear you just now, sir."
private let listen: [Conversation.Effect] = [.openMicrophone, .warmUpClaude, .show(.listening)]
private let goodbye: [Conversation.Effect] = [.hush, .cancelThinking, .dropRecording, .show(.idle), .leave]
private let noClaude = "I can't reach Claude just now. I can still tell you what's running."

private func reply(_ say: String) -> Reply { Reply(say: say, panel: .none, usedClaude: false) }

/// A made-up recording whose bytes are its own text, so a test can tell which one is playing.
private func spoken(_ text: String) -> Spoken { Spoken(wav: Data(text.utf8), words: [], seconds: 1) }

private extension Conversation {
    @discardableResult
    mutating func send(_ event: Event) -> [Effect] { on(event, now: now) }

    /// Opens a conversation and hears the greeting out.
    mutating func begin() {
        send(.tap)
        send(.voice(spoken("Greeting."), turn: turn))
        send(.finishedSpeaking(turn: turn))
    }

    /// Says something and hands over. Returns the new turn.
    @discardableResult
    mutating func ask(_ words: String = "status") -> Int {
        if mode == .idle { begin() } else if mode != .listening { send(.yourTurn) }
        send(.yourTurn)
        send(.heard(words))
        return turn
    }

    /// Answers the current turn with one sentence and starts playing it.
    mutating func startSpeaking(_ say: String = "Two are working.", last: Bool = true) {
        send(.reply(reply(say), turn: turn, last: last))
        send(.voice(spoken(say), turn: turn))
    }
}

private func conversation(in mode: Conversation.Mode) -> Conversation {
    var c = Conversation()
    switch mode {
    case .idle: break
    case .listening: c.begin()
    case .thinking: c.ask()
    case .speaking: c.ask(); c.startSpeaking()
    }
    #expect(c.mode == mode)
    return c
}

private let everyMode: [Conversation.Mode] = [.idle, .listening, .thinking, .speaking]

private func made(_ effects: [Conversation.Effect]) -> [String] {
    effects.compactMap { if case .makeVoice(let r, _) = $0 { r.say } else { nil } }
}

private func played(_ effects: [Conversation.Effect]) -> [String] {
    effects.compactMap { if case .play(let s, _) = $0 { String(decoding: s.wav, as: UTF8.self) } else { nil } }
}

@Test func oneTapGreetsAndThenListens() {
    var c = Conversation()
    let effects = c.send(.tap)
    #expect(Array(effects.prefix(4)) == [.hush, .cancelThinking, .appear, .warmUpClaude])
    #expect(made(effects) == ["What do you need, sir?"])
    #expect(!effects.contains(.openMicrophone))             // or he would hear himself
    #expect(played(c.send(.voice(spoken("Hello."), turn: c.turn))) == ["Hello."])
    #expect(c.mode == .speaking)
    #expect(c.send(.finishedSpeaking(turn: c.turn)) == listen)
    #expect(c.mode == .listening)
}

@Test func calledByName() {
    var c = Conversation()
    #expect(made(c.send(.called(talking: false))) == ["What do you need, sir?"])
    c = Conversation()
    #expect(c.send(.called(talking: true)) == [.hush, .cancelThinking, .appear] + listen)
    #expect(c.mode == .listening)
    #expect(c.send(.called(talking: false)) == [])          // he is already here
    #expect(c.send(.called(talking: true)) == [])
}

@Test func theGreetingChanges() {
    var c = Conversation(address: nil, greeting: 1), said: [String] = []
    for _ in 0..<4 { said += made(c.send(.tap)); c.send(.escape) }
    #expect(said == ["What are we solving?", "Yes?", "What's on your mind?", "What do you need?"])
}

@Test(arguments: [Conversation.Mode.listening, .thinking, .speaking])
func aSecondTapEndsIt(mode: Conversation.Mode) {
    var c = conversation(in: mode)
    #expect(c.send(.tap) == goodbye)
    #expect(c.mode == .idle)
    #expect(c.send(.heard("late words")) == [])
}

@Test func aQuestionIsThoughtAbout() {
    var c = conversation(in: .listening)
    #expect(c.send(.partial("what's")) == [.show(.heard("what's"))])
    #expect(c.mode == .listening)                           // a pause changes nothing
    #expect(c.send(.yourTurn) == [.closeMicrophone])
    #expect(c.mode == .thinking)
    #expect(c.send(.yourTurn) == [])
    #expect(c.send(.heard("What's running? Go on.")) == [
        .show(.heard("What's running?")), .show(.thinking(claude: false)), .think("What's running?", turn: c.turn)])
    #expect(c.mode == .thinking)
}

@Test func heListensAgainAfterEachAnswer() {
    var c = Conversation()
    let first = c.ask()
    c.startSpeaking()
    #expect(c.send(.finishedSpeaking(turn: c.turn)) == listen)
    #expect(c.turn > first)
    c.ask("and now")
    #expect(c.mode == .thinking)
}

@Test(arguments: [Conversation.Mode.thinking, .speaking])
func spaceCutsHimOffAndHeListens(mode: Conversation.Mode) {
    var c = conversation(in: mode)
    let before = c.turn
    #expect(c.send(.yourTurn) == [.hush, .cancelThinking] + listen)
    #expect(c.send(.reply(reply("Late."), turn: before, last: true)) == [])
}

@Test func thatsAllEndsIt() {
    var c = conversation(in: .listening)
    c.send(.yourTurn)
    #expect(c.send(.heard("That's all, Jarvis.")) == goodbye)
    #expect(c.mode == .idle)
}

@Test func aLongSilenceEndsItUnlessAnIdeaIsHalfTold() {
    var c = conversation(in: .listening)
    #expect(c.send(.quiet) == goodbye)

    c.begin()
    c.send(.partial("An app that waters my garden"))
    let effects = c.send(.quiet)
    #expect(effects.first == .dropRecording)
    #expect(made(effects) == ["Shall I answer, sir?"])
    c.send(.news(reply("Held.")))                           // may not make him forget it
    c.send(.voice(spoken("Still here."), turn: c.turn))
    #expect(c.send(.finishedSpeaking(turn: c.turn)) == listen)
    #expect(c.send(.partial("and feeds it")) == [.show(.heard("An app that waters my garden and feeds it"))])
    c.send(.yourTurn)
    #expect(c.send(.heard("and feeds it, go on")).contains(.think("An app that waters my garden and feeds it", turn: c.turn)))

    // "Yes" is enough, and is no part of the idea.
    c = conversation(in: .listening)
    c.send(.partial("An app"))
    c.send(.quiet)
    c.send(.voice(spoken("Shall I?"), turn: c.turn))
    c.send(.finishedSpeaking(turn: c.turn))
    c.send(.yourTurn)
    #expect(c.send(.heard("Yes, please.")).contains(.think("An app", turn: c.turn)))

    // Reminded once, then he goes.
    c = conversation(in: .listening)
    c.send(.partial("An app"))
    c.send(.quiet)
    c.send(.voice(spoken("Still here."), turn: c.turn))
    c.send(.finishedSpeaking(turn: c.turn))
    #expect(c.send(.quiet) == goodbye)
}

@Test func aRecordingThatEndsByItselfCarriesOn() {
    var c = conversation(in: .listening)
    c.send(.partial("An app"))
    #expect(c.send(.heard("An app")) == [.openMicrophone])  // headphones were unplugged
    #expect(c.mode == .listening)
    c.send(.partial("for gardens"))
    c.send(.yourTurn)
    #expect(c.send(.heard("for gardens")).contains(.think("An app for gardens", turn: c.turn)))

    // But not for ever, when the microphone never works.
    c = conversation(in: .listening)
    for _ in 0..<3 { #expect(c.send(.heard("")) == [.openMicrophone]) }
    #expect(made(c.send(.heard(""))) == [cannotHear])
}

@Test func lateAnswersAreDropped() {
    var c = Conversation()
    let old = c.ask()
    c.send(.reply(reply("Old."), turn: old, last: false))
    let new = c.ask("again")
    for event: Conversation.Event in [
        .reply(reply("Old two."), turn: old, last: true), .replyFailed(turn: old),
        .voice(spoken("Old."), turn: old), .voiceFailed(turn: old), .finishedSpeaking(turn: old),
    ] {
        #expect(c.send(event) == [])
    }
    #expect(new > old)
    #expect(c.mode == .thinking)

    // The same while the owner talks again.
    c.send(.yourTurn)
    #expect(c.send(.reply(reply("Old."), turn: new, last: true)) == [])
    #expect(c.send(.voice(spoken("Old."), turn: new)) == [])
    #expect(c.mode == .listening)
}

@Test func sentencesPlayInOrder() {
    var c = Conversation()
    let turn = c.ask()
    var effects = c.send(.reply(reply("One."), turn: turn, last: false))
    effects += c.send(.reply(reply("Two."), turn: turn, last: false))
    effects += c.send(.reply(reply("Three."), turn: turn, last: true))
    #expect(made(effects) == ["One."])          // one voice is made at a time

    effects = c.send(.voice(spoken("One."), turn: turn))
    #expect(played(effects) == ["One."])
    #expect(made(effects) == ["Two."])          // the next is made while this one plays
    #expect(c.send(.voice(spoken("Two."), turn: turn)) == [])

    effects = c.send(.finishedSpeaking(turn: turn))
    #expect(played(effects) == ["Two."])
    #expect(made(effects) == ["Three."])
    #expect(!effects.contains(.show(.idle)))

    // The third is not ready when the second ends.
    effects = c.send(.finishedSpeaking(turn: turn))
    #expect(effects == [])
    #expect(c.mode == .thinking)
    effects = c.send(.voice(spoken("Three."), turn: turn))
    #expect(played(effects) == ["Three."])
    #expect(c.send(.finishedSpeaking(turn: turn)) == listen)
    #expect(c.mode == .listening)
    #expect(c.send(.reply(reply("Extra."), turn: turn, last: true)) == [])
}

@Test func anEmptyLastReplyClosesAStream() {
    var c = Conversation()
    let turn = c.ask()
    c.startSpeaking("One.", last: false)
    #expect(c.send(.reply(reply(""), turn: turn, last: true)) == [])
    #expect(c.send(.finishedSpeaking(turn: turn)) == listen)
}

@Test func stopPlaysNothing() {
    var c = Conversation()
    c.send(.news(reply("Waiting.")))
    c.send(.escape)
    let turn = c.ask("hush")
    c.send(.news(reply("Held.")))
    #expect(c.send(.reply(reply(""), turn: turn, last: true)) == listen)
    #expect(c.mode == .listening)
}

@Test(arguments: ["", "  \n"])
func nothingHeardKeepsListening(words: String) {
    var c = conversation(in: .listening)
    c.send(.yourTurn)
    #expect(c.send(.heard(words)) == listen)
}

@Test func hearingFailedSaysSoAndStops() {
    var c = conversation(in: .listening)
    let effects = c.send(.hearingFailed)        // the microphone never opened
    #expect(effects.first == .dropRecording)
    #expect(made(effects) == [cannotHear])
    c.send(.news(reply("Why.")))
    c.send(.voice(spoken(cannotHear), turn: c.turn))
    #expect(made(c.send(.finishedSpeaking(turn: c.turn))) == ["Why."])
    c.send(.voice(spoken("Why."), turn: c.turn))
    #expect(c.send(.finishedSpeaking(turn: c.turn)) == [.show(.idle)])
}

@Test func claudeUnreachable() {
    var c = Conversation()
    let turn = c.ask()
    let effects = c.send(.replyFailed(turn: turn))
    #expect(made(effects) == [noClaude])
    c.send(.voice(spoken(noClaude), turn: turn))
    #expect(c.send(.finishedSpeaking(turn: turn)) == listen)
}

@Test func noVoiceStillShows() throws {
    var c = Conversation()
    let turn = c.ask()
    c.send(.reply(reply("Two are working."), turn: turn, last: true))
    let effects = c.send(.voiceFailed(turn: turn))
    guard case .show(.speaking(let shown, let silent, _)) = try #require(effects.first) else {
        Issue.record("no words shown"); return
    }
    #expect(shown.say == "Two are working.")
    #expect(silent.wav.isEmpty)
    #expect(silent.words.map(\.text) == ["Two", "are", "working."])
    #expect(abs(silent.seconds - 16 * 0.06) < 1e-9)
    #expect(abs(silent.words[1].start - 4 * 0.06) < 1e-9)
    #expect(abs(silent.words[2].end - 16 * 0.06) < 1e-9)
    #expect(effects.last == .play(silent, turn: turn))
    #expect(c.send(.finishedSpeaking(turn: turn)) == listen)
}

@Test(arguments: [Conversation.Mode.listening, .thinking, .speaking])
func newsWaitsItsTurn(mode: Conversation.Mode) {
    var c = conversation(in: mode)
    for say in ["First.", "Second.", "Third."] { #expect(c.send(.news(reply(say))) == []) }
    #expect(c.mode == mode)

    if mode == .listening { c.send(.yourTurn); c.send(.heard("status")) }
    if mode != .speaking { c.startSpeaking() }

    var effects = c.send(.finishedSpeaking(turn: c.turn))
    #expect(made(effects) == ["Second."])       // newest two only
    #expect(!effects.contains(.show(.idle)))
    c.send(.voice(spoken("Second."), turn: c.turn))
    effects = c.send(.finishedSpeaking(turn: c.turn))
    #expect(made(effects) == ["Third."])
    c.send(.voice(spoken("Third."), turn: c.turn))
    #expect(c.send(.finishedSpeaking(turn: c.turn)) == listen)
}

@Test func newsWhileIdleIsSpokenAtOnce() {
    var c = Conversation()
    let effects = c.send(.news(reply("Trip planner has finished.")))
    #expect(made(effects) == ["Trip planner has finished."])
    #expect(c.mode == .thinking)
}

private func step(_ id: String) -> Reply {
    Reply(say: "It wants to run: \(id). May it?", panel: .approval(ApprovalRequest(id: id, folder: "/x", project: "x", tool: "Bash", exact: id, risk: .normal, asked: now)), usedClaude: false)
}

/// A yes right after news would count for the question before it.
@Test func newsNeverComesBetweenAQuestionAndItsAnswer() {
    var c = Conversation()
    #expect(made(c.send(.say(step("a")))) == ["It wants to run: a. May it?"])
    c.send(.news(reply("Another session is done.")))
    c.send(.voice(spoken("Question."), turn: c.turn))
    #expect(c.send(.finishedSpeaking(turn: c.turn)) == listen)          // not the news
    // Settled by a click: now it is told, and he listens again.
    #expect(made(c.send(.settled)) == ["Another session is done."])
    #expect(c.send(.settled) == [])
}

@Test func whatHeHeldBackIsNotLostWhenHeGoes() {
    for event in [Conversation.Event.over, .quiet] {
        var c = conversation(in: .listening)
        c.send(.news(reply("The task is done.")))
        let effects = c.send(event)
        #expect(Array(effects.prefix(goodbye.count)) == goodbye && made(effects) == ["The task is done."])
        #expect(!c.open)
    }
    // Sent away he is silent, and the app gets it for a caption, once.
    var c = conversation(in: .listening)
    var news = reply("The task is done.")
    news.about = "t"
    c.send(.news(news))
    #expect(c.takeNews(about: "other").isEmpty && c.takeNews(about: "t").map(\.say) == ["The task is done."] && c.takeNews(about: "t").isEmpty)
    #expect(c.send(.escape) == goodbye)
}

@Test func listensOnUntilHeSpeaks() {
    var c = conversation(in: .listening)
    let first = c.turn
    #expect(c.send(.paused("Why does it stop")) == [.show(.heard("Why does it stop")), .show(.thinking(claude: false)), .think("Why does it stop", turn: first)])
    #expect(c.overhears && c.mode == .thinking)
    #expect(c.send(.wentOn("Why does it stop after four")) == [.hush, .cancelThinking, .warmUpClaude, .show(.listening), .show(.heard("Why does it stop after four"))])
    #expect(c.mode == .listening && !c.overhears && c.turn > first)
    #expect(c.send(.reply(reply("Late."), turn: first, last: true)) == [])
    c.send(.paused("Why does it stop after four"))
    #expect(c.send(.yourTurn) == [.dropRecording])      // Space: that was all. He goes on thinking
    #expect(c.mode == .thinking && c.send(.wentOn("and more")) == [])
    c.startSpeaking("Because.")
    #expect(c.mode == .speaking)
    // Without Space the microphone closes just before the first sound.
    c.send(.finishedSpeaking(turn: c.turn))
    c.send(.paused("And why"))
    c.send(.reply(reply("So."), turn: c.turn, last: true))
    let effects = c.send(.voice(spoken("So."), turn: c.turn))
    #expect(effects.first == .dropRecording && effects.last == .play(spoken("So."), turn: c.turn))
    // An answer without words: he listens again with a new recording.
    c.send(.finishedSpeaking(turn: c.turn))
    c.send(.paused("Quiet"))
    #expect(c.send(.reply(reply(""), turn: c.turn, last: true)) == [.dropRecording] + listen)
}

@Test(arguments: everyMode)
func escapeStops(mode: Conversation.Mode) {
    var c = conversation(in: mode)
    let before = c.turn
    let effects = c.send(.escape)
    #expect(effects == goodbye)
    #expect(c.mode == .idle)
    #expect(c.send(.reply(reply("Late."), turn: before, last: true)) == [])
    #expect(c.send(.voice(spoken("Late."), turn: before)) == [])
}

// MARK: - Random events

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Stands in for the app: does what each effect says and remembers what is owed.
private struct World {
    var c = Conversation()
    var playing: Int?                           // turn of the one thing playing
    var requests: [(turn: Int, say: String)] = []
    var shown: String?                          // text of the last `.speaking` message
    var answers = 0, news = 0, silent = 0
    var microphone = false
    var trouble: [String] = []

    mutating func send(_ event: Conversation.Event) {
        let before = c.turn
        if case .finishedSpeaking(let turn) = event, turn == playing { playing = nil }
        let effects = c.send(event)
        if c.turn < before { trouble.append("turn went down") }
        for effect in effects {
            switch effect {
            case .hush: playing = nil
            case .openMicrophone: microphone = true
            case .closeMicrophone, .dropRecording: microphone = false
            case .think(_, let turn):
                if turn != c.turn { trouble.append("thinking for turn \(turn) during \(c.turn)") }
            case .makeVoice(let r, let turn):
                if turn != c.turn { trouble.append("voice for turn \(turn) during \(c.turn)") }
                check(r.say, "made")
                requests.append((turn, r.say))
            case .show(.speaking(let r, _, _)): shown = r.say
            case .play(let s, let turn):
                if playing != nil { trouble.append("two things playing") }
                if turn != c.turn { trouble.append("playing turn \(turn) during \(c.turn)") }
                let say = s.wav.isEmpty ? (shown ?? "") : String(decoding: s.wav, as: UTF8.self)
                if say != shown { trouble.append("shows \(shown ?? "nothing") but plays \(say)") }
                check(say, "played")
                if say.hasPrefix("news") { news += 1 } else if say.hasPrefix("turn") { answers += 1 }
                if s.wav.isEmpty { silent += 1 }
                playing = turn
            default: break
            }
        }
        if c.overhears, c.mode != .thinking { trouble.append("overhears while \(c.mode)") }
        if microphone != (c.mode == .listening || c.overhears) { trouble.append("mode \(c.mode), microphone \(microphone)") }
        if (c.mode == .speaking) != (playing != nil) { trouble.append("mode \(c.mode), playing \(playing ?? -1)") }
    }

    /// Answers carry the turn they were written for. It must be the current one.
    private mutating func check(_ say: String, _ what: String) {
        if say.hasPrefix("turn "), say.split(separator: " ")[1] != "\(c.turn)" {
            trouble.append("\(what) \"\(say)\" during turn \(c.turn)")
        }
    }

    /// Gives the app's honest answers, with no escape and no new key press, until idle.
    func whyNotIdle() -> [String] {
        var w = self
        for _ in 0..<10_000 {                   // many sentences may be waiting
            if w.c.mode == .idle { break }
            let turn = w.c.turn
            w.send(.quiet)
            w.send(.heard("status"))
            w.send(.reply(reply(""), turn: turn, last: true))
            if let r = w.requests.last, r.turn == w.c.turn { w.send(.voice(spoken(r.say), turn: r.turn)) }
            if let p = w.playing { w.send(.finishedSpeaking(turn: p)) }
        }
        if w.c.mode != .idle || w.playing != nil { w.trouble.append("cannot get back to idle") }
        return w.trouble
    }

    func random(_ g: inout Seeded, number: Int) -> Conversation.Event {
        let now = c.turn
        // Half the time, what an honest app would send next, so that sentences do get played.
        if Bool.random(using: &g) {
            if let p = playing, Bool.random(using: &g) { return .finishedSpeaking(turn: p) }
            if c.mode == .listening { return Bool.random(using: &g) ? .yourTurn : .paused("status") }
            if c.mode == .thinking {
                if let r = requests.last, r.turn == now, Bool.random(using: &g) {
                    return .voice(spoken(r.say), turn: now)
                }
                if Bool.random(using: &g) { return .heard("status") }
                return .reply(reply("turn \(now) sentence \(number)"), turn: now, last: Bool.random(using: &g))
            }
        }
        // Mostly the current turn, so that conversations get somewhere; often an old or unknown one.
        let turn = Int.random(in: 0..<10, using: &g) < 7 ? now : max(0, now + Int.random(in: -3...1, using: &g))
        var request = requests.isEmpty || Int.random(in: 0..<4, using: &g) == 0
            ? requests.randomElement(using: &g) : requests.last
        // Each sentence gets its voice once, so within a turn only the newest can still be waiting for one.
        if request?.turn == now { request = requests.last }
        let sentence = reply(Int.random(in: 0..<8, using: &g) == 0 ? "" : "turn \(turn) sentence \(number)")
        switch Int.random(in: 0..<100, using: &g) {
        case 0..<6: return .tap
        case 6..<11: return .yourTurn
        case 11..<13: return .quiet
        case 13..<14: return .partial("what")
        case 14..<15: return Bool.random(using: &g) ? .paused("what") : .wentOn("what now")
        case 15..<23: return .heard(Int.random(in: 0..<5, using: &g) == 0 ? "" : "status")
        case 23..<24: return .hearingFailed
        case 24..<44: return .reply(sentence, turn: turn, last: Int.random(in: 0..<3, using: &g) == 0)
        case 44..<47: return .replyFailed(turn: turn)
        case 47..<68: return .voice(spoken(request?.say ?? "none"), turn: request?.turn ?? turn)
        case 68..<72: return .voiceFailed(turn: turn)
        case 72..<90: return .finishedSpeaking(turn: turn)
        case 90..<91: return [.over, .settled, .byHand, .lastWord].randomElement(using: &g)!
        case 92..<93: return .escape
        case 91..<92: return .say(sentence.say.isEmpty ? reply("step \(number)") : reply("step \(number)?"))
        case 93..<94: return .called(talking: Bool.random(using: &g))
        default: return .news(reply("news \(number)"))
        }
    }
}

@Test(arguments: [UInt64(1), 2, 3, 4, 5])
func anyOrder(seed: UInt64) {
    var g = Seeded(state: seed)
    var world = World()
    for step in 0..<10_000 {
        let event = world.random(&g, number: step)
        world.send(event)
        if world.trouble.isEmpty {              // else the trouble found is the thing to report
            var escaped = world
            escaped.send(.escape)
            world.trouble += escaped.trouble.map { "on escape: \($0)" }
            if escaped.c.mode != .idle || escaped.playing != nil { world.trouble.append("escape does not stop him") }
            world.trouble += world.whyNotIdle()
        }
        if !world.trouble.isEmpty {
            Issue.record("seed \(seed), step \(step), \(event): \(world.trouble)")
            return
        }
    }
    // Proof that the run went through the interesting places.
    #expect(world.answers > 100)
    #expect(world.news > 30)
    #expect(world.silent > 20)
}

@Test(arguments: [("boss", "What do you need, boss?"), (nil, "What do you need?")] as [(String?, String)])
func usesTheChosenAddress(address: String?, line: String) {
    var talk = Conversation()
    talk.address = address
    #expect(made(talk.send(.tap)) == [line])
}
