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

/// Which Claude: the small quick one, the best one, or the one that sorts the question first and answers only a hard one.
enum Mind: Sendable, CaseIterable { case quick, deep, judge }

protocol Thinker: Sendable {
    func warmUp(folder: String?, _ mind: Mind) async
    func cancel(_ mind: Mind?) async        // nil: all of them
    func answer(_ question: String, facts: String, folder: String?, _ mind: Mind) async -> AsyncThrowingStream<String, Error>
}

/// The free models, for general questions only.
protocol FreeThinker: Sendable {
    func answer(_ question: String, earlier: [Deep.Exchange], only: FreeService?, strong: Bool, address: String?, services: [FreeService],
                key: @escaping @Sendable (FreeService) async -> String?) -> AsyncThrowingStream<FreePart, Error>
    func states(_ services: [FreeService]) async -> [FreeState]
    func renewed(_ service: FreeService) async
}

/// The small model on this Mac.
protocol LocalThinker: Sendable {
    var isThere: Bool { get }
    func answer(_ question: String, address: String?) -> AsyncThrowingStream<String, Error>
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

/// Jobs of several steps that change nothing. The owner approves the whole plan.
protocol Researching: Sendable {
    var events: AsyncStream<FlowEvent> { get }
    var folder: URL { get }
    func plan(_ said: String, project: (name: String, folder: String)?) async throws -> FlowPlan
    func start(_ plan: FlowPlan, explain: (@Sendable (String) async -> String?)?) async throws
    func stop() async
    var isBusy: Bool { get async }
}

/// Plays music in another app, with a fixed list of orders.
protocol Playing: Sendable {
    var card: MusicCard { get }
    func known(_ wanted: String) async -> Song?
    func find(_ wanted: String) async throws -> [Song]
    func forgetLast() async -> Bool
    func asksFirst() async -> Bool
    func play(_ song: Song, for wanted: String) async throws -> Song
    func open() async throws
    func resume() async throws -> Song?
    func pause() async throws
    func skip(back: Bool) async throws -> Song?
    func playing() async throws -> Song?
    func volume(_ change: @Sendable (Int) -> Int) async throws
    func soften() async
    func restore() async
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
    var makeThinker: (_ address: String?, _ judge: Settings.Judge) -> any Thinker
    var makeSpeaker: (_ voice: String) -> any Speaker
    var keys: [FreeService: any KeyKeeper] = [:]
    var free: (any FreeThinker)?
    var local: (any LocalThinker)?
    var online: () -> Bool = { true }
    var notes: Notebook?                    // his memory; without it he has none
    var worker: (any Working)?              // tasks; without it he only looks
    var researcher: (any Researching)?      // workflows
    var music: (any Playing)?               // without it he plays nothing
    var open: (URL) -> Void = { _ in }      // shows a finished page
    var ownerIsHeard: () -> Bool = { false }            // a call or dictation in another app: no moment to speak
    var now: () -> Date = { Date() }
    var askAgain = Duration.seconds(5)      // while a session has only just begun to wait
    var pause = Duration.seconds(1)         // quiet after "go on" before he answers
    var simplePause = Duration.milliseconds(1500)       // quiet after an order he carries out by himself, or "approve"
    var sentencePause = Duration.milliseconds(1200)     // quiet after any other sentence that sounds finished. Words arrive up to a second late, so it is longer for the owner
    var notePause = Duration.seconds(3)                 // quiet after something to remember, which may not be finished
    var offer = Duration.seconds(8)         // quiet in the middle of an idea before he asks whether to answer
    var patience = Duration.seconds(60)     // quiet before he leaves
    var decision = Duration.seconds(20)     // quiet after he has asked for an approval; the request stays on the display
    var seen = Duration.milliseconds(700)   // how long a decision by click stays on the display
    var verdict = Duration.seconds(4)       // for the judge's first sentence; then the quick Claude answers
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
    private final class Recording { var said: [String] = []; var text = ""; var lastWord = ContinuousClock.now; var done = false; var folder: String?; var warmed = ContinuousClock.now; var handed: String?; var called = false }
    private var recording: Recording?
    private var aloud = false                       // "Let me think out loud": until "go on"
    /// How things stood before he began to think with the microphone still open.
    private struct Before {
        var asking, hand: String?, offer: Offer?, offered: String?, offerTurn: Int?, exchanges: [Exchange], exchangeTurn: Int?
        var lastSession: String?, freeTalk: [Deep.Exchange], freeLast, asksToForget, aloud: Bool
    }
    private var before: Before?
    private var pausing: Task<Void, Never>?, waiting: Task<Void, Never>?
    private var thinking: Task<Void, Never>?
    private var next: Reply?                        // what the coming `play` says
    private var exchangeTurn: Int?                  // the turn the newest exchange belongs to
    private var lastSession: String?
    private(set) var workMode = false               // the slim strip; until he is told otherwise or starts again

    private var freeKeys: [FreeService: String] = [:]       // each read when it is first needed
    private var freeTalk: [Deep.Exchange] = []           // the last three that went to a free model; all of it that the next one is told again
    private var freeLast = false                    // the last answer came from there
    private var keyProblems: Set<FreeService> = []  // macOS wouldn't hand it over
    private var toldNoneLeft = false                // "The free models are done for today" is said once
    private var claudeUsedUp = false
    private var answersBy: [String: Int] = [:]      // since he started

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
    private enum Offer { case start(ApprovalRequest, folder: String), which(String, only: SessionFact?), undo, flow(ApprovalRequest, FlowPlan, free: String?), page(URL), free(String), songs([Song], wanted: String) }
    private var offer: Offer? { didSet { if offer == nil { offered = nil } } }
    private var offered: String?                    // the words that made the offer. Any others end it
    private var offerTurn: Int?                     // it is still to be said in this turn, after other sentences
    private var quietly = false                     // the owner said nothing, so what waits stays on the display
    private var taskNews: [Reply] = []              // for when the owner is back

    // A workflow. On the display it is one of the sessions, but no question for Claude is ever about it.
    private var flow: SessionFact?
    private var flowStarts = false                  // after the yes, while macOS may still ask for a key
    private var flowStopped = false                 // and the owner has changed their mind meanwhile
    private var lastPage: URL?
    private var shown: [SessionFact] { sessions + [flow].compactMap { $0 } }

    // Music. Its orders and the change of its volume go one after the other.
    private let musicJobs = Line()
    private var soft = false                        // it is, while anybody talks
    private var finding: String?                    // what he does meanwhile, for the display after he has said "One moment"
    private var quips = Int.random(in: 0..<4)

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
        thinker = parts.makeThinker(settings.address, settings.judge)
        speaker = parts.makeSpeaker(settings.voice)
        parts.sound.muted = settings.muted
    }

    func start() {
        parts.display.onEscape = { [weak self] in self?.escape() }
        parts.display.onStop = { [weak self] in self?.on(.yourTurn) }
        parts.display.onClick = { [weak self] in self?.clicked(approve: $0, id: $1) }
        if let worker = parts.worker { Task { [weak self] in for await event in worker.events { self?.worked(event) } } }
        if let researcher = parts.researcher { Task { [weak self] in for await event in researcher.events { self?.flowed(event) } } }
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
        return [keyProblem, microphoneProblem, sessionsProblem, voiceProblem].compactMap { $0 } + keyProblems.sorted { $0.rawValue < $1.rawValue }.map { "I may not read the \($0.name) key. Ask again and choose Allow" }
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
        if new.address != old.address { conversation.address = new.address }
        if new.address != old.address || new.judge != old.judge { thinker = parts.makeThinker(new.address, new.judge) }
        waitToBeCalled()
    }

    func setWorkMode(_ on: Bool) {
        guard on != workMode else { return }
        workMode = on
        parts.display.send(.view(small: on))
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
        await parts.researcher?.stop()
        let done = [earJobs.add {}, claudeJobs.add {}, musicJobs.add {}]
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
        parts.display.send(.sessions(shown))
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
        if let music = parts.music, soft != (conversation.mode != .idle) {
            soft.toggle()
            musicJobs.add { [soft] in if soft { await music.soften() } else { await music.restore() } }
        }
        if conversation.mode == .idle { called = false; asksToForget = false; aloud = false; asking = nil; hand = nil; offer = nil; cameToAsk = false }
        waitToBeCalled()
    }

    private func carryOut(_ effect: Conversation.Effect) {
        switch effect {
        case .appear:
            parts.display.appear()
            parts.display.send(.sessions(shown))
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
            claudeJobs.add { [unowned self] in await thinker.cancel(nil) }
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
            parts.display.send(.sessions(shown))
            parts.display.send(.listening)
        case .show(let message):
            parts.display.send(message)
        }
    }

    // MARK: Hearing

    private func openMicrophone() {
        let mine = Recording()
        mine.called = called            // he may begin to think and forget it, while this recording goes on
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
                    let text = withoutHisName(raw, mine)
                    let words = Self.words(text)
                    mine.text = text
                    if conversation.overhears { wentOn(text, mine); continue }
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
                    on(.heard(withoutHisName(text, mine)))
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
    private func withoutHisName(_ text: String, _ mine: Recording) -> String { (mine.called ? WakeWord.rest(of: text) : nil) ?? WakeWord.without(text) }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private enum Pause { case close(Duration), listenOn(Duration), wait }

    /// How long it must be quiet after these words before it is his turn. `close` for what counts at once, such as a yes or a note:
    /// then the microphone closes. After anything else he listens on until he speaks. `wait` when the words don't hand over.
    private func pause(after text: String) -> Pause {
        if HandOver.isDone(text) || HandOver.isLeaving(text) || conversation.reminded && HandOver.isYes(text) { return .close(parts.pause) }
        if thinksAloud(text) { return HandOver.thinksAloud(text).alone && !aloud ? .listenOn(parts.sentencePause) : .wait }
        if conversation.reminded, ["no", "not", "wait", "nope"].contains(Self.words(text).first ?? "") { return .wait }
        if let id = asking, let request = pending.first(where: { $0.request.id == id })?.request {
            let answer = Understand.question(text, sessions: sessions, context: TalkContext(lastSession: nil, pending: request))
            if answer == .refuse || says(text, answer, yesTo: request) { return .close(parts.pause) }
            if answer == .approve { return .close(parts.simplePause) }          // "approve" may go on: "approve delete"
        }
        if let card = parts.music?.card {
            if case .songs(let songs, _)? = offer, MusicOrder.choice(text, of: songs) != nil || isAnswer(text) == false { return .close(parts.pause) }
            switch MusicOrder.find(text, names: [card.name] + card.heard) {
            case .play?: return .listenOn(HandOver.isUnfinished(text) ? parts.notePause : parts.sentencePause)     // a title may end anyhow
            case .open?: return .listenOn(parts.sentencePause)      // "and play ..."
            case .some: return .close(parts.simplePause)
            case nil: break
            }
        }
        if parts.worker != nil {
            if TaskOrder.find(text) != nil { return .close(parts.simplePause) }
            if case .which? = offer, Understand.project(in: text, sessions: sessions) != nil { return .close(parts.simplePause) }
            if offer != nil, isAnswer(text) != nil { return .close(parts.pause) }
        }
        if parts.researcher != nil, let order = FlowOrder.find(text) {
            if case .start = order { return HandOver.isUnfinished(text) ? .wait : .listenOn(parts.sentencePause) }
            return .close(parts.simplePause)
        }
        if asksToForget, Order.isYes(text) != nil { return .close(parts.pause) }
        if parts.notes != nil, let order = Order.find(text) {
            switch order {
            case .recall, .aboutOwner, .forgetLast: return .close(parts.simplePause)
            case .remember, .forget: return .close(parts.notePause)
            // As long as he likes: until "that's all", "go on" or Space.
            case .note: return Order.isDictated(text) ? .close(parts.pause) : .wait
            }
        }
        if case .workMode = Understand.question(text, sessions: sessions, context: context) { return .close(parts.simplePause) }
        return HandOver.isUnfinished(text) ? .wait : .listenOn(parts.sentencePause)
    }

    /// He asked for patience, now or in the turn before.
    private func thinksAloud(_ text: String) -> Bool { aloud || HandOver.thinksAloud(text).yes || HandOver.thinksAloud(conversation.said).yes }

    private func handOver(_ text: String, _ mine: Recording) {
        pausing?.cancel()
        let (pause, closes): (Duration, Bool)
        switch self.pause(after: text) {
        case .wait: return
        case .close(let time): (pause, closes) = (time, true)
        case .listenOn(let time): (pause, closes) = (time, false)
        }
        pausing = Task {
            try? await Task.sleep(until: mine.lastWord + pause)
            guard !Task.isCancelled, recording === mine, conversation.mode == .listening else { return }
            if closes { return on(.yourTurn) }
            readSessions()
            before = Before(asking: asking, hand: hand, offer: offer, offered: offered, offerTurn: offerTurn, exchanges: exchanges, exchangeTurn: exchangeTurn,
                            lastSession: lastSession, freeTalk: freeTalk, freeLast: freeLast, asksToForget: asksToForget, aloud: aloud)
            mine.handed = text
            on(.paused(text))
        }
    }

    /// He had begun to think, and the owner says more: as if he had never begun.
    private func wentOn(_ text: String, _ mine: Recording) {
        // "Go on" said a little late adds nothing, and neither does a word heard differently.
        guard let handed = mine.handed, Self.words(HandOver.question(in: text)).count > Self.words(HandOver.question(in: handed)).count else { return }
        mine.handed = nil
        if let was = before {
            (asking, hand, offer, offered, offerTurn) = (was.asking, was.hand, was.offer, was.offered, was.offerTurn)
            (exchanges, exchangeTurn, lastSession) = (was.exchanges, was.exchangeTurn, was.lastSession)
            (freeTalk, freeLast, asksToForget, aloud) = (was.freeTalk, was.freeLast, was.asksToForget, was.aloud)
        }
        mine.said = Self.words(text)
        mine.lastWord = .now
        on(.wentOn(text))
        waitForWords(mine)
        handOver(text, mine)
    }

    private func waitForWords(_ mine: Recording) {
        waiting?.cancel()
        waiting = Task {
            try? await Task.sleep(for: !mine.said.isEmpty && !conversation.reminded ? parts.offer : asking != nil || offersPage ? parts.decision : called && !conversation.reminded ? parts.falseAlarm : parts.patience)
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
        claudeJobs.add { [unowned self] in
            if folder == nil, settings.judge != .rules { await thinker.warmUp(folder: nil, .judge) }
            await thinker.warmUp(folder: folder, .quick)
        }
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

        aloud = HandOver.thinksAloud(text).alone
        if aloud { return reply(named("Of course") + " Say go on when you're done.", turn) }
        var songs: (list: [Song], wanted: String)?
        if case .songs(let list, let wanted)? = offer { songs = (list, wanted) }
        if await decided(text, turn: turn) { return }
        guard turn == conversation.turn else { return }
        if await music(text, choosing: songs, turn: turn) { return }
        guard turn == conversation.turn else { return }
        if await workflow(text, turn: turn) { return }
        guard turn == conversation.turn else { return }
        // Whatever this turn brings, what still waits is read out again after it.
        if let first = pending.first, question != .stop { present(first) }

        if let answer = await askNotes(text) {
            freeLast = false
            guard turn == conversation.turn else { return }
            if exchangeTurn == turn, !exchanges.isEmpty { exchanges[exchanges.count - 1].hidden = answer.hidden }
            asksToForget = answer.asks
            for line in answer.say { on(.reply(Reply(say: line, panel: .none, usedClaude: false), turn: turn, last: false)) }
            return reply("", turn)
        }

        let followsFree = freeLast
        freeLast = false
        let named = General.named(text)
        if let named, let service = FreeService(rawValue: named.who.rawValue) {
            guard parts.keys[service]?.isThere == true else {
                return reply("I have no key for \(service.name) yet\(settings.address.map { ", \($0)" } ?? ""). You can add one in my menu.", turn)
            }
            if await askFree(named.question, follows: followsFree, only: service, strong: named.strong, turn: turn) { return }
            guard turn == conversation.turn else { return }
            return await askClaude(named.question, about: nil, project: nil, .quick, turn: turn)
        }
        var about: String?, project: ProjectFact?

        switch question {
        case .work(_, let id):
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
            return await route(text, about: id, named: named, followsFree: followsFree, turn: turn)
        case .approve, .refuse:
            if !pending.isEmpty { return reply("", turn) }        // read out again, and then it counts
        case .workMode(let on):
            setWorkMode(on)
        case .stop, .clock:
            break
        }
        guard turn == conversation.turn else { return }

        if let ready = Answer.reply(question, sessions: sessions, project: project, now: parts.now(), style: style) {
            on(.reply(ready, turn: turn, last: true))
        } else {
            await askClaude(text, about: about, project: project, .quick, turn: turn)
        }
    }

    // MARK: Which model

    /// The plain rules first, then the judge. A question goes to a free model only if the rules find nothing of the owner's in it.
    private func route(_ text: String, about: String?, named: General?, followsFree: Bool, turn: Int) async {
        // "Think harder" and "Ask Claude" mean the best one, and the first may mean the last question.
        let harder = General.harder(text)
        if named?.who == .claude || harder != nil {
            var (question, about) = (named?.question ?? harder ?? text, about)
            if question.isEmpty {
                guard let last = exchanges.dropLast().last(where: { !$0.asked.isEmpty && General.harder($0.asked) == nil }) else { return await askClaude(text, about: about, project: nil, .deep, turn: turn) }
                (question, about) = (last.asked, about ?? lastSession)
            }
            return await askClaude(question, about: about, project: await facts(for: about), .deep, turn: turn)
        }

        let general = about == nil && General.isGeneral(text, sessions: sessions, follows: followsFree)
        if about == nil, General.isSimple(text, sessions: sessions) || general && followsFree {
            if await askFree(text, follows: followsFree, turn: turn) { return }
            guard turn == conversation.turn else { return }
            return await askClaude(text, about: nil, project: nil, .quick, general: true, turn: turn)
        }
        guard settings.judge != .rules, parts.online() else {
            return await askClaude(text, about: about, project: await facts(for: about), .quick, general: general, turn: turn)
        }

        parts.display.send(.thinking(claude: true))
        // While Claude judges, the project is read, and the best Claude starts in case it is needed.
        let folder = sessions.first { $0.id == about }?.folder
        if folder != nil { warmUp(folder) }
        claudeJobs.add { [unowned self] in if turn == conversation.turn { await thinker.warmUp(folder: folder, .deep) } }
        async let reading = facts(for: about)
        let judged = await judge(text, about: about, turn: turn)
        let project = await reading
        guard turn == conversation.turn else { return }
        switch judged {
        case .answered:
            return
        case .usedUp(let back):
            return await withoutClaude(text, about: about, general: general, usedUp: true, back: back, turn: turn)
        case .verdict(.simple) where general:
            if await askFree(text, follows: false, turn: turn) { return }
            guard turn == conversation.turn else { return }
        case .verdict(.live) where about == nil:
            if await proposeFlow("Look this up on the web: \(text)", turn, lead: self.named("That changes too often for my memory") + " I can look it up.") { return }
            guard turn == conversation.turn else { return }
        case .verdict(.steps):
            if await proposeFlow(text, turn, lead: self.named("That's a job of several steps")) { return }
            guard turn == conversation.turn else { return }
        case .verdict(.deep), .hard:
            return await askClaude(text, about: about, project: project, .deep, turn: turn)
        case .verdict, .nothing:
            break
        }
        await askClaude(text, about: about, project: project, .quick, general: general, turn: turn)
    }

    private func facts(for id: String?) async -> ProjectFact? {
        guard let id else { return nil }
        return await read(id, atMost: .seconds(1))
    }

    private enum Judged { case verdict(Verdict), answered, hard, usedUp(Date?), nothing }

    /// One word, or for a hard question about the world the answer itself, which is spoken as it comes.
    private func judge(_ text: String, about: String?, turn: Int) async -> Judged {
        var told = "Projects: " + (Set(sessions.map { $0.project.replacingOccurrences(of: "[-_]", with: " ", options: .regularExpression) }).sorted().prefix(30).joined(separator: ", "))
        if let last = exchanges.dropLast().last, !last.hidden, !last.answered.isEmpty { told += "\nJust before they asked \(Self.quoted(last.asked)), and you said \(Self.quoted(last.answered))" }
        var stream: AsyncThrowingStream<String, Error>?
        await claudeJobs.add { [unowned self] in
            guard turn == conversation.turn else { return }
            stream = await thinker.answer(text, facts: told, folder: nil, .judge)
        }.value
        guard let stream else { return .nothing }
        var began = false
        let late = Task { [thinker, limit = parts.verdict] in
            try? await Task.sleep(for: limit)
            if !Task.isCancelled { await thinker.cancel(.judge) }
        }
        defer { late.cancel() }
        do {
            for try await sentence in stream {
                late.cancel()
                guard turn == conversation.turn else { return .nothing }
                if !began, let verdict = Verdict(sentence) { return .verdict(verdict) }
                // It didn't read the project, so this answer is worth nothing.
                if about != nil { return .hard }
                if !began { parts.display.send(.thinking(claude: true, by: settings.judge.name)) }
                began = true
                on(.reply(Reply(say: sentence, panel: .none, usedClaude: true, by: settings.judge.name), turn: turn, last: false))
            }
        } catch {
            guard turn == conversation.turn else { return .nothing }
            if !began { if case .usedUp(let back)? = error as? DeepError { return .usedUp(back) }; return .nothing }
        }
        guard began else { return .nothing }
        claudeUsedUp = false
        lastSession = nil
        count(settings.judge.name)
        reply("", turn)
        return .answered
    }

    private func count(_ name: String) { answersBy[name, default: 0] += 1 }

    /// Claude has nothing left, or can't be reached.
    private func withoutClaude(_ text: String, about: String?, general: Bool, usedUp: Bool, back: Date?, turn: Int) async {
        claudeUsedUp = usedUp
        let when = back.map { " It's back \(Self.when($0, now: parts.now()))." } ?? ""
        if about == nil, usedUp, !general, await freeIsReady() {
            (offer, offerTurn) = (.free(text), turn)
            let said = self.named("Claude is used up") + when + " Shall I ask a free model? It would see only this question."
            offered = said
            return reply(said, turn)
        }
        if general {
            if parts.online(), await askFree(text, follows: false, turn: turn) { return }
            guard turn == conversation.turn else { return }
            if await askLocal(text, turn: turn) { return }
            guard turn == conversation.turn else { return }
        }
        if usedUp { return reply(self.named("Claude is used up") + when + (about == nil ? "" : " I don't send your projects to anyone else."), turn) }
        if !parts.online() { return reply(self.named("There's no internet connection") + " So I can't reach Claude.", turn) }
        on(.replyFailed(turn: turn))
    }

    private static func when(_ date: Date, now: Date) -> String {
        let time = date.formatted(.dateTime.hour().minute())
        return Calendar.current.isDate(date, inSameDayAs: now) ? "at \(time)" : "on \(date.formatted(.dateTime.weekday(.wide))) at \(time)"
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
        if id.hasPrefix("choice-") {
            guard case .songs(let songs, _)? = offer, let n = Int(id.dropFirst(7)), songs.indices.contains(n) else { return }
            if conversation.mode == .speaking { on(.yourTurn) }
            return on(.paused(songs[n].artist))         // as if it had been said
        }
        guard let shown = onScreen, shown.id == id, shown.since.duration(to: .now) >= .milliseconds(400) else {
            if let first = pending.first { present(first) }
            return
        }
        if case .flow(let request, let plan, let free)? = offer, request.id == id {
            offer = nil
            onScreen = nil
            Task { on(.say(Self.line(approve ? await begin(plan, free: free) : named("Very well. Nothing was started")))) }
        } else if case .start(let request, let folder)? = offer, request.id == id {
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
        case .flow(_, let plan, let free)?:
            guard let yes = isAnswer(text) else { break }
            reply(yes ? await begin(plan, free: free) : named("Very well. Nothing was started"), turn)
            return true
        case .page(let file)?:
            guard let yes = isAnswer(text) else { break }
            if yes { parts.open(file) }
            if came { on(.lastWord) }
            reply(named(yes ? "Here it is" : "Very well") , turn)
            return true
        case .undo?:
            guard let yes = isAnswer(text) else { break }
            guard yes else { reply(named("Then it stays as it is"), turn); return true }
            reply(await undone(), turn)
            return true
        case .free(let question)?:
            guard let yes = isAnswer(text) else { break }
            guard yes else { reply(named("Very well"), turn); return true }
            if await askFree(question, follows: false, turn: turn) { return true }
            if turn == conversation.turn { reply(named("None of them can answer just now"), turn) }
            return true
        case .which(let work, let only)?:
            let yes = only == nil ? nil : isAnswer(text)
            if yes == false { reply(named("Very well. Nothing was started"), turn); return true }
            guard let session = Understand.project(in: text, sessions: sessions) ?? (yes == true ? only : nil) else { break }
            await propose(work, session: session, turn: turn)
            return true
        case .songs?, nil: break
        }

        switch TaskOrder.find(text) {
        case .stop?:
            let busy = await worker.isBusy
            if busy { await worker.stop() }
            reply(named(busy ? "The task has stopped" : "No task is running"), turn)
        case .undo?:
            await offerUndo(turn)
        case .carryOn?:
            if await flowIsBusy() { reply(named("A workflow is running") + " Ask me again when it's done.", turn); return true }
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

    // MARK: Music

    /// Whether these words were about music. He only ever gives the orders on the app's card.
    private func music(_ text: String, choosing: (list: [Song], wanted: String)?, turn: Int) async -> Bool {
        guard let hand = parts.music else { return false }
        let app = hand.card.name, chosen = choosing.flatMap { MusicOrder.choice(text, of: $0.list) }, order = MusicOrder.find(text, names: [app] + hand.card.heard)
        let declined = choosing != nil && isAnswer(text) == false
        if choosing != nil { offer = nil }
        guard chosen != nil || order != nil || declined else { return false }
        // What the music app says is for the owner alone. No model is told.
        if exchangeTurn == turn, !exchanges.isEmpty { exchanges[exchanges.count - 1].hidden = true }
        freeLast = false
        defer { if turn == conversation.turn { finding = nil } }
        do {
            if let choosing, let chosen { try await play(choosing.list[chosen], for: choosing.wanted, hand, turn); return true }
            guard let order else { reply(named("Very well"), turn); return true }
            switch order {
            case .play(let wanted):
                if wanted.range(of: "^my (own )?(.* )?(playlists?|library|liked songs|likes|favou?rites|favou?rite songs|songs|music)$", options: .regularExpression) != nil {
                    reply(named("I can't see your own lists in \(app)") + " Give me a song, an artist or an album.", turn)
                    return true
                }
                if let song = await hand.known(wanted) { try await play(song, for: wanted, hand, turn); return true }
                guard turn == conversation.turn else { return true }
                guard parts.online() else { reply(named("There's no internet connection") + " So I can't look it up.", turn); return true }
                busy("Finding it for \(app)")
                on(.reply(Self.line(named("One moment")), turn: turn, last: false))
                let songs = try await hand.find(wanted)
                guard turn == conversation.turn else { return true }
                if songs.count == 2 {
                    finding = nil
                    (offer, offerTurn) = (.songs(songs, wanted: wanted), turn)      // "One moment" may still be to come
                    let artists = songs.map { MusicHand.first($0.artist) }, said = named(artists.joined(separator: " or "), "?")
                    offered = said
                    on(.reply(Reply(say: said, panel: .none, usedClaude: false, choices: artists), turn: turn, last: true))
                } else if let song = songs.first { try await play(song, for: wanted, hand, turn) }
                else { finding = nil; reply(named("I couldn't find \(Speech.clean(wanted, limit: 80))") + " Try it with the artist's name.", turn) }
            case .open:
                try await ordered(hand, turn) { try await hand.open() }
                done("Here it is", nil, turn)
            case .pause:
                try await ordered(hand, turn) { try await hand.pause() }
                done("Paused", nil, turn)
            case .resume:
                let on = try await ordered(hand, turn) { try await hand.resume() }
                if let on { done("As you were", on, turn) } else { reply(named("There's nothing to carry on with") + " Tell me what to play.", turn) }
            case .next, .previous:
                let on = try await ordered(hand, turn) { try await hand.skip(back: order == .previous) }
                if let on { done(MusicHand.plain(Speech.clean(on.title, limit: 80)), on, turn) } else { done(order == .next ? "Skipped" : "Back one", nil, turn) }
            case .what:
                let on = try await ordered(hand, turn) { try await hand.playing() }
                if let on { done("That's \(MusicHand.plain(Speech.clean(on.title, limit: 80))) by \(MusicHand.first(Speech.clean(on.artist, limit: 80)))", on, turn) } else { reply(named("Nothing is playing"), turn) }
            case .louder(let up):
                try await ordered(hand, turn) { try await hand.volume { $0 + (up ? 15 : -15) } }
                done(up ? "Louder it is" : "Softer it is", nil, turn)
            case .volume(let n):
                try await ordered(hand, turn) { try await hand.volume { _ in n } }
                done("Volume at \(n)", nil, turn)
            case .able:
                reply(named("I can") + " Say play and the name of a song, and I'll put it on in \(app).", turn)
            case .wrong:
                reply(await hand.forgetLast() ? named("My mistake") + " Say it again with the artist's name." : named("I haven't played you anything yet"), turn)
            }
        } catch {
            guard turn == conversation.turn else { return true }
            finding = nil
            reply(why(music: error, app), turn)
        }
        return true
    }

    private func play(_ song: Song, for wanted: String, _ hand: any Playing, _ turn: Int) async throws {
        guard turn == conversation.turn else { return }
        let on = try await ordered(hand, turn) { try await hand.open(); return try await hand.play(song, for: wanted) }
        guard turn == conversation.turn else { return }
        let title = MusicHand.plain(Speech.clean(on.title, limit: 80)), artist = MusicHand.first(Speech.clean(on.artist, limit: 80))
        guard MusicHand.fits(on, song) else { return done("That one wouldn't play. It has put on \(title) by \(artist) instead", on, turn) }
        quips += 1
        switch quips % 4 {
        case 0: done(title, on, turn, more: " Do keep the dancing tasteful.")
        case 1: done("\(title) by \(artist)", on, turn)
        case 2: done(title, on, turn, more: " I'll assume it's for work.")
        default: done(title, on, turn, more: " I'll be quiet, then.")
        }
    }

    /// Carries it out after what came before. The microphone closes first, or he would take the singer for the owner.
    @discardableResult private func ordered<T: Sendable>(_ hand: any Playing, _ turn: Int, _ job: @escaping @Sendable () async throws -> T) async throws -> T {
        guard turn == conversation.turn else { throw CancellationError() }
        if conversation.overhears { on(.yourTurn) }
        if await hand.asksFirst(), turn == conversation.turn {
            busy("Waiting for you to choose Allow")
            on(.reply(Self.line(named("Your Mac will ask whether I may control \(hand.card.name)") + " Please choose Allow."), turn: turn, last: false))
        }
        var result: Result<T, Error>?
        await musicJobs.add { [unowned self] in
            guard turn == conversation.turn else { return }
            do { result = .success(try await job()) } catch { result = .failure(error) }
        }.value
        guard let result else { throw CancellationError() }
        return try result.get()
    }

    private func busy(_ what: String) {
        finding = what
        parts.display.send(.thinking(claude: false, doing: what))
    }

    /// Said and done: he goes again, and the music is as loud as before.
    private func done(_ text: String, _ song: Song?, _ turn: Int, more: String = "") {
        guard turn == conversation.turn else { return }
        finding = nil
        let note = song.map { "\(MusicHand.plain(Speech.clean($0.title, limit: 60))), \(MusicHand.first(Speech.clean($0.artist, limit: 40))). In \(parts.music?.card.name ?? "")" }
        if let first = pending.first { present(first) } else { on(.lastWord) }
        on(.reply(Reply(say: named(text) + more, panel: .none, usedClaude: false, note: note), turn: turn, last: true))
    }

    private func why(music error: Error, _ app: String) -> String {
        switch error as? MusicError {
        case .notAllowed: named("I may not control \(app)") + " You can allow it in System Settings, under Privacy and Security, Automation."
        case .missing: "I can't find \(app) on this Mac."
        case .closed: named("\(app) isn't open")
        case .noClaude: "I can't find Claude Code on this Mac, so I can't look songs up."
        default: named("That didn't work") + " Please ask me once more."
        }
    }

    // MARK: Workflows

    private var offersPage: Bool { switch offer { case .page?, .songs?: true; default: false } }

    /// Whether these words were about a workflow.
    private func workflow(_ text: String, turn: Int) async -> Bool {
        guard let researcher = parts.researcher, let order = FlowOrder.find(text) else { return false }
        freeLast = false
        switch order {
        case .stop:
            let busy = await flowIsBusy()
            if flowStarts { flowStopped = true }
            if busy { await researcher.stop() }
            reply(named(busy ? "The workflow has stopped" : "No workflow is running"), turn)
        case .status:
            let what = flow?.doing.map { $0.prefix(1).lowercased() + $0.dropFirst() } ?? "working"
            reply(await flowIsBusy() ? named("Still at it") + " Just now: \(Speech.clean(what, limit: 120))." : lastPage != nil ? named("It's done") + " Say \"open the report\" to see it." : named("No workflow is running"), turn)
        case .open:
            guard let file = lastPage ?? Self.newest(in: researcher.folder) else { reply(named("There's no report yet"), turn); break }
            parts.open(file)
            reply(named("Here it is"), turn)
        case .tools:
            reply(await tools(), turn)
        case .start(let job):
            await proposeFlow(job, turn)
        }
        return true
    }

    /// What each is good at, what it costs, what it may see, and whether it works. What is left of the Claude plan nobody tells him.
    private func tools() async -> String {
        let counted = answersBy.filter { $0.key.hasPrefix("Claude") }.values.reduce(0, +)
        var said = "Claude does projects, hard questions, web research and writing, and counts towards your plan." + (claudeUsedUp ? " It was used up the last time." : counted > 0 ? " It has answered \(Self.times(counted)) since I started." : "")
        let services = FreeService.allCases.filter { parts.keys[$0]?.isThere == true }
        if services.isEmpty { return named(said + " Groq, Cloudflare and Gemini would answer simple questions free, but none has a key yet") }
        let states = await parts.free?.states(services.filter(on)) ?? []
        said += " Simple questions go to free models."
        for service in services {
            let its = states.filter { $0.service == service }
            let count = its.reduce(0) { $0 + $1.count }
            let how = if !on(service) { "is switched off" } else if its.contains(where: \.badKey) { "doesn't accept its key" }
                else if let until = its.filter({ $0.model != .geminiStrong }).map(\.until).min(by: { ($0 ?? .distantPast) < ($1 ?? .distantPast) }) ?? nil { "is resting until \(until.formatted(.dateTime.hour().minute()))" }
                else { "is ready" }
            let left = its.compactMap(\.left).reduce(0, +)
            said += " \(service.name) \(how)" + (count > 0 ? ", with \(count) answered today" : "") + (left > 0 ? " and \(left) left" : "") + "."
        }
        return said + (services.contains(.gemini) && on(.gemini) ? " Google may read what Gemini gets." : "")
    }
    private static func times(_ n: Int) -> String { n == 1 ? "once" : "\(n) times" }

    /// A page he made himself, from an earlier day.
    private static func newest(in folder: URL) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey, .isRegularFileKey], options: .skipsHiddenFiles)) ?? []
        return files.filter { $0.pathExtension == "md" && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .max { ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) < ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
    }

    /// `lead`: he suggests it himself, says why first, and stays silent when it can't be done. False means he said nothing.
    @discardableResult private func proposeFlow(_ job: String, _ turn: Int, lead: String? = nil) async -> Bool {
        guard let researcher = parts.researcher else { return false }
        func no(_ why: String) -> Bool { if lead == nil { reply(why, turn) }; return lead == nil }
        if await flowIsBusy() { return no(named("One workflow at a time") + " The other one isn't done yet.") }
        if await parts.worker?.isBusy == true { return no(named("A task is running") + " I'll plan that when it's done, so ask me again then.") }
        var project: (name: String, folder: String)?
        if Understand.isTwice(job, sessions: listed) { return no(named("More than one open project fits that name") + " I won't guess. Close one of the sessions first.") }
        if let session = Understand.project(in: job, sessions: listed) {
            guard let worker = parts.worker, await worker.mayWork(in: session.folder) else { return no(named("I don't read that folder for a workflow") + " It holds your home folder, your notes or my own files.") }
            project = (session.project, session.folder)
        }
        guard turn == conversation.turn else { return true }
        parts.display.send(.thinking(claude: true))
        do {
            let plan = try await researcher.plan(job, project: project)
            guard turn == conversation.turn else { return true }
            let services = usable, free: String? = services.isEmpty ? nil : services.map(\.name).formatted(.list(type: .or).locale(Locale(identifier: "en_GB")))
            let request = ApprovalRequest(id: "flow-\(UUID().uuidString)", folder: "", project: "Workflow", tool: "Plan", exact: plan.shown(free: free), risk: .normal, asked: Date())
            offer = .flow(request, plan, free: free)
            let said = (lead.map { $0 + " " } ?? "") + plan.said(project: name(plan.project ?? ""), free: free) + named(" Shall I start", "?")
            offered = said
            on(.reply(Reply(say: said, panel: .approval(request), usedClaude: true), turn: turn, last: true))
            return true
        } catch {
            guard turn == conversation.turn else { return true }
            return no(why(flow: error))
        }
    }

    private func why(flow error: Error) -> String {
        switch error as? FlowError {
        case .busy: named("One workflow at a time") + " The other one isn't done yet."
        case .noClaude: "I can't find Claude Code on this Mac, so I can't start it."
        case .noPlan: named("I couldn't turn that into a plan I trust") + " Nothing was started. Try saying it in other words."
        default: named("I couldn't start it") + " Nothing was changed."
        }
    }

    private func flowIsBusy() async -> Bool { if flowStarts { return true }; return await parts.researcher?.isBusy == true }

    private func begin(_ plan: FlowPlan, free: String?) async -> String {
        guard let researcher = parts.researcher, !flowStarts else { return "" }
        (flowStarts, flowStopped) = (true, false)
        defer { flowStarts = false }
        if let folder = plan.folder { guard await parts.worker?.mayWork(in: folder) == true else { return why(flow: FlowError.notHere) } }
        if await parts.worker?.isBusy == true { return named("A task is running") + " Nothing was started." }
        var explain: (@Sendable (String) async -> String?)?
        if free != nil, let models = parts.free, plan.steps.contains(where: { $0.kind == .explain }) {
            // Only those that the plan named, and their keys now, as macOS may ask the owner.
            let services = usable.filter { free!.contains($0.name) }
            for service in services { _ = await key(service) }
            let keys = freeKeys
            explain = { question in
                var said: [String] = []
                do {
                    for try await part in models.answer(question, earlier: [], only: nil, strong: false, address: nil, services: services, key: { keys[$0] }) {
                        if case .sentence(let text) = part { said.append(text) }
                    }
                } catch { return nil }
                return said.joined(separator: " ")
            }
        }
        // The owner may have taken a while.
        if flowStopped { return named("The workflow has stopped") + " Nothing was started." }
        if await parts.worker?.isBusy == true { return named("A task is running") + " Nothing was started." }
        do {
            flow = SessionFact(id: "flow", folder: "", project: "Workflow", title: Speech.clean(plan.job, limit: 60), state: .working, since: Date())
            try await researcher.start(plan, explain: explain)
            parts.display.send(.sessions(shown))
            return named("On it") + " I'll tell you when the page is ready."
        } catch {
            flow = nil
            return why(flow: error)
        }
    }

    private func flowed(_ event: FlowEvent) {
        switch event {
        case .doing(let what):
            flow?.doing = String(what.prefix(80))
        case .ended(let end):
            flow?.doing = nil
            flow?.since = Date()
            flow?.state = switch end.how { case .done: .finished; case .failed: .failed; case .stopped: .quiet }
            let steps = Set(end.missing).map { switch $0 { case .look: "the web search"; case .read: "reading the project"; case .explain: "the explanation"; case .write: "writing the page" } }.sorted()
            let lost = steps.isEmpty ? "" : " One thing failed: \(steps.joined(separator: " and "))."
            switch end.how {
            case .stopped: break
            case .failed: tell(named("The workflow broke off, and there is no page") + lost)
            case .done:
                guard let file = end.file else { break }
                lastPage = file
                let said = named("Your page is ready") + (end.short.isEmpty ? "" : " In short: \(end.short)") + lost
                // Not while he is on, away, or the owner is on the phone: then it is only told.
                guard away.isEmpty, !conversation.open, pending.isEmpty, !parts.ownerIsHeard(), !isNight else { tell(said + " Say \"open the report\" to see it."); break }
                cameToAsk = true
                offer = .page(file)
                offered = said + " Shall I open it?"
                on(.say(Self.line(said + " Shall I open it?")))
            }
        }
        parts.display.send(.sessions(shown))
    }

    var reports: URL? { parts.researcher?.folder }
    var runsWorkflow: Bool { flow?.state == .working }
    func stopWorkflow() { Task { [researcher = parts.researcher] in await researcher?.stop() } }

    private func remind(_ request: ApprovalRequest, _ text: String, _ turn: Int) {
        on(.say(Reply(say: text, about: task?.id, panel: .approval(request), usedClaude: false)))
        reply("", turn)
    }

    /// Says back what he understood. Nothing starts before the yes.
    private func propose(_ text: String, session: SessionFact?, turn: Int) async {
        guard let worker = parts.worker else { return reply(named("I can't do that yet") + " For now I can only look and tell you what I see.", turn) }
        if await worker.isBusy { return reply(named("One task at a time") + " \(name(task?.project ?? "")) isn't done yet.", turn) }
        if await flowIsBusy() { return reply(named("A workflow is running") + " Ask me again when it's done, or say \"stop the workflow\".", turn) }
        guard let session else {
            var names: [String] = [], first: SessionFact?
            for s in listed where !names.contains(name(s.project)) { if await worker.mayWork(in: s.folder) { names.append(name(s.project)); first = first ?? s } }
            if Understand.isTwice(text, sessions: listed) { return reply(named("More than one open project fits that name") + " I can't tell them apart by voice, so I won't guess. Close one of the sessions first.", turn) }
            guard turn == conversation.turn else { return }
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
        if await flowIsBusy() { return named("A workflow is running") + " Nothing was started." }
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

    // MARK: Free models

    func hasKey(_ service: FreeService) -> Bool { parts.keys[service]?.isThere == true }
    func on(_ service: FreeService) -> Bool { !settings.freeOff.contains(service.rawValue) }
    /// With a key, and switched on.
    private var usable: [FreeService] { parts.free == nil ? [] : FreeService.allCases.filter { hasKey($0) && on($0) } }
    private func freeIsReady() async -> Bool { await parts.free?.states(usable).contains { $0.until == nil && !$0.badKey && $0.model != .geminiStrong } == true }
    /// For the menu.
    func states() async -> [FreeState] { await parts.free?.states(FreeService.allCases) ?? [] }

    /// Nil takes the key away. False when the Keychain didn't take it.
    @discardableResult func setKey(_ service: FreeService, _ key: String?) -> Bool {
        freeKeys[service] = nil
        keyProblems.remove(service)
        if let free = parts.free { Task { await free.renewed(service) } }
        guard let key else { parts.keys[service]?.remove(); return true }
        return parts.keys[service]?.save(key) == true
    }

    private func key(_ service: FreeService) async -> String? {
        if let known = freeKeys[service] { return known }
        let found = await parts.keys[service]?.read()
        freeKeys[service] = found
        if found == nil, hasKey(service) { keyProblems.insert(service) } else { keyProblems.remove(service) }
        return found
    }

    /// False when none could answer. Naming one works even when it is switched off for the rest.
    private func askFree(_ question: String, follows: Bool, only: FreeService? = nil, strong: Bool = false, turn: Int) async -> Bool {
        let services = only.map { [$0] } ?? usable
        guard let models = parts.free, !services.isEmpty, turn == conversation.turn else { return false }
        parts.display.send(.thinking(claude: false, by: only?.name))
        if !follows { freeTalk = [] }
        var said: [String] = [], by: FreeService?
        do {
            for try await part in models.answer(question, earlier: freeTalk, only: only, strong: strong, address: settings.address, services: services,
                                                key: { [weak self] in await self?.key($0) }) {
                guard turn == conversation.turn else { return true }
                switch part {
                case .by(let model):
                    by = model.service
                    parts.display.send(.thinking(claude: false, by: model.service.name))
                case .sentence(let text):
                    said.append(text)
                    on(.reply(Reply(say: text, panel: .none, usedClaude: false, by: by?.name), turn: turn, last: false))
                }
            }
        } catch {
            guard turn == conversation.turn else { return true }
            if said.isEmpty {
                if case .noneLeft(today: true)? = error as? FreeError, only == nil, !toldNoneLeft, !claudeUsedUp {
                    toldNoneLeft = true
                    on(.reply(Reply(say: named("The free models are done for today") + " Claude answers now.", panel: .none, usedClaude: false), turn: turn, last: false))
                }
                return false
            }
            (offer, offerTurn) = (.free(question), turn)
            let ask = named("It broke off there") + " Shall I ask another?"
            offered = ask
            reply(ask, turn)
            return true
        }
        guard turn == conversation.turn else { return true }
        if said.isEmpty { return false }
        if only == nil { toldNoneLeft = false }
        if let by { count(by.name) }
        freeLast = true
        lastSession = nil           // "why is that?" now means this answer, no longer a project
        freeTalk = Array((freeTalk + [Deep.Exchange(asked: question, answered: said.joined(separator: " "))]).suffix(3))
        reply("", turn)
        return true
    }

    /// The model on this Mac, for a general question when nobody else can.
    private func askLocal(_ question: String, turn: Int) async -> Bool {
        guard let local = parts.local, local.isThere else { return false }
        parts.display.send(.thinking(claude: false, by: "this Mac"))
        var began = false
        do {
            for try await sentence in local.answer(question, address: settings.address) {
                guard turn == conversation.turn else { return true }
                if !began { on(.reply(Reply(say: named("Only the small model on this Mac can answer now") + " So take it with a pinch of salt.", panel: .none, usedClaude: false, by: "this Mac"), turn: turn, last: false)) }
                began = true
                on(.reply(Reply(say: sentence, panel: .none, usedClaude: false, by: "this Mac"), turn: turn, last: false))
            }
        } catch { if !began { return false } }
        guard began, turn == conversation.turn else { return began }
        lastSession = nil
        reply("", turn)
        return true
    }

    /// `general`: the plain rules find nothing of the owner's in it, so others may answer when Claude can't.
    private func askClaude(_ text: String, about: String?, project: ProjectFact?, _ mind: Mind, general: Bool = false, turn: Int) async {
        let session = sessions.first { $0.id == about }
        let panel: Panel = session.map { .session($0, project) } ?? .none
        let facts = self.facts(about: about, project: project) + (await parts.notes?.facts(for: text, now: parts.now()) ?? "")
        guard turn == conversation.turn else { return }
        guard parts.online() else { return await withoutClaude(text, about: about, general: general || General.isGeneral(text, sessions: sessions, follows: false) && about == nil, usedUp: false, back: nil, turn: turn) }
        let by = mind == .deep ? "Claude Opus" : "Claude Haiku"
        parts.display.send(.thinking(claude: true, by: by))

        var stream: AsyncThrowingStream<String, Error>?
        // In the same line as "cancel", so a late cancel can't end this answer, nor this answer a newer turn's process.
        await claudeJobs.add { [unowned self] in
            guard turn == conversation.turn else { return }
            stream = await thinker.answer(text, facts: facts, folder: session?.folder, mind)
        }.value
        guard let stream else { return }
        var said = false
        do {
            for try await sentence in stream {
                said = true
                on(.reply(Reply(say: sentence, about: about, panel: panel, usedClaude: true, by: by), turn: turn, last: false))
            }
            guard turn == conversation.turn else { return }
            if said { claudeUsedUp = false; count(by); reply("", turn) } else { on(.replyFailed(turn: turn)) }
        } catch {
            guard turn == conversation.turn else { return }
            guard !said else { return on(.replyFailed(turn: turn)) }
            var usedUp = false, back: Date?
            if case .usedUp(let date)? = error as? DeepError { (usedUp, back) = (true, date) }
            await withoutClaude(text, about: about, general: general || about == nil && General.isGeneral(text, sessions: sessions, follows: false), usedUp: usedUp, back: back, turn: turn)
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
        if let app = parts.music?.card.name { text += "\n\nYou can play music in \(app), but not from this answer. If they want a song, or ask whether you can, say yes, and that they can say 'Play' and its name. Never say that you can't play music." }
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
            if offer != nil, reply.say != offered, turn != offerTurn { offer = nil }
            if case .approval(let request) = reply.panel {
                onScreen = (request.id, .now)
                if pending.contains(where: { $0.request.id == request.id }) { asking = request.id }
            }
            parts.display.appear()
            parts.display.send(.speaking(reply, spoken, loudness: loudness))
        } ended: { [weak self] in
            guard let self else { return }
            on(.finishedSpeaking(turn: turn))
            // Still at it, or the display would take him for done.
            if let finding, turn == conversation.turn, conversation.mode == .thinking { parts.display.send(.thinking(claude: false, doing: finding)) }
        }
    }
}
