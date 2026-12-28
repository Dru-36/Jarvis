import Foundation
import JarvisCore
import Testing
@testable import Jarvis

@MainActor @Suite(.serialized) struct TakingTurns {
    private let quick = Duration.milliseconds(100)

    @Test func whoeverTalksOnIsHeardToTheEnd() async {
        let rig = Rig(simplePause: quick)
        await rig.listening()
        await rig.ears.say(.partial("Why does ledger stop"))
        await until("him to think") { await rig.thinker.questions.count == 1 }
        #expect(rig.wiring.mode == .thinking)
        #expect(await rig.ears.closes == 0)             // still listening
        await rig.ears.say(.partial("Why does ledger stop after four tries?"))
        await until("the whole question") { await rig.thinker.questions.count == 2 }
        #expect(await rig.thinker.questions.last?.text == "Why does ledger stop after four tries?")
        #expect(rig.wiring.exchanges.map(\.asked) == ["Why does ledger stop after four tries?"])
        #expect(await rig.ears.opens == 1)              // nothing was lost between the two halves
        #expect(rig.answers.isEmpty)
        await rig.thinker.say("The courier blocks it, sir.")
        await rig.thinker.end()
        await until("the answer") { rig.answers.count == 1 }
        #expect(rig.answers[0].say == "The courier blocks it, sir.")
        #expect(await rig.ears.log.contains("cancel"))  // closed before he speaks
        await rig.answered()
        #expect(await rig.ears.opens == 2)
    }

    @Test func sameWordsAgainOrALateGoOnChangeNothing() async throws {
        let rig = Rig(simplePause: quick)
        await rig.listening()
        await rig.ears.say(.partial("Why does ledger stop"))
        await until("him to think") { await rig.thinker.questions.count == 1 }
        for text in ["Why does ledger stop?", "Why does letter stop?", "Why does ledger stop? Go on."] { await rig.ears.say(.partial(text)) }
        rig.display.onStop!()                           // Space, a moment too late
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.wiring.mode == .thinking)
        #expect(await rig.thinker.questions.count == 1)
        await rig.thinker.say("Because of the courier.")
        await rig.thinker.end()
        await until("the answer") { rig.answers.count == 1 }
    }

    @Test func whatWasSaidBeforeHisNameIsNoNewWord() async throws {
        let rig = Rig(simplePause: quick)
        await until("to wait") { await rig.waker.waits }
        await rig.waker.hear(.asked)
        await until("to listen") { await rig.ears.opens == 1 }
        await rig.ears.say(.partial("I told him so. Hey Jarvis, why does ledger stop"))
        await until("him to think") { await rig.thinker.questions.count == 1 }
        await rig.ears.say(.partial("I told him so. Hey Jarvis, why does ledger stop?"))
        try await Task.sleep(for: .milliseconds(200))
        #expect(await rig.thinker.questions.count == 1)
    }

    @Test func thinkingOutLoudWaitsForGoOn() async throws {
        let rig = Rig(simplePause: quick)
        await rig.listening()
        await rig.ears.say(.partial("Let me think out loud."))
        await until("him to agree") { rig.answers.last?.say == "Of course, sir. Say go on when you're done." }
        await rig.answered()
        await rig.ears.say(.partial("I want an app for gardens. What's running?"))
        try await Task.sleep(for: .milliseconds(350))
        #expect(rig.wiring.mode == .listening)
        await rig.ears.say(.partial("I want an app for gardens. It could water them. Go on."))
        await until("the idea") { await rig.thinker.questions.last?.text == "I want an app for gardens. It could water them." }
        await rig.thinker.say("Good."); await rig.thinker.end()
        await rig.answered()
        // It was for that one idea.
        await rig.ears.say(.partial("I like the name"))
        await until("a prompt answer again") { await rig.thinker.questions.last?.text == "I like the name" }
    }

    @Test func thinkingOutLoudInOneBreath() async throws {
        let rig = Rig(simplePause: quick)
        await rig.listening()
        await rig.ears.say(.partial("Let me think out loud"))
        await until("him to begin") { rig.wiring.mode != .listening || !rig.answers.isEmpty }
        let other = Rig(simplePause: quick)
        await other.listening()
        await other.ears.say(.partial("Let me think out loud, I want an app for gardens"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(other.wiring.mode == .listening)
        #expect(await other.thinker.questions.isEmpty)
    }

    @Test func escapeWhileHeListensAndThinksClosesTheMicrophone() async {
        let rig = Rig(simplePause: quick)
        await rig.listening()
        await rig.ears.say(.partial("Why does ledger stop"))
        await until("him to think") { await rig.thinker.questions.count == 1 }
        rig.wiring.escape()
        await until("the end") { await rig.ears.log.last == "cancel" }
        #expect(rig.wiring.mode == .idle && !rig.display.showing)
    }
}
