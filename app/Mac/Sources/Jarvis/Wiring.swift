import Brain
import Deep
import Ears
import Foundation
import JarvisCore
import Memory
import Talk
import Work

// MARK: What the wiring needs. Tests use stand-ins for all of it.

protocol Hearing: Sendable {
    func listen() async throws -> AsyncThrowingStream<Heard, Error>
    func finish() async
    func cancel() async
}

/// Waits for "Hey Jarvis".
protocol Waking: Sendable {
    func listen() async -> AsyncStream<Waker.Event>
    func stop() async           // also closes sound that it handed on and nobody took
}

protocol Thinker: Sendable {
    func warmUp(folder: String?) async
    func cancel() async
    func answer(_ question: String, facts: String, folder: String?) async -> AsyncThrowingStream<String, Error>
}

/// Google's Gemini, for general questions only.
protocol GeneralThinker: Sendable {
    func answer(_ question: String, earlier: [GeminiAnswer.Exchange], strong: Bool) -> AsyncThrowingStream<String, Error>
}

protocol KeyKeeper: Sendable {
    var isThere: Bool { get }
    func read() async -> String?
    func save(_ key: String) -> Bool
    func remove()
}

protocol ProjectSource: Sendable {
    func read(folder: String) async throws -> ProjectFact?
}

enum SessionsProblem: Error { case claudeMissing, unreadable }

protocol SessionSource: Sendable {
    func read(now: Date) async throws -> [SessionFact]      // throws SessionsProblem
    func updates() async -> AsyncStream<[SessionFact]>
}

/// Does tasks in a Claude session of its own, and asks before every step that needs a decision.
protocol Working: Sendable {
    var events: AsyncStream<WorkEvent> { get }
    func mayWork(in folder: String) async -> Bool
    func start(_ request: String, folder: String, project: String) async throws -> String
    func carryOn() async throws -> String
    func stop() async
    func shutDown() async
    func decide(_ id: String, allow: Bool) async
    func undo() async -> Worker.Undone?
    var isBusy: Bool { get async }
    var canUndo: String? { get async }
}

@MainActor protocol Display: AnyObject {
    var onEscape: (() -> Void)? { get set }
    var onStop: (() -> Void)? { get set }       // Space, or a click on his words
    var onClick: ((_ approve: Bool, _ id: String) -> Void)? { get set }
    func appear()       // on the screen in use; nothing happens when it is already up
    func vanish()       // at once
    func announce(_ text: String)       // one small line of news, without coming himself
    func send(_ message: DisplayMessage)
}

@MainActor protocol Sound: AnyObject {
    var muted: Bool { get set }
    /// `began` comes when the first sound is heard, with its loudness. `ended` comes once, unless `stop` came first.
    func play(_ spoken: Spoken, began: @escaping @MainActor ([Float]) -> Void, ended: @escaping @MainActor () -> Void)
    func stop()
    func reset()        // let go of the output device; a line being played ends
}

@MainActor protocol HotKey: AnyObject {
    var down: (() -> Void)? { get set }
    func use(_ k: KeyChoice) throws
}

@MainActor struct Parts {
    var ears: any Hearing
    var waker: (any Waking)?
    var sessions: any SessionSource
    var projects: any ProjectSource
    var display: any Display
    var sound: any Sound
    var store: any SettingsStore
    var makeKey: () -> any HotKey
    var makeThinker: (_ address: String?) -> any Thinker
    var makeSpeaker: (_ voice: String) -> any Speaker
    var geminiKey: (any KeyKeeper)?
    var makeGemini: (_ key: String, _ address: String?) -> any GeneralThinker = { GeminiAnswer(key: $0, address: $1) }
    var notes: Notebook?                    // his memory; without it he has none
    var worker: (any Working)?              // tasks; without it he only looks
    var ownerIsHeard: () -> Bool = { false }            // a call or dictation in another app: no moment to speak
    var now: () -> Date = { Date() }
    var askAgain = Duration.seconds(5)      // while a session has only just begun to wait
    var pause = Duration.seconds(1)         // quiet after "go on" before he answers
    var simplePause = Duration.milliseconds(1500)       // quiet after a whole question he can answer by himself
    var questionPause = Duration.seconds(3)             // quiet after another question, which may not be finished
    var offer = Duration.seconds(8)         // quiet in the middle of an idea before he asks whether to answer
    var patience = Duration.seconds(60)     // quiet before he leaves
    var decision = Duration.seconds(20)     // quiet after he has asked for an approval; the request stays on the display
    var seen = Duration.milliseconds(700)   // how long a decision by click stays on the display
    var falseAlarm = Duration.seconds(8)    // the same when "Hey Jarvis" brought him and nothing has been asked
}

/// Jobs that must happen strictly one after the other.
@MainActor private final class Line {
    private var last: Task<Void, Never>?
    @discardableResult func add(_ job: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let before = last
        let task = Task { await before?.value; await job() }
        last = task
        return task
    }
}

// MARK: The wiring

/// Carries out what `Conversation` decides, and tells it what happened.
@MainActor final class Wiring {
    struct Exchange { var asked: String; var answered: String; var hidden = false }     // hidden: never told to Claude

    private let parts: Parts
    private(set) var settings: Settings
    private(set) var sessions: [SessionFact] = []
    private(set) var exchanges: [Exchange] = []     // in memory only, the last ten
    var mode: Conversation.Mode { conversation.mode }

    private var conversation: Conversation
    private var events: [Conversation.Event] = []
    private var carryingOut = false

    private var talkKey: (any HotKey)?
    private var thinker: any Thinker
    private var speaker: any Speaker
    private let earJobs = Line(), claudeJobs = Line()

    /// The owner's turn, or a part of it. Events of an older recording are dropped.
    private final class Recording { var said: [String] = []; var text = ""; var lastWord = ContinuousClock.now; var done = false; var folder: String?; var warmed = ContinuousClock.now }
    private var recording: Recording?
    private var pausing: Task<Void, Never>?, waiting: Task<Void, Never>?
    private var thinking: Task<Void, Never>?
    private var next: Reply?                        // what the coming `play` says
    private var exchangeTurn: Int?                  // the turn the newest exchange belongs to
    private var lastSession: String?

    private var geminiKey: String?                  // read when it is first needed
    private var geminiTalk: [GeminiAnswer.Exchange] = []    // the last three that went there; all of it that Gemini is told again
    private var geminiLast = false                  // the last answer came from there
    private var geminiProblem: String?

    private var asksToForget = false                // "Shall I take it out?" waits for yes or no

    // Tasks. A spoken yes counts only for the very thing he has just read out, a click only for what is on the display.
    private var task: SessionFact?                  // the running or last task, among the sessions
    private var listed: [SessionFact] = []          // the owner's own sessions
    private var pending: [(request: ApprovalRequest, saying: String)] = []      // steps that wait for a decision
    private var asking: String?                     // the request he has just read out; the next words are the answer
    private var onScreen: (id: String, since: ContinuousClock.Instant)?
    private var hand: String?                       // the request for which the talk key was pressed
    private var shows = 0                           // how often he has asked
    private var cameToAsk = false                   // nobody had called him, so he goes again after the answer
    private enum Offer { case start(ApprovalRequest, folder: String), which(String, only: SessionFact?), undo }
    private var offer: Offer? { didSet { if offer == nil { offered = nil } } }
    private var offered: String?                    // the words that made the offer. Any others end it
    private var quietly = false                     // the owner said nothing, so what waits stays on the display
    private var taskNews: [Reply] = []              // for when the owner is back

    private var announcer = Announcer()
    private var news: [String] = []                 // his own, so that they don't bring the sphere
    private var newsAgain: Task<Void, Never>?

    private var waker: Task<Void, Never>?           // set while he waits for "Hey Jarvis"
    private var called = false                      // by voice, and nothing has been asked yet
    private var away: Set<Away> = [.starting]
    enum Away { case starting, asleep, screenOff, locked, quitting }
    private(set) var otherAppListens = false        // so he doesn't

    private var watching: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    private var everRead = false
    private(set) var voiceTried = false             // his voice has started, or couldn't
    private var problem: SessionsProblem?
    private var keyProblem: String?, microphoneProblem: String?, voiceProblem: String?

    private static let hearingLimit = Duration.seconds(30)

    init(_ parts: Parts) {
        self.parts = parts
        settings = parts.store.load()
        conversation = Conversation(address: settings.address, greeting: .random(in: 0..<4))
        thinker = parts.makeThinker(settings.address)
        speaker = parts.makeSpeaker(settings.voice)
        parts.sound.muted = settings.muted
    }

    func start() {
        parts.display.onEscape = { [weak self] in self?.escape() }
        parts.display.onStop = { [weak self] in self?.on(.yourTurn) }
        parts.display.onClick = { [weak self] in self?.clicked(approve: $0, id: $1) }
        if let worker = parts.worker { Task { [weak self] in for await event in worker.events { self?.worked(event) } } }
        renewKey()
        look()
        prepareVoice()
        set(.starting, false)
    }

    /// What the menu tells the owner is wrong.
    var notices: [String] {
        let sessionsProblem: String? = switch problem {
        case .claudeMissing: "Claude Code isn't installed where I look for it"
        case .unreadable: "I can't read your sessions just now"
        case nil: nil
        }
        return [keyProblem, microphoneProblem, sessionsProblem, voiceProblem, geminiProblem].compactMap { $0 }
    }

    // MARK: Settings

    func change(_ edit: (inout Settings) -> Void) {
        var new = settings
        edit(&new)
        if new.key != settings.key, !use(new.key) { new.key = settings.key }
        guard new != settings else { return }
        let old = settings
        settings = new
        parts.store.save(new)
        if new.muted != old.muted { parts.sound.muted = new.muted }
        if new.voice != old.voice {
            speaker = parts.makeSpeaker(new.voice)
            prepareVoice()
        }
        if new.address != old.address {
            conversation.address = new.address
            thinker = parts.makeThinker(new.address)
        }
        waitToBeCalled()
    }

    private func prepareVoice() {
        let (speaker, voice) = (speaker, settings.voice)
        Task {
            var problem: String?
            do { try await speaker.prepare() } catch { problem = "His own voice can't start, so Apple's Daniel speaks" }
            if voice == settings.voice { voiceProblem = problem; voiceTried = true }
        }
    }

    // MARK: The talk key, sleep and quitting

    private func use(_ choice: KeyChoice) -> Bool {
        do {
            try talkKey?.use(choice)
            keyProblem = nil
            return true
        } catch {
            keyProblem = "\(TalkKeys.name(choice)) can't be used. Another app may have it. Pick another talk key"
            return false
        }
    }

    private func renewKey() {
        talkKey?.down = nil
        talkKey = nil                   // given back before it is asked for again
        let key = parts.makeKey()
        key.down = { [weak self] in self?.keyDown() }
        talkKey = key
        _ = use(settings.key)
    }

    /// One tap calls him, the next sends him away.
    func keyDown() {
        readSessions()
        guard let first = pending.first else { return on(.tap) }
        if !conversation.open { present(first, byHand: true) }
        else if case .high = first.request.risk, asking == first.request.id, hand != first.request.id { hand = first.request.id; on(.byHand) }
        else if conversation.open { escape() } else { on(.tap) }
    }

    func escape() {
        parts.display.vanish()
        let untold = task.map { conversation.takeNews(about: $0.id) } ?? []
        on(.escape)
        // Sent away he is silent, but how the task ended must not get lost.
        if let last = untold.last { parts.display.announce(last.say) }
    }

    /// Space: the owner has finished, or has heard enough.
    func yourTurn() { on(.yourTurn) }

    func goToSleep() {
        away.insert(.asleep)
        escape()
        parts.sound.reset()
        watching?.cancel()
        watching = nil
    }

    func wakeUp() {
        parts.sound.reset()
        renewKey()                      // the old one may have missed the key coming up
        look()
        set(.asleep, false)
    }

    // MARK: Hey Jarvis

    /// With the screen off or locked nobody could see him, so the microphone is closed too.
    func set(_ reason: Away, _ on: Bool) {
        if on { away.insert(reason) } else { away.remove(reason) }
        waitToBeCalled()
        if everRead { tellNews() }
        if away.isEmpty { back() }
    }

    /// Starts or stops waiting, whichever fits now.
    private func waitToBeCalled() {
        guard let source = parts.waker else { return }
        let wanted = settings.wake && away.isEmpty && conversation.mode == .idle
        guard wanted != (waker != nil) else { return }
        guard wanted else {
            stopWaiting()
            earJobs.add { await source.stop() }
            return
        }
        // In the same line as the ears: only one of them may have the microphone.
        waker = Task { [weak self] in
            var events: AsyncStream<Waker.Event>?
            await self?.earJobs.add { if !Task.isCancelled { events = await source.listen() } }.value
            guard let events else { return }
            for await event in events {
                guard let self, !Task.isCancelled else { return }
                waited(event)
            }
        }
    }

    private func stopWaiting() {
        waker?.cancel()
        waker = nil
        otherAppListens = false
    }

    private func waited(_ event: Waker.Event) {
        switch event {
        case .paused: otherAppListens = true
        case .listening:
            otherAppListens = false
            microphoneProblem = nil
        case .failed(let error):
            if let error { microphoneProblem = Self.notice(error) }
        case .called, .asked:
            stopWaiting()
            readSessions()
            if event == .called, let first = pending.first { return present(first) }
            called = true
            on(.called(talking: event == .asked))
        }
    }

    private static func notice(_ error: MicrophoneError) -> String {
        switch error {
        case .denied: "The microphone is off for Jarvis. Turn it on in System Settings, Privacy & Security"
        case .noInput: "No microphone is connected"
        }
    }

    /// Closes the microphone and ends Claude. The voice program ends with the app.
    func shutDown() async {
        away.insert(.quitting)
        escape()
        watching?.cancel()
        talkKey = nil
        await parts.worker?.shutDown()
        let done = [earJobs.add {}, claudeJobs.add {}]
        for job in done { await job.value }
    }

    // MARK: Sessions

    private func look() {
        readSessions()
        watching?.cancel()
        watching = Task { [weak self, source = parts.sessions] in
            for await list in await source.updates() {
                if Task.isCancelled { return }
                self?.saw(list)
            }
        }
    }

    // The watcher keeps quiet about failures, so this is also how they are noticed.
    private func readSessions() {
        guard reading == nil else { return }
        reading = Task {
            do { saw(try await parts.sessions.read(now: Date())) }
            catch { problem = error as? SessionsProblem ?? .unreadable }
            reading = nil
        }
    }

    private func saw(_ list: [SessionFact]) {
        problem = nil
        everRead = true
        listed = list
        merge()
        tellNews()
    }

    /// The task sits among the sessions. Claude's own list may hold it too.
    private func merge() {
        let all = listed.filter { $0.id != task?.id } + [task].compactMap { $0 }
        guard all != sessions else { return }
        sessions = all
        parts.display.send(.sessions(all))
    }

    // MARK: News

    /// While the owner is away nothing is compared, so on return he hears what changed meanwhile.
    private func tellNews() {
        guard away.isEmpty else { return }
        let new = announcer.news(sessions.filter { $0.id != task?.id }, now: parts.now())
        if announcer.isWaiting, newsAgain == nil {
            newsAgain = Task { [weak self, askAgain = parts.askAgain] in
                try? await Task.sleep(for: askAgain)
                self?.newsAgain = nil
                self?.tellNews()
            }
        }
        guard let new, settings.news else { return }
        if !conversation.open, parts.ownerIsHeard() || isNight {
            lastSession = new.about ?? lastSession
            parts.display.announce(new.say)
        } else {
            news = news.suffix(4) + [new.say]
            on(.news(new))
        }
    }

    private var isNight: Bool {
        let hour = Calendar.current.component(.hour, from: parts.now())
        return hour >= 22 || hour < 8
    }

    // MARK: Events in, effects out

    private func on(_ event: Conversation.Event) {
        events.append(event)
        guard !carryingOut else { return }      // an effect caused this event; finish that one's effects first
        carryingOut = true
        while !events.isEmpty {
            let event = events.removeFirst()
            if case .quiet = event { quietly = true } else { quietly = false }
            for effect in conversation.on(event, now: Date()) { carryOut(effect) }
        }
        carryingOut = false
        if conversation.mode == .idle { called = false; asksToForget = false; asking = nil; hand = nil; offer = nil; cameToAsk = false }
        waitToBeCalled()
    }

    private func carryOut(_ effect: Conversation.Effect) {
        switch effect {
        case .appear:
            parts.display.appear()
            parts.display.send(.sessions(sessions))
            parts.display.send(.thinking(claude: false))
        case .leave:
            if quietly, let id = onScreen?.id, pending.contains(where: { $0.request.id == id }) { break }     // it stays until it is decided
            onScreen = nil
            parts.display.vanish()
        case .openMicrophone: openMicrophone()
        case .closeMicrophone: closeMicrophone()
        case .dropRecording:
            recording = nil
            stopWaiting()               // started again below if he still should
            earJobs.add { [ears = parts.ears, waker = parts.waker] in
                await ears.cancel()
                await waker?.stop()
            }
        case .hush:
            next = nil
            parts.sound.stop()
        case .warmUpClaude:
            warmUp(nil)
        case .cancelThinking:
            thinking?.cancel()
            thinking = nil
            claudeJobs.add { [unowned self] in await thinker.cancel() }
        case .think(let text, let turn):
            called = false
            thinking = Task { await think(text, turn: turn) }
        case .makeVoice(let reply, let turn):
            Task { [speaker] in
                do { on(.voice(try await speaker.speak(reply.say), turn: turn)) }
                catch { on(.voiceFailed(turn: turn)) }
            }
        case .play(let spoken, let turn):
            play(spoken, turn: turn)
        case .show(.speaking(let reply, _, _)):
            next = reply                // sent when the sound starts
        case .show(.listening):
            parts.display.appear()
            parts.display.send(.sessions(sessions))
            parts.display.send(.listening)
        case .show(let message):
            parts.display.send(message)
        }
    }

    // MARK: Hearing

    private func openMicrophone() {
        let mine = Recording()
        recording = mine
        readSessions()
        waitForWords(mine)
        // One job at a time: "finish" may never overtake "listen", or the microphone would stay open.
        earJobs.add { [weak self, ears = parts.ears] in
            guard let self, recording === mine else { return }
            do {
                let stream = try await ears.listen()
                Task { await self.follow(stream, mine) }
            } catch {
                hearingFailed(error, mine)
            }
        }
    }

    private func follow(_ stream: AsyncThrowingStream<Heard, Error>, _ mine: Recording) async {
        do {
            for try await heard in stream {
                guard recording === mine else { return }
                switch heard {
                case .level(let value):
                    if conversation.mode == .listening { parts.display.send(.level(value)) }
                case .partial(let raw):
                    let text = withoutHisName(raw)
                    let words = Self.words(text)
                    mine.text = text
                    // The recogniser may only have added a comma. That is no new word.
                    if conversation.mode == .listening, words != mine.said {
                        mine.said = words
                        mine.lastWord = .now
                        waitForWords(mine)
                    }
                    // Again without a new word: a question mark may have come.
                    if conversation.mode == .listening { handOver(text, mine) }
                    if !text.isEmpty { on(.partial(text)) }
                    warmUpProject(for: text, mine)
                    keepWarm(mine)
                case .final(let text):
                    mine.done = true
                    microphoneProblem = nil
                    on(.heard(withoutHisName(text)))
                }
            }
            if recording === mine, !mine.done { on(.hearingFailed) }
        } catch {
            hearingFailed(error, mine)
        }
    }

    private func hearingFailed(_ error: Error, _ mine: Recording) {
        guard recording === mine else { return }
        mine.done = true
        on(.hearingFailed)
        guard let error = error as? MicrophoneError else { return }
        // Said after "I can't hear you".
        microphoneProblem = Self.notice(error)
        let why = switch error {
        case .denied: "I may not use the microphone. You can allow it in System Settings, under Privacy and Security."
        case .noInput: "I can't find a microphone."
        }
        on(.news(Reply(say: why, panel: .none, usedClaude: false)))
    }

    /// When he was called, others may have been talking just before.
    private func withoutHisName(_ text: String) -> String { (called ? WakeWord.rest(of: text) : nil) ?? WakeWord.without(text) }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// How long it must be quiet after these words before it is his turn. Nil when they don't hand over.
    private func pause(after text: String) -> Duration? {
        if HandOver.isDone(text) || HandOver.isLeaving(text) || conversation.reminded && HandOver.isYes(text) { return parts.pause }
        if conversation.reminded { return nil }
        if let id = asking, let request = pending.first(where: { $0.request.id == id })?.request {
            let answer = Understand.question(text, sessions: sessions, context: TalkContext(lastSession: nil, pending: request))
            if answer == .refuse || says(text, answer, yesTo: request) { return parts.pause }
            if answer == .approve { return parts.simplePause }          // "approve" may go on: "approve delete"
        }
        if parts.worker != nil {
            if TaskOrder.find(text) != nil { return parts.simplePause }
            if case .which? = offer, Understand.project(in: text, sessions: sessions) != nil { return parts.simplePause }
            if offer != nil, isAnswer(text) != nil { return parts.pause }
        }
        if asksToForget, Order.isYes(text) != nil { return parts.pause }
        if parts.notes != nil, let order = Order.find(text) {
            switch order {
            case .recall, .aboutOwner, .forgetLast: return parts.simplePause
            case .remember, .forget: return parts.questionPause
            // As long as he likes: until "that's all", "go on" or Space.
            case .note: return Order.isDictated(text) ? parts.pause : nil
            }
        }
        switch Understand.question(text, sessions: sessions, context: context) {
        case .overview, .needsMe, .status, .changes: return parts.simplePause
        case .work where parts.worker != nil: return parts.questionPause
        default: return HandOver.isQuestion(text) ? parts.questionPause : nil
        }
    }

    private func handOver(_ text: String, _ mine: Recording) {
        pausing?.cancel()
        guard let pause = pause(after: text) else { return }
        pausing = Task {
            try? await Task.sleep(until: mine.lastWord + pause)
            if !Task.isCancelled, recording === mine, conversation.mode == .listening { on(.yourTurn) }
        }
    }

    private func waitForWords(_ mine: Recording) {
        waiting?.cancel()
        waiting = Task {
            try? await Task.sleep(for: !mine.said.isEmpty && !conversation.reminded ? parts.offer : asking != nil ? parts.decision : called && !conversation.reminded ? parts.falseAlarm : parts.patience)
            if !Task.isCancelled, recording === mine, conversation.mode == .listening {
                if parts.notes != nil, case .note? = Order.find(mine.text) { conversation.offer = "Shall I write that down" } else { conversation.offer = Conversation.usualOffer }
                on(.quiet)
            }
        }
    }

    /// A process started ahead ends itself after 20 seconds, and an idea can take minutes to tell.
    private func keepWarm(_ mine: Recording) {
        guard mine.warmed.duration(to: .now) > .seconds(10) else { return }
        mine.warmed = .now
        warmUp(nil)
        if let folder = mine.folder { warmUp(folder) }
    }

    private func closeMicrophone() {
        pausing?.cancel()
        waiting?.cancel()
        guard let mine = recording else { return }
        readSessions()                  // fresh facts by the time the words are ready
        earJobs.add { [ears = parts.ears] in await ears.finish() }
        // A long silence may have outlived the process that was started ahead.
        warmUp(nil)
        if let folder = mine.folder { warmUp(folder) }
        Task {
            try? await Task.sleep(for: Self.hearingLimit)
            if recording === mine, !mine.done { on(.hearingFailed) }
        }
    }

    // MARK: Thinking

    private func warmUp(_ folder: String?) {
        claudeJobs.add { [unowned self] in await thinker.warmUp(folder: folder) }
    }

    /// Starts Claude in the project's folder while the owner is still talking, as soon as his words so far
    /// are a question for Claude that names it.
    private func warmUpProject(for text: String, _ mine: Recording) {
        guard conversation.mode == .listening || conversation.mode == .thinking,
              case .ask(_, let id?) = Understand.question(text, sessions: sessions, context: context),
              let folder = sessions.first(where: { $0.id == id })?.folder, folder != mine.folder else { return }
        mine.folder = folder
        warmUp(folder)
    }

    private var context: TalkContext { TalkContext(lastSession: lastSession, pending: nil) }

    private func think(_ text: String, turn: Int) async {
        // Without one good reading "nothing is running" would be a guess.
        if !everRead || problem != nil { await reading?.value }
        guard turn == conversation.turn else { return }

        exchanges = Array((exchanges + [Exchange(asked: text, answered: "")]).suffix(10))
        exchangeTurn = turn
        let question = Understand.question(text, sessions: sessions, context: context)
        let style = Style(address: settings.address)

        if await decided(text, turn: turn) { return }
        guard turn == conversation.turn else { return }
        // Whatever this turn brings, what still waits is read out again after it.
        if let first = pending.first, question != .stop { present(first) }

        if let answer = await askNotes(text) {
            geminiLast = false
            guard turn == conversation.turn else { return }
            if exchangeTurn == turn, !exchanges.isEmpty { exchanges[exchanges.count - 1].hidden = answer.hidden }
            asksToForget = answer.asks
            for line in answer.say { on(.reply(Reply(say: line, panel: .none, usedClaude: false), turn: turn, last: false)) }
            return reply("", turn)
        }

        // By name always; by himself only what is no question for him or about a session.
        var mayBeGeneral = false
        if case .ask(_, nil) = question { mayBeGeneral = true }
        let follows = geminiLast
        geminiLast = false
        if let keeper = parts.geminiKey, let general = General.find(text, sessions: sessions, itself: settings.geminiByItself && mayBeGeneral && keeper.isThere, follows: follows) {
            guard keeper.isThere else {
                return reply("I have no key for Gemini yet\(settings.address.map { ", \($0)" } ?? ""). You can add one in my menu.", turn)
            }
            if await askGemini(general, follows: follows, turn: turn) { return }
            guard turn == conversation.turn else { return }
        }
        var about: String?, project: ProjectFact?

        switch question {
        case .work(_, let id):
            geminiLast = false
            return await propose(text, session: id.flatMap { id in sessions.first { $0.id == id } }, turn: turn)
        case .overview, .needsMe:
            if let problem { return reply(cannotSee(problem), turn) }
        case .status(let id):
            about = id
            project = await read(id, atMost: .milliseconds(400))      // a nicety here, so it may not hold him up
        case .changes(let id):
            about = id
            project = await read(id, atMost: .seconds(5))
        case .ask(_, let id):
            about = id
            if let id, let folder = sessions.first(where: { $0.id == id })?.folder { warmUp(folder) }   // while git is read
            if let id { project = await read(id, atMost: .seconds(1)) }
        case .approve, .refuse:
            if !pending.isEmpty { return reply("", turn) }        // read out again, and then it counts
        case .stop:
            break
        }
        guard turn == conversation.turn else { return }

        if let ready = Answer.reply(question, sessions: sessions, project: project, now: Date(), style: style) {
            on(.reply(ready, turn: turn, last: true))
        } else {
            await askClaude(text, about: about, project: project, turn: turn)
        }
    }

    // MARK: Tasks

    private func named(_ text: String, _ end: String = ".") -> String { text + (settings.address.map { ", \($0)" } ?? "") + end }
    private static func line(_ text: String) -> Reply { Reply(say: text, panel: .none, usedClaude: false) }

    /// Reads a waiting step out and listens for the answer. While he is busy with something else, right after that.
    private func present(_ one: (request: ApprovalRequest, saying: String), byHand: Bool = false) {
        shows += 1
        if !conversation.open { cameToAsk = !byHand }
        if byHand { hand = one.request.id } else if hand != one.request.id { hand = nil }
        let end = if case .high = one.request.risk { named(". That one needs your hand") } else { named("", "?") }
        on(.say(Reply(say: one.saying + end, about: task?.id, panel: .approval(one.request), usedClaude: false)))
    }

    /// Comes by himself, unless nobody could see him or another app hears the owner.
    private func comeAndAsk() {
        guard away.isEmpty, let first = pending.first else { return }
        if !conversation.open, parts.ownerIsHeard() || isNight {
            parts.display.announce("\(name(first.request.project)) needs your approval. Press \(TalkKeys.name(settings.key)) to see it.")
        } else {
            present(first)
        }
    }

    private func worked(_ event: WorkEvent) {
        switch event {
        case .asks(let request, let saying):
            pending.append((request, saying))
            setTask { $0.state = .needsYou; $0.since = Date(); $0.waitingFor = "your approval" }
            if pending.count == 1 { comeAndAsk() }
        case .gone(let id, _):
            settle(id)
        case .doing(let what):
            setTask { $0.doing = String(what.prefix(80)) }
        case .long(let minutes):
            if pending.isEmpty, let task { tell("The task in \(name(task.project)) has been running for \(minutes) minutes. Say \"stop the task\" if that's too long.") }
        case .ended(let end):
            for one in pending { settle(one.request.id) }
            setTask {
                $0.state = switch end.how { case .done: .finished; case .failed: .failed; case .stopped, .unanswered: .quiet }
                $0.since = Date()
                if !end.words.isEmpty { $0.lastWords = end.words }
            }
            if let text = ending(end) { tell(text) }
        }
    }

    private func ending(_ end: Ending) -> String? {
        let place = name(task?.project ?? ""), files = end.files == 0 ? "No file changed" : end.files == 1 ? "One file changed" : "\(end.files) files changed"
        let commit = end.committed == true ? ", and there is a new commit" : end.committed == false ? ", nothing committed" : ""
        let claude = end.words.isEmpty ? "" : " Claude says: \(end.words)"
        switch end.how {
        case .done: return "The task in \(place) is done. \(files)\(commit).\(claude)"
        case .failed: return "The task in \(place) broke off. \(files)\(commit).\(claude)"
        case .unanswered: return "I had no answer from you, so the task in \(place) has stopped. Say \"carry on with the task\" when you're back."
        case .stopped: return end.files == 0 ? nil : "\(files) in \(place) before it stopped. Say \"undo the task\" and I'll put \(end.files == 1 ? "it" : "them") back."
        }
    }

    /// News of the task. While the owner is away it waits.
    private func tell(_ text: String) {
        let new = Reply(say: Speech.clean(text, limit: 420), about: task?.id, panel: .none, usedClaude: false)
        if !away.isEmpty { taskNews = taskNews.suffix(3) + [new] }
        else if !conversation.open, parts.ownerIsHeard() || isNight { parts.display.announce(new.say) }
        else { news = news.suffix(4) + [new.say]; on(.news(new)) }
    }

    private func back() {
        let waited = taskNews
        taskNews = []
        for one in waited { tell(one.say) }
        if conversation.mode == .idle || conversation.open, onScreen == nil { comeAndAsk() }
    }

    private func setTask(_ edit: (inout SessionFact) -> Void) {
        guard var fact = task else { return }
        fact.waitingFor = nil
        edit(&fact)
        task = fact
        merge()
    }

    private func name(_ project: String) -> String {
        Answer.spokenName(SessionFact(id: "", folder: "", project: project, title: "", state: .quiet, since: Date()))
    }

    /// The step no longer waits.
    private func settle(_ id: String) {
        guard let at = pending.firstIndex(where: { $0.request.id == id }) else { return }
        pending.remove(at: at)
        on(.unsay(id))
        if asking == id { asking = nil }
        if hand == id { hand = nil }
        if pending.isEmpty { setTask { if $0.state == .needsYou { $0.state = .working; $0.since = Date() } } }
        guard onScreen?.id == id else { return }
        onScreen = nil
        // Nobody else decided it by voice just now, so what is shown is out of date.
        if conversation.mode != .thinking { closeDecided() }
    }

    /// After a decision without words: the next one, or he goes if he came only for this.
    private func closeDecided() {
        let before = shows
        Task {
            try? await Task.sleep(for: parts.seen)          // "You approved this" can be read
            guard before == shows, onScreen == nil else { return }
            if let next = pending.first { present(next) }
            else if conversation.mode == .idle { parts.display.vanish() }
            else if cameToAsk { on(.over) }
            else { on(.settled) }
        }
    }

    /// On the display. Only for what it shows, and not in the moment it changed.
    private func clicked(approve: Bool, id: String) {
        guard let shown = onScreen, shown.id == id, shown.since.duration(to: .now) >= .milliseconds(400) else {
            if let first = pending.first { present(first) }
            return
        }
        if case .start(let request, let folder)? = offer, request.id == id {
            offer = nil
            onScreen = nil
            Task { on(.say(Self.line(approve ? await begin(request, folder) : named("Very well. Nothing was started")))) }
        } else if pending.contains(where: { $0.request.id == id }) {
            decide(id, approve)
        }
    }

    private func decide(_ id: String, _ allow: Bool) {
        Task { [worker = parts.worker] in await worker?.decide(id, allow: allow) }
        settle(id)
    }

    /// A plain yes, or "approve delete" and nothing else for a step that needs more.
    private func says(_ text: String, _ answer: Question, yesTo request: ApprovalRequest) -> Bool {
        guard case .high(let word) = request.risk else { return answer == .approve }
        let said = Self.words(text).filter { !["jarvis", "sir", "please"].contains($0) }.joined(separator: " ")
        return said == "approve \(word)" || said == "approved \(word)"
    }

    private func isAnswer(_ text: String) -> Bool? {
        switch Understand.question(text, sessions: [], context: TalkContext(lastSession: nil, pending: nil)) {
        case .approve: return true
        case .refuse: return false
        default: return HandOver.isYes(text) ? true : Self.words(text).first == "no" ? false : nil
        }
    }

    /// Whether these words were about a task: an answer to what he asked, or an order.
    private func decided(_ text: String, turn: Int) async -> Bool {
        guard let worker = parts.worker else { return false }
        let (asked, byHand, offered, came) = (asking, hand, offer, cameToAsk)
        (asking, hand, offer) = (nil, nil, nil)
        let handed = byHand != nil && byHand == asked

        if let request = pending.first(where: { $0.request.id == asked })?.request {
            let answer = Understand.question(text, sessions: sessions, context: TalkContext(lastSession: nil, pending: request))
            var yes: Bool?
            if answer == .refuse { yes = false } else if says(text, answer, yesTo: request) { yes = true }
            if yes == true, case .high(let word) = request.risk, !handed {
                remind(request, "A voice isn't enough for this one. Click Approve, or press \(TalkKeys.name(settings.key)) and say: approve \(word).", turn)
                return true
            }
            if let yes {
                decide(request.id, yes)
                if let next = pending.first { present(next) } else if came { on(.lastWord) }
                reply(named(yes ? "Very good" : "Refused, and I've told it so"), turn)
                return true
            }
            if answer == .approve, case .high(let word) = request.risk {
                remind(request, "That one needs your hand. Click Approve, or press \(TalkKeys.name(settings.key)) and say: approve \(word).", turn)
                return true
            }
        }

        switch offered {
        case .start(let request, let folder)?:
            guard let yes = isAnswer(text) else { break }
            let said = yes ? await begin(request, folder) : named("Very well. Nothing was started")
            reply(said, turn)
            return true
        case .undo?:
            guard let yes = isAnswer(text) else { break }
            guard yes else { reply(named("Then it stays as it is"), turn); return true }
            reply(await undone(), turn)
            return true
        case .which(let work, let only)?:
            let yes = only == nil ? nil : isAnswer(text)
            if yes == false { reply(named("Very well. Nothing was started"), turn); return true }
            guard let session = Understand.project(in: text, sessions: sessions) ?? (yes == true ? only : nil) else { break }
            await propose(work, session: session, turn: turn)
            return true
        case nil: break
        }

        switch TaskOrder.find(text) {
        case .stop?:
            let busy = await worker.isBusy
            if busy { await worker.stop() }
            reply(named(busy ? "The task has stopped" : "No task is running"), turn)
        case .undo?:
            await offerUndo(turn)
        case .carryOn?:
            do {
                let id = try await worker.carryOn()
                if task?.id == id { setTask { $0.state = .working; $0.since = Date() } }
                reply(named("Carrying on"), turn)
            } catch { reply(why(error), turn) }
        case .status?:
            guard let task, let ready = Answer.reply(.status(session: task.id), sessions: sessions, project: nil, now: Date(), style: Style(address: settings.address)) else {
                reply(named("I've done no task since I started"), turn)
                return true
            }
            if let first = pending.first { present(first); reply("", turn) } else { on(.reply(ready, turn: turn, last: true)) }
        case nil: return false
        }
        return true
    }

    private func remind(_ request: ApprovalRequest, _ text: String, _ turn: Int) {
        on(.say(Reply(say: text, about: task?.id, panel: .approval(request), usedClaude: false)))
        reply("", turn)
    }

    /// Says back what he understood. Nothing starts before the yes.
    private func propose(_ text: String, session: SessionFact?, turn: Int) async {
        guard let worker = parts.worker else { return reply(named("I can't do that yet") + " For now I can only look and tell you what I see.", turn) }
        if await worker.isBusy { return reply(named("One task at a time") + " \(name(task?.project ?? "")) isn't done yet.", turn) }
        guard let session else {
            var names: [String] = [], first: SessionFact?
            for s in listed where !names.contains(name(s.project)) { if await worker.mayWork(in: s.folder) { names.append(name(s.project)); first = first ?? s } }
            if Understand.isTwice(text, sessions: listed) { return reply(named("More than one open project fits that name") + " I can't tell them apart by voice, so I won't guess. Close one of the sessions first.", turn) }
            if names.isEmpty { return reply(named("I need a project with an open Claude session for that, and I see none"), turn) }
            offer = .which(text, only: names.count == 1 && Set(listed.map(\.folder)).count == 1 ? first : nil)
            let list = names.count == 1 ? "Do you mean \(names[0])" : names.count <= 4 ? "Which project: \(names.dropLast().joined(separator: ", ")) or \(names.last!)" : "In which project"
            offered = named(list, "?")
            return reply(named(list, "?"), turn)
        }
        guard await worker.mayWork(in: session.folder) else {
            return reply(named("I don't do tasks there") + " That folder holds your home folder, your notes or my own files.", turn)
        }
        guard turn == conversation.turn else { return }
        let job = Self.job(in: text), other = sessions.contains { $0.folder == session.folder && $0.state == .working && $0.id != task?.id }
        let request = ApprovalRequest(id: "task-\(UUID().uuidString)", folder: session.folder, project: session.project, tool: "Task", exact: job, risk: .normal, asked: Date())
        offer = .start(request, folder: session.folder)
        let said = "In \(name(session.project)): \(Speech.clean(job, limit: 160).trimmingCharacters(in: CharacterSet(charactersIn: ".!? "))). Claude may edit files there, and I'll ask before it runs anything."
            + (other ? " One of your own sessions is working there too." : "") + named(" Shall I start", "?")
        offered = said
        on(.reply(Reply(say: said, about: session.id, panel: .approval(request), usedClaude: false), turn: turn, last: true))
    }

    /// "In kite shop, fix the test" without the first part.
    static func job(in text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = text.range(of: #"^(?i:(please |can you |could you )?(in|on)) [^,.]{2,40}[,.:] +"#, options: .regularExpression), range.upperBound < text.endIndex else { return text }
        return String(text[range.upperBound...])
    }

    private func begin(_ request: ApprovalRequest, _ folder: String) async -> String {
        guard let worker = parts.worker else { return "" }
        do {
            let id = try await worker.start(request.exact, folder: folder, project: request.project)
            task = SessionFact(id: id, folder: folder, project: request.project, title: Speech.clean(request.exact, limit: 60), state: .working, since: Date())
            lastSession = id
            merge()
            return named("On it") + " I'll come to you when it needs you."
        } catch { return why(error) }
    }

    private func why(_ error: Error) -> String {
        switch error as? WorkError {
        case .busy: named("One task at a time") + " The other one isn't done yet."
        case .noClaude: "I can't find Claude Code on this Mac, so I can't start it."
        case .notHere: named("I don't do tasks there")
        case .nothing: named("There's no task to carry on with")
        default: named("I couldn't start it") + " Nothing was changed."
        }
    }

    private func offerUndo(_ turn: Int) async {
        guard let worker = parts.worker else { return }
        if await worker.isBusy { return reply(named("It's still running") + " Say \"stop the task\" first.", turn) }
        guard let project = await worker.canUndo else { return reply(named("There's nothing to undo"), turn) }
        offer = .undo
        let said = "I'll put the files Claude edited in \(name(project)) back as they were before the task." + named(" Shall I", "?")
        offered = said
        reply(said, turn)
    }

    private func undone() async -> String {
        guard let done = await parts.worker?.undo() else { return named("There's nothing to undo") }
        let files = done.back == 1 ? "One file is" : "\(done.back) files are"
        if done.left.isEmpty { return named("\(files) as before") }
        return "\(files) as before. I left \(done.left.prefix(3).map { Speech.clean($0) }.joined(separator: " and ")) alone, as it was changed after the task."
    }

    // For the menu, where a click is the owner's hand.
    var doesTasks: Bool { parts.worker != nil }
    var waitingProject: String? { pending.first.map { name($0.request.project) } }
    var runningTask: String? { task.flatMap { [.working, .needsYou].contains($0.state) ? name($0.project) : nil } }
    func showWaiting() { if let first = pending.first, !conversation.open { present(first, byHand: true) } }
    func stopTask() { Task { [worker = parts.worker] in await worker?.stop() } }

    // MARK: His memory

    /// Nil when this is no matter for the notes.
    private func askNotes(_ text: String) async -> Notebook.Answer? {
        guard let notes = parts.notes else { return nil }
        if asksToForget {
            asksToForget = false
            if let answer = await notes.confirm(text, address: settings.address, now: parts.now()) { return answer }
        }
        guard let order = Order.find(text) else { return nil }
        return await notes.carryOut(order, address: settings.address, now: parts.now())
    }

    var hasNotes: Bool { parts.notes != nil }

    /// The folder, made when it isn't there yet.
    func notesFolder() async -> URL? {
        guard let notes = parts.notes, (try? await notes.prepare()) != nil else { return nil }
        return notes.folder
    }

    // MARK: Gemini

    var hasGeminiKey: Bool { parts.geminiKey?.isThere == true }

    /// Nil takes the key away.
    func setGeminiKey(_ key: String?) {
        geminiKey = nil
        geminiProblem = nil
        geminiTalk = []
        if let key { if parts.geminiKey?.save(key) != true { geminiProblem = "The Keychain didn't take the Gemini key" } }
        else { parts.geminiKey?.remove() }
    }

    /// False when it can't answer, and then Claude does.
    private func askGemini(_ general: General, follows: Bool, turn: Int) async -> Bool {
        if geminiKey == nil { geminiKey = await parts.geminiKey?.read() }
        guard let key = geminiKey else {
            geminiProblem = "I may not read the Gemini key. Ask again and choose Allow"
            return false
        }
        guard turn == conversation.turn else { return true }
        parts.display.send(.thinking(claude: false, gemini: true))
        if !follows { geminiTalk = [] }
        // The stronger one allows few questions a day. After that the light one is still there.
        for strong in general.strong ? [true, false] : [false] {
            var said: [String] = []
            do {
                for try await sentence in parts.makeGemini(key, settings.address).answer(general.question, earlier: geminiTalk, strong: strong) {
                    guard turn == conversation.turn else { return true }
                    said.append(sentence)
                    on(.reply(Reply(say: sentence, panel: .none, usedClaude: false, usedGemini: true), turn: turn, last: false))
                }
            } catch {
                guard turn == conversation.turn else { return true }
                if said.isEmpty {
                    let why = error as? GeminiError
                    geminiProblem = switch why {
                    case .badKey: "Google doesn't accept the Gemini key. Add it again"
                    case .usedUp where !strong: "Today's free Gemini questions may be used up, so Claude answers"
                    default: geminiProblem
                    }
                    if why == .usedUp || why == .unreachable { continue }
                    return false
                }
            }
            guard turn == conversation.turn else { return true }
            if said.isEmpty { continue }
            geminiProblem = nil
            geminiLast = true
            lastSession = nil           // "why is that?" now means this answer, no longer a project
            geminiTalk = Array((geminiTalk + [.init(asked: general.question, answered: said.joined(separator: " "))]).suffix(3))
            reply("", turn)
            return true
        }
        return false
    }

    private func askClaude(_ text: String, about: String?, project: ProjectFact?, turn: Int) async {
        let session = sessions.first { $0.id == about }
        let panel: Panel = session.map { .session($0, project) } ?? .none
        let facts = self.facts(about: about, project: project) + (await parts.notes?.facts(for: text, now: parts.now()) ?? "")
        guard turn == conversation.turn else { return }
        parts.display.send(.thinking(claude: true))

        var stream: AsyncThrowingStream<String, Error>?
        // In the same line as "cancel", so a late cancel can't end this answer, nor this answer a newer turn's process.
        await claudeJobs.add { [unowned self] in
            guard turn == conversation.turn else { return }
            stream = await thinker.answer(text, facts: facts, folder: session?.folder)
        }.value
        guard let stream else { return }
        var said = false
        do {
            for try await sentence in stream {
                said = true
                on(.reply(Reply(say: sentence, about: about, panel: panel, usedClaude: true), turn: turn, last: false))
            }
            if said { reply("", turn) } else { on(.replyFailed(turn: turn)) }
        } catch {
            on(.replyFailed(turn: turn))
        }
    }

    private func reply(_ text: String, _ turn: Int) {
        on(.reply(Reply(say: text, panel: .none, usedClaude: false), turn: turn, last: true))
    }

    private func cannotSee(_ problem: SessionsProblem) -> String {
        switch problem {
        case .claudeMissing: "I can't find Claude Code on this Mac, so I can't see your sessions."
        case .unreadable: "I can't see your sessions just now. Please ask me again in a moment."
        }
    }

    private func read(_ id: String, atMost limit: Duration) async -> ProjectFact? {
        guard let folder = sessions.first(where: { $0.id == id })?.folder else { return nil }
        return await withTaskGroup(of: ProjectFact?.self) { [projects = parts.projects] group in
            group.addTask { (try? await projects.read(folder: folder)) ?? nil }
            group.addTask { try? await Task.sleep(for: limit); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func facts(about: String?, project: ProjectFact?) -> String {
        var text = problem == nil
            ? FactSheet.text(sessions: sessions, project: project, about: about, now: Date())
            : "The sessions can't be read just now, so nothing is known about them."
        let earlier = exchanges.dropLast().filter { !$0.answered.isEmpty && !$0.hidden }
        if !earlier.isEmpty {
            text += "\n\nEarlier in this conversation:"
            for e in earlier { text += "\n- Asked \(Self.quoted(e.asked)), you said \(Self.quoted(e.answered))" }
        }
        return text
    }

    private static func quoted(_ text: String) -> String {
        "\"" + text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(1500)
            .replacingOccurrences(of: "\"", with: "'") + "\""
    }

    // MARK: Speaking

    private func play(_ spoken: Spoken, turn: Int) {
        guard let reply = next else { return }
        next = nil
        parts.sound.play(spoken) { [weak self] loudness in
            guard let self, turn == conversation.turn else { return }
            if let about = reply.about { lastSession = about }
            if exchangeTurn == turn, !exchanges.isEmpty {
                let before = exchanges[exchanges.count - 1].answered
                exchanges[exchanges.count - 1].answered = before.isEmpty ? reply.say : before + " " + reply.say
            }
            if !conversation.open, news.contains(reply.say) { return parts.display.announce(reply.say) }
            // A yes counts only for the last thing he said.
            (onScreen, asking) = (nil, nil)
            if offer != nil, reply.say != offered { offer = nil }
            if case .approval(let request) = reply.panel {
                onScreen = (request.id, .now)
                if pending.contains(where: { $0.request.id == request.id }) { asking = request.id }
            }
            parts.display.appear()
            parts.display.send(.speaking(reply, spoken, loudness: loudness))
        } ended: { [weak self] in
            self?.on(.finishedSpeaking(turn: turn))
        }
    }
}
