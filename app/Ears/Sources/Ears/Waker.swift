@preconcurrency import AVFoundation
import Speech
import Synchronization

/// One microphone at a time: his own, or the sound that already holds the question when he was called in one breath.
public actor SharedSound: SoundSource {
    private let microphone: any SoundSource
    private var waiting: (stream: AsyncStream<AVAudioPCMBuffer>, close: @Sendable () async -> Void)?
    private var close: (@Sendable () async -> Void)?

    public init(_ microphone: any SoundSource) { self.microphone = microphone }

    func hand(_ stream: sending AsyncStream<AVAudioPCMBuffer>, close: @escaping @Sendable () async -> Void) async {
        await drop()
        nonisolated(unsafe) let stream = stream
        waiting = (stream, close)
    }
    /// Closes sound that was handed over and never used.
    public func drop() async {
        let old = waiting
        waiting = nil
        await old?.close()
    }
    public func start() async throws -> AsyncStream<AVAudioPCMBuffer> {
        guard let next = waiting else {
            close = { [microphone] in await microphone.stop() }
            return try await microphone.start()
        }
        waiting = nil
        close = next.close
        return next.stream
    }
    public func stop() async {
        let old = close             // only what was opened here: sound that is still waiting goes on
        close = nil
        await old?()
    }
}

/// Waits for "Hey Jarvis". Only when somebody starts to talk does it look at the words, for a few seconds, and then forgets them.
public actor Waker {
    public enum Event: Equatable, Sendable {
        case called                 // and then quiet: he may greet
        case asked                  // and the question goes on: its sound waits in `SharedSound`
        case paused, listening      // for the menu: another app has the microphone, or not
        case failed(MicrophoneError?)
    }
    private let source: any SoundSource
    private let shared: SharedSound
    private let locale: Locale?
    private let busy: @Sendable () -> Bool
    private var work: Task<Void, Never>?
    /// Recognisers started so far. Silence must start none.
    nonisolated let looks = Counter()

    public init(source: any SoundSource, shared: SharedSound, locale: Locale? = nil, busy: @escaping @Sendable () -> Bool = { false }) {
        self.source = source
        self.shared = shared
        self.locale = locale
        self.busy = busy
    }

    /// Listens until he is called or `stop`. Each call ends the one before it.
    public func listen() async -> AsyncStream<Event> {
        await stop()
        let (stream, out) = AsyncStream.makeStream(of: Event.self)
        work = Task { [source, shared, locale, busy, looks] in
            await Self.run(source, shared, locale, busy, looks, out)
            out.finish()
        }
        return stream
    }

    /// The microphone is closed when this returns, unless a conversation has already taken it over.
    public func stop() async {
        work?.cancel()
        await work?.value
        work = nil
        await shared.drop()
    }

    private static func run(_ source: any SoundSource, _ shared: SharedSound, _ wanted: Locale?, _ busy: @escaping @Sendable () -> Bool,
                            _ looks: Counter, _ out: AsyncStream<Event>.Continuation) async {
        while !Task.isCancelled {
            if busy() {
                out.yield(.paused)
                while busy(), !Task.isCancelled { try? await Task.sleep(for: .seconds(2)) }
                if Task.isCancelled { return }
            }
            do {
                guard let ready = try await Recogniser.prepare(wanted) else { throw EarsError.speechUnavailable }
                nonisolated(unsafe) let audio = try await source.start()
                out.yield(.listening)
                let handed = await watch(audio, source, shared, ready, busy, looks, out)     // also ends when cancelled
                if !handed { await source.stop() }
                if handed || Task.isCancelled { return }
            } catch {
                await source.stop()
                if Task.isCancelled { return }
                out.yield(.failed(error as? MicrophoneError))
                if case MicrophoneError.denied = error { return }
            }
            try? await Task.sleep(for: .seconds(2))         // the microphone went away, or another app wants it
        }
    }

    /// True when he was called. False when the sound ended or another app opened the microphone.
    private static func watch(_ audio: AsyncStream<AVAudioPCMBuffer>, _ source: any SoundSource, _ shared: SharedSound, _ ready: Recogniser.Ready,
                              _ busy: @Sendable () -> Bool, _ looks: Counter, _ out: AsyncStream<Event>.Continuation) async -> Bool {
        var gate = Gate()
        var recent: [AVAudioPCMBuffer] = [], recentLength = 0.0      // the moment before somebody starts
        var look: Look?
        var kept: [AVAudioPCMBuffer] = []
        var now = 0.0, began = 0.0, opened = 0.0, checked = 0.0, found: Double?
        var iterator = audio.makeAsyncIterator()

        while let buffer = await iterator.next() {
            if Task.isCancelled { look?.end(); return false }
            let length = Double(buffer.frameLength) / buffer.format.sampleRate
            now += length
            if now - checked >= 2 {
                checked = now
                if busy() { look?.end(); return false }
            }
            let starts = gate.hears(Gate.level(buffer), for: length)

            guard let current = look else {
                recent.append(buffer)
                recentLength += length
                while recentLength > 1.5, let first = recent.first {
                    recentLength -= Double(first.frameLength) / first.format.sampleRate
                    recent.removeFirst()
                }
                if starts, let new = await Look(ready) {
                    looks.add()
                    look = new
                    began = now
                    opened = now
                    found = nil
                    kept = recent
                    for old in recent { new.feed(old) }
                }
                continue
            }
            current.feed(buffer)
            kept.append(buffer)
            if starts { began = now }           // he may be called in the middle of other talk, after a breath
            let rest = WakeWord.rest(of: current.text)
            if rest != nil, found == nil { found = now }
            if let found {
                let talking = rest?.isEmpty == false
                // Quiet after his name: he greets. The words come up to a second late, so he waits that long for them.
                guard talking || gate.quiet > 0.9 && now - found > 0.5 || now - found > 2.5 else { continue }
                current.end()
                guard talking else {
                    await source.stop()
                    out.yield(.called)
                    return true
                }
                // From here the question belongs to the conversation, from its first word.
                let (stream, on) = AsyncStream.makeStream(of: AVAudioPCMBuffer.self)
                for old in kept { on.yield(old) }
                nonisolated(unsafe) var more = iterator
                Task {
                    while let buffer = await more.next() { on.yield(buffer) }
                    on.finish()
                }
                nonisolated(unsafe) let handed = stream
                await shared.hand(handed) {
                    await source.stop()
                    on.finish()
                }
                out.yield(.asked)
                return true
            }
            // Long talk is for somebody else. After the next breath he looks again.
            if now - began > 4 || gate.quiet > 1.6 || now - opened > 15 {
                current.end()
                look = nil
                kept = []
                recent = []
                recentLength = 0
            }
        }
        look?.end()
        return false
    }
}

/// Tells talking from the sound that is always there, such as a fan or music, and from short noises such as typing.
struct Gate {
    /// The loudness of the middle hundredth of a second, counted from quiet to loud: a click fills only a few of them, a voice most.
    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        let part = Int(buffer.format.sampleRate / 100), count = Int(buffer.frameLength)
        guard count >= part * 3, let samples = buffer.floatChannelData?[0] else { return Ears.decibels(buffer) }
        let parts = stride(from: 0, through: count - part, by: part).map { start in
            var sum: Float = 0
            for i in start..<(start + part) { let s = samples[i * buffer.stride]; sum += s * s }
            return sum / Float(part)
        }.sorted()
        return 10 * log10(max(parts[parts.count / 2], 1e-10))
    }

    private var floor: Float = -50
    private(set) var quiet = 10.0       // seconds since the last loud moment
    private var ready = true            // it has been quiet since the last start
    private var last: [(length: Double, loud: Bool)] = []       // half a second

    /// True once, when somebody has talked for a moment.
    mutating func hears(_ level: Float, for length: Double) -> Bool {
        let isLoud = level > max(floor + 8, -58)
        let speed = Float(length) * (level < floor ? 8 : 0.25)        // quick to follow quiet, slow to get used to noise
        floor += (max(level, -75) - floor) * min(speed, 1)
        quiet = isLoud ? 0 : quiet + length
        if quiet > 0.25 { ready = true }
        last.append((length, isLoud))
        while last.count > 1, last.reduce(0, { $0 + $1.length }) > 0.501 { last.removeFirst() }
        // "Hey Jarvis" is loud for most of its length.
        guard ready, last.reduce(0, { $0 + ($1.loud ? $1.length : 0) }) > 0.29 else { return false }
        ready = false
        return true
    }
}

public final class Counter: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    func add() { value.withLock { $0 += 1 } }
}

/// What is needed to start a recogniser at once.
enum Recogniser {
    struct Ready: @unchecked Sendable { var locale: Locale; var format: AVAudioFormat }
    static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }
    static func prepare(_ wanted: Locale?) async throws -> Ready? {
        guard let locale = await Ears.locale(wanted) else { return nil }
        let text = transcriber(locale)
        try await Ears.install(text, locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [text]) else { return nil }
        return Ready(locale: locale, format: format)
    }
}

/// A few seconds of listening for his name.
private final class Look: @unchecked Sendable {        // `feed` and `end` are called by one task only
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?
    private let heard = Mutex("")
    private var reading: Task<Void, Never>?

    var text: String { heard.withLock { $0 } }

    init?(_ ready: Recogniser.Ready) async {
        let words = Recogniser.transcriber(ready.locale)
        analyzer = SpeechAnalyzer(modules: [words])
        format = ready.format
        let (inputs, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.input = input
        do { try await analyzer.start(inputSequence: inputs) } catch { return nil }
        reading = Task { [weak self] in
            var settled = ""
            do {
                for try await result in words.results {
                    let piece = String(result.text.characters)
                    if result.isFinal { settled += piece }
                    let soFar = result.isFinal ? settled : settled + piece
                    self?.heard.withLock { $0 = soFar }
                }
            } catch {}
        }
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        if let converter, let ready = Ears.convert(buffer, with: converter) { input.yield(AnalyzerInput(buffer: ready)) }
    }

    func end() {
        input.finish()
        reading?.cancel()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}
