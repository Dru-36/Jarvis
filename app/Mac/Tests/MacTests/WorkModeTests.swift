import Foundation
import JarvisCore
import Testing
@testable import Jarvis

@MainActor @Suite(.serialized) struct WorkMode {
    private func views(_ rig: Rig) -> [Bool] { rig.display.log.compactMap { if case .view(let small) = $0 { small } else { nil } } }

    @Test func aWordBringsTheStripAndAWordTheWholeViewAgain() async {
        let rig = Rig()
        #expect(!rig.wiring.workMode)
        await rig.ask("Get into work mode.")
        await until("the strip") { rig.answers.last?.say.hasPrefix("Work mode it is") == true }
        #expect(rig.wiring.workMode && views(rig) == [true])
        // The strip is there before he speaks.
        let view = rig.display.log.firstIndex(of: .view(small: true))!, said = rig.display.log.lastIndex { if case .speaking = $0 { true } else { false } }!
        #expect(view < said)
        // It stays for the next time he is called.
        await rig.answered()
        rig.wiring.escape()
        await rig.ask("What time is it?")
        await until("the time") { rig.display.spoken.last?.say == "It's 12:00 PM, sir." }
        #expect(rig.wiring.workMode && views(rig) == [true])
        await rig.answered()
        await rig.ask("Normal mode.")
        await until("the whole view") { rig.display.spoken.last?.say == "Back to normal, sir." }
        #expect(!rig.wiring.workMode && views(rig) == [true, false])
        // None of it went to a model.
        #expect(await rig.thinker.questions.isEmpty)
        #expect(await rig.thinker.judged.isEmpty)
        #expect(rig.free.asked.isEmpty)
    }

    @Test func inOneBreathWithHisName() async {
        let rig = Rig(simplePause: .milliseconds(60))
        await until("to wait") { await rig.waker.waits }
        await rig.waker.hear(.asked)
        await until("to listen") { await rig.ears.opens == 1 }
        await rig.ears.say(.partial("Hey Jarvis, get into work mode."))
        await until("the strip") { rig.wiring.workMode }
    }

    @Test func eachStartIsInTheNormalView() {
        let rig = Rig()
        rig.wiring.setWorkMode(true)
        #expect(rig.store.saved.isEmpty && !Rig().wiring.workMode)
    }
}
