@preconcurrency import AVFoundation
import CoreAudio

/// The Mac's own microphone, whatever headphones are connected: opening a Bluetooth headset's microphone spoils its sound.
public actor BuiltInMicrophone: SoundSource {
    private var session: AVCaptureSession?
    private var receiver: Receiver?
    private let queue = DispatchQueue(label: "local.jarvis.waiting")

    public init() {}

    public func start() async throws -> AsyncStream<AVAudioPCMBuffer> {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw MicrophoneError.denied }
        close()
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
        guard let device = all.first(where: { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) }) ?? AVCaptureDevice.default(for: .audio)
        else { throw MicrophoneError.noInput }
        let session = AVCaptureSession(), output = AVCaptureAudioDataOutput()
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw MicrophoneError.noInput }
        session.addInput(input)
        session.addOutput(output)
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false]
        let (stream, out) = AsyncStream.makeStream(of: AVAudioPCMBuffer.self)
        let receiver = Receiver(out, session)
        output.setSampleBufferDelegate(receiver, queue: queue)
        self.session = session
        self.receiver = receiver
        session.startRunning()
        guard session.isRunning else {
            close()
            throw MicrophoneError.noInput
        }
        return stream
    }

    public func stop() async { close() }

    private func close() {
        session?.stopRunning()
        receiver?.end()
        session = nil
        receiver = nil
    }

    private final class Receiver: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
        private let out: AsyncStream<AVAudioPCMBuffer>.Continuation
        private var watching: [any NSObjectProtocol] = []
        private var tenths = Tenths()               // used on the capture queue only
        init(_ out: AsyncStream<AVAudioPCMBuffer>.Continuation, _ session: AVCaptureSession) {
            self.out = out
            super.init()
            // The device went away or macOS took it: the stream ends, and he tries again.
            watching = [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification].map {
                NotificationCenter.default.addObserver(forName: $0, object: session, queue: nil) { _ in out.finish() }
            }
        }
        func end() {
            watching.forEach(NotificationCenter.default.removeObserver)
            watching = []
            out.finish()
        }
        func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard let description = sample.formatDescription else { return }
            let format = AVAudioFormat(cmAudioFormatDescription: description), count = AVAudioFrameCount(sample.numSamples)
            guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return }
            buffer.frameLength = count
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList) == noErr
            else { return }
            if let whole = tenths.add(buffer) { out.yield(whole) }
        }
    }
}

/// The microphone gives sound in scraps of about 10 ms. Waking the app for each one costs more than looking at the sound.
struct Tenths {
    private var filling: AVAudioPCMBuffer?

    /// About a tenth of a second, once there is that much. For sound with its samples in one block, as this microphone's.
    mutating func add(_ scrap: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let size = Int(scrap.format.streamDescription.pointee.mBytesPerFrame), wanted = AVAudioFrameCount(scrap.format.sampleRate / 10)
        if filling?.format != scrap.format { filling = nil }
        let into: AVAudioPCMBuffer
        if let filling { into = filling } else {
            guard let new = AVAudioPCMBuffer(pcmFormat: scrap.format, frameCapacity: wanted + 16_384) else { return scrap }
            into = new
            filling = new
        }
        guard into.frameLength + scrap.frameLength <= into.frameCapacity, let from = scrap.audioBufferList.pointee.mBuffers.mData,
              let to = into.mutableAudioBufferList.pointee.mBuffers.mData else { return scrap }
        memcpy(to + Int(into.frameLength) * size, from, Int(scrap.frameLength) * size)
        into.frameLength += scrap.frameLength
        guard into.frameLength >= wanted else { return nil }
        filling = nil
        return into
    }
}

/// Whether another app has a microphone open, as in a call. Needs no permission and hears nothing.
public enum OtherApps {
    /// Parts of macOS that always listen.
    private static let system = ["com.apple.corespeech", "com.apple.siri", "com.apple.assistant", "com.apple.accessibility", "com.apple.controlcenter"]
    /// Only taking dictation: no reason to stop waiting for his name, but no moment to speak either.
    private static let dictation = ["com.apple.speech", "com.apple.dictation", "com.microsoft.vscode", "com.todesktop", "com.apple.dt.xcode",
                                    "com.apple.terminal", "com.googlecode.iterm2", "com.anthropic."]
    static func counts(_ bundle: String, dictationToo: Bool = false) -> Bool {
        !(dictationToo ? system : system + dictation).contains { bundle.lowercased().hasPrefix($0) }
    }

    public static func useTheMicrophone() -> Bool { useTheMicrophone(dictationToo: false) }
    public static func hearTheOwner() -> Bool { useTheMicrophone(dictationToo: true) }

    private static func useTheMicrophone(dictationToo: Bool) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr else { return false }
        return list.contains { one in
            guard number(one, kAudioProcessPropertyIsRunningInput) == 1, number(one, kAudioProcessPropertyPID) != UInt32(getpid()) else { return false }
            return counts(name(one), dictationToo: dictationToo)
        }
    }
    private static func number(_ object: AudioObjectID, _ what: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0, size: UInt32 = 4
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
    private static func name(_ object: AudioObjectID) -> String {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr, let value else { return "" }
        return value.takeRetainedValue() as String
    }
}
