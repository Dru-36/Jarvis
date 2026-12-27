@preconcurrency import AVFoundation
import Testing
@testable import Ears

@Suite struct HisName {
    @Test(arguments: [("Hey Jarvis", ""), ("Hey, Jarvis.", ""), ("H Jarvis", ""), ("Hey Jarvis, what's running?", "what's running?"),
                      ("Okay Jarvis what changed in ledger api", "what changed in ledger api"), ("Hey job is", ""),
                      ("So I told him. Hey Jarvis, what's running?", "what's running?")])
    func calls(said: String, rest: String) { #expect(WakeWord.rest(of: said) == rest) }

    @Test(arguments: ["", "Hey", "Jarvis", "Hey Travis, what's up", "Hey guys, the jar is empty", "We should ask Jarvis about it", "Hey Marvin",
                      "A job is a job", "So hey, job is done", "Jarvis is slow today", "The service was good", "It is ok Jarvis can wait"])
    func leavesAlone(said: String) { #expect(WakeWord.rest(of: said) == nil) }

    @Test func onlyAtTheStartInsideAConversation() {
        #expect(WakeWord.without("Hey Jarvis, what's running?") == "what's running?")
        #expect(WakeWord.without("People say hey Jarvis to it") == "People say hey Jarvis to it")
    }

    @Test func dictationDoesNotCountAsACall() {
        for app in ["com.microsoft.VSCode.helper", "com.apple.CoreSpeech", "com.anthropic.claudefordesktop"] { #expect(!OtherApps.counts(app)) }
        #expect(OtherApps.counts("com.microsoft.VSCode.helper", dictationToo: true))       // he may not talk over it
        #expect(!OtherApps.counts("com.apple.CoreSpeech", dictationToo: true))
        for app in ["us.zoom.xos", "com.google.Chrome.helper", "com.microsoft.teams2", "com.apple.FaceTime", ""] { #expect(OtherApps.counts(app)) }
    }

    /// Two minutes of quick typing in a quiet room: six to nine clicks a second, each fading over about 25 ms.
    @Test func typingIsNotTalk() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        var gate = Gate(), starts = 0, plain = Gate(), plainStarts = 0, click: Float = 0, next = 0
        for _ in 0..<1200 {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
            buffer.frameLength = 1600
            for i in 0..<1600 {
                if next == 0 { click = Float.random(in: 0.02...0.1); next = Int.random(in: 1800...2700) }
                next -= 1
                click *= 0.993
                buffer.floatChannelData![0][i] = Float.random(in: -1...1) * (0.0012 + click)
            }
            if gate.hears(Gate.level(buffer), for: 0.1) { starts += 1 }
            if plain.hears(Ears.decibels(buffer), for: 0.1) { plainStarts += 1 }
        }
        print("TYPING \(starts) starts, \(plainStarts) by plain loudness")
        #expect(starts <= 2)
    }

    @Test func scrapsBecomeTenths() {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: true)!
        var tenths = Tenths(), out: [Float] = [], pieces = 0, next: Float = 0
        for _ in 0..<100 {
            let scrap = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 171)!
            scrap.frameLength = 171
            for i in 0..<171 { scrap.floatChannelData![0][i] = next; next += 1 }
            guard let whole = tenths.add(scrap) else { continue }
            pieces += 1
            out += (0..<Int(whole.frameLength)).map { whole.floatChannelData![0][$0] }
        }
        #expect(pieces == 10)
        #expect(out == (0..<out.count).map(Float.init) && out.count == 17_100)     // every sample, in order
    }

    @Test func steadyNoiseIsNotTalk() {
        var gate = Gate(), starts = 0
        for i in 0..<600 { if gate.hears(-42 + Float(i % 3), for: 0.02), i > 100 { starts += 1 } }
        #expect(starts == 0)
        for _ in 0..<20 { if gate.hears(-20, for: 0.02) { starts += 1 } }
        #expect(starts == 1)
    }
}

/// Made by the Mac's own voices, never played.
func spokenFile(_ text: String, _ voice: String) throws -> URL {
    try FileManager.default.createDirectory(at: Recordings.folder, withIntermediateDirectories: true)
    let file = Recordings.folder.appending(path: UUID().uuidString + ".wav")
    let p = try Process.run(URL(filePath: "/usr/bin/say"), arguments: ["-v", voice, "-o", file.path, "--file-format=WAVE", "--data-format=LEI16@16000",
                                                                      "[[slnc 700]] " + text + " [[slnc 3500]]"])
    p.waitUntilExit()
    #expect(p.terminationStatus == 0)
    return file
}

@Suite(.serialized) struct Waiting {
    struct Result: Sendable { var event: Waker.Event?; var looks = 0; var open = false }

    /// The first thing that comes of it, or nothing when the file ends.
    func wait(_ text: String, _ voice: String = "Daniel") async throws -> Result {
        let source = FileSource(try spokenFile(text, voice)), waker = Waker(source: source, shared: SharedSound(FileSource()))
        let events = await waker.listen()
        let first = Task { () -> Waker.Event? in
            for await e in events where e != .listening { return e }
            return nil
        }
        while await source.opened == 0 { try await Task.sleep(for: .milliseconds(20)) }
        await source.played()
        let looks = waker.looks.count
        try await Task.sleep(for: .milliseconds(300))
        await waker.stop()
        return Result(event: await first.value, looks: looks, open: await source.isOpen)
    }

    @Test func voices() async throws {
        try await withThrowingTaskGroup(of: (String, Result, Waker.Event).self) { group in
            for voice in ["Daniel", "Samantha", "Rishi"] {
                group.addTask { (voice, try await wait("Hey Jarvis.", voice), .called) }
                group.addTask { (voice, try await wait("Hey Jarvis, what is running right now?", voice), .asked) }
            }
            for try await (voice, r, wanted) in group {
                #expect(r.event == wanted, "\(voice)")
                #expect(!r.open, "\(voice)")            // stop closes even a question nobody took
            }
        }
    }

    @Test func notHim() async throws {
        try await withThrowingTaskGroup(of: (String, Result).self) { group in
            for text in ["Hey Travis, are you coming?", "Hey guys, the jar is on the table.", "We should ask Jarvis about it later.", "The service was very good."] {
                group.addTask { (text, try await wait(text)) }
            }
            for try await (text, r) in group {
                #expect(r.event == nil, "\(text)")
                #expect(r.looks >= 1, "\(text)")        // it was listened to
            }
        }
    }

    @Test func calledInTheMiddleOfTalk() async throws {
        let r = try await wait("We had dinner with the neighbours. [[slnc 700]] Hey Jarvis, what is running?")
        #expect(r.event == .asked)
    }

    @Test func silenceCostsNothing() async throws {
        let source = FileSource(), waker = Waker(source: source, shared: SharedSound(FileSource()))
        _ = await waker.listen()
        try await Task.sleep(for: .seconds(2))
        #expect(waker.looks.count == 0)
        #expect(await source.isOpen)
        await waker.stop()
        #expect(await !source.isOpen)
    }

    /// Taking the sound over must not end it, also when both use one microphone.
    @Test func theSoundGoesOnAfterItIsTakenOver() async throws {
        let source = FileSource(), shared = SharedSound(source), ears = Ears(source: shared)
        nonisolated(unsafe) let handed = try await (source as any SoundSource).start()
        await shared.hand(handed) { await source.stop() }
        let words = try await ears.listen()
        try await Task.sleep(for: .milliseconds(500))
        #expect(await source.isOpen)
        await ears.finish()
        for try await _ in words {}
        #expect(await !source.isOpen)
    }

    /// The whole question reaches the conversation, though he needed a second to know his name.
    @Test func noWordIsLost() async throws {
        let source = FileSource(try spokenFile("Hey Jarvis, what changed in the kite shop today?", "Daniel"))
        let shared = SharedSound(FileSource()), waker = Waker(source: source, shared: shared), ears = Ears(source: shared)
        for await event in await waker.listen() where event == .asked { break }
        let words = try await ears.listen()
        await source.played()
        await ears.finish()
        var final = ""
        for try await heard in words { if case .final(let text) = heard { final = text } }
        let question = WakeWord.without(final).lowercased()
        #expect(question.hasPrefix("what changed in the kite shop today"), "\(final)")
        #expect(await !source.isOpen)
    }

    @Test func anotherAppTakesTheMicrophone() async throws {
        let calls = Counter(), source = FileSource()
        let waker = Waker(source: source, shared: SharedSound(FileSource()), busy: { calls.add(); return calls.count >= 2 && calls.count < 5 })
        var seen: [Waker.Event] = []
        for await event in await waker.listen() {
            seen.append(event)
            if seen.count == 3 { break }
            if event == .paused { #expect(await !source.isOpen) }
        }
        #expect(seen == [.listening, .paused, .listening])
        await waker.stop()
    }
}
