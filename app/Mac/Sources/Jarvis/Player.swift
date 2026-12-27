@preconcurrency import AVFoundation
import CoreAudio
import JarvisCore

/// The samples of a 16-bit WAV.
struct Wave {
    var rate: Double
    var samples: [Float]        // the first channel

    init(rate: Double, samples: [Float]) {
        self.rate = rate
        self.samples = samples
    }

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        func number(_ at: Int, _ size: Int) -> Int { (0..<size).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) } }
        guard bytes.count >= 44, bytes[0..<4].elementsEqual("RIFF".utf8), bytes[8..<12].elementsEqual("WAVE".utf8) else { return nil }
        var at = 12, format: (channels: Int, rate: Int)?
        while at + 8 <= bytes.count {
            let size = number(at + 4, 4), body = at + 8
            if bytes[at..<at + 4].elementsEqual("fmt ".utf8), body + 16 <= bytes.count {
                guard number(body + 14, 2) == 16 else { return nil }
                format = (number(body + 2, 2), number(body + 4, 4))
            } else if bytes[at..<at + 4].elementsEqual("data".utf8) {
                guard let format, format.channels > 0, format.rate > 0 else { return nil }
                let step = 2 * format.channels, count = min(size, bytes.count - body) / step
                rate = Double(format.rate)
                samples = (0..<count).map { Float(Int16(truncatingIfNeeded: number(body + $0 * step, 2))) / 32_768 }
                return
            }
            at = body + size + size % 2
        }
        return nil
    }

    /// Sixty values a second from 0 to 1, on a decibel scale from -45 dB up.
    var loudness: [Float] {
        let step = rate / 60
        return (0..<Int((Double(samples.count) / step).rounded(.up))).map { i in
            let part = samples[Int(Double(i) * step)..<min(samples.count, Int(Double(i + 1) * step))]
            guard !part.isEmpty else { return 0 }
            let power = part.reduce(0) { $0 + $1 * $1 } / Float(part.count)
            return min(max((10 * log10(max(power, 1e-10)) + 45) / 40, 0), 1)
        }
    }
}

/// Plays one line at a time on whatever output the Mac uses now.
@MainActor final class Player: Sound {
    private(set) var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    private var rate = 0.0
    private var changes: (any NSObjectProtocol)?
    private var token = 0
    private var ended: (@MainActor () -> Void)?
    private var line: (wave: Wave, started: ContinuousClock.Instant)?
    private var device: AudioDeviceID?
    var currentDevice: () -> AudioDeviceID? = Player.defaultOutput

    var muted = false { didSet { engine?.mainMixerNode.outputVolume = volume } }
    /// For Check.swift: everything runs as usual, with the volume at nothing.
    var silent = false { didSet { engine?.mainMixerNode.outputVolume = volume } }
    private var volume: Float { muted || silent ? 0 : 1 }

    func play(_ spoken: Spoken, began: @escaping @MainActor ([Float]) -> Void, ended: @escaping @MainActor () -> Void) {
        stop()
        let mine = token
        self.ended = ended
        line = nil
        let wave = Wave(spoken.wav)
        let loudness = wave?.loudness ?? []
        guard !muted, let wave, !wave.samples.isEmpty, let delay = sound(wave, mine) else {
            // Muted, no sound to play, or no output: the words still light up, in silence.
            began(loudness)
            after(spoken.seconds, mine) { $0.finish(mine) }
            return
        }
        line = (wave, .now + .seconds(delay))
        after(delay, mine) { _ in began(loudness) }
        // In case the output never says it is done.
        after(delay + Double(wave.samples.count) / wave.rate + 1, mine) { $0.finish(mine) }
    }

    func stop() {
        token += 1
        ended = nil
        node?.stop()
        letGoLater()
    }

    func reset() {
        letGo()
        finish(token)
    }

    /// The Mac stopped the engine. When headphones came out, or another output was chosen, this line ends and the
    /// next one uses the new output. Bluetooth headphones also change their quality just after the microphone
    /// closes; then the same output carries on with the rest of the line.
    func outputChanged() {
        let same = device != nil && device == currentDevice()
        letGo()
        guard same, let line, ended != nil else { return finish(token) }
        let at = max(0, line.started.duration(to: .now) / .seconds(1))
        let rest = Array(line.wave.samples.dropFirst(Int(at * line.wave.rate)))
        guard !rest.isEmpty, sound(Wave(rate: line.wave.rate, samples: rest), token) != nil else { return finish(token) }
    }

    private func letGo() {
        if let changes { NotificationCenter.default.removeObserver(changes) }
        changes = nil
        node?.stop()
        engine?.stop()
        node = nil
        engine = nil
        device = nil
    }

    private nonisolated static func defaultOutput() -> AudioDeviceID? {
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    private func finish(_ which: Int) {
        guard which == token, let ended else { return }
        token += 1
        self.ended = nil
        letGoLater()
        ended()
    }

    /// An idle output device costs power, so it is let go shortly after the last line.
    private func letGoLater() {
        guard engine != nil else { return }
        after(3, token) { if $0.ended == nil { $0.letGo() } }
    }

    private func after(_ seconds: Double, _ which: Int, _ job: @escaping @MainActor (Player) -> Void) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if let self, which == token { job(self) }
        }
    }

    /// Starts the sound. Gives the seconds until it is heard, or nil when there is no output.
    private func sound(_ wave: Wave, _ mine: Int) -> Double? {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: wave.rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(wave.samples.count)),
              let target = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = buffer.frameCapacity
        for (i, sample) in wave.samples.enumerated() { target[i] = sample }

        if engine?.isRunning != true || rate != wave.rate {
            letGo()
            open(format)
        }
        guard let engine, let node else { return nil }
        let from = ObjectIdentifier(node)
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                // An engine that was let go also says "done", in the middle of a line that carries on elsewhere.
                if let self, let node = self.node, ObjectIdentifier(node) == from { self.finish(mine) }
            }
        }
        let lead = 0.02
        node.play(at: AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: lead)))
        return lead + engine.outputNode.presentationLatency
    }

    private func open(_ format: AVAudioFormat) {
        let engine = AVAudioEngine(), node = AVAudioPlayerNode()
        guard engine.outputNode.outputFormat(forBus: 0).sampleRate > 0 else { return }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
        engine.prepare()
        do { try engine.start() } catch { return }
        self.engine = engine
        self.node = node
        rate = format.sampleRate
        changes = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.outputChanged() }
            }
        device = currentDevice()
    }
}
