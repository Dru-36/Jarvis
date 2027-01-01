import AppKit
import Deep
import Ears
import JarvisCore
import Memory
import Projects
import Sessions
import Voice
import Work

extension Ears: Hearing {}
extension FreeModels: FreeThinker {}
extension LocalAnswer: LocalThinker {}
extension Waker: Waking {}
extension ProjectReader: ProjectSource {}
extension Worker: Working {}
extension MusicHand: Playing {
    /// Nil without a card in the app. The cards aren't part of the project.
    static func his(claude: URL?, resources: URL, place: URL) -> MusicHand? {
        guard let card = MusicCard.read(in: resources.appending(path: "apps")) else { return nil }
        return MusicHand(card: card, claude: claude, gate: Bundle.main.executableURL!.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Helpers/jarvis-gate"), place: place)
    }
}

extension Worker {
    /// `home` is where the owner's rules and notes are.
    static func his(claude: URL?, home: URL, place: URL, notes: URL?) -> Worker {
        let gate = Bundle.main.executableURL!.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Helpers/jarvis-gate")
        return Worker(claude: claude, gate: gate, place: place, home: home, hidden: [notes].compactMap { $0 }, own: [Bundle.main.bundleURL])
    }
}

extension Researcher: Researching {
    static func his(claude: URL?, home: URL, place: URL, notes: URL?) -> Researcher {
        let gate = Bundle.main.executableURL!.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Helpers/jarvis-gate")
        return Researcher(claude: claude, gate: gate, place: place, reports: home.appending(path: "Jarvis Reports"), home: home, hidden: [notes].compactMap { $0 })
    }
}

/// Claude's answers. A project folder that has gone is left out, or his process could not start.
struct ClaudeThinker: Thinker {
    private let minds: [Mind: DeepAnswer]
    var notes: URL?         // the owner's second brain
    init(claude: URL?, address: String?, judge: Settings.Judge, notes: URL?) {
        minds = [.quick: DeepAnswer(claude: claude, model: "claude-haiku-5-5", address: address), .deep: DeepAnswer(claude: claude, model: "claude-opus-5-6", address: address),
                 .judge: DeepAnswer(claude: claude, model: judge == .sonnet ? "claude-sonnet-5-6" : "claude-opus-5-6", address: address, judges: true)]
        self.notes = notes
    }
    func warmUp(folder: String?, _ mind: Mind) async {
        if let folder, there(folder) == nil { return }
        await minds[mind]!.warmUp(folder: folder)
    }
    func cancel(_ mind: Mind?) async {
        await withTaskGroup { group in for (one, deep) in minds where mind == nil || mind == one { group.addTask { await deep.cancel() } } }
    }
    func answer(_ question: String, facts: String, folder: String?, _ mind: Mind) async -> AsyncThrowingStream<String, Error> {
        await minds[mind]!.answer(question, facts: facts, folder: folder.flatMap(there))
    }
    private func there(_ folder: String) -> String? { FileManager.default.fileExists(atPath: folder) && !Self.holds(folder, notes) ? folder : nil }

    /// A session may run in the home folder, or in the notes themselves. Claude could read the private ones there, so it gets no files.
    static func holds(_ folder: String, _ notes: URL?) -> Bool {
        guard let notes, FileManager.default.fileExists(atPath: notes.path) else { return false }
        let a = URL(filePath: folder).resolvingSymlinksInPath().path.lowercased(), b = notes.resolvingSymlinksInPath().path.lowercased()
        return a == "/" || (a + "/").hasPrefix(b + "/") || (b + "/").hasPrefix(a + "/")
    }
}

struct ClaudeSessions: SessionSource {
    /// How often he looks when nobody asks. A key press always looks again.
    static let every = Duration.seconds(15)
    let reader: SessionReader
    let watcher: SessionWatcher
    init(claude: URL?, home: URL) {
        reader = SessionReader(claude: claude, home: home)
        watcher = SessionWatcher(reader: reader, every: Self.every)
    }
    func read(now: Date) async throws -> [SessionFact] {
        do { return try await reader.read(now: now) }
        catch SessionError.claudeNotFound { throw SessionsProblem.claudeMissing }
        catch { throw SessionsProblem.unreadable }
    }
    func updates() async -> AsyncStream<[SessionFact]> { await watcher.updates() }
}

/// Whether this Mac has an address on any network. It only asks macOS, and sends nothing.
enum Connection {
    static var isThere: Bool {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return true }
        defer { freeifaddrs(first) }
        return sequence(first: first, next: { $0?.pointee.ifa_next }).contains { one in
            guard let one = one?.pointee, let address = one.ifa_addr, Int32(one.ifa_flags) & IFF_LOOPBACK == 0, Int32(one.ifa_flags) & IFF_UP != 0 else { return false }
            switch Int32(address.pointee.sa_family) {
            case AF_INET: return address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) >> 16 } != 0xA9FE      // one that nobody gave out
            case AF_INET6: return address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr.__u6_addr.__u6_addr8.0 } & 0xE0 == 0x20         // the world's
            default: return false
            }
        }
    }
}

@main @MainActor final class Main: NSObject, NSApplicationDelegate {
    private var wiring: Wiring!
    private var window: DisplayWindow!
    private var menu: MenuBar!
    private var signals: [any DispatchSourceSignal] = []
    private var check: Check?

    static func main() {
        let app = NSApplication.shared
        let main = Main()
        app.delegate = main
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(main) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { check = Demo.on ? nil : try Check.wanted(ProcessInfo.processInfo.environment) } catch {
            fputs("JARVIS_CHECK can't be read: \(error)\n", stderr)
            exit(2)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let resources = Bundle.main.resourceURL!
        // The demo may use a copy of his voice files. The real app always uses the same place.
        let support = (Demo.on ? Demo.environment["JARVIS_SUPPORT"] : check?.support).map { URL(filePath: $0) }
            ?? home.appending(path: "Library/Application Support/Jarvis")
        let files = support.appending(path: "voice"), list = resources.appending(path: "voice-files.json")
        let program = Bundle.main.executableURL!.deletingLastPathComponent()      // Contents/MacOS
            .deletingLastPathComponent().appending(path: "Helpers/voicebox")

        let hidden = Demo.hidden || check.map { $0.visible != true } ?? false
        window = DisplayWindow(page: resources.appending(path: "display.html"), hidden: hidden)
        let claude = Demo.on ? nil : Shell.findClaude(home: home)
        if let check { return begin(check, claude: claude, home: home, program: program, resources: resources, support: support) }
        let sound = SharedSound(Microphone()), notes = Demo.on ? nil : Notebook(folder: home.appending(path: "Second Brain"))
        wiring = Wiring(Parts(
            ears: Demo.on ? Demo.Hears() : Ears(source: sound),
            waker: Demo.on ? nil : Waker(source: BuiltInMicrophone(), shared: sound, busy: OtherApps.useTheMicrophone),
            sessions: Demo.on ? Demo.Sessions() : ClaudeSessions(claude: claude, home: home),
            projects: Demo.on ? Demo.Projects() : ProjectReader(),
            display: window, sound: Player(),
            store: Demo.on ? Demo.Store() : SavedSettings(),
            makeKey: { () -> any HotKey in Demo.hidden ? Demo.NoKey() : TalkKey() },
            makeThinker: { address, judge -> any Thinker in
                if Demo.on { return Demo.Thinks() }
                return ClaudeThinker(claude: claude, address: address, judge: judge, notes: notes?.folder)
            },
            makeSpeaker: { voice -> any Speaker in
                let client = VoiceClient(program: program, profile: resources.appending(path: "voice.sb"), files: files,
                                         list: list, own: support.appending(path: "voice-home"), voice: voice)
                return Demo.on ? Demo.time(client) : client
            }, keys: Demo.on ? [:] : Dictionary(uniqueKeysWithValues: FreeService.allCases.map { ($0, FreeKey(service: $0)) }),
            free: Demo.on ? nil : FreeModels(file: support.appending(path: "free-models.json")), local: Demo.on ? nil : LocalAnswer(),
            online: { Connection.isThere }, notes: notes,
            worker: Demo.on ? nil : Worker.his(claude: claude, home: home, place: support.appending(path: "tasks"), notes: notes?.folder),
            researcher: Demo.on ? nil : Researcher.his(claude: claude, home: home, place: support.appending(path: "workflows"), notes: notes?.folder),
            music: Demo.on ? nil : MusicHand.his(claude: claude, resources: resources, place: support.appending(path: "music")),
            open: { if !NSWorkspace.shared.open($0) { NSWorkspace.shared.activateFileViewerSelecting([$0]) } }, ownerIsHeard: { !Demo.on && OtherApps.hearTheOwner() }))
        if !hidden { MenuBar.allowPasting() }
        if !hidden { menu = MenuBar(wiring: wiring, voices: Voices.offered(files: files, list: list), demo: Demo.on) }
        wiring.start()
        listenForTheSystem()
        if !Demo.on, !wiring.settings.loginSet {
            LoginItem.turnOn(asked: false)
            wiring.change { $0.loginSet = true }
        }
        if Demo.plays { Demo.play(wiring, window) }
    }

    /// The same app, asked recorded questions. See Check.swift.
    private func begin(_ check: Check, claude: URL?, home: URL, program: URL, resources: URL, support: URL) {
        let log = CheckLog(check), sound = RecordedSound(), player = Player()
        player.silent = true
        let real = ClaudeSessions(claude: claude, home: home)
        let madeUp = check.home.map { ClaudeSessions(claude: check.claude.map { URL(filePath: $0) }, home: URL(filePath: $0)) }
        let notes = check.home.map { Notebook(folder: URL(filePath: $0).appending(path: "Second Brain")) }     // never the real one
        let heard = CheckedSound(player, log), shared = SharedSound(sound), display = CheckedDisplay(window, log)
        wiring = Wiring(Parts(
            ears: Ears(source: shared), waker: Waker(source: sound, shared: shared),
            sessions: CheckedSessions(main: madeUp ?? real, also: madeUp != nil && check.readRealListToo == true ? real : nil),
            projects: ProjectReader(), display: display, sound: heard, store: UnsavedSettings(),
            makeKey: { Demo.NoKey() },
            makeThinker: { address, judge in
                let program = check.thinker.map { URL(filePath: $0) } ?? claude
                return CheckedThinker(real: ClaudeThinker(claude: program, address: address, judge: judge, notes: notes?.folder), log: log)
            },
            makeSpeaker: { voice in
                CheckedSpeaker(client: VoiceClient(program: program, profile: resources.appending(path: "voice.sb"),
                                                   files: support.appending(path: "voice"), list: resources.appending(path: "voice-files.json"),
                                                   own: support.appending(path: "voice-home"), voice: voice), log: log)
            }, notes: notes, worker: check.worker.flatMap { claude in check.home.map { home in
                Worker.his(claude: URL(filePath: claude), home: URL(filePath: home), place: URL(filePath: home).appending(path: "tasks"), notes: notes?.folder)
            } }, researcher: check.worker.flatMap { claude in check.home.map { home in
                Researcher.his(claude: URL(filePath: claude), home: URL(filePath: home), place: URL(filePath: home).appending(path: "workflows"), notes: notes?.folder)
            } }, open: { log.note("opened", ["file": $0.path]) }))
        wiring.start()
        listenForTheSystem()
        check.run(wiring, window, display, heard, sound, log)
    }

    private func listenForTheSystem() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleeps), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wakes), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(screenOff), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(screenOn), name: NSWorkspace.screensDidWakeNotification, object: nil)
        let all = DistributedNotificationCenter.default()
        all.addObserver(self, selector: #selector(locked), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        all.addObserver(self, selector: #selector(unlocked), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        // Ended from outside, he still closes everything he started.
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            // Through the run loop: called from the main queue itself, "terminate" would keep that queue busy and never end.
            source.setEventHandler {
                RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            }
            source.resume()
            signals.append(source)
        }
    }

    @objc private func sleeps() { wiring.goToSleep() }
    @objc private func wakes() { wiring.wakeUp() }
    @objc private func screenOff() { wiring.set(.screenOff, true) }
    @objc private func screenOn() { wiring.set(.screenOff, false) }
    @objc private func locked() { wiring.set(.locked, true) }
    @objc private func unlocked() { wiring.set(.locked, false) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Whichever is first: everything closed, or two seconds.
        var answered = false
        func answer() {
            if !answered { answered = true; sender.reply(toApplicationShouldTerminate: true) }
        }
        Task { await wiring.shutDown(); answer() }
        Task { try? await Task.sleep(for: .seconds(2)); answer() }
        return .terminateLater
    }
}
