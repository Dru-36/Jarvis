@preconcurrency import AVFoundation
import Carbon
import Testing
@testable import Ears

// Nothing here opens the microphone, plays sound or presses a key. All sound comes from files.

/// Plays a file at real speed.
actor FileSource: SoundSource {
    private let file: URL?
    private let opening: Duration
    private var player: Task<Void, Never>?
    private var output: AsyncStream<AVAudioPCMBuffer>.Continuation?
    private(set) var isOpen = false
    private(set) var opened = 0

    /// With no file it gives silence until stopped.
    init(_ file: URL? = nil, opening: Duration = .zero) {
        self.file = file
        self.opening = opening
    }

    func start() async throws -> AsyncStream<AVAudioPCMBuffer> {
        if opening > .zero { try await Task.sleep(for: opening) }
        let (stream, output) = AsyncStream.makeStream(of: AVAudioPCMBuffer.self)
        let audio = try file.map { try AVAudioFile(forReading: $0) }
        isOpen = true
        opened += 1
        self.output = output
        player = Task { await Self.play(audio, into: output) }
        return stream
    }

    func stop() async {
        player?.cancel()
        output?.finish()
        isOpen = false
    }

    /// Returns once the whole file has been played.
    func played() async { await player?.value }

    private static func play(_ file: AVAudioFile?, into output: AsyncStream<AVAudioPCMBuffer>.Continuation) async {
        let format = file?.processingFormat ?? AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let chunk = AVAudioFrameCount(format.sampleRate / 10)
        let clock = ContinuousClock()
        var due = clock.now
        while !Task.isCancelled {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)!
            if let file {
                if file.framePosition >= file.length { return }
                guard (try? file.read(into: buffer, frameCount: chunk)) != nil else { return }
            } else {
                buffer.frameLength = chunk
            }
            due += .milliseconds(100)
            try? await clock.sleep(until: due)
            if Task.isCancelled { return }
            output.yield(buffer)
        }
    }
}

struct Line: Sendable { var name: String; var text: String; var wav: URL }

/// The mockup's 24 recorded lines as WAV files, with half a second of silence at each end.
enum Recordings {
    // What each line says, from designs/src/story.js.
    static let texts = [
        "greet": "Welcome back, sir. Five sessions are open, and one of them needs you.",
        "overview": "Two are working. Trip planner finished twenty minutes ago. Notes sync hasn't moved since yesterday. And Atlas is waiting for your approval.",
        "ledger": "It found the duplicate payouts, sir. The retry job was running twice. The fix is written, and the tests are about two thirds through.",
        "atlas": "Permission to run a database migration. It adds one column to the orders table, and it can be undone. Shall I approve it?",
        "go": "Very good, sir. I'll tell you when it's done.",
        "done": "The migration is finished, sir, and the checkout tests are passing. You may want a look before it ships.",
    ]

    static let folder = FileManager.default.temporaryDirectory.appending(path: "jarvis-ears-\(getpid())")

    static let all: Result<[Line], Error> = Result {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        atexit { try? FileManager.default.removeItem(at: Recordings.folder) }
        let app = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../designs/src/clips.js").standardized
        let script = try String(contentsOf: app, encoding: .utf8)
        let json = script[script.firstIndex(of: "{")!...script.lastIndex(of: "}")!]
        let voices = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: [String: Any]]
        var lines: [Line] = []
        for (voice, clips) in voices.sorted(by: { $0.key < $1.key }) {
            for (key, text) in texts.sorted(by: { $0.key < $1.key }) {
                let clip = clips[key] as! [String: Any]
                let name = "\(voice)-\(key)"
                let m4a = folder.appending(path: "\(name).m4a"), raw = folder.appending(path: "\(name)-raw.wav")
                try Data(base64Encoded: clip["audio"] as! String)!.write(to: m4a)
                try run("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", m4a.path, raw.path])
                let wav = folder.appending(path: "\(name).wav")
                try pad(raw, to: wav)
                lines.append(Line(name: name, text: text, wav: wav))
            }
        }
        return lines
    }

    static func line(_ name: String) throws -> Line { try all.get().first { $0.name == name }! }

    private static func run(_ tool: String, _ args: [String]) throws {
        let p = try Process.run(URL(filePath: tool), arguments: args)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
    }

    private static func pad(_ from: URL, to: URL) throws {
        let input = try AVAudioFile(forReading: from)
        let format = input.processingFormat
        let speech = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.length))!
        try input.read(into: speech)
        let quiet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate / 2))!
        quiet.frameLength = quiet.frameCapacity   // new buffers are zeroed
        let output = try AVAudioFile(forWriting: to, settings: input.fileFormat.settings)
        for part in [quiet, speech, quiet] { try output.write(from: part) }
    }
}

struct Outcome: Sendable {
    var partials: [String] = []
    var partialsBeforeEnd = 0
    var levels: [Float] = []
    var final: String?
    var delay = Duration.zero
    var openAfterFinish = true
}

actor Count {
    var partials = 0
    func add() { partials += 1 }
}

/// Holds the key for the whole file, then lets go.
func hear(_ wav: URL) async throws -> Outcome {
    let source = FileSource(wav)
    let ears = Ears(source: source)
    let stream = try await ears.listen()
    let count = Count()
    let reader = Task {
        var o = Outcome()
        var finalAt: ContinuousClock.Instant?
        for try await heard in stream {
            switch heard {
            case .partial(let t): o.partials.append(t); await count.add()
            case .level(let l): o.levels.append(l)
            case .final(let t): o.final = t; finalAt = .now
            }
        }
        return (o, finalAt)
    }
    await source.played()
    let before = await count.partials
    let released = ContinuousClock.now
    await ears.finish()
    let open = await source.isOpen
    var (o, finalAt) = try await reader.value
    o.partialsBeforeEnd = before
    o.delay = finalAt.map { $0 - released } ?? .seconds(99)
    o.openAfterFinish = open
    return o
}

/// Words that count, with numbers written one way.
func words(_ text: String) -> [String] {
    let numbers = ["one": "1", "two": "2", "five": "5", "twenty": "20"]
    return text.lowercased().replacingOccurrences(of: "’", with: "'")
        .split { !($0.isLetter || $0.isNumber || $0 == "'") }
        .map { numbers[String($0)] ?? String($0) }
}

/// Words of `said` that are missing or wrong in `heard` (edit distance).
func wrong(_ said: [String], _ heard: [String]) -> Int {
    var row = Array(0...heard.count)
    for (i, a) in said.enumerated() {
        var corner = row[0]
        row[0] = i + 1
        for (j, b) in heard.enumerated() {
            let next = min(row[j] + 1, row[j + 1] + 1, corner + (a == b ? 0 : 1))
            corner = row[j + 1]
            row[j + 1] = next
        }
    }
    return min(row[heard.count], said.count)
}

@Suite(.serialized) struct Listening {
    @Test func hearsEveryLine() async throws {
        let lines = try Recordings.all.get()
        #expect(lines.count == 24)
        // Four at a time, to keep the run near a minute.
        var total = 0, errors = 0
        for start in stride(from: 0, to: lines.count, by: 4) {
            try await withThrowingTaskGroup(of: (Line, Outcome).self) { group in
                for line in lines[start..<min(start + 4, lines.count)] {
                    group.addTask { (line, try await hear(line.wav)) }
                }
                for try await (line, o) in group {
                    let said = words(line.text), n = wrong(said, words(o.final ?? ""))
                    total += said.count
                    errors += n
                    if n > 0 { print("  \(line.name): \(n) wrong: \(o.final ?? "nothing")") }
                }
            }
        }
        let right = 1 - Double(errors) / Double(total)
        print("heard \(total - errors) of \(total) words right (\(String(format: "%.1f", right * 100))%)")
        #expect(right >= 0.95)
    }

    @Test func finalComesFast() async throws {
        var delays: [Duration] = []
        for name in ["george-go", "fable-greet", "lewis-atlas"] {
            let o = try await hear(try Recordings.line(name).wav)
            #expect(o.final?.isEmpty == false)
            delays.append(o.delay)
        }
        print("final after finish():", delays)
        #expect(delays.allSatisfy { $0 < .milliseconds(400) })
    }

    /// Claude is started for the right project as soon as its name is heard, so the words must come while he is
    /// still talking, also in a question of under three seconds.
    @Test func wordsArriveDuringAShortQuestion() async throws {
        let whole = try AVAudioFile(forReading: try Recordings.line("george-overview").wav)
        let part = AVAudioPCMBuffer(pcmFormat: whole.processingFormat, frameCapacity: 43_200)!      // 2.7 s
        try whole.read(into: part)
        let wav = Recordings.folder.appending(path: "short.wav")
        do { try AVAudioFile(forWriting: wav, settings: whole.fileFormat.settings).write(from: part) }
        let o = try await hear(wav)
        print("short question: \(o.partialsBeforeEnd) of \(o.partials.count) readings came before the end")
        #expect(o.partialsBeforeEnd >= 2)
    }

    @Test func partialsArrive() async throws {
        let o = try await hear(try Recordings.line("george-overview").wav)
        #expect(o.partialsBeforeEnd >= 2)
        #expect(o.levels.allSatisfy { (0...1).contains($0) })
        #expect(o.levels.first == 0 && (o.levels.max() ?? 0) > 0.3)
    }

    @Test func silenceIsEmpty() async throws {
        let source = FileSource()
        let ears = Ears(source: source)
        let stream = try await ears.listen()
        try await Task.sleep(for: .seconds(2))
        await ears.finish()
        var final: String?
        for try await heard in stream {
            if case .partial(let t) = heard { Issue.record("heard \(t) in silence") }
            if case .final(let t) = heard { final = t }
        }
        #expect(final == "")
        #expect(await source.isOpen == false)
    }

    @Test func cancelClosesTheMicrophone() async throws {
        let source = FileSource(try Recordings.line("george-ledger").wav)
        let ears = Ears(source: source)
        let stream = try await ears.listen()
        try await Task.sleep(for: .seconds(1))
        #expect(await source.isOpen)
        await ears.cancel()
        #expect(await source.isOpen == false)
        for try await heard in stream {
            if case .final = heard { Issue.record("a cancelled recording gave a final") }
        }
    }

    @Test func microphoneClosedAfterFinish() async throws {
        let o = try await hear(try Recordings.line("daniel-go").wav)
        #expect(o.openAfterFinish == false)
    }

    @Test func releasedWhileStillOpening() async throws {
        for cancel in [false, true] {
            let source = FileSource(opening: .milliseconds(300))
            let ears = Ears(source: source)
            let listening = Task { try await ears.listen() }
            try await Task.sleep(for: .milliseconds(100))
            if cancel { await ears.cancel() } else { await ears.finish() }
            var finals: [String] = []
            for try await heard in try await listening.value {
                if case .final(let t) = heard { finals.append(t) }
            }
            #expect(await source.isOpen == false)
            #expect(finals == (cancel ? [] : [""]))
        }
    }

    @Test func aNewRecordingEndsTheOldOne() async throws {
        let source = FileSource()
        let ears = Ears(source: source)
        let old = try await ears.listen()
        let new = try await ears.listen()
        for try await heard in old {
            if case .final = heard { Issue.record("the old recording gave a final") }
        }
        #expect(await source.isOpen)
        #expect(await source.opened == 2)
        await ears.finish()
        for try await _ in new {}
        #expect(await source.isOpen == false)
    }
}

// F18 and F19 with every modifier: nobody uses them, and they are released as each test ends.
@MainActor @Suite(.serialized) struct Key {
    static let all = UInt32(controlKey | optionKey | cmdKey | shiftKey)
    let first = KeyChoice(code: UInt32(kVK_F18), modifiers: all)
    let second = KeyChoice(code: UInt32(kVK_F19), modifiers: all)

    /// Hands the key's event to this process only. No key is pressed.
    func send(_ kind: Int, to key: TalkKey) {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, 0, &event)
        var id = EventHotKeyID(signature: 0x4A52_5653, id: key.id)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
        ReleaseEvent(event)
    }

    @Test func standardKey() {
        #expect(KeyChoice.standard == KeyChoice(code: 38, modifiers: UInt32(controlKey | optionKey)))
    }

    @Test func pressAndReleaseReachTheirOwnKey() throws {
        let a = TalkKey(), b = TalkKey()
        var log: [String] = []
        a.down = { log.append("a down") }; a.up = { log.append("a up") }
        b.down = { log.append("b down") }; b.up = { log.append("b up") }
        try a.use(first)
        try b.use(second)
        send(kEventHotKeyPressed, to: a)
        send(kEventHotKeyPressed, to: a)    // a repeat is one press
        send(kEventHotKeyReleased, to: a)
        send(kEventHotKeyPressed, to: b)
        send(kEventHotKeyReleased, to: b)
        #expect(log == ["a down", "a up", "b down", "b up"])
    }

    @Test func changingAHeldKeyLetsGo() throws {
        let key = TalkKey()
        var log: [String] = []
        key.down = { log.append("down") }; key.up = { log.append("up") }
        try key.use(first)
        send(kEventHotKeyPressed, to: key)
        try key.use(second)
        #expect(log == ["down", "up"])
    }

    // The "other app" is a second registration here. Across programs macOS only refuses
    // when both ask for the key exclusively.
    @Test func anotherAppOwnsTheKey() throws {
        let other = TalkKey(), mine = TalkKey()
        try other.use(second)
        try mine.use(first)
        var presses = 0
        mine.down = { presses += 1 }
        #expect(throws: TalkKeyError.self) { try mine.use(second) }
        send(kEventHotKeyPressed, to: mine)
        #expect(presses == 1)
        // The old key is still registered, so nobody else can take it.
        #expect(throws: TalkKeyError.self) { try TalkKey().use(first) }
    }

    @Test func aKeyIsFreedWithItsOwner() throws {
        do { try TalkKey().use(first) }
        try TalkKey().use(first)
    }
}
