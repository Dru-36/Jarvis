import Foundation
import JarvisCore

enum VoiceError: Error {
    case died                 // the voice program stopped or talked nonsense
    case hung                 // it gave no answer in time
    case failed(String)       // it answered that it could not say this line
}

/// Starts the locked-down voice program and asks it for spoken lines.
public actor VoiceClient: Speaker {
    // Waiting for the program blocks, so this actor has a thread queue of its own.
    // It also means one line is asked for at a time.
    private let queue = DispatchSerialQueue(label: "jarvis.voice")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let program, profile, files, list, own: URL
    private let voice: String
    private var running: Voicebox?
    private var crashes: [ContinuousClock.Instant] = []
    private var failuresInARow = 0
    private let startLimit, lineLimit: Duration
    public private(set) var usingFallback = false

    /// - program: the built `voicebox`, inside Jarvis.app
    /// - profile: `voice.sb`
    /// - files: the voice folder
    /// - list: `voice-files.json`, with the folder `index-files` beside it
    /// - own: the voice program's home folder. A file `voice-made.json` is kept beside it.
    public init(program: URL, profile: URL, files: URL, list: URL, own: URL, voice: String = "bm_george") {
        self.init(program: program, profile: profile, files: files, list: list, own: own, voice: voice,
                  startLimit: .seconds(90), lineLimit: .seconds(10))
    }

    /// The limits are how long the first answer and later ones may take. The first start after a macOS
    /// update is slow again. Only the tests choose their own.
    init(program: URL, profile: URL, files: URL, list: URL, own: URL, voice: String = "bm_george",
         startLimit: Duration, lineLimit: Duration) {
        self.startLimit = startLimit
        self.lineLimit = lineLimit
        self.program = program
        self.profile = profile
        self.files = files
        self.list = list
        self.own = own
        self.voice = voice
    }

    private var check: FileCheck {
        FileCheck(list: list, files: files,
                  record: own.deletingLastPathComponent().appending(path: "voice-made.json"))
    }

    /// Checks the files and starts his voice. The first start ever takes up to half a minute.
    /// Throws when his own voice cannot run. `speak` still works then, with Apple's voice.
    public func prepare() async throws {
        if usingFallback { return }
        if running?.isRunning == true { return }
        _ = try ask("Ready.")
    }

    public func speak(_ text: String) async throws -> Spoken {
        let line = Speech.clean(text, limit: 300)
        attempts: while !usingFallback {
            do {
                return try ask(line)
            } catch VoiceError.died {
                continue          // counted in ask, which gives up after three
            } catch VoiceError.hung {
                break attempts    // the owner has waited long enough: Apple's voice says this line
            } catch {
                usingFallback = running == nil   // no start at all, say altered files
                break attempts    // Apple's voice says this one line
            }
        }
        return try await SystemVoice.speak(line)
    }

    private func ask(_ line: String) throws -> Spoken {
        do {
            let box: Voicebox
            if let running {
                box = running
            } else {
                try check.check()
                box = try start()
                running = box
            }
            let spoken = try box.ask(line, voice: voice, within: box.answered ? lineLimit : startLimit)
            if !box.recorded {
                do { try check.remember() } catch { stop(); throw error }
                box.recorded = true
            }
            failuresInARow = 0
            return spoken
        } catch let error as VoiceError {
            if case .failed = error { throw error }
            stop()
            failuresInARow += 1
            let now = ContinuousClock.now
            crashes = crashes.filter { now - $0 < .seconds(60) } + [now]
            // Slow failures are spread over more than a minute, so count those in a row too.
            if crashes.count >= 3 || failuresInARow >= 3 { usingFallback = true }
            throw error
        }
    }

    private func start() throws -> Voicebox {
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let program = try Self.real(program)
        let own = try Self.realFolder(own)
        let files = try Self.realFolder(files)
        // The app's own folder: the nearest "Something.app" above the program, else the program's folder.
        var app = URL(filePath: program).deletingLastPathComponent()
        while app.path != "/" && app.pathExtension != "app" { app.deleteLastPathComponent() }
        if app.path == "/" { app = URL(filePath: program).deletingLastPathComponent() }

        var environment = Shell.cleanEnvironment
        environment["HOME"] = own
        environment["CFFIXED_USER_HOME"] = own
        return try Voicebox(
            ["-D", "APP=\(app.path)", "-D", "VOICE=\(files)", "-D", "OWN=\(own)", "-D", "PROGRAM=\(program)",
             "-f", profile.path, program, files],
            environment: environment, folder: own)
    }

    /// The path with every link resolved, which is what the lock-down rules compare against.
    private static func real(_ url: URL) throws -> String {
        guard let path = realpath(url.path, nil) else { throw VoiceError.failed("\(url.path) is not there") }
        defer { free(path) }
        return String(cString: path)
    }

    /// The same, for a folder the voice can write in: that must not itself have become a link.
    private static func realFolder(_ url: URL) throws -> String {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw VoiceError.failed("\(url.path) is not a plain folder")
        }
        return try real(url)
    }

    private func stop() {
        running?.stop()
        running = nil
    }

    /// Only for the tests, which kill the program to see what happens.
    var processID: Int32? { running?.pid }
}

/// One running voice program. Only ever used from the client's queue.
final class Voicebox {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let ended = DispatchGroup()
    private var buffer = Data()
    private var next = 0
    var recorded = false
    var answered: Bool { next > 0 }

    var pid: Int32 { process.processIdentifier }
    var isRunning: Bool { process.isRunning }

    init(_ arguments: [String], environment: [String: String], folder: String) throws {
        process.executableURL = URL(filePath: "/usr/bin/sandbox-exec")
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(filePath: folder, directoryHint: .isDirectory)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let ended = ended
        ended.enter()
        process.terminationHandler = { _ in ended.leave() }
        do { try process.run() } catch { ended.leave(); throw error }
    }

    deinit { stop() }

    func stop() {
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            // Not waitUntilExit: it can miss the end of the program and then wait for ever.
            _ = ended.wait(timeout: .now() + 2)
        }
    }

    private struct Request: Encodable { var id: Int; var text: String; var voice: String }
    private struct Answer: Decodable {
        var id: Int; var ok: Bool; var bytes: Int?; var words: [SpokenWord]?; var why: String?
    }

    func ask(_ text: String, voice: String, within limit: Duration) throws -> Spoken {
        next += 1
        var line = try JSONEncoder().encode(Request(id: next, text: text, voice: voice))
        line.append(10)
        do { try input.fileHandleForWriting.write(contentsOf: line) } catch { throw VoiceError.died }

        // This clock stops while the Mac sleeps, so sleep doesn't look like a hang.
        let deadline = SuspendingClock.now + limit
        var end = buffer.firstIndex(of: 10)
        while end == nil {
            guard buffer.count < 1_000_000 else { throw VoiceError.died }
            try fill(deadline)
            end = buffer.firstIndex(of: 10)
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: buffer[buffer.startIndex..<end!]),
              answer.id == next else { throw VoiceError.died }
        buffer = Data(buffer[(end! + 1)...])
        guard answer.ok else { throw VoiceError.failed(answer.why ?? "it did not say why") }

        guard let count = answer.bytes, count >= 44, count < 20_000_000 else { throw VoiceError.died }
        while buffer.count < count { try fill(deadline) }
        let wav = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(count))
        guard Self.isOurAudio(wav) else { throw VoiceError.died }
        let seconds = Double(count - 44) / 48_000
        return Spoken(wav: wav, words: Self.trusted(answer.words ?? [], text: text, seconds: seconds), seconds: seconds)
    }

    /// Exactly the kind of file our program writes: 16-bit mono at 24,000 samples a second, nothing else inside.
    static func isOurAudio(_ wav: Data) -> Bool {
        let bytes = [UInt8](wav.prefix(44))
        guard bytes.count == 44, wav.count % 2 == 0 else { return false }
        func number(_ n: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) } }
        return bytes == Array("RIFF".utf8) + number(wav.count - 8) + Array("WAVEfmt ".utf8) + number(16)
            + [1, 0, 1, 0] + number(24_000) + number(48_000) + [2, 0, 16, 0] + Array("data".utf8) + number(wav.count - 44)
    }

    /// The display shows the words we asked for, never others, and only at times that make sense.
    static func trusted(_ words: [SpokenWord], text: String, seconds: Double) -> [SpokenWord] {
        let inOrder = words.allSatisfy { $0.start >= 0 && $0.end >= $0.start && $0.end <= seconds + 0.001 }
            && zip(words, words.dropFirst()).allSatisfy { $1.start >= $0.start }
        guard inOrder, words.map(\.text) == text.split(whereSeparator: \.isWhitespace).map(String.init) else {
            return WordTimes.byLength(text: text, seconds: seconds)
        }
        return words
    }

    private func fill(_ deadline: SuspendingClock.Instant) throws {
        let fd = output.fileHandleForReading.fileDescriptor
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            guard SuspendingClock.now < deadline else { throw VoiceError.hung }
            var fds = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0)]
            if poll(&fds, 1, 100) <= 0 { continue }
            let n = read(fd, &chunk, chunk.count)
            if n > 0 { buffer.append(contentsOf: chunk[0..<n]); return }
            if n < 0 && errno == EINTR { continue }
            break
        }
        throw VoiceError.died
    }
}
