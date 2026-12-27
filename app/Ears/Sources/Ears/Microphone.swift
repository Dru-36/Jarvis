@preconcurrency import AVFoundation

public enum MicrophoneError: Error, Sendable { case denied, noInput }

/// The Mac's microphone, open only between `start` and `stop`.
public actor Microphone: SoundSource {
    private var engine: AVAudioEngine?
    private var output: AsyncStream<AVAudioPCMBuffer>.Continuation?
    private var changes: (any NSObjectProtocol)?

    public init() {}

    /// The first time, macOS asks the owner for permission.
    public func start() async throws -> AsyncStream<AVAudioPCMBuffer> {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw MicrophoneError.denied }
        close()
        // A new engine each time picks up whatever input device is current.
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MicrophoneError.noInput }
        let (stream, output) = AsyncStream.makeStream(of: AVAudioPCMBuffer.self)
        Self.tap(input, format: format, into: output)
        // Headphones unplugged or a new input device: the engine stops, so end the recording.
        changes = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in output.finish() }
        self.engine = engine
        self.output = output
        do {
            engine.prepare()
            try engine.start()
        } catch {
            close()
            throw error
        }
        return stream
    }

    public func stop() async { close() }

    private func close() {
        if let changes { NotificationCenter.default.removeObserver(changes) }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        output?.finish()
        engine = nil
        output = nil
        changes = nil
    }

    // Outside the actor, because the tap runs on the audio thread.
    private static func tap(_ node: AVAudioInputNode, format: AVAudioFormat,
                            into output: AsyncStream<AVAudioPCMBuffer>.Continuation) {
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            // The engine reuses its buffer, so hand on a copy.
            if let copy = buffer.copy() as? AVAudioPCMBuffer { output.yield(copy) }
        }
    }
}
