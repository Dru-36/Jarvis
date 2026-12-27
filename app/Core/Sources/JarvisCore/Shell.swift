import Foundation
import Synchronization

public struct ShellResult: Sendable {
    public var out: Data
    public var err: Data
    public var code: Int32

    public init(out: Data, err: Data, code: Int32) {
        self.out = out
        self.err = err
        self.code = code
    }
}

public enum ShellError: Error, Sendable { case notFound, timedOut }

public enum Shell {
    /// Runs one program with a clean environment and collects what it prints.
    public static func run(_ tool: URL, _ args: [String], in folder: String? = nil, input: Data? = nil,
                           timeout: Duration = .seconds(10)) async throws -> ShellResult {
        let cancelled = Flag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global().async {
                    continuation.resume(with: Result {
                        try runAndWait(tool, args, folder: folder, input: input, timeout: timeout, cancelled: cancelled)
                    })
                }
            }
        } onCancel: {
            cancelled.set()
        }
    }

    public static var cleanEnvironment: [String: String] {
        let own = ProcessInfo.processInfo.environment
        return [
            "HOME": own["HOME"] ?? NSHomeDirectory(),
            "USER": own["USER"] ?? NSUserName(),
            "PATH": own["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": own["TMPDIR"] ?? NSTemporaryDirectory(),
            "LANG": own["LANG"] ?? "en_US.UTF-8",
        ]
    }

    public static func findClaude(home: URL) -> URL? {
        let places = [
            home.appending(path: ".local/bin/claude"),
            URL(filePath: "/usr/local/bin/claude"),
            URL(filePath: "/opt/homebrew/bin/claude"),
        ]
        return places.first { isProgram($0) }
    }

    private static func isProgram(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
            && !isFolder.boolValue && FileManager.default.isExecutableFile(atPath: url.path)
    }

    private final class Flag: Sendable {
        private let value = Atomic<Bool>(false)
        func set() { value.store(true, ordering: .relaxed) }
        var isSet: Bool { value.load(ordering: .relaxed) }
    }

    private static func runAndWait(_ tool: URL, _ args: [String], folder: String?, input: Data?,
                                   timeout: Duration, cancelled: Flag) throws -> ShellResult {
        if cancelled.isSet { throw CancellationError() }
        guard isProgram(tool) else { throw ShellError.notFound }

        let process = Process()
        process.executableURL = tool
        process.arguments = args
        process.environment = cleanEnvironment
        if let folder { process.currentDirectoryURL = URL(filePath: folder, directoryHint: .isDirectory) }
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        let inPipe = input == nil ? nil : Pipe()
        process.standardInput = inPipe ?? FileHandle.nullDevice
        do { try process.run() } catch { throw ShellError.notFound }

        // One loop writes the input and reads both outputs, so no full pipe can stall the program.
        var toWrite = inPipe?.fileHandleForWriting
        if let fd = toWrite?.fileDescriptor {
            _ = fcntl(fd, F_SETNOSIGPIPE, 1)
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        }
        var written = 0
        var data = [Data(), Data()]
        var open = [outPipe.fileHandleForReading.fileDescriptor, errPipe.fileHandleForReading.fileDescriptor]
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        var exited: ContinuousClock.Instant?

        while true {
            if cancelled.isSet || (exited == nil && clock.now >= deadline) {
                stop(process)
                if cancelled.isSet { throw CancellationError() }
                throw ShellError.timedOut
            }

            // poll ignores entries whose descriptor is negative.
            var fds = open.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            fds.append(pollfd(fd: toWrite?.fileDescriptor ?? -1, events: Int16(POLLOUT), revents: 0))
            _ = poll(&fds, nfds_t(fds.count), 10)

            for i in 0..<2 where fds[i].revents != 0 {
                let n = read(open[i], &buffer, buffer.count)
                if n > 0 { data[i].append(contentsOf: buffer[0..<n]) }
                else if n == 0 || errno != EINTR { open[i] = -1 }
            }
            if fds[2].revents != 0, let handle = toWrite, let input {
                let n = input.dropFirst(written).withUnsafeBytes { write(handle.fileDescriptor, $0.baseAddress, $0.count) }
                if n > 0 { written += n }
                if written >= input.count || (n < 0 && errno != EAGAIN && errno != EINTR) {
                    try? handle.close()
                    toWrite = nil
                }
            }

            if !process.isRunning {
                if open == [-1, -1] { break }
                // Something the program started may still hold the pipes. Don't wait for it.
                if let exited { if clock.now - exited > .milliseconds(500) { break } }
                else { exited = clock.now }
            }
        }
        let status = process.terminationStatus
        return ShellResult(out: data[0], err: data[1],
                           code: process.terminationReason == .uncaughtSignal ? 128 + status : status)
    }

    private static func stop(_ process: Process) {
        let pid = process.processIdentifier
        let ownGroup = getpgid(pid) == pid
        kill(ownGroup ? -pid : pid, SIGTERM)
        for _ in 0..<20 where process.isRunning { usleep(10_000) }
        if process.isRunning || ownGroup { kill(ownGroup ? -pid : pid, SIGKILL) }
        // Not waitUntilExit: it can miss the end of the program and then wait for ever.
        for _ in 0..<200 where process.isRunning { usleep(10_000) }
    }
}
