import AppKit
@preconcurrency import AVFoundation
import Ears
import Foundation
import JarvisCore
import Voice

/// JARVIS_CHECK=<a file that says what to do>: the finished app asked recorded questions, for tools/check-all.sh and for
/// measuring. Off unless that is set. No microphone, no talk key, no menu, no saved settings, and never any sound.
/// Nothing is shown on the screen unless the file says so. He quits by himself at the end or at the time limit.
struct Check: Decodable, Equatable {
    struct Ask: Decodable, Equatable {
        var wav: String
        var cut: Double?            // press Space this many seconds after his first word; nil lets him finish
        var pause: Double?          // seconds to wait afterwards
        var note: String?
        var key: Bool?              // press the talk key first, as for a risky approval
        var click: Bool?            // no recording: what the page's Approve and Refuse buttons do. A hidden page draws no buttons
        var waits: String?          // first wait until he asks for exactly this command
    }
    var log: String                 // one line of JSON for everything that happens
    var asks: [Ask]
    var calls: [Ask]?               // played while he waits, before the first tap
    var visible: Bool?
    var limit: Double               // seconds; he quits whatever happens
    var listen: Double?             // seconds to go on listening after the last answer
    var rest: Double?               // seconds to do nothing at the end
    var thinker: String?            // stands in for claude when he answers
    var claude: String?             // stands in for `claude agents`, together with a made-up home folder
    var home: String?
    var worker: String?             // does the tasks, in place of claude
    var support: String?            // another folder for his voice
    /// Also reads the real list as often as he normally would and throws it away, so the Mac is as busy as in real use.
    var readRealListToo: Bool?

    /// Nil only when it isn't set. A file that can't be read is an error, or the real app would start by surprise.
    static func wanted(_ environment: [String: String]) throws -> Check? {
        guard let path = environment["JARVIS_CHECK"] else { return nil }
        return try JSONDecoder().decode(Check.self, from: Data(contentsOf: URL(filePath: path)))
    }
}

/// Writes down what happens and when. His words are written only when the sessions are made up.
@MainActor final class CheckLog {
    private let file: FileHandle?
    private let start = ContinuousClock.now
    let madeUp: Bool

    init(_ check: Check) {
        madeUp = check.home != nil
        FileManager.default.createFile(atPath: check.log, contents: nil, attributes: [.posixPermissions: 0o600])
        file = FileHandle(forWritingAtPath: check.log)
    }
    func note(_ what: String, _ more: [String: Any] = [:]) {
        var line = more
        line["what"] = what
        line["t"] = start.duration(to: .now) / .seconds(1)
        guard var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        data.append(10)
        try? file?.write(contentsOf: data)
    }
}

/// Recordings in place of the microphone, at the speed they were spoken, with silence around them.
actor RecordedSound: SoundSource {
    private var file: AVAudioFile?
    private var player: Task<Void, Never>?
    private var output: AsyncStream<AVAudioPCMBuffer>.Continuation?

    func next(_ file: URL) { self.file = try? AVAudioFile(forReading: file) }
    func played() async { while file != nil { try? await Task.sleep(for: .milliseconds(10)) } }

    func start() async throws -> AsyncStream<AVAudioPCMBuffer> {
        let (stream, output) = AsyncStream.makeStream(of: AVAudioPCMBuffer.self)
        self.output = output
        player = Task { await play(into: output) }
        return stream
    }
    func stop() async {
        player?.cancel()
        output?.finish()
    }

    private func play(into output: AsyncStream<AVAudioPCMBuffer>.Continuation) async {
        let quiet = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!
        var due = ContinuousClock.now
        while !Task.isCancelled {
            let format = file?.processingFormat ?? quiet, chunk = AVAudioFrameCount(format.sampleRate / 50)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
            if let file {
                if (try? file.read(into: buffer, frameCount: chunk)) == nil || file.framePosition >= file.length { self.file = nil }
            } else {
                buffer.frameLength = chunk      // new buffers are silent
            }
            due += .milliseconds(20)
            try? await Task.sleep(until: due, clock: .continuous)
            if Task.isCancelled { return }
            if buffer.frameLength > 0 { output.yield(buffer) }
        }
    }
}

/// The real display, sound, voice and Claude, with a note of what each was asked.
@MainActor final class CheckedDisplay: Display {
    let window: DisplayWindow, log: CheckLog
    var onEscape: (() -> Void)? { get { window.onEscape } set { window.onEscape = newValue } }
    var onStop: (() -> Void)? { get { window.onStop } set { window.onStop = newValue } }
    var onClick: ((Bool, String) -> Void)? { get { window.onClick } set { window.onClick = newValue } }
    init(_ window: DisplayWindow, _ log: CheckLog) { self.window = window; self.log = log }
    private(set) var shown: String?, id: String?        // the exact step on the display
    func appear() {
        if !window.showing { log.note("appear") }
        window.appear()
    }
    func vanish() {
        if window.showing { log.note("vanish") }
        window.vanish()
    }
    func announce(_ text: String) {
        log.note("caption", ["text": log.madeUp ? text : ""])
        window.announce(text)
    }
    func send(_ message: DisplayMessage) {
        window.send(message)
        if case .speaking(let reply, _, _) = message { if case .approval(let request) = reply.panel { (shown, id) = (request.exact, request.id) } else { (shown, id) = (nil, nil) } }
        if case .level = message { return }
        if case .sessions(let list) = message { log.note("sessions", ["count": list.count]) }
        else if log.madeUp { log.note("display", ["message": message.json()]) }
    }
}

@MainActor final class CheckedSound: Sound {
    let player: Player, log: CheckLog
    private(set) var began = 0
    var muted: Bool { get { player.muted } set { player.muted = newValue } }
    init(_ player: Player, _ log: CheckLog) { self.player = player; self.log = log }
    func play(_ spoken: Spoken, began: @escaping @MainActor ([Float]) -> Void, ended: @escaping @MainActor () -> Void) {
        log.note("play", ["seconds": spoken.seconds, "bytes": spoken.wav.count])
        player.play(spoken) { [weak self] loudness in
            self?.began += 1
            self?.log.note("sound", ["output": self?.player.engine != nil])
            began(loudness)
        } ended: { [weak self] in
            self?.log.note("ended")
            ended()
        }
    }
    func stop() { player.stop() }
    func reset() { player.reset() }
}

struct CheckedSpeaker: Speaker {
    let client: VoiceClient, log: CheckLog
    func prepare() async throws {
        do { try await client.prepare() } catch {
            await log.note("voice failed", ["why": "\(error)"])
            throw error
        }
        await log.note("voice ready", ["own": await !client.usingFallback])
    }
    func speak(_ text: String) async throws -> Spoken {
        await log.note("voice asked", ["letters": text.count])
        let spoken = try await client.speak(text)
        await log.note("voice made", ["own": await !client.usingFallback, "seconds": spoken.seconds])
        return spoken
    }
}

struct CheckedThinker: Thinker {
    let real: any Thinker, log: CheckLog
    func warmUp(folder: String?, _ mind: Mind) async {
        await log.note("claude warmed", ["folder": folder != nil, "mind": "\(mind)"])
        await real.warmUp(folder: folder, mind)
    }
    func cancel(_ mind: Mind?) async { await real.cancel(mind) }
    func answer(_ question: String, facts: String, folder: String?, _ mind: Mind) async -> AsyncThrowingStream<String, Error> {
        await log.note("claude asked", ["folder": folder != nil, "mind": "\(mind)"])
        return await real.answer(question, facts: facts, folder: folder, mind)
    }
}

struct CheckedSessions: SessionSource {
    let main: any SessionSource
    let also: (any SessionSource)?
    func read(now: Date) async throws -> [SessionFact] {
        async let thrownAway = also?.read(now: now)
        let list = try await main.read(now: now)
        _ = try? await thrownAway
        return list
    }
    func updates() async -> AsyncStream<[SessionFact]> {
        if let also { Task { for await _ in await also.updates() {} } }
        return await main.updates()
    }
}

final class UnsavedSettings: SettingsStore {
    func load() -> Settings { Settings() }
    func save(_ settings: Settings) {}
}

extension Check {
    /// Through the run loop, as in Main.swift: called from the main queue itself, "terminate" never ends.
    @MainActor private static func quit() {
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { NSApp.terminate(nil) } }
    }

    /// One tap, then every question by voice alone. Each recording has to end with "go on" or the like.
    @MainActor func run(_ wiring: Wiring, _ window: DisplayWindow, _ display: CheckedDisplay, _ sound: CheckedSound, _ ears: RecordedSound, _ log: CheckLog) {
        Task {
            try? await Task.sleep(for: .seconds(limit))
            log.note("time limit")
            Self.quit()
        }
        Task {
            log.note("started", ["windowsOnScreen": NSApp.windows.filter(\.isVisible).count, "microphone": false])
            for _ in 0..<1200 where !wiring.voiceTried || !window.loaded { try? await Task.sleep(for: .milliseconds(100)) }
            log.note("ready", ["windowsOnScreen": NSApp.windows.filter(\.isVisible).count])
            @MainActor func wait(_ over: () -> Bool) async {
                for _ in 0..<6000 where window.showing && !over() { try? await Task.sleep(for: .milliseconds(10)) }
            }
            for call in calls ?? [] {
                let before = sound.began
                log.note("call", ["ask": call.note ?? ""])
                await ears.next(URL(filePath: call.wav))
                await ears.played()
                for _ in 0..<40 where !window.showing { try? await Task.sleep(for: .milliseconds(100)) }
                log.note("called", ["came": window.showing])
                await wait { sound.began > before && wiring.mode == .listening }
                await ears.next(URL(filePath: "/dev/null"))         // the rest of the recording is not for the next one
                wiring.escape()
                try? await Task.sleep(for: .seconds(1.5))
            }
            log.note("tap")
            wiring.keyDown()
            await wait { wiring.mode == .listening }
            for ask in asks {
                // For a task: he has to come by himself with what the step before brought.
                if let waits = ask.waits {
                    for _ in 0..<1000 where !(display.shown == waits && wiring.mode == .listening) { try? await Task.sleep(for: .milliseconds(20)) }
                    log.note("asked for", ["what": display.shown ?? "", "right": display.shown == waits])
                    try? await Task.sleep(for: .milliseconds(500))
                }
                let before = sound.began
                log.note("question", ["ask": ask.note ?? ""])
                if let click = ask.click {
                    window.web.callAsyncJavaScript("jarvis.choose(yes, id)", arguments: ["yes": click, "id": display.id ?? ""], in: nil, in: .page)
                    try? await Task.sleep(for: .seconds(ask.pause ?? 0.3))
                    continue
                }
                if ask.key == true { wiring.keyDown(); try? await Task.sleep(for: .milliseconds(400)) }
                await ears.next(URL(filePath: ask.wav))
                await ears.played()
                log.note("words end")
                await wait { sound.began > before }
                if let cut = ask.cut {
                    try? await Task.sleep(for: .seconds(cut))
                    wiring.yourTurn()
                }
                await wait { wiring.mode == .listening }
                // The owner pressed Escape: he doesn't want this now, so it is over.
                guard window.showing || asks.contains(where: { $0.waits != nil }) else { log.note("escaped"); break }
                try? await Task.sleep(for: .seconds(ask.pause ?? 0.3))
            }
            log.note("listening", ["windowsOnScreen": NSApp.windows.filter(\.isVisible).count])
            try? await Task.sleep(for: .seconds(listen ?? 0))
            wiring.escape()
            log.note("resting", ["mode": "\(wiring.mode)"])
            try? await Task.sleep(for: .seconds(rest ?? 0))
            log.note("done")
            Self.quit()
        }
    }
}
