import AppKit
import AVFoundation
import Carbon
import Deep
import Ears
import Foundation
import JarvisCore
import Memory
import Testing
import Work
@testable import Jarvis

// MARK: Stand-ins

@MainActor final class FakeDisplay: Display {
    var log: [DisplayMessage] = []
    var showing = false
    var onEscape: (() -> Void)?
    var onStop: (() -> Void)?
    var onClick: ((Bool, String) -> Void)?
    func appear() { showing = true }
    func vanish() { showing = false }
    var captions: [String] = []
    func announce(_ text: String) { captions.append(text) }
    func send(_ message: DisplayMessage) { log.append(message) }
    var spoken: [Reply] { log.compactMap { if case .speaking(let r, _, _) = $0 { r } else { nil } } }
}

@MainActor final class FakeSound: Sound {
    var muted = false
    var auto = true                 // ends each line by itself
    var playing = 0, most = 0, stops = 0
    var stoppedAt: ContinuousClock.Instant?
    var played: [Spoken] = []
    private var end: (() -> Void)?
    func play(_ spoken: Spoken, began: @escaping @MainActor ([Float]) -> Void, ended: @escaping @MainActor () -> Void) {
        playing += 1
        most = max(most, playing)
        played.append(spoken)
        end = ended
        began([0.5])
        if auto { Task { self.finish() } }
    }
    func finish() {
        guard let end else { return }
        self.end = nil
        playing -= 1
        end()
    }
    func stop() {
        stops += 1
        stoppedAt = .now
        if end != nil { playing -= 1 }
        end = nil
    }
    func reset() { finish() }
}

actor FakeEars: Hearing {
    var log: [String] = []
    private var out: AsyncThrowingStream<Heard, Error>.Continuation?
    private var refusal: Error?
    func refuse(_ error: Error) { refusal = error }
    func listen() async throws -> AsyncThrowingStream<Heard, Error> {
        log.append("listen")
        if let refusal { throw refusal }
        let (stream, out) = AsyncThrowingStream.makeStream(of: Heard.self)
        self.out = out
        return stream
    }
    func say(_ heard: Heard) {
        if case .partial(let text) = heard { last = text }
        out?.yield(heard)
    }
    func end() { out?.finish() }
    /// The words so far become the final ones, unless a test wants to give them itself.
    var byHand = false
    private var last = ""
    func setByHand() { byHand = true }
    func finish() async {
        log.append("finish")
        if !byHand { out?.yield(.final(last)); out?.finish(); last = "" }
    }
    func cancel() async { log.append("cancel"); out?.finish() }
    var closes: Int { log.filter { $0 == "finish" }.count }
    var opens: Int { log.filter { $0 == "listen" }.count }
}

actor FakeThinker: Thinker {
    var log: [String] = []
    var questions: [(text: String, facts: String, folder: String?)] = []
    private var out: AsyncThrowingStream<String, Error>.Continuation?
    func warmUp(folder: String?) async { log.append(folder.map { "warm \($0)" } ?? "warm") }
    func cancel() async { log.append("cancel"); out?.finish() }
    func answer(_ question: String, facts: String, folder: String?) async -> AsyncThrowingStream<String, Error> {
        log.append("answer")
        questions.append((question, facts, folder))
        let (stream, out) = AsyncThrowingStream.makeStream(of: String.self)
        self.out = out
        return stream
    }
    func say(_ text: String) { out?.yield(text) }
    func end(_ error: Error? = nil) { out?.finish(throwing: error) }
}

actor FakeSpeaker: Speaker {
    var said: [String] = []
    func prepare() async throws {}
    func speak(_ text: String) async throws -> Spoken {
        said.append(text)
        return Spoken(wav: Data([1]), words: [], seconds: 0.1)
    }
}

actor FakeProjects: ProjectSource {
    var asked: [String] = []
    func read(folder: String) async throws -> ProjectFact? {
        asked.append(folder)
        return ProjectFact(folder: folder, name: "ledger-api", branch: "main",
                           changes: [FileChange(path: "a/retry.py", added: 3, removed: 1, isNew: false)], recent: [])
    }
}

actor FakeSessions: SessionSource {
    var reads = 0, watches = 0
    var list: [SessionFact]
    var error: SessionsProblem?
    init(_ list: [SessionFact]) { self.list = list }
    func fail(_ e: SessionsProblem?) { error = e }
    func set(_ l: [SessionFact]) { list = l }
    func read(now: Date) async throws -> [SessionFact] {
        reads += 1
        if let error { throw error }
        return list
    }
    func updates() async -> AsyncStream<[SessionFact]> {
        watches += 1
        let list = list, failing = error != nil
        return AsyncStream { if !failing { $0.yield(list) } }
    }
}

@MainActor final class FakeKey: HotKey {
    var down: (() -> Void)?
    var inUse: KeyChoice?
    static var taken: Set<UInt32> = []
    func use(_ k: KeyChoice) throws {
        if Self.taken.contains(k.code) { throw TalkKeyError.taken }
        inUse = k
    }
}

@MainActor final class FakeStore: SettingsStore {
    var saved: [Settings] = []
    func load() -> Settings { saved.last ?? Settings() }
    func save(_ settings: Settings) { saved.append(settings) }
}

final class FakeKeeper: KeyKeeper, @unchecked Sendable {
    var key: String?
    var isThere: Bool { key != nil }
    func read() async -> String? { key }
    func save(_ k: String) -> Bool { key = k; return true }
    func remove() { key = nil }
}

final class FakeGemini: GeneralThinker, @unchecked Sendable {
    var key = "", asked: [(question: String, earlier: [GeminiAnswer.Exchange], strong: Bool)] = []
    var failures: [GeminiError] = []
    func answer(_ question: String, earlier: [GeminiAnswer.Exchange], strong: Bool) -> AsyncThrowingStream<String, Error> {
        asked.append((question, earlier, strong))
        let failure = failures.isEmpty ? nil : failures.removeFirst()
        return AsyncThrowingStream { out in
            if failure == nil { out.yield("Because of the air, sir."); out.yield("Blue light scatters most.") }
            out.finish(throwing: failure)
        }
    }
}

final class Around {
    static let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    var heard = false, clock = Around.noon
}

@MainActor final class Rig {
    let display = FakeDisplay(), sound = FakeSound(), ears = FakeEars(), waker = FakeWaker(), thinker = FakeThinker()
    let speaker = FakeSpeaker(), projects = FakeProjects(), store = FakeStore()
    let sessions: FakeSessions
    var keys: [FakeKey] = []
    var addresses: [String?] = []
    var voices: [String] = []
    var wiring: Wiring!
    let around = Around(), key = FakeKeeper(), gemini = FakeGemini()

    init(_ list: [SessionFact]? = nil, patience: Duration = .seconds(60), offer: Duration = .seconds(60), simplePause: Duration = .seconds(60), questionPause: Duration = .seconds(60), falseAlarm: Duration = .seconds(60), decision: Duration = .seconds(60), notes: Notebook? = nil, worker: FakeWorker? = nil) {
        sessions = FakeSessions(list ?? [
            SessionFact(id: "s1", folder: "/x/ledger-api", project: "ledger-api", title: "Payouts", state: .finished, since: Date(timeIntervalSinceNow: -600)),
            SessionFact(id: "s2", folder: "/x/trip-planner", project: "trip-planner", title: "Maps", state: .working, since: Date(timeIntervalSinceNow: -60)),
        ])
        wiring = Wiring(Parts(
            ears: ears, waker: waker, sessions: sessions, projects: projects, display: display, sound: sound, store: store,
            makeKey: { [unowned self] in let k = FakeKey(); keys.append(k); return k },
            makeThinker: { [unowned self] in addresses.append($0); return thinker },
            makeSpeaker: { [unowned self] in voices.append($0); return speaker },
            geminiKey: key, makeGemini: { [gemini] key, _ in gemini.key = key; return gemini }, notes: notes, worker: worker,
            ownerIsHeard: { [around] in around.heard }, now: { [around] in around.clock }, askAgain: .milliseconds(30),
            pause: .milliseconds(60), simplePause: simplePause, questionPause: questionPause, offer: offer, patience: patience, decision: decision, seen: .milliseconds(20), falseAlarm: falseAlarm))
        wiring.start()
    }

    /// Calls him if he isn't there, and waits until it is the owner's turn.
    func listening() async {
        if wiring.mode == .idle { keys.last!.down!() }
        await until("to listen") { let last = await self.ears.log.last; return self.wiring.mode == .listening && last == "listen" }
    }
    /// Says it and hands over.
    func ask(_ text: String) async {
        await listening()
        let before = await ears.closes
        await ears.say(.partial(text + " Go on."))
        await until("to be heard") { await self.ears.closes > before }
    }
    /// What he said, without the greeting.
    var answers: [Reply] { Array(display.spoken.dropFirst()) }
    func answered() async { await listening() }
}

@MainActor func until(_ what: String = "", _ test: @escaping () async -> Bool) async {
    for _ in 0..<500 {
        if await test() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("waited 5 seconds for nothing \(what)")
}

// MARK: The plan's tests

actor FakeWaker: Waking {
    var log: [String] = []
    private var out: AsyncStream<Waker.Event>.Continuation?
    func listen() async -> AsyncStream<Waker.Event> {
        log.append("listen")
        let (stream, out) = AsyncStream.makeStream(of: Waker.Event.self)
        self.out = out
        return stream
    }
    func stop() async { log.append("stop"); out?.finish() }
    func hear(_ event: Waker.Event) { out?.yield(event) }
    var waits: Bool { log.last == "listen" }
}

@MainActor @Suite(.serialized) struct HeyJarvis {
    @Test func hisNameBringsAGreeting() async {
        let rig = Rig()
        await until("to wait") { await rig.waker.waits }
        await rig.waker.hear(.called)
        await until("to listen") { rig.wiring.mode == .listening }
        #expect(rig.display.showing && rig.display.spoken.count == 1)
        #expect(await rig.waker.log == ["listen"])
        rig.wiring.escape()
        await until("to wait again") { await rig.waker.waits }
        #expect(await rig.ears.log.last == "cancel")
    }

    @Test func aQuestionInOneBreathIsAnsweredWithoutAGreeting() async {
        let rig = Rig(simplePause: .milliseconds(60))
        await until("to wait") { await rig.waker.waits }
        await rig.waker.hear(.asked)
        await until("to listen") { await rig.ears.opens == 1 }
        await rig.ears.say(.partial("I told him so. Hey Jarvis, what's running?"))
        await until("the answer") { !rig.display.spoken.isEmpty }
        #expect(rig.display.spoken[0].panel == .overview)
        #expect(rig.display.log.contains(.heard("what's running?")))
        // His sound was not thrown away before it was used.
        #expect(await rig.waker.log == ["listen"])
    }

    @Test func aFalseAlarmLeavesSoon() async {
        let rig = Rig(falseAlarm: .milliseconds(150))
        await until("to wait") { await rig.waker.waits }
        await rig.waker.hear(.called)
        await until("to listen") { rig.wiring.mode == .listening }
        await until("to leave") { !rig.display.showing }
        // By key he has the usual patience, and so he has after a question.
        await rig.ask("What's running?")
        await rig.answered()
        try? await Task.sleep(for: .milliseconds(400))
        #expect(rig.display.showing)
    }

    @Test func theKeyTakesTheMicrophoneFromHim() async {
        let rig = Rig()
        await until("to wait") { await rig.waker.waits }
        await rig.listening()
        #expect(await !rig.waker.waits)
        await rig.waker.hear(.asked)
        #expect(await rig.ears.opens == 1)
        rig.keys.last!.down!()
        await until("to wait again") { await rig.waker.waits }
    }

    @Test func neverWaitsWhenNobodyWantsHim() async {
        let rig = Rig()
        for (off, on) in [({ rig.wiring.change { $0.wake = false } }, { rig.wiring.change { $0.wake = true } }),
                          ({ rig.wiring.goToSleep() }, { rig.wiring.wakeUp() }),
                          ({ rig.wiring.set(.locked, true) }, { rig.wiring.set(.locked, false) }),
                          ({ rig.wiring.set(.screenOff, true) }, { rig.wiring.set(.screenOff, false) })] as [(() -> Void, () -> Void)] {
            await until("to wait") { await rig.waker.waits }
            off()
            await until("to stop") { await !rig.waker.waits }
            on()
        }
        await until("to wait") { await rig.waker.waits }
        await rig.wiring.shutDown()
        #expect(await !rig.waker.waits)
    }

    @Test func leavingAtOnceClosesSoundNobodyTook() async {
        let rig = Rig()
        rig.wiring.change { $0.wake = true }
        await until("to wait") { await rig.waker.waits }
        await rig.waker.hear(.asked)
        await until("to come") { rig.display.showing }
        rig.wiring.goToSleep()
        await until("to stop") { await rig.waker.log.last == "stop" }
    }

    @Test func theMenuSaysWhyHeCannotHear() async {
        let rig = Rig()
        await until("to wait") { await rig.waker.waits }
        await rig.waker.hear(.paused)
        await until { rig.wiring.otherAppListens }
        await rig.waker.hear(.listening)
        await until { !rig.wiring.otherAppListens }
        await rig.waker.hear(.failed(.denied))
        await until { rig.wiring.notices.contains { $0.contains("System Settings") } }
    }

    @Test func olderSettingsAreKept() throws {
        let old = #"{"muted":true,"voice":"bm_lewis","key":{"code":40,"modifiers":6144},"address":null}"#
        let read = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))
        #expect(read.muted && read.voice == "bm_lewis" && read.key.code == 40 && read.address == nil && read.wake && !read.loginSet)
        #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(read)) == read)
    }
}

@MainActor @Suite(.serialized) struct Gemini {
    private func rig(itself: Bool = false) -> Rig {
        let rig = Rig()
        rig.key.key = "a-made-up-key-for-tests"
        if itself { rig.wiring.change { $0.geminiByItself = true } }
        return rig
    }

    @Test func askedByName() async {
        let rig = rig()
        await rig.ask("Ask Gemini why the sky is blue.")
        await until("both sentences") { rig.answers.count == 2 }
        #expect(rig.gemini.asked.map(\.question) == ["Why the sky is blue."] && rig.gemini.key == "a-made-up-key-for-tests")
        #expect(rig.answers.allSatisfy { $0.usedGemini && !$0.usedClaude })
        #expect(rig.display.log.contains(.thinking(claude: false, gemini: true)))
        #expect(await rig.thinker.questions.isEmpty)
    }

    /// The owner has to choose this first.
    @Test func neverByItselfUnlessChosen() async {
        for itself in [false, true] {
            let rig = rig(itself: itself)
            await rig.ask("Why is the sky blue?")
            if itself { await until { rig.answers.count == 2 } } else { await until { await rig.thinker.questions.count == 1 } }
            #expect(rig.gemini.asked.count == (itself ? 1 : 0))
        }
    }

    @Test func whatClaudeWasToldNeverGoesThere() async throws {
        let rig = rig(itself: true)
        await rig.ask("Why did ledger api pick that retry limit?")
        await until { await rig.thinker.questions.count == 1 }
        await rig.thinker.say("A private reason.")
        await rig.thinker.end()
        await rig.answered()
        await rig.ask("And why is that?")                       // still about the project
        await until("Claude again") { await rig.thinker.questions.count == 2 }
        await rig.thinker.say("Another private reason.")
        await rig.thinker.end()
        await rig.answered()
        #expect(rig.gemini.asked.isEmpty)
        await rig.ask("Why is the sky blue?")
        await until("Gemini") { rig.gemini.asked.count == 1 }
        try #require(rig.gemini.asked.count == 1)
        await rig.answered()
        #expect(rig.gemini.asked[0].earlier.isEmpty)
        await rig.ask("And why is that?")                       // now it is about the sky
        await until("Gemini again") { rig.gemini.asked.count == 2 }
        try #require(rig.gemini.asked.count == 2)
        #expect(rig.gemini.asked[1].earlier == [.init(asked: "Why is the sky blue?", answered: "Because of the air, sir. Blue light scatters most.")])
    }

    @Test func claudeStepsIn() async {
        for (failures, asks) in [([GeminiError.usedUp], 1), ([.unreachable], 1), ([.badKey], 1), ([.refused], 1)] {
            let rig = rig()
            rig.gemini.failures = failures
            await rig.ask("Ask Gemini why the sky is blue.")
            await until("Claude") { await rig.thinker.questions.count == 1 }
            #expect(rig.gemini.asked.count == asks)
            #expect(rig.display.log.last { if case .thinking = $0 { true } else { false } } == .thinking(claude: true))
            #expect(rig.wiring.notices.contains { $0.contains("Gemini") } == [.usedUp, .badKey].contains(failures[0]))
        }
    }

    @Test func thinkHarderFallsBackToTheLightOne() async {
        let rig = rig()
        rig.gemini.failures = [.usedUp]
        await rig.ask("Ask Gemini to think harder about why the sky is blue.")
        await until { rig.answers.count == 2 }
        #expect(rig.gemini.asked.map(\.strong) == [true, false])
    }

    @Test func withoutAKeyHeSaysSo() async {
        let rig = Rig()
        rig.wiring.change { $0.geminiByItself = true }
        await rig.ask("Ask Gemini why the sky is blue.")
        await until { rig.answers.first?.say.contains("no key for Gemini") == true }
        await rig.answered()
        await rig.ask("Why is the sky blue?")
        await until { await rig.thinker.questions.count == 1 }
        #expect(rig.gemini.asked.isEmpty)
    }

    @Test func onlyAKeyIsSaved() {
        #expect(GeminiKey.tidy("  AIzaMadeUpKeyForTests_1234567890-abc \n") == "AIzaMadeUpKeyForTests_1234567890-abc")
        for wrong in ["", "short", "two words that are long enough", "https://example.com/aaaaaaaaaaaaaaaa"] { #expect(GeminiKey.tidy(wrong) == nil) }
    }

    /// One file may reach the internet, and it knows one address.
    @Test func oneDoorToTheInternet() throws {
        for (name, text) in try WiringTests.sources() {
            if name != "Deep/GeminiAnswer.swift" {
                for word in ["URLSession", "URLRequest", "CFNetwork", "NSURLConnection", "contentsOf: URL(string"] { #expect(!text.contains(word), "\(name) uses \(word)") }
            } else {
                #expect(text.components(separatedBy: "https://").count == 2 && text.contains("https://\\(Self.host)/"))
            }
        }
    }
}

@MainActor @Suite(.serialized) struct News {
    private func rig() async -> Rig {
        let rig = Rig([one(.working)])
        await until("the first list") { !rig.wiring.sessions.isEmpty }
        return rig
    }
    private func one(_ state: SessionState) -> SessionFact {
        SessionFact(id: "s2", folder: "/x/trip-planner", project: "trip-planner", title: "Maps", state: state, since: Around.noon - (state == .working ? 900 : 30),
                    waitingFor: state == .needsYou ? "permission to continue" : nil)
    }
    /// A new list arrives as it does when the watcher looks again.
    private func change(_ rig: Rig, to state: SessionState) async {
        await rig.sessions.set([one(state)])
        rig.wiring.wakeUp()
    }

    @Test func spokenWithACaptionAndNoSphere() async {
        let rig = await rig()
        await change(rig, to: .finished)
        await until("the caption") { rig.display.captions == ["Trip planner has finished."] }
        await until("the end") { rig.wiring.mode == .idle }
        #expect(await rig.speaker.said == ["Trip planner has finished."])
        #expect(!rig.display.showing && rig.display.spoken.isEmpty)
        await until("to wait for his name again") { await rig.waker.waits }
        // "What did it change?" is now about that one.
        await rig.ask("What changed?")
        await until("the answer") { await rig.projects.asked.contains("/x/trip-planner") }
    }

    @Test func onlyWrittenDuringACallOrAtNight() async {
        for night in [false, true] {
            let rig = await rig()
            if night { rig.around.clock = Calendar.current.date(bySettingHour: 23, minute: 30, second: 0, of: Date())! } else { rig.around.heard = true }
            await change(rig, to: .needsYou)
            await until("the caption") { rig.display.captions == ["Trip planner needs permission to continue."] }
            #expect(await rig.speaker.said.isEmpty && rig.wiring.mode == .idle)
        }
    }

    @Test func switchedOffHeSaysNothingAndForgetsIt() async throws {
        let rig = await rig()
        rig.wiring.change { $0.news = false }
        await change(rig, to: .finished)
        await until { rig.wiring.sessions.first?.state == .finished }
        rig.wiring.change { $0.news = true }
        rig.wiring.set(.locked, true); rig.wiring.set(.locked, false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.display.captions.isEmpty)
    }

    @Test func whatHappenedBehindALockedScreenIsToldAfterwards() async throws {
        let rig = await rig()
        rig.wiring.set(.locked, true)
        await change(rig, to: .finished)
        await until { rig.wiring.sessions.first?.state == .finished }
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.display.captions.isEmpty)
        rig.wiring.set(.locked, false)
        await until("the caption") { rig.display.captions == ["Trip planner has finished."] }
    }

    @Test func duringAConversationItWaitsForTheAnswer() async {
        let rig = await rig()
        await rig.listening()
        await change(rig, to: .finished)
        await until { rig.wiring.sessions.first?.state == .finished }
        #expect(await !rig.speaker.said.contains("Trip planner has finished."))
        await rig.ask("What's running?")
        await until("the news") { rig.display.spoken.last?.say == "Trip planner has finished." }
        #expect(rig.display.captions.isEmpty)
    }
}

@MainActor @Suite(.serialized) struct WiringTests {
    @Test func quickQuestionNeverCallsClaude() async {
        let rig = Rig()
        await rig.ask("What's running?")
        await until { !rig.answers.isEmpty }
        await rig.answered()
        #expect(rig.answers[0].panel == .overview)
        #expect(await rig.thinker.questions.isEmpty)
        // Sessions come before listening, and the window is up.
        let first = rig.display.log.firstIndex(of: .thinking(claude: false))!
        guard case .sessions = rig.display.log[first - 1] else { Issue.record("no sessions first"); return }
        #expect(rig.display.showing)
    }

    @Test func deepQuestionStreamsSentenceBySentence() async {
        let rig = Rig()
        await rig.ask("Why did ledger api pick that retry limit?")
        await until { await rig.thinker.questions.count == 1 }
        let asked = await rig.thinker.questions[0]
        #expect(asked.folder == "/x/ledger-api")
        #expect(rig.display.log.contains(.thinking(claude: true)))
        await rig.thinker.say("It copied the old one.")
        await until { rig.answers.count == 1 }       // heard before the answer is complete
        await rig.thinker.say("Nobody has changed it since.")
        await until { rig.answers.count == 2 }
        await rig.thinker.end()
        await rig.answered()
        #expect(rig.answers.map(\.usedClaude) == [true, true])
        #expect(rig.answers[0].panel == rig.answers[1].panel)
        // Cancel is always finished before the next process is warmed.
        let log = await rig.thinker.log
        let folder = "warm /x/ledger-api"
        #expect(Array(log.prefix(8)) == ["cancel", "warm", "warm", folder, "warm", folder, folder, "answer"])
    }

    @Test func spaceDuringSpeechStopsSoundWithin50ms() async {
        let rig = Rig()
        await rig.listening()
        rig.sound.auto = false
        await rig.ask("What's running?")
        await until { rig.sound.playing == 1 }
        let pressed = ContinuousClock.now
        rig.display.onStop!()
        #expect(rig.wiring.mode == .listening)
        #expect(rig.sound.playing == 0)
        #expect(rig.sound.stoppedAt! - pressed < .milliseconds(50))
    }

    @Test func onlyOneVoiceAtATime() async {
        let rig = Rig()
        for _ in 0..<3 { await rig.ask("What's running?") }
        await rig.ask("Why did ledger api pick that retry limit?")
        await until { await rig.thinker.questions.count == 1 }
        for i in 0..<4 { await rig.thinker.say("Sentence \(i).") }
        await rig.thinker.end()
        await rig.answered()
        #expect(rig.sound.most == 1)
    }

    @Test func readsTheProjectOnlyWhenAsked() async {
        let rig = Rig()
        await rig.ask("What's running?")
        await rig.answered()
        await rig.ask("Does anything need me?")
        await rig.answered()
        #expect(await rig.projects.asked.isEmpty)
        await rig.ask("What changed in ledger api?")
        await until { rig.answers.count == 3 }
        #expect(await rig.projects.asked == ["/x/ledger-api"])
        #expect(await rig.thinker.questions.isEmpty)
    }

    @Test func headphonesUnplugged() async throws {
        // Real sound output, but the samples are all zero, so nothing can be heard.
        let player = Player()
        var ends = 0, starts = 0
        let line = Spoken(wav: Self.silence(seconds: 5), words: [], seconds: 5)
        player.play(line, began: { _ in starts += 1 }, ended: { ends += 1 })
        await until { starts == 1 }
        let before = player.engine
        // The same headphones changing quality: the line carries on.
        if let before {
            NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: before)
            #expect(player.engine != nil && player.engine !== before)
            try await Task.sleep(for: .milliseconds(200))
            #expect(ends == 0)
        }
        let second = player.engine
        player.currentDevice = { 0 }                        // another output now
        if let before = second { NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: before) }
        else { player.outputChanged() }
        await until { ends == 1 }
        #expect(player.engine == nil)
        player.play(line, began: { _ in starts += 1 }, ended: { ends += 1 })
        await until { starts == 2 }
        #expect(second == nil || player.engine !== second)
        player.stop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(ends == 1)
        player.reset()
    }

    @Test func sleepAndWake() async {
        let rig = Rig()
        await until { await rig.sessions.watches == 1 }
        await rig.listening()                               // while the lid closes
        rig.wiring.goToSleep()
        #expect(!rig.display.showing)
        #expect(rig.wiring.mode == .idle)
        await until { await rig.ears.log.last == "cancel" }
        rig.wiring.wakeUp()
        await until { await rig.sessions.watches == 2 }
        #expect(rig.keys.count == 2)                        // a fresh key, not one stuck on "held"
        await rig.ask("What's running?")
        await until { rig.display.spoken.last?.panel == .overview }
    }

    @Test func lastTenExchangesOnly() async {
        let rig = Rig()
        for _ in 0..<12 { await rig.ask("What's running?"); await rig.answered() }
        #expect(rig.wiring.exchanges.count == 10)
        await rig.ask("Why did ledger api pick that retry limit?")
        await until { await rig.thinker.questions.count == 1 }
        let asked = await rig.thinker.questions[0]
        #expect(asked.facts.contains("What's running?"))
        #expect(rig.wiring.exchanges.count == 10)
    }

    @Test func nothingWrittenToDisk() async throws {
        let rig = Rig()
        await rig.ask("What's running?")
        await rig.answered()
        #expect(rig.store.saved.isEmpty)
        rig.wiring.change { $0.muted = true }
        #expect(rig.store.saved.count == 1 && rig.sound.muted)
        let fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rig.store.saved[0])) as! [String: Any]
        #expect(Set(fields.keys) == ["muted", "voice", "key", "address", "wake", "loginSet", "news", "geminiByItself"])
        // Only the settings, the demo's own pictures and the check's own log ever reach a file.
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Jarvis").standardized
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where !["Demo.swift", "Check.swift", "Settings.swift"].contains(file.lastPathComponent) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in [".write(to", "createFile", "UserDefaults", "FileHandle(", "NSLog", "Logger", "print("] {
                #expect(!text.contains(word), "\(file.lastPathComponent) uses \(word)")
            }
        }
    }

    /// The sources of every part, without the outside code, which only runs inside the locked-down voice program.
    static func sources() throws -> [(name: String, text: String)] {
        let app = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..").standardized
        return try ["Core", "Sessions", "Projects", "Brain", "Deep", "Memory", "Voice", "Ears", "Talk", "Work", "Mac"].flatMap { part in
            let folder = app.appending(path: "\(part)/Sources")
            let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }
            return try all.filter { $0.pathExtension == "swift" }
                .map { ("\(part)/\($0.lastPathComponent)", try String(contentsOf: $0, encoding: .utf8)) }
        }
    }

    /// S7. No source opens a port, and with everything running this process listens to nothing. (check-all.sh looks at the
    /// finished app and all its helpers.)
    @Test func noPartAcceptsConnections() async throws {
        let all = try Self.sources()
        #expect(all.count > 25)
        // One socket, a file that only this user can open: the gate asks there. It exists only once a task has begun.
        for (name, text) in all where name.hasPrefix("Work/") {
            for word in ["AF_INET", "NWListener", "import Network", "URLSession"] { #expect(!text.contains(word), "\(name) uses \(word)") }
        }
        for (name, text) in all where !["Work/Desk.swift", "Work/main.swift"].contains(name) {
            for word in ["NWListener", "NetService", "CFSocket", "SocketPort", "bind(", "SOCK_STREAM", "import Network"] {
                #expect(!text.contains(word), "\(name) uses \(word)")
            }
        }
        let rig = Rig()
        let page = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Display/display.html")
        let window = DisplayWindow(page: page, hidden: true)
        await until { window.loaded }
        await rig.ask("What's running?")
        await rig.answered()
        #expect(Self.listening().isEmpty)
        // The look itself works: it finds one that is opened here, on this Mac only.
        let mine = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(mine) }
        var here = sockaddr_in()
        here.sin_family = sa_family_t(AF_INET)
        here.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &here) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(mine, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        try #require(bound == 0 && Darwin.listen(mine, 1) == 0)
        #expect(Self.listening() == [mine])
    }

    /// The sockets of this process that wait for a connection, from a network or from another program.
    static func listening() -> [Int32] {
        (0..<Int32(1024)).filter { fd in
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            return proc_pidfdinfo(getpid(), fd, PROC_PIDFDSOCKETINFO, &info, size) == size && Int32(info.psi.soi_options) & SO_ACCEPTCONN != 0
        }
    }

    /// S8. Only these files may write anything: his notes, the settings, the list of the voice's own files, the two test modes,
    /// and for tasks the copies for undo and the two settings files that Claude is started with. None of those holds what was said.
    @Test func noPartWritesDownWhatYouSay() throws {
        for (name, text) in try Self.sources()
        where !["Memory/Notebook.swift", "Mac/Settings.swift", "Voice/FileCheck.swift", "Mac/Demo.swift", "Mac/Check.swift", "Work/Keeper.swift", "Work/Worker.swift"].contains(name) {
            for word in ["write(to:", "createFile", "UserDefaults", "forWritingTo", "forWritingAtPath", "forUpdating", "NSLog", "Logger(", "os_log",
                         "print(", "fopen(", "OutputStream", "O_CREAT"] {
                #expect(!text.contains(word), "\(name) uses \(word)")
            }
        }
    }

    // MARK: Decisions made since the plan

    @Test func workIsRefusedBeforeClaudeIsAsked() async {
        let rig = Rig()
        await rig.ask("Fix the tests in ledger api")
        await until { rig.answers.count == 1 }
        #expect(rig.answers[0].say.contains("can't do that yet"))
        #expect(await rig.thinker.questions.isEmpty)
    }

    @Test func theProjectIsWarmedWhileYouAreStillTalking() async {
        let rig = Rig()
        await rig.listening()
        await rig.ears.say(.partial("Why did"))
        await rig.ears.say(.partial("Why did ledger"))
        await until { await rig.thinker.log == ["cancel", "warm", "warm", "warm /x/ledger-api"] }
        await rig.ears.say(.partial("Why did ledger pick"))         // the same project is not asked for again
        await rig.ears.say(.partial("Why did, no, how does trip planner pick"))
        await until { await rig.thinker.log.last == "warm /x/trip-planner" }
        #expect(await rig.thinker.log.count == 5)
        #expect(await rig.projects.asked.isEmpty)
        rig.display.onEscape!()
        await until { await rig.thinker.log.last == "cancel" }
    }

    @Test func escapeHidesAndSilences() async {
        let rig = Rig()
        await rig.listening()
        rig.sound.auto = false
        await rig.ask("What's running?")
        await until { rig.sound.playing == 1 }
        rig.display.onEscape!()
        #expect(!rig.display.showing && rig.sound.playing == 0 && rig.wiring.mode == .idle)
        #expect(rig.display.log.last == .idle)
    }

    @Test func clickOnTheCaptionOnlyStopsHim() async {
        let rig = Rig()
        await rig.listening()
        rig.sound.auto = false
        await rig.ask("What's running?")
        await until { rig.sound.playing == 1 }
        rig.display.onStop!()
        #expect(rig.display.showing && rig.sound.playing == 0)
    }

    // MARK: Talking without holding anything

    @Test func oneTapIsEnoughForAWholeConversation() async {
        let rig = Rig()
        await rig.ask("What's running?")
        await rig.answered()
        await rig.ask("Does anything need me?")
        await rig.answered()
        #expect(rig.answers.count == 2)
        #expect(rig.display.spoken[0].say.contains("sir"))          // the greeting came first
        #expect(await rig.ears.log == ["listen", "finish", "listen", "finish", "listen"])
        rig.keys.last!.down!()
        #expect(rig.wiring.mode == .idle && !rig.display.showing)
        await until { await rig.ears.log.last == "cancel" }
    }

    @Test func aPauseIsNoReasonToAnswer() async throws {
        let rig = Rig()
        await rig.listening()
        await rig.ears.say(.partial("I have an idea for the garden"))
        try await Task.sleep(for: .milliseconds(300))               // five times the wait after "go on"
        #expect(rig.wiring.mode == .listening)
        // Talking on after the phrase takes the turn back.
        await rig.ears.say(.partial("I have an idea for the garden, let me know"))
        try await Task.sleep(for: .milliseconds(20))
        await rig.ears.say(.partial("I have an idea for the garden, let me know if it rains"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.wiring.mode == .listening)
        #expect(await rig.thinker.questions.isEmpty)
        await rig.ears.say(.partial("I have an idea for the garden, let me know if it rains. Go on"))
        await until { await rig.thinker.questions.count == 1 }
        let asked = (await rig.thinker.questions).first?.text
        #expect(asked == "I have an idea for the garden, let me know if it rains.")
    }

    @Test func aCommaIsNoNewWord() async {
        let rig = Rig()
        await rig.listening()
        await rig.ears.say(.partial("what's running go on"))
        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(15))
            await rig.ears.say(.partial("What's running? Go on."))
        }
        await until { rig.answers.count == 1 }
    }

    @Test func spaceHandsOverWithoutAPhrase() async {
        let rig = Rig()
        await rig.listening()
        await rig.ears.say(.partial("What's running?"))
        await until { rig.display.log.contains(.heard("What's running?")) }
        rig.display.onStop!()
        await until { rig.answers.count == 1 }
        #expect(rig.answers[0].panel == .overview)
    }

    @Test func aPlainQuestionNeedsNoPhrase() async throws {
        let rig = Rig(simplePause: .milliseconds(100), questionPause: .milliseconds(500))
        await rig.listening()
        await rig.ears.say(.partial("What's running"))
        await until { rig.answers.count == 1 }
        #expect(rig.answers[0].panel == .overview)
        await rig.listening()
        await rig.ears.say(.partial("Status of ledger"))
        await until { rig.answers.count == 2 }
        // A question for Claude may be cut in two by a pause.
        await rig.listening()
        await rig.ears.say(.partial("Why does ledger"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.wiring.mode == .listening)
        await rig.ears.say(.partial("Why does ledger stop after four tries"))
        await until { await rig.thinker.questions.count == 1 }
        let asked = (await rig.thinker.questions).first?.text
        #expect(asked == "Why does ledger stop after four tries")
        await rig.thinker.say("It copied the old one.")
        await rig.thinker.end()
        // An idea still waits.
        await rig.listening()
        await rig.ears.say(.partial("What if we had an app for gardens"))
        try await Task.sleep(for: .milliseconds(800))
        #expect(rig.wiring.mode == .listening)
        #expect(await rig.thinker.questions.count == 1)
    }

    /// Never a long silence while the owner waits for an answer.
    @Test func heOffersToAnswerAnIdeaAndYesIsEnough() async {
        let rig = Rig(offer: .milliseconds(150))
        await rig.listening()
        await rig.ears.say(.partial("I want an app for gardens"))
        await until { rig.display.spoken.last!.say == "Shall I answer, sir?" }
        await rig.listening()
        await rig.ears.say(.partial("Yes please"))
        await until { await rig.thinker.questions.count == 1 }
        let asked = (await rig.thinker.questions).first?.text
        #expect(asked == "I want an app for gardens")
    }

    @Test func thatsAllSendsHimAway() async {
        let rig = Rig()
        await rig.listening()
        await rig.ears.say(.partial("That's all, Jarvis."))
        await until { rig.wiring.mode == .idle }
        #expect(!rig.display.showing)
    }

    /// The microphone never stays open because he was forgotten.
    @Test func heLeavesWhenNobodyTalks() async {
        let rig = Rig(patience: .milliseconds(200), offer: .milliseconds(200))
        await rig.listening()
        await until { rig.wiring.mode == .idle }
        #expect(!rig.display.showing)
        await until { await rig.ears.log.last == "cancel" }

        await rig.listening()
        await rig.ears.say(.partial("An app for gardens"))
        await until { rig.display.spoken.last!.say.contains("Shall I answer") }
        await until { rig.wiring.mode == .idle }
        await until { await rig.ears.log.last == "cancel" }
    }

    @Test func otherHeadphonesDoNotLoseTheIdea() async {
        let rig = Rig()
        await rig.listening()
        await rig.ears.say(.partial("An app"))
        await rig.ears.say(.final("An app"))                        // this microphone has gone
        await until { await rig.ears.opens == 2 }
        await rig.ears.say(.partial("for gardens. What do you think?"))
        await until { await rig.thinker.questions.count == 1 }
        let asked = (await rig.thinker.questions).first?.text
        #expect(asked == "An app for gardens. What do you think?")
    }

    @Test func microphoneRefusedIsSaid() async {
        let rig = Rig()
        await rig.ears.refuse(MicrophoneError.denied)
        rig.keys.last!.down!()
        defer { #expect(rig.wiring.mode == .idle) }
        await until { rig.answers.count == 2 }
        #expect(rig.answers[1].say.contains("microphone"))
        #expect(rig.wiring.notices.contains { $0.contains("microphone") })
        await until { rig.wiring.mode == .idle }
        #expect(await rig.ears.opens == 1)                  // he doesn't keep trying
    }

    @Test func claudeMissingIsSaidAndNeverNothingRunning() async {
        let rig = Rig()
        await rig.sessions.fail(.claudeMissing)
        await rig.ask("What's running?")
        await until { rig.answers.count == 1 }
        #expect(rig.answers[0].say.contains("Claude Code"))
        #expect(!rig.answers[0].say.contains("Nothing is running"))
        // It heals by itself.
        await rig.answered()
        await rig.sessions.fail(nil)
        await rig.ask("What's running?")
        await until { rig.answers.count == 2 }
        #expect(rig.answers[1].panel == .overview)
    }

    @Test func claudeFailingIsSaid() async {
        let rig = Rig()
        await rig.ask("Why did ledger api pick that retry limit?")
        await until { await rig.thinker.questions.count == 1 }
        await rig.thinker.end(CocoaError(.fileNoSuchFile))
        await until { rig.answers.count == 1 }
        #expect(rig.answers[0].say.contains("can't reach Claude"))
    }

    @Test func aTakenTalkKeyIsReportedAndCanBeChanged() {
        FakeKey.taken = [KeyChoice.standard.code]
        defer { FakeKey.taken = [] }
        let rig = Rig()
        #expect(rig.wiring.notices.contains { $0.contains("Control + Option + J") })
        let other = TalkKeys.all[1]
        rig.wiring.change { $0.key = other }
        #expect(rig.keys.last!.inUse == other)
        #expect(!rig.wiring.notices.contains { $0.contains("Control + Option") })
        // One that can't be had leaves the working one, and is not saved.
        rig.wiring.change { $0.key = .standard }
        #expect(rig.wiring.settings.key == other)
        #expect(rig.store.saved.last?.key == other)
        #expect(rig.wiring.notices.contains { $0.contains("Control + Option + J") })
    }

    @Test func whatHeCallsYouGoesEverywhere() async {
        let rig = Rig([])
        rig.wiring.change { $0.address = "Captain" }
        #expect(rig.addresses == ["sir", "Captain"])        // Claude
        await rig.ask("What's running?")
        await until { rig.answers.count == 1 }
        #expect(rig.answers[0].say == "Nothing is running, Captain.")
        #expect(rig.display.spoken[0].say.contains("Captain"))
        #expect(Settings.tidy("  <b>\nBoss</b>  ") == "b Bossb")
        #expect(Settings.tidy(" \n ") == nil)
    }

    @Test func voiceChangeMakesANewVoice() {
        let rig = Rig()
        rig.wiring.change { $0.voice = "bm_lewis" }
        #expect(rig.voices == ["bm_george", "bm_lewis"])
    }

    // MARK: Small parts

    @Test func loudnessHasSixtyValuesASecond() {
        var samples = [Int16](repeating: 0, count: 24_000)
        for i in 12_000..<24_000 { samples[i] = i % 2 == 0 ? 12_000 : -12_000 }
        let wave = Wave(Self.wav(samples))!
        #expect(wave.rate == 24_000 && wave.samples.count == 24_000)
        let loud = wave.loudness
        #expect(loud.count == 60)
        #expect(loud[10] == 0 && loud[50] > 0.6 && loud[50] <= 1)
        #expect(Wave(Data([1, 2, 3])) == nil)
    }

    @Test func mutedLinesStillEndAndOpenNoOutput() async {
        let player = Player()
        player.muted = true
        var ends = 0, loud: [Float] = []
        player.play(Spoken(wav: Self.silence(seconds: 0.2), words: [], seconds: 0.2), began: { loud = $0 }, ended: { ends += 1 })
        await until { ends == 1 }
        #expect(player.engine == nil && loud.count == 12)
    }

    @Test func escapeIsHeldOnlyWhileTaken() throws {
        let escape = BorrowedKey(kVK_Escape)
        var presses = 0
        escape.pressed = { presses += 1; escape.giveBack() }     // as the app does, inside the press itself
        func free() -> Bool {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: 1, id: 1),
                                             GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
            if let ref { UnregisterEventHotKey(ref) }
            return status == noErr
        }
        try #require(free())
        escape.take()
        #expect(!free())
        for id in 1...200 { Self.press(UInt32(id)) }     // only his own number is listened to
        #expect(presses == 1)
        #expect(free())
    }

    @Test func thePageLoadsAndNothingElseDoes() async throws {
        _ = NSApplication.shared
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Display", directoryHint: .isDirectory)
        // Written the way the app's own bundle gives it: relative to a folder.
        let window = DisplayWindow(page: URL(filePath: "display.html", relativeTo: folder))
        await until { window.loaded }
        let page = window.web.url
        window.web.load(URLRequest(url: URL(string: "about:blank")!))
        _ = try? await window.web.evaluateJavaScript("location.href = 'data:text/html,x'; 1")
        try await Task.sleep(for: .milliseconds(300))
        #expect(window.web.url == page && page?.lastPathComponent == "display.html")
        #expect(!window.showing)
    }

    @Test func theDisplayGoesAwayByItself() async throws {
        _ = NSApplication.shared
        let page = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Display/display.html")
        let window = DisplayWindow(page: page, hidden: true)
        window.appear()
        window.send(.idle)
        try await Task.sleep(for: .seconds(5))
        window.send(.listening)                     // called again before it was gone
        window.send(.idle)
        try await Task.sleep(for: .seconds(6))
        #expect(window.showing)
        try await Task.sleep(for: .seconds(3.2))
        #expect(!window.showing)
        #expect(!NSApp.windows.contains { $0.isVisible })
    }

    @Test func theCheckModeIsOffUnlessAskedForAndNeverStartsTheRealAppByMistake() throws {
        #expect(try Check.wanted(["HOME": "/x", "JARVIS_DEMO": "1"]) == nil)
        let file = FileManager.default.temporaryDirectory.appending(path: "jarvis-check-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(throws: (any Error).self) { try Check.wanted(["JARVIS_CHECK": file.path]) }     // not there
        try Data(#"{"log":"/tmp/x"}"#.utf8).write(to: file)
        #expect(throws: (any Error).self) { try Check.wanted(["JARVIS_CHECK": file.path]) }     // not complete
        try Data(#"{"log":"/tmp/x","asks":[],"limit":5}"#.utf8).write(to: file)
        #expect(try Check.wanted(["JARVIS_CHECK": file.path])?.visible != true)
    }

    /// `claude agents` costs up to 80 ms of processor time a run, and at rest he may use 1% in all.
    /// Pressing the key always reads the sessions again, so nothing he says is older for it.
    @Test func atRestHeLooksRarelyEnough() async {
        #expect(0.080 / (ClaudeSessions.every / .seconds(1)) < 0.007)
        let rig = Rig()
        await until { await rig.sessions.reads == 1 && rig.wiring.sessions.count == 2 }
        rig.keys.last!.down!()
        await until { await rig.sessions.reads >= 2 }
        rig.wiring.escape()
    }

    @Test func onlyVoicesWithFilesAreOffered() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "jarvis-mac-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appending(path: "v/voices"), withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appending(path: "v/voices/bm_lewis.bin"))
        let list = folder.appending(path: "list.json")
        try Data(#"{"files":[{"path":"v/voices/bm_george.bin"},{"path":"v/voices/bm_lewis.bin"}]}"#.utf8).write(to: list)
        #expect(Voices.offered(files: folder, list: list).map(\.name) == ["Lewis"])
    }

    static func press(_ id: UInt32) {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        var key = EventHotKeyID(signature: 0x4A52_5653, id: id)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &key)
        SendEventToEventTarget(event, GetApplicationEventTarget())
        ReleaseEvent(event)
    }

    static func silence(seconds: Double) -> Data { wav([Int16](repeating: 0, count: Int(seconds * 24_000))) }
    static func wav(_ samples: [Int16]) -> Data {
        var d = Data()
        func n<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(Data("RIFF".utf8)); n(UInt32(36 + samples.count * 2)); d.append(Data("WAVEfmt ".utf8))
        n(UInt32(16)); n(UInt16(1)); n(UInt16(1)); n(UInt32(24_000)); n(UInt32(48_000)); n(UInt16(2)); n(UInt16(16))
        d.append(Data("data".utf8)); n(UInt32(samples.count * 2))
        for s in samples { n(s) }
        return d
    }
}

// MARK: His memory

@Suite(.serialized) @MainActor struct MemoryTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "jarvis-wiring-\(UUID().uuidString)/Second Brain")
    private func put(_ path: String, _ text: String) throws {
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
    private var written: String {
        ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []).compactMap { try? String(contentsOf: folder.appending(path: $0), encoding: .utf8) }.joined()
    }
    private func clean() { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

    @Test func rememberedFoundAndForgotten() async {
        defer { clean() }
        let rig = Rig(notes: Notebook(folder: folder))
        await rig.ask("Remember that the garden app is for my mother.")
        await rig.answered()
        #expect(rig.answers.last?.say == "Noted, sir: the garden app is for your mother.")
        await rig.ask("What do you know about the garden app?")
        await rig.answered()
        #expect(rig.answers.last?.say.contains("is for your mother") == true)
        await rig.ask("Forget what I said about the garden app.")
        await rig.answered()
        #expect(rig.answers.last?.say == "Shall I take it out, sir?" && written.contains("garden app"))
        // "Yes" needs no closing phrase here.
        let before = await rig.ears.closes
        await rig.ears.say(.partial("Yes."))
        await until("yes") { await rig.ears.closes > before }
        await rig.answered()
        #expect(rig.answers.last?.say.hasPrefix("Gone, sir") == true)
        let toClaude = await rig.thinker.questions.count
        #expect(toClaude == 0 && rig.gemini.asked.isEmpty)
    }

    /// A yes counts only as the very next thing he hears, in the same conversation.
    @Test func aLateYesRemovesNothing() async {
        defer { clean() }
        let rig = Rig(notes: Notebook(folder: folder))
        await rig.ask("Remember that the garden app is for my mother.")
        await rig.answered()
        await rig.ask("Forget what I said about the garden app.")
        await rig.answered()
        rig.wiring.escape()
        await rig.ask("Yes.")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!written.contains("from Inbox"))
    }

    /// What reaches Claude, word for word: fitting notes and the page, nothing private, also not from earlier in the conversation.
    @Test func whatClaudeGets() async throws {
        defer { clean() }
        try put("Private/Doctor.md", "The garden doctor said zebra.")
        try put("Garden.md", "The garden faces north.")
        try put("About me.md", "I grow tomatoes.")
        let rig = Rig(notes: Notebook(folder: folder))
        await rig.ask("What did I say about the zebra?")
        await rig.answered()
        #expect(rig.answers.last?.say.contains("zebra") == true)
        await rig.ask("Remember that my password is tulip.")
        await rig.answered()
        #expect(rig.answers.last?.say.hasPrefix("Not that one") == true && !written.contains("tulip"))
        await rig.ask("Would the garden doctor like a planner that waters by itself")
        await until("claude") { await !rig.thinker.questions.isEmpty }
        let asked = await rig.thinker.questions, facts = asked[0].facts
        #expect(facts.contains("faces north") && facts.contains("I grow tomatoes"))
        #expect(!facts.lowercased().contains("zebra") && !facts.contains("tulip"))
    }

    @Test func geminiNeverGetsNotes() async throws {
        defer { clean() }
        try put("Sky.md", "The sky note says zebra.")
        let rig = Rig(notes: Notebook(folder: folder))
        rig.key.key = "k"
        await rig.ask("Ask Gemini why the sky is blue")
        await rig.answered()
        #expect(rig.gemini.asked.count == 1 && !"\(rig.gemini.asked)".contains("zebra"))
    }

    @Test func aDictatedNoteEndsWithThatsAll() async throws {
        defer { clean() }
        let rig = Rig(offer: .milliseconds(300), simplePause: .milliseconds(50), questionPause: .milliseconds(50), notes: Notebook(folder: folder))
        await rig.listening()
        await rig.ears.say(.partial("Make a note: the balcony gets sun."))
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.wiring.mode == .listening)          // he may go on
        await rig.ears.say(.partial("Make a note: the balcony gets sun. Until noon. That's all."))
        await until("the note") { written.contains("Until noon.") }
        #expect(!written.contains("That's all"))
        await rig.answered()
        await rig.ears.say(.partial("Make a note: pots are cheap"))
        await until("the offer") { rig.answers.last?.say == "Shall I write that down, sir?" }
        await rig.answered()
        await rig.ears.say(.partial("Yes."))
        await until("the second note") { written.contains("Pots are cheap") }
    }

    @Test func claudeGetsNoFilesWhereTheNotesAre() throws {
        defer { clean() }
        let home = folder.deletingLastPathComponent()
        #expect(!ClaudeThinker.holds(home.path, folder))        // no notes yet
        try put("a.md", "x")
        for f in [home.path, folder.path, folder.path + "/Private", "/", home.path.uppercased()] { #expect(ClaudeThinker.holds(f, folder), "\(f)") }
        for f in [home.path + "/jarvis", folder.path + " 2"] { #expect(!ClaudeThinker.holds(f, folder), "\(f)") }
    }
}

// MARK: Tasks

actor FakeWorker: Working {
    nonisolated let events: AsyncStream<WorkEvent>
    private nonisolated let out: AsyncStream<WorkEvent>.Continuation
    var log: [String] = [], isBusy = false, canUndo: String?
    init() { (events, out) = AsyncStream.makeStream(of: WorkEvent.self) }
    func mayWork(in folder: String) -> Bool { !folder.contains("home") }
    func start(_ request: String, folder: String, project: String) throws -> String { log.append("start \(folder): \(request)"); isBusy = true; return "t1" }
    func carryOn() throws -> String { log.append("carry on"); if isBusy { throw WorkError.busy }; isBusy = true; return "t1" }
    func stop() { log.append("stop"); isBusy = false; out.yield(.ended(Ending(how: .stopped, words: "", files: 1, committed: nil))) }
    func shutDown() { log.append("shut down") }
    func decide(_ id: String, allow: Bool) { log.append("\(allow ? "yes" : "no") \(id)"); out.yield(.gone(id: id, expired: false)) }
    func undo() -> Worker.Undone? { log.append("undo"); canUndo = nil; return .init(project: "ledger-api", back: 2, left: []) }
    func finish() { isBusy = false }
    func setUndo() { canUndo = "ledger-api" }
    nonisolated func tell(_ event: WorkEvent) { out.yield(event) }
    nonisolated func asks(_ id: String, _ command: String, _ risk: Risk = .normal) {
        out.yield(.asks(ApprovalRequest(id: id, folder: "/x/ledger-api", project: "ledger-api", tool: "Bash", exact: command, risk: risk, asked: Date()), saying: "It wants to run: \(command). May it"))
    }
    var decisions: [String] { log.filter { $0.hasPrefix("yes ") || $0.hasPrefix("no ") } }
}

@MainActor @Suite(.serialized) struct Tasks {
    let worker = FakeWorker()
    func panel(_ rig: Rig) -> ApprovalRequest? { if case .approval(let r)? = rig.display.spoken.last?.panel { r } else { nil } }
    /// Says it without "go on", as an answer to a question.
    func say(_ text: String, _ rig: Rig) async {
        await rig.listening()
        let before = await rig.ears.closes
        await rig.ears.say(.partial(text))
        await until("to be heard: \(text)") { await rig.ears.closes > before }
    }
    func started() async -> Rig {
        let rig = Rig(worker: worker)
        await rig.ask("In ledger api, fix the payout test.")
        await until("the offer") { panel(rig)?.tool == "Task" }
        await say("Yes.", rig)
        await until("the start") { await worker.log.count == 1 }
        await until("the answer") { rig.display.spoken.last!.say.contains("On it") }
        return rig
    }
    /// The talk key while he waits for an answer.
    func key(_ rig: Rig) async {
        await rig.listening()
        let before = await rig.ears.opens
        rig.keys.last!.down!()
        await until("the microphone again") { await rig.ears.opens > before }
    }
    func alone(_ rig: Rig) async { rig.wiring.escape(); await until("to be gone") { rig.wiring.mode == .idle && !rig.display.showing } }

    @Test func nothingStartsBeforeTheYes() async {
        let rig = Rig(worker: worker)
        await rig.ask("In ledger api, fix the payout test.")
        await until("the offer") { panel(rig) != nil }
        let offer = rig.display.spoken.last!
        #expect(offer.say == "In Ledger api: fix the payout test. Claude may edit files there, and I'll ask before it runs anything. Shall I start, sir?")
        #expect(panel(rig)?.exact == "fix the payout test.")
        #expect(await worker.log.isEmpty)
        await say("No.", rig)
        await until("the answer") { rig.display.spoken.last!.say.contains("Nothing was started") }
        await rig.ask("Yes.")           // too late
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await worker.log.isEmpty)
    }

    @Test func otherWordsDropTheOffer() async {
        let rig = Rig(worker: worker)
        await rig.ask("In ledger api, fix the payout test.")
        await until("the offer") { panel(rig) != nil }
        await rig.ask("What's running?")
        await until("the answer") { rig.display.spoken.last!.panel == .overview }
        await rig.ask("Yes.")
        await until("the answer") { rig.display.spoken.last!.say.contains("nothing waiting") }
        #expect(await worker.log.isEmpty)
    }

    @Test func itStartsAndShowsUpAmongTheSessions() async {
        let rig = await started()
        #expect(await worker.log == ["start /x/ledger-api: fix the payout test."])
        #expect(rig.wiring.sessions.last?.id == "t1" && rig.wiring.sessions.last?.state == .working)
        await rig.ask("In trip planner, fix the map.")
        await until("the refusal") { rig.display.spoken.last!.say.contains("One task at a time") }
        #expect(await worker.log.count == 1)
    }

    @Test func anUnknownProjectIsAskedFor() async {
        let rig = Rig(worker: worker)
        await rig.ask("Fix the login page.")
        await until("the question") { rig.display.spoken.last!.say == "Which project: Ledger api or Trip planner, sir?" }
        await rig.ask("Ledger api.")
        await until("the offer") { panel(rig)?.project == "ledger-api" }
        #expect(await worker.log.isEmpty)
    }

    @Test func neverInTheHomeFolder() async {
        let rig = Rig([SessionFact(id: "h", folder: "/x/home", project: "home", title: "Things", state: .finished, since: Date())], worker: worker)
        await rig.ask("In home, fix the payout test.")
        await until("the refusal") { rig.display.spoken.last!.say.contains("don't do tasks there") }
        #expect(await worker.log.isEmpty)
    }

    @Test func heComesByHimselfAndAPlainYesIsEnough() async {
        let rig = await started()
        await alone(rig)
        worker.asks("a", "npm test")
        await until("him to ask") { panel(rig)?.id == "a" }
        #expect(rig.display.showing && rig.display.spoken.last!.say == "It wants to run: npm test. May it, sir?")
        #expect(rig.wiring.sessions.last?.state == .needsYou)
        await say("Go ahead.", rig)
        await until("the decision") { await worker.decisions == ["yes a"] }
        await until("him to finish") { rig.wiring.mode == .idle }           // he came only for this
        #expect(rig.wiring.sessions.last?.state == .working)
    }

    @Test func aNoIsANo() async {
        let rig = await started()
        for (n, said) in ["No.", "Don't do that.", "Yes, but first check the file.", "Not yet."].enumerated() {
            worker.asks("n\(n)", "npm test")
            await until("him to ask") { panel(rig)?.id == "n\(n)" }
            await say(said, rig)
            await until("the decision") { await worker.decisions.last == "no n\(n)" }
            await until("his words") { rig.display.spoken.last!.say.contains("Refused") }
        }
    }

    @Test func aRiskyStepNeverByVoiceAlone() async {
        let rig = await started()
        await alone(rig)
        worker.asks("r", "rm old.txt", .high(say: "delete"))
        await until("him to ask") { panel(rig)?.id == "r" }
        for said in ["Yes.", "Go ahead.", "Approve delete.", "Approve it."] {
            let before = rig.display.spoken.count
            await rig.ask(said)
            await until("the reminder after \(said)") { rig.display.spoken.count > before && rig.display.spoken.last!.say.contains("approve delete") }
            #expect(panel(rig)?.id == "r")
        }
        #expect(await worker.decisions.isEmpty)
        // With the key, but not the word.
        await until("to listen") { rig.wiring.mode == .listening }
        await key(rig)
        await rig.ask("Yes.")
        await until("the reminder") { rig.display.spoken.last!.say.contains("needs your hand") }
        #expect(await worker.decisions.isEmpty)
        await until("to listen") { rig.wiring.mode == .listening }
        await key(rig)
        await say("Approve delete.", rig)
        await until("the decision") { await worker.decisions == ["yes r"] }
    }

    @Test func theKeyMakesNoOtherWordsAYes() async {
        let rig = await started()
        await alone(rig)
        rig.around.heard = true                 // so he doesn't come by himself
        worker.asks("a", "npm test")
        await until("the caption") { rig.display.captions.last?.contains("Ledger api needs your approval") == true }
        rig.keys.last!.down!()
        await until("him to ask") { panel(rig)?.id == "a" }
        await rig.ask("What's running?")
        await until("the answer and the question again") { rig.display.spoken.last!.say.contains("npm test") && rig.display.spoken.contains { $0.panel == .overview } }
        #expect(await worker.decisions.isEmpty)
    }

    @Test func aYesCountsOnlyForWhatHeJustRead() async {
        let rig = await started()
        worker.asks("a", "npm test")
        worker.asks("b", "npm run build")
        await until("him to ask") { panel(rig)?.id == "a" }
        await say("Yes.", rig)
        await until("the first") { await worker.decisions == ["yes a"] }
        await until("the second to be read") { panel(rig)?.id == "b" }
        #expect(await worker.decisions == ["yes a"])
        await say("No.", rig)
        await until("the second") { await worker.decisions == ["yes a", "no b"] }
    }

    @Test func aClickDecidesOnlyWhatIsShown() async {
        let rig = await started()
        await alone(rig)
        worker.asks("r", "rm old.txt", .high(say: "delete"))
        await until("him to ask") { panel(rig)?.id == "r" }
        rig.display.onClick!(true, "r")             // in the very moment it came
        rig.display.onClick!(true, "other")
        try? await Task.sleep(for: .milliseconds(600))
        #expect(await worker.decisions.isEmpty)
        rig.display.onClick!(true, "r")
        rig.display.onClick!(true, "r")
        await until("the decision") { await worker.decisions == ["yes r"] }
        await until("him to go") { !rig.display.showing }
        #expect(await worker.decisions == ["yes r"])
    }

    @Test func theKeyPressedForOneStepIsNoneForTheNext() async {
        let rig = await started()
        await alone(rig)
        worker.asks("a", "rm a.txt", .high(say: "delete"))
        worker.asks("b", "rm b.txt", .high(say: "delete"))
        await until("him to ask") { panel(rig)?.id == "a" }
        await key(rig)
        worker.tell(.gone(id: "a", expired: true))          // while the owner is about to answer
        await until("it to be gone") { rig.wiring.waitingProject != nil }
        try? await Task.sleep(for: .milliseconds(100))
        await say("Approve delete.", rig)
        try? await Task.sleep(for: .milliseconds(400))
        #expect(await worker.decisions.isEmpty)
    }

    @Test func theEndIsToldAlsoRightAfterAClick() async {
        let rig = await started()
        await alone(rig)
        worker.asks("r", "rm old.txt", .high(say: "delete"))
        await until("him to ask") { panel(rig)?.id == "r" }
        await rig.listening()
        try? await Task.sleep(for: .milliseconds(450))
        rig.display.onClick!(false, "r")
        worker.tell(.ended(Ending(how: .done, words: "", files: 1, committed: false)))
        await until("the news") { rig.display.captions.contains { $0.contains("The task in Ledger api is done") } || rig.display.spoken.contains { $0.say.contains("The task in Ledger api is done") } }
    }

    @Test func sentAwayHeLeavesTheEndAsACaption() async {
        let rig = await started()
        await rig.listening()
        worker.tell(.ended(Ending(how: .done, words: "", files: 1, committed: false)))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(rig.display.captions.isEmpty)
        rig.wiring.escape()
        await until("the caption") { rig.display.captions.last?.contains("The task in Ledger api is done") == true }
        #expect(rig.wiring.mode == .idle)
    }

    private func two(_ a: String, _ b: String) -> Rig {
        Rig([SessionFact(id: "1", folder: "/x/\(a)", project: String(a.split(separator: "/").last!), title: "One", state: .finished, since: Date()),
             SessionFact(id: "2", folder: "/x/\(b)", project: String(b.split(separator: "/").last!), title: "Two", state: .finished, since: Date())], worker: worker)
    }
    @Test func betweenTwoProjectsHeDoesntGuess() async {
        let rig = two("ledger-api", "ledger-web")
        await rig.ask("In ledger, fix the payout test.")
        await until("the question") { rig.display.spoken.last!.say.contains("Which project: ") }
        await rig.ask("Ledger web.")
        await until("the offer") { panel(rig)?.folder == "/x/ledger-web" }
        #expect(await worker.log.isEmpty)
    }
    @Test func twoOfTheSameNameAreRefused() async {
        let rig = two("old/ledger-api", "new/ledger-api")
        await rig.ask("In ledger api, fix the payout test.")
        await until("the refusal") { rig.display.spoken.last!.say.contains("I won't guess") }
        #expect(await worker.log.isEmpty)
    }
    @Test func aYesToTheOnlyProjectIsEnough() async {
        let rig = Rig([SessionFact(id: "1", folder: "/x/ledger-api", project: "ledger-api", title: "One", state: .finished, since: Date())], worker: worker)
        await rig.ask("Fix the login page.")
        await until("the question") { rig.display.spoken.last!.say.contains("Do you mean Ledger api") }
        await rig.ask("Yes.")
        await until("the offer") { panel(rig)?.folder == "/x/ledger-api" }
        #expect(await worker.log.isEmpty)
    }

    @Test func silenceLeavesItOnTheDisplay() async {
        let worker = worker
        let rig = Rig(decision: .milliseconds(150), worker: worker)
        await rig.ask("In ledger api, fix the payout test.")
        await until("the offer") { panel(rig) != nil }
        await say("Yes.", rig)
        await until("the start") { await worker.log.count == 1 }
        await until("him to say so") { rig.display.spoken.last!.say.contains("On it") }
        await alone(rig)
        worker.asks("a", "npm test")
        await until("him to ask") { panel(rig)?.id == "a" }
        await until("the microphone to close") { rig.wiring.mode == .idle }
        #expect(rig.display.showing)
        await until("him to wait for his name") { await rig.waker.waits }
        worker.tell(.gone(id: "a", expired: true))
        await until("it to go") { !rig.display.showing }
        #expect(await worker.decisions.isEmpty)
    }

    @Test func aLateYesIsNoYes() async {
        let rig = await started()
        await alone(rig)
        worker.asks("a", "npm test")
        await until("him to ask") { panel(rig)?.id == "a" }
        await alone(rig)
        // Called again by voice, he reads it out before any yes can count.
        await until("to wait") { await rig.waker.waits }
        let before = rig.display.spoken.count
        await rig.waker.hear(.asked)
        await until("to listen") { rig.wiring.mode == .listening }
        await rig.ears.say(.partial("Yes. Go on."))
        await until("the question again") { rig.display.spoken.count > before && panel(rig)?.id == "a" }
        #expect(await worker.decisions.isEmpty)
    }

    @Test func behindALockedScreenItWaits() async {
        let rig = await started()
        await alone(rig)
        rig.wiring.set(.locked, true)
        worker.asks("a", "npm test")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!rig.display.showing && rig.display.captions.isEmpty)
        rig.wiring.set(.locked, false)
        await until("him to ask") { panel(rig)?.id == "a" }
    }

    @Test func theEndIsToldAndCanBeUndone() async {
        let rig = await started()
        await alone(rig)
        await worker.setUndo()
        await worker.finish()
        worker.tell(.ended(Ending(how: .done, words: "The test passes now.", files: 2, committed: false)))
        await until("the news") { rig.display.captions.last == "The task in Ledger api is done. 2 files changed, nothing committed. Claude says: The test passes now." }
        await rig.ask("Undo the task.")
        await until("the question") { rig.display.spoken.last!.say.contains("as they were before the task. Shall I, sir?") }
        #expect(await !worker.log.contains("undo"))
        await say("Yes.", rig)
        await until("the undo") { await worker.log.contains("undo") }
        await until("his words") { rig.display.spoken.last!.say == "2 files are as before, sir." }
    }

    @Test func stopAndCarryOn() async {
        let rig = await started()
        await rig.ask("Stop the task.")
        await until("the stop") { await worker.log.last == "stop" }
        await until("his words") { rig.display.spoken.contains { $0.say == "The task has stopped, sir." } }
        await until("what is left") { rig.display.spoken.contains { $0.say.contains("One file changed in Ledger api before it stopped") } }
        await rig.ask("Carry on with the task.")
        await until("to carry on") { await worker.log.last == "carry on" }
    }

    @Test func quittingEndsTheTask() async {
        let rig = await started()
        await rig.wiring.shutDown()
        #expect(await worker.log.last == "shut down")
    }
}
