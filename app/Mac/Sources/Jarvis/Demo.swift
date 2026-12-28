import AppKit
import Ears
import JarvisCore
import Voice
import WebKit

/// JARVIS_DEMO=1: made-up sessions, a made-up owner and a made-up Claude. No microphone, no ~/.claude, no claude.
/// He waits for the talk key. JARVIS_PLAY=1 asks three questions by itself, and Escape ends that.
/// JARVIS_HIDDEN=1 does so with nothing on the screen: no window, no menu, no keys. For tests.
@MainActor enum Demo {
    static let environment = ProcessInfo.processInfo.environment
    static let on = environment["JARVIS_DEMO"] == "1"
    static let hidden = on && environment["JARVIS_HIDDEN"] == "1"
    static let plays = hidden || on && environment["JARVIS_PLAY"] == "1"
    static let questions = ["What's running?", "What changed in ledger api?", "Why did ledger api pick that retry limit?"].map { $0 + " Go on." }

    /// Settings that are never saved. JARVIS_MUTE=1 keeps the demo silent.
    final class Store: SettingsStore {
        func load() -> Settings { Settings(muted: Demo.hidden || Demo.environment["JARVIS_MUTE"] == "1") }
        func save(_ settings: Settings) {}
    }

    struct Sessions: SessionSource {
        func read(now: Date) async throws -> [SessionFact] { Self.list }
        func updates() async -> AsyncStream<[SessionFact]> { AsyncStream { $0.yield(Self.list) } }

        private static let list: [SessionFact] = {
            func one(_ id: String, _ project: String, _ title: String, _ state: SessionState, _ minutes: Double, _ doing: String? = nil,
                     waiting: String? = nil, words: String? = nil) -> SessionFact {
                SessionFact(id: id, folder: "/demo/\(project)", project: project, title: title, state: state,
                            since: Date(timeIntervalSinceNow: -minutes * 60), doing: doing, waitingFor: waiting, lastWords: words)
            }
            return [
                one("d1", "ledger-api", "Payout backoff", .finished, 6, "Ran the tests",
                    words: "The retry job now waits longer after each failure and gives up after five tries."),
                one("d2", "trip-planner", "Offline maps", .working, 14, "Editing the map view"),
                one("d3", "photo-sorter", "Find duplicates", .needsYou, 3, "Wants to run a script", waiting: "permission to continue"),
                one("d4", "garden-log", "Weekly summary", .working, 41, "Reading the notes"),
                one("d5", "recipe-box", "Import from paper", .quiet, 1500),
            ]
        }()
    }

    struct Projects: ProjectSource {
        func read(folder: String) async throws -> ProjectFact? {
            ProjectFact(folder: folder, name: (folder as NSString).lastPathComponent, branch: "retry-payouts", changes: [
                FileChange(path: "jobs/retry_payouts.py", added: 84, removed: 12, isNew: false),
                FileChange(path: "tests/test_retry.py", added: 61, removed: 0, isNew: true),
                FileChange(path: "config/limits.yaml", added: 3, removed: 1, isNew: false),
            ], recent: ["Add payout model", "Log every payout"])
        }
    }

    /// A talk key that takes no key.
    final class NoKey: HotKey {
        var down: (() -> Void)?
        func use(_ k: KeyChoice) throws {}
    }

    /// "Hears" the next question on the list, and after the last one nothing.
    actor Hears: Hearing {
        private var asked = 0
        private var out: AsyncThrowingStream<Heard, Error>.Continuation?
        private var typing: Task<Void, Never>?

        func listen() async throws -> AsyncThrowingStream<Heard, Error> {
            await cancel()
            let (stream, out) = AsyncThrowingStream.makeStream(of: Heard.self)
            self.out = out
            let words = await asked < Demo.questions.count ? Demo.questions[asked].split(separator: " ") : []
            typing = Task {
                for i in 0..<(words.count * 5) where !Task.isCancelled {
                    out.yield(.level(Float(0.35 + 0.3 * sin(Double(i) * 0.9))))
                    if i % 5 == 4, i / 5 < words.count { out.yield(.partial(words[0...(i / 5)].joined(separator: " "))) }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
            return stream
        }
        func finish() async {
            typing?.cancel()
            out?.yield(.final(asked < (await Demo.questions.count) ? await Demo.questions[asked] : ""))
            out?.finish()
            out = nil
            asked += 1
        }
        func cancel() async {
            typing?.cancel()
            out?.finish()
            out = nil
        }
    }

    struct Thinks: Thinker {
        func warmUp(folder: String?, _ mind: Mind) async {}
        func cancel(_ mind: Mind?) async {}
        func answer(_ question: String, facts: String, folder: String?, _ mind: Mind) async -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { out in
                Task {
                    if mind == .judge { out.yield("DEEP"); return out.finish() }
                    try? await Task.sleep(for: .milliseconds(1200))
                    out.yield("Five tries matched the limit already used for refunds, sir.")
                    out.yield("Nothing in the project explains it any further.")
                    out.finish()
                }
            }
        }
    }

    /// JARVIS_SHOTS also gets a note of how long his voice took, and of whether it was his own.
    static func time(_ client: VoiceClient) -> any Speaker { environment["JARVIS_SHOTS"] == nil ? client : Timed(client: client) }

    private actor Timed: Speaker {
        let client: VoiceClient
        init(client: VoiceClient) { self.client = client }
        func prepare() async throws {
            let start = ContinuousClock.now
            var failed = ""
            do { try await client.prepare() } catch { failed = " \(error)" }
            await note("start", start, failed)
        }
        func speak(_ text: String) async throws -> Spoken {
            let start = ContinuousClock.now
            let spoken = try await client.speak(text)
            await note("line of \(text.count) letters, \(spoken.seconds) s of sound,", start, "")
            return spoken
        }
        private func note(_ what: String, _ start: ContinuousClock.Instant, _ more: String) async {
            let took = start.duration(to: .now), fallback = await client.usingFallback
            let line = "\(what) took \(took), usingFallback \(fallback)\(more)\n"
            guard let folder = await Demo.environment["JARVIS_SHOTS"] else { return }
            let file = URL(filePath: folder).appending(path: "voice.txt")
            let before = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try? (before + line).write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// Asks the first questions by itself, so the display can be seen without touching anything.
    /// Once the owner presses Escape it never comes back by itself.
    static func play(_ wiring: Wiring, _ window: DisplayWindow) {
        Task {
            try? await Task.sleep(for: .seconds(2))
            wiring.keyDown()
            for number in 1...questions.count {
                for _ in 0..<600 where wiring.mode != .listening { try? await Task.sleep(for: .milliseconds(50)) }
                try? await Task.sleep(for: .seconds(1))
                await picture(window, "\(number)-listening")
                guard window.showing else { return }
                for _ in 0..<600 where wiring.mode == .listening || wiring.mode == .thinking { try? await Task.sleep(for: .milliseconds(50)) }
                try? await Task.sleep(for: .seconds(3))
                await picture(window, "\(number)-speaking")
            }
            for _ in 0..<600 where wiring.mode != .listening { try? await Task.sleep(for: .milliseconds(50)) }
            wiring.escape()
        }
    }

    /// JARVIS_SHOTS=<folder> saves pictures of Jarvis's own page, never of the screen.
    private static func picture(_ window: DisplayWindow, _ name: String) async {
        guard !hidden, let folder = environment["JARVIS_SHOTS"], let image = try? await window.web.takeSnapshot(configuration: nil),
              let data = image.tiffRepresentation, let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
        else { return }
        try? png.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
}
