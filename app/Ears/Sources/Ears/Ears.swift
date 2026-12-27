@preconcurrency import AVFoundation
import Speech

public enum Heard: Sendable { case partial(String), level(Float), final(String) }

/// Where sound comes from. `stop` must end the stream that `start` gave.
public protocol SoundSource: Sendable {
    func start() async throws -> AsyncStream<AVAudioPCMBuffer>
    func stop() async
}

public enum EarsError: Error, Sendable { case speechUnavailable }

/// Turns one press of the talk key into words, on this Mac.
///
/// `listen` opens the source. `finish` closes it, and the stream then ends with `.final`.
/// `cancel` closes it and ends the stream with no `.final`.
public actor Ears {
    private let source: SoundSource
    private let wanted: Locale?
    private var round = 0
    private var work: Task<Void, Never>?
    private var output: AsyncThrowingStream<Heard, Error>.Continuation?
    private var released = false
    private var lastSwitch: Task<Void, Never>?

    public init(source: SoundSource, locale: Locale? = nil) {
        self.source = source
        self.wanted = locale
    }

    public func listen() async throws -> AsyncThrowingStream<Heard, Error> {
        await cancel()
        round += 1
        let mine = round
        released = false
        let (stream, output) = AsyncThrowingStream.makeStream(of: Heard.self)
        self.output = output

        // The source opens first, so the first words are kept while the recogniser gets ready.
        let audio: AsyncStream<AVAudioPCMBuffer>?
        do {
            audio = try await inTurn { [self] in
                await isWanted(mine) ? try await source.start() : nil
            }
        } catch {
            output.finish(throwing: error)
            throw error
        }
        guard let audio, round == mine else {   // cancelled, or finished before it could open
            await closeSource()
            if round == mine { output.yield(.final("")) }
            output.finish()
            return stream
        }
        if released { await closeSource() }     // the key came up while the source was opening

        let wanted = wanted
        nonisolated(unsafe) let recording = audio     // only the task below reads it
        work = Task {
            do {
                try await Self.transcribe(recording, wanted: wanted, into: output)
                output.finish()
            } catch {
                output.finish(throwing: error)
            }
            await self.ended(mine)
        }
        output.onTermination = { [weak self] reason in
            if case .cancelled = reason { Task { await self?.cancel(mine) } }
        }
        return stream
    }

    public func finish() async {
        released = true
        await closeSource()
    }

    public func cancel() async {
        round += 1
        work?.cancel()
        work = nil
        output?.finish()
        output = nil
        await closeSource()
    }

    private func cancel(_ which: Int) async {
        if which == round { await cancel() }
    }

    private func isWanted(_ which: Int) -> Bool { which == round && !released }

    // The source ended by itself, or with `finish`. Either way it must not stay open.
    private func ended(_ which: Int) async {
        if which == round { await closeSource() }
    }

    private func closeSource() async {
        try? await inTurn { [source] in await source.stop() }
    }

    // Opening and closing happen strictly in the order asked, even when a quick tap
    // releases the key while the source is still opening.
    private func inTurn<T: Sendable>(_ job: @escaping @Sendable () async throws -> T) async throws -> T {
        let before = lastSwitch
        let task = Task {
            await before?.value
            return try await job()
        }
        lastSwitch = Task { _ = await task.result }
        return try await task.value
    }

    private static func transcribe(_ audio: AsyncStream<AVAudioPCMBuffer>, wanted: Locale?,
                                   into output: AsyncThrowingStream<Heard, Error>.Continuation) async throws {
        guard let locale = await locale(wanted) else { throw EarsError.speechUnavailable }

        // Without "fastResults" nothing is heard before the end of a question of under three seconds, and Claude starts late.
        // A second, careful reading beside it doesn't help: both share one engine, and either setting may win.
        let text = Recogniser.transcriber(locale)
        try await install(text, locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [text]) else {
            throw EarsError.speechUnavailable
        }
        let analyzer = SpeechAnalyzer(modules: [text])
        let (inputs, input) = AsyncStream.makeStream(of: AnalyzerInput.self)

        let words = Task {
            var settled = ""
            for try await result in text.results {
                let piece = String(result.text.characters)
                if result.isFinal { settled += piece }
                let soFar = tidy(result.isFinal ? settled : settled + piece)
                if !soFar.isEmpty { output.yield(.partial(soFar)) }
            }
            return tidy(settled)
        }
        do {
            try await analyzer.start(inputSequence: inputs)
            var converter: AVAudioConverter?
            var fed = false
            for await buffer in audio {
                if Task.isCancelled { break }
                output.yield(.level(level(buffer)))
                if converter?.inputFormat != buffer.format {
                    converter = AVAudioConverter(from: buffer.format, to: format)
                    converter?.primeMethod = .none
                }
                guard let converter, let converted = convert(buffer, with: converter) else { continue }
                input.yield(AnalyzerInput(buffer: converted))
                fed = true
            }
            input.finish()
            try Task.checkCancellation()
            if fed {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                output.yield(.final(try await words.value))
            } else {
                await analyzer.cancelAndFinishNow()
                words.cancel()
                output.yield(.final(""))
            }
        } catch {
            input.finish()
            words.cancel()
            await analyzer.cancelAndFinishNow()
            if !(error is CancellationError) { throw error }
        }
    }

    static func locale(_ wanted: Locale?) async -> Locale? {
        guard SpeechTranscriber.isAvailable else { return nil }
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted ?? .current) { return locale }
        return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_GB"))
    }

    static func install(_ text: SpeechTranscriber, _ locale: Locale) async throws {
        let installed = await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) }
        if !installed.contains(locale.identifier(.bcp47)),
           let request = try await AssetInventory.assetInstallationRequest(supporting: [text]) {
            try await request.downloadAndInstall()
        }
    }

    private static func tidy(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / buffer.format.sampleRate
        let room = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: room) else { return nil }
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            let next = pending
            pending = nil
            status.pointee = next == nil ? .noDataNow : .haveData
            return next
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }

    /// Loudness from 0 to 1, on a decibel scale from -50 dB up.
    private static func level(_ buffer: AVAudioPCMBuffer) -> Float { min(max((decibels(buffer) + 50) / 50, 0), 1) }

    static func decibels(_ buffer: AVAudioPCMBuffer) -> Float {
        let count = Int(buffer.frameLength)
        guard count > 0 else { return -100 }
        var sum: Float = 0
        if let samples = buffer.floatChannelData?[0] {
            for i in 0..<count { let s = samples[i * buffer.stride]; sum += s * s }
        } else if let samples = buffer.int16ChannelData?[0] {
            for i in 0..<count { let s = Float(samples[i * buffer.stride]) / 32768; sum += s * s }
        }
        return 10 * log10(max(sum / Float(count), 1e-10))
    }
}
