import Foundation
import JarvisCore

/// Apple's "Daniel" voice, for when his own voice cannot run.
enum SystemVoice {
    static func speak(_ text: String) async throws -> Spoken {
        let out = FileManager.default.temporaryDirectory.appending(path: "jarvis-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: out) }
        // Through stdin, so no text is ever read as an option. "[[" would be read as a command.
        let plain = text.replacingOccurrences(of: "[[", with: " ")
        let result = try await Shell.run(URL(filePath: "/usr/bin/say"),
                                         ["-v", "Daniel", "-o", out.path, "--data-format=LEI16@24000", "-f", "-"],
                                         input: Data(plain.utf8), timeout: .seconds(30))
        guard result.code == 0 else { throw VoiceError.failed("Apple's voice did not run") }
        let wav = try Data(contentsOf: out)
        let seconds = length(of: wav)
        return Spoken(wav: wav, words: WordTimes.byLength(text: text, seconds: seconds), seconds: seconds)
    }

    /// Seconds of 16-bit mono audio at 24,000 samples a second, from the WAV's own "data" part.
    private static func length(of wav: Data) -> Double {
        let bytes = [UInt8](wav)
        var i = 12
        while i + 8 <= bytes.count {
            let size = (0..<4).reduce(0) { $0 | Int(bytes[i + 4 + $1]) << (8 * $1) }
            if Array(bytes[i..<i + 4]) == Array("data".utf8) { return Double(min(size, bytes.count - i - 8)) / 48_000 }
            i += 8 + size + size % 2
        }
        return 0
    }
}
