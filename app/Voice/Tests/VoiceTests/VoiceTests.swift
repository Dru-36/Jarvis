// These use the real voice files (run tools/get-voice.sh first) on a throwaway copy of them.
import AppKit
import JarvisCore
import Testing
@testable import Voice

/// app/Voice
private let package = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../..").standardizedFileURL
private let securityTests = package.appending(path: "../../docs/security-tests").standardizedFileURL
private let list = securityTests.appending(path: "voice-files.json")
private let profile = package.appending(path: "voice.sb")
private let realVoice = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Library/Application Support/Jarvis/voice")

private struct Entry: Decodable { var path: String; var from: String }
private struct Entries: Decodable { var files: [Entry] }

/// A made-up Jarvis.app, voice folder and home for the voice. It lives under /Users like the real
/// ones, because the rules treat the temporary folder differently.
private struct Sandbox {
    let root = package.appending(path: ".build/voice-tests/\(UUID().uuidString)")
    var app: URL { root.appending(path: "a b/Jarvis.app") }
    var program: URL { app.appending(path: "Contents/Helpers/voicebox") }
    var voice: URL { root.appending(path: "a b/voice") }
    var own: URL { root.appending(path: "a b/own") }
    var record: URL { root.appending(path: "a b/voice-made.json") }
    var check: FileCheck { FileCheck(list: list, files: voice, record: record) }

    init() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: own, withIntermediateDirectories: true)
        try Data("""
            <plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.fake.test</string></dict></plist>
            """.utf8).write(to: app.appending(path: "Contents/Info.plist"))
        // Only the listed downloads, copied the cheap way.
        for entry in try JSONDecoder().decode(Entries.self, from: Data(contentsOf: list)).files
        where entry.from != "made on this Mac" {
            let to = voice.appending(path: entry.path)
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: realVoice.appending(path: entry.path), to: to)
        }
    }

    func client() async throws -> VoiceClient {
        if !FileManager.default.fileExists(atPath: program.path) {
            try FileManager.default.copyItem(at: try await built.value, to: program)
        }
        return VoiceClient(program: program, profile: profile, files: voice, list: list, own: own)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

/// voicebox as it ships. A debug build is many times slower, so its times would mean nothing.
/// It has a build folder of its own, because `swift test` holds the usual one. Slow the first time.
private let built = Task { () throws -> URL in
    let scratch = package.appending(path: ".build/as-shipped")
    let result = try await Shell.run(
        URL(filePath: "/usr/bin/swift"),
        ["build", "-c", "release", "-j", "6", "--product", "voicebox",
         "--package-path", package.path, "--scratch-path", scratch.path],
        timeout: .seconds(600))
    guard result.code == 0 else {
        throw BuildFailed(said: String(decoding: result.out.suffix(2000), as: UTF8.self))
    }
    return scratch.appending(path: "release/voicebox")
}
private struct BuildFailed: Error { var said: String }

private func timed<T>(_ work: () async throws -> T) async rethrows -> (T, Int) {
    let clock = ContinuousClock()
    let start = clock.now
    let value = try await work()
    let d = (clock.now - start).components
    return (value, Int(d.seconds) * 1000 + Int(d.attoseconds / 1_000_000_000_000_000))
}

private func refusal(_ check: FileCheck) -> String {
    do { try check.check(); return "" } catch { return "\(error)" }
}

private func inOrder(_ spoken: Spoken) -> Bool {
    let words = spoken.words
    return words.allSatisfy { $0.start >= 0 && $0.end > $0.start && $0.end <= spoken.seconds + 0.001 }
        && zip(words, words.dropFirst()).allSatisfy { $1.start > $0.start }
}

@Suite(.serialized) struct VoiceTests {
    private let someFile = "kokoro/g2p_vocab.json"

    @Test func alteredFileIsRefused() throws {
        let box = try Sandbox(); defer { box.remove() }
        #expect(refusal(box.check) == "")
        let file = box.voice.appending(path: someFile)
        var data = try Data(contentsOf: file)
        data[10] ^= 1
        try data.write(to: file)
        #expect(refusal(box.check).contains("altered file \(someFile)"))
    }

    @Test func missingFileIsRefused() throws {
        let box = try Sandbox(); defer { box.remove() }
        try FileManager.default.removeItem(at: box.voice.appending(path: someFile))
        #expect(refusal(box.check).contains("missing file \(someFile)"))
    }

    @Test func extraFileIsRefused() throws {
        let box = try Sandbox(); defer { box.remove() }
        try Data("made up".utf8).write(to: box.voice.appending(path: "kokoro/planted.bin"))
        #expect(refusal(box.check).contains("extra file kokoro/planted.bin"))
    }

    @Test func alteredVoiceStartsNothingAndAppleSpeaks() async throws {
        let box = try Sandbox(); defer { box.remove() }
        try Data("made up".utf8).write(to: box.voice.appending(path: "kokoro/planted.bin"))
        let client = try await box.client()
        await #expect(throws: FileCheckError.self) { try await client.prepare() }
        // He leaves things in his home folder as soon as he runs, so an empty one shows he never did.
        #expect(try FileManager.default.contentsOfDirectory(atPath: box.own.path).isEmpty)
        let spoken = try await client.speak("Two are working.")
        #expect(await client.usingFallback)
        #expect(await client.processID == nil)
        #expect(spoken.seconds > 0.5 && spoken.words.count == 3)
    }

    @Test func startsQuicklyAndSpeaksQuickly() async throws {
        let box = try Sandbox(); defer { box.remove() }
        let first = try await box.client()
        let (_, firstStart) = try await timed { try await first.prepare() }

        let second = try await box.client()
        let (_, secondStart) = try await timed { try await second.prepare() }
        let text = "Two sessions are working, one needs you, and the trip planner has finished."
        _ = try await second.speak("Two are working.")
        let (spoken, line) = try await timed { try await second.speak(text) }
        print("TIMES first start \(firstStart) ms, second start \(secondStart) ms, "
              + "a line of \(String(format: "%.1f", spoken.seconds)) s \(line) ms")
        #expect(await !second.usingFallback)
        #expect(spoken.seconds > 4 && spoken.seconds < 7)
        #expect(secondStart < 2000)
        #expect(line < 150)

        // A long sentence needs one more model. It must not add files after they were recorded.
        _ = try await second.speak("The ledger session has been working for twelve minutes and it is now running "
            + "the tests while the trip planner waits for you to choose between the two hotels near the station")
        #expect(await !second.usingFallback)

        // What the first start built is recorded, and an altered one is refused like any other file.
        #expect(refusal(box.check) == "")
        let made = try JSONSerialization.jsonObject(with: Data(contentsOf: box.record)) as! [String: Any]
        let path = made.keys.sorted().first { $0.hasSuffix("model.mil") }!
        let handle = try FileHandle(forWritingTo: box.voice.appending(path: path))
        try handle.write(contentsOf: Data("x".utf8))
        try handle.close()
        #expect(refusal(box.check).contains("altered file"))
    }

    @Test(arguments: [
        ("Two are working. Trip planner finished.", ["Two are working. Trip planner finished."]),
        ("Sir, when a payment is refused, the shop emails the customer that the kite will be held for a day.",
         ["Sir, when a payment is refused,", "the shop emails the customer that the kite will be held for a day."]),
        ("One is done. The courier blocks a shop for a day after its fifth failed call on any working week in May. Good.",
         ["One is done.", "The courier blocks a shop for a day", "after its fifth failed call on any working week in May.", "Good."]),
        (String(repeating: "x", count: 200), [String(repeating: "x", count: 200)]),
        ("", []),
    ]) func longSentencesAreCutWhereOneBreathes(text: String, pieces: [String]) {
        #expect(Pieces.cut(text) == pieces)
        #expect(Pieces.cut(text).joined(separator: " ") == text)
    }

    /// A sentence of 90 letters or more made him take up to 1,035 MB for a moment, and three times as long.
    @Test func longSentencesNeedNoExtraMemory() async throws {
        let box = try Sandbox(); defer { box.remove() }
        try await box.client().prepare()            // the first start ever takes more, once
        let client = try await box.client()
        try await client.prepare()
        for text in ["Sir, when a payment is refused, the shop emails the customer that the kite will be held for a day.",
                     "Sir, I looked through the kite shop project and found no weather checks anywhere in it, so it does not appear to check the weather before sending a kite."] {
            let spoken = try await client.speak(text)
            #expect(spoken.words.map(\.text) == text.split(separator: " ").map(String.init))
            #expect(inOrder(spoken) && spoken.words[0].start > 0)
        }
        var usage = rusage_info_v4()
        let pid = try #require(await client.processID)
        let known = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        let most = Int(usage.ri_lifetime_max_phys_footprint / 1_000_000)
        print("MEMORY at most \(most) MB")
        #expect(known == 0 && most > 100 && most < 600)
        #expect(await !client.usingFallback)
    }

    @Test func wordTimesInOrder() async throws {
        let box = try Sandbox(); defer { box.remove() }
        let client = try await box.client()
        let spoken = try await client.speak("Two are working.")
        #expect(await !client.usingFallback)
        #expect(spoken.words.map(\.text) == ["Two", "are", "working."])
        #expect(inOrder(spoken))
        #expect(spoken.words[0].start > 0)     // from the voice's own timing: shared-out times start at 0
        #expect(spoken.wav.count == 44 + Int((spoken.seconds * 48_000).rounded()))

        let two = try await client.speak("The trip planner has finished. The ledger is waiting for you.")
        #expect(two.words.count == 11 && inOrder(two))
        #expect(two.words[0].start > 0)
    }

    @Test func wordTimesFallBack() async throws {
        let box = try Sandbox(); defer { box.remove() }
        let spoken = try await box.client().speak("It costs $45")
        #expect(spoken.words.map(\.text) == ["It", "costs", "$45"])
        #expect(inOrder(spoken))
    }

    @Test func restartsAfterACrash() async throws {
        let box = try Sandbox(); defer { box.remove() }
        let client = try await box.client()
        try await client.prepare()
        let old = try #require(await client.processID)
        kill(old, SIGKILL)
        let spoken = try await client.speak("Two are working.")
        #expect(await !client.usingFallback)
        #expect(await client.processID != old)
        #expect(spoken.words.count == 3 && spoken.words[0].start > 0)
    }

    /// S6. The files are checked at every start, not only at the first.
    @Test func filesAreCheckedAgainAfterACrash() async throws {
        let box = try Sandbox(); defer { box.remove() }
        let client = try await box.client()
        try await client.prepare()
        try Data("made up".utf8).write(to: box.voice.appending(path: "kokoro/planted.bin"))
        kill(try #require(await client.processID), SIGKILL)
        _ = try await client.speak("Two are working.")
        #expect(await client.usingFallback)
        #expect(await client.processID == nil)
    }

    @Test func unfinishedFirstStartIsBuiltAgain() async throws {
        let box = try Sandbox(); defer { box.remove() }
        try await box.client().prepare()
        try FileManager.default.removeItem(at: box.record)    // as if it stopped before recording
        let client = try await box.client()
        let spoken = try await client.speak("Two are working.")
        #expect(await !client.usingFallback)
        #expect(spoken.words.count == 3 && spoken.words[0].start > 0)
        #expect(refusal(box.check) == "")
    }

    @Test func givesUpAfterThreeCrashes() async throws {
        let box = try Sandbox(); defer { box.remove() }
        let client = try await box.client()
        try await client.prepare()
        var last: Spoken?
        for _ in 1...3 {
            #expect(await !client.usingFallback)
            kill(try #require(await client.processID), SIGKILL)
            last = try await client.speak("Two are working.")
        }
        #expect(await client.usingFallback)
        #expect(await client.processID == nil)
        let spoken = try #require(last)    // Apple's "Daniel"
        #expect(spoken.wav.starts(with: Data("RIFF".utf8)) && spoken.seconds > 0.5 && spoken.words.count == 3)
    }

    @Test func longTextIsCut() async throws {
        let box = try Sandbox(); defer { box.remove() }
        let long = String(repeating: "Everything is fine here. ", count: 200)
        #expect(long.count == 5000)
        let spoken = try await box.client().speak(long)
        let said = spoken.words.map(\.text).joined(separator: " ")
        #expect(said.count <= 300 && said.hasSuffix("here."))
    }

    // A stand-in program that never answers: the owner still gets every line, and he gives up in the end.
    @Test func hangingVoiceHandsOverToApple() async throws {
        let box = try Sandbox(); defer { box.remove() }
        let source = box.root.appending(path: "hang.c")
        try Data("#include <unistd.h>\nint main(void) { for (;;) pause(); }".utf8).write(to: source)
        let made = try await Shell.run(URL(filePath: "/usr/bin/cc"), [source.path, "-o", box.program.path], timeout: .seconds(30))
        try #require(made.code == 0)
        let client = VoiceClient(program: box.program, profile: profile, files: box.voice, list: list, own: box.own,
                                 startLimit: .milliseconds(300), lineLimit: .milliseconds(300))
        for turn in 1...3 {
            let (spoken, took) = try await timed { try await client.speak("Two are working.") }
            #expect(spoken.words.count == 3 && took < 5000)
            #expect(await client.usingFallback == (turn == 3))
        }
        #expect(await client.processID == nil)
    }

    @Test func swappedHomeFolderIsRefused() async throws {
        let box = try Sandbox(); defer { box.remove() }
        let elsewhere = box.root.appending(path: "private")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.removeItem(at: box.own)
        try FileManager.default.createSymbolicLink(at: box.own, withDestinationURL: elsewhere)
        let client = try await box.client()
        await #expect(throws: VoiceError.self) { try await client.prepare() }
        #expect(await client.processID == nil)
    }

    @Test func madeUpAnswersAreNotTrusted() {
        let good = [SpokenWord(text: "Two", start: 0.1, end: 0.2), SpokenWord(text: "work.", start: 0.3, end: 0.9)]
        #expect(Voicebox.trusted(good, text: "Two work.", seconds: 1) == good)
        var invented = good; invented[1].text = "approved."
        var late = good; late[1].end = 1e300
        var odd = good; odd[0].start = -.infinity
        for bad in [invented, late, odd, []] {
            let words = Voicebox.trusted(bad, text: "Two work.", seconds: 1)
            #expect(words.map(\.text) == ["Two", "work."] && words.last!.end <= 1.001)
        }
        #expect(!Voicebox.isOurAudio(Data(repeating: 65, count: 100)))
        #expect(!Voicebox.isOurAudio(Data()))
    }

    // MARK: - The lock-down, tried from inside by a small program

    @Test func lockedProgramCannotGetOut() async throws {
        let fm = FileManager.default
        let root = package.appending(path: ".build/voice-tests/\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let app = root.appending(path: "a b/Jarvis.app"), voice = root.appending(path: "a b/voice")
        let own = root.appending(path: "a b/own")
        for folder in [app.appending(path: "Contents/MacOS"), voice, own] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let source = root.appending(path: "probe.swift")
        try Data(probeSource.utf8).write(to: source)
        let probe = app.appending(path: "Contents/MacOS/probe")
        let built = try await Shell.run(URL(filePath: "/usr/bin/swiftc"), [source.path, "-o", probe.path],
                                        timeout: .seconds(90))
        try #require(built.code == 0, "\(String(decoding: built.err, as: UTF8.self))")

        func real(_ url: URL) -> String { String(cString: realpath(url.path, nil)!) }
        let rules = ["-D", "APP=\(real(app))", "-D", "VOICE=\(real(voice))", "-D", "OWN=\(real(own))",
                     "-D", "PROGRAM=\(real(probe))", "-f", profile.path, real(probe)]
        // 0: it got through. 1: the Mac refused. Anything else: the try itself went wrong.
        func locked(_ what: String, _ target: String) async throws -> Int32 {
            try await Shell.run(URL(filePath: "/usr/bin/sandbox-exec"), rules + [what, target],
                                timeout: .seconds(20)).code
        }
        func free(_ what: String, _ target: String) async throws -> Int32 {
            try await Shell.run(probe, [what, target], timeout: .seconds(20)).code
        }

        // The program itself works under the rules.
        #expect(try await locked("write", real(own) + "/allowed") == 0)

        let zshrc = fm.homeDirectoryForCurrentUser.appending(path: ".zshrc").path
        try #require(fm.fileExists(atPath: zshrc))      // only looks that it is there
        #expect(try await locked("read", zshrc) == 1)   // tries to open it, never reads or prints it

        if try await free("connect", "1.1.1.1") != 0 { print("NOTE no internet here, so that check proves nothing") }
        #expect(try await locked("connect", "1.1.1.1") == 1)

        #expect(try await free("start", "/bin/ls") == 0)
        #expect(try await locked("start", "/bin/ls") == 1)

        let shared = "/private/tmp/jarvis-lock-test-\(UUID().uuidString)"
        defer { try? fm.removeItem(atPath: shared) }
        #expect(try await locked("write", shared) == 1)
        #expect(try await locked("write", real(app) + "/planted") == 1)
        // Other apps' temporary files, tried on one the test made.
        let temporary = fm.temporaryDirectory.appending(path: "jarvis-lock-test-\(UUID().uuidString)")
        try Data("made up".utf8).write(to: temporary)
        defer { try? fm.removeItem(at: temporary) }
        #expect(try await free("read", real(temporary)) == 0)
        #expect(try await locked("read", real(temporary)) == 1)
        #expect(try await locked("write", real(temporary)) == 1)
        #expect(!fm.fileExists(atPath: shared) && !fm.fileExists(atPath: app.path + "/planted"))

        // Another program's socket, a second process, and a signal.
        #expect(try await free("socket", "/var/run/mDNSResponder") == 0)
        #expect(try await locked("socket", "/var/run/mDNSResponder") == 1)
        #expect(try await free("fork", "-") == 0)
        #expect(try await locked("fork", "-") == 1)
        let me = "\(getpid())"
        #expect(try await free("signal", me) == 0)
        #expect(try await locked("signal", me) == 1)
        // He can't swap his folders for links.
        #expect(try await locked("swap", real(own)) == 1)
        #expect(try await locked("swap", real(voice)) == 1)

        #expect(try await locked("open", "/System/Applications/Calculator.app") == 1)

        // A clipboard of the test's own, never the owner's.
        let name = "jarvis-test-\(UUID().uuidString)"
        let board = NSPasteboard(name: .init(name))
        board.clearContents()
        board.setString("made up", forType: .string)
        defer { board.releaseGlobally() }
        #expect(try await free("paste", name) == 0)
        #expect(try await locked("paste", name) == 1)
    }
}

private let probeSource = #"""
import AppKit

let what = CommandLine.arguments[1], target = CommandLine.arguments[2]
func finish(_ through: Bool, refused: Bool = true) -> Never { exit(through ? 0 : refused ? 1 : 2) }

switch what {
case "read", "write":
    let fd = what == "read" ? open(target, O_RDONLY) : open(target, O_WRONLY | O_CREAT, 0o600)
    finish(fd >= 0, refused: errno == EPERM || errno == EACCES)
case "connect":
    let s = socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(443).bigEndian
    inet_pton(AF_INET, target, &address.sin_addr)
    var limit = timeval(tv_sec: 4, tv_usec: 0)
    setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    let result = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    finish(result == 0, refused: errno == EPERM)
case "start":
    var pid = pid_t()
    let arguments: [UnsafeMutablePointer<CChar>?] = [strdup(target), strdup("/"), nil]
    let quiet = open("/dev/null", O_WRONLY)
    dup2(quiet, 1)
    let error = posix_spawn(&pid, target, nil, nil, arguments, nil)
    finish(error == 0, refused: error == EPERM)
case "socket":
    let s = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(target.utf8)) }
    let result = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    finish(result == 0, refused: errno == EPERM)
case "fork":
    typealias Fork = @convention(c) () -> pid_t
    let pid = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "fork"), to: Fork.self)()
    if pid == 0 { _exit(0) }
    finish(pid > 0, refused: errno == EPERM)
case "signal":
    finish(kill(pid_t(target)!, SIGCONT) == 0, refused: errno == EPERM)     // harmless to a running program
case "swap":
    finish(rename(target, target + "-old") == 0 || rmdir(target) == 0, refused: errno == EPERM)
case "open":
    finish(LSOpenCFURLRef(URL(filePath: target) as CFURL, nil) == noErr)
case "paste":
    finish(NSPasteboard(name: .init(target)).string(forType: .string) == "made up")
default:
    exit(2)
}
"""#
