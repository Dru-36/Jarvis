// His voice, as its own program. It only ever runs under voice.sb: no internet, no other programs,
// and none of the owner's files.
// One line of JSON in: {"id":1,"text":"…","voice":"bm_george"}
// One line of JSON out: {"id":1,"ok":true,"bytes":N,"words":[…]}, then exactly N bytes of WAV.
import FluidAudio
import Foundation
import JarvisCore
import Voice

// Keep a private copy of stdout for the answers, because Apple's code sometimes prints there.
let answers = FileHandle(fileDescriptor: dup(1), closeOnDealloc: false)
dup2(2, 1)
signal(SIGPIPE, SIG_IGN)

struct Request: Decodable { var id: Int; var text: String; var voice: String }
struct Answer: Encodable { var id: Int; var ok: Bool; var bytes: Int?; var words: [SpokenWord]?; var why: String? }

func send(_ answer: Answer, _ wav: Data = Data()) {
    var line = (try? JSONEncoder().encode(answer)) ?? Data()
    line.append(10)
    do { try answers.write(contentsOf: line + wav) } catch { exit(0) }   // nobody is listening any more
}

/// Sets the voice up from the files in `folder`. Nothing is ever downloaded.
func load(_ folder: URL) async throws -> (KokoroAneManager, [Int32: Character]) {
    ModelHub.offlineMode = true
    let voice = KokoroAneManager(variant: .english, defaultVoice: "bm_george", directory: folder, version: .v3)
    // One more model is only needed for long sentences. The first start has to build it now: built later,
    // it would be a new file after the files were recorded, and the next start would refuse the folder.
    let ane = "kokoro-82m-coreml/ANE-v3/8707eee7982d47e7d8010b20af482dff78ef3ca4/en"
    let first = !FileManager.default.fileExists(
        atPath: folder.appending(path: "\(ane)/base/KokoroAlbert.mlmodelc/coremldata.bin").path)
    try await voice.initialize(preloadVoices: ["bm_george"], prewarm: [.stages, .baseAlbert])

    // British pronunciations.
    let data = try Data(contentsOf: folder.appending(path: "kokoro/gb_lexicon_cache.json"))
    let parts = try JSONSerialization.jsonObject(with: data) as? [String: [String: [String]]] ?? [:]
    var lexicon: [String: String] = [:]
    for (_, part) in parts { for (word, sounds) in part { lexicon[word] = sounds.joined() } }
    await voice.setEnglishCustomLexicon(lexicon)
    if first {
        let long = String(repeating: "and the next one is still running while you wait ", count: 4)
        _ = try await voice.synthesizeDetailed(text: long + "today.", voice: "bm_george")
    }

    // The number the voice uses for each sound, turned around. The space between words is one of them.
    let en = folder.appending(path: "\(ane)/vocab.json")
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: en)) as? [String: Any] ?? [:]
    let map = json["vocab"] as? [String: Int] ?? json as? [String: Int] ?? [:]
    var sounds: [Int32: Character] = [:]
    for (mark, number) in map { sounds[Int32(number)] = mark.first }
    return (voice, sounds)
}

/// 16-bit mono WAV at 24,000 samples a second.
func wav(_ samples: [Float]) -> Data {
    var data = Data(capacity: 44 + samples.count * 2)
    func text(_ s: String) { data.append(contentsOf: Array(s.utf8)) }
    func number<T: FixedWidthInteger>(_ n: T) { withUnsafeBytes(of: n.littleEndian) { data.append(contentsOf: $0) } }
    text("RIFF"); number(UInt32(36 + samples.count * 2)); text("WAVE")
    text("fmt "); number(UInt32(16)); number(UInt16(1)); number(UInt16(1))
    number(UInt32(24_000)); number(UInt32(48_000)); number(UInt16(2)); number(UInt16(16))
    text("data"); number(UInt32(samples.count * 2))
    for s in samples { number(Int16(max(-1, min(1, s.isFinite ? s : 0)) * 32767)) }
    return data
}

var loaded: (KokoroAneManager, [Int32: Character])?

while let line = readLine() {
    guard let request = try? JSONDecoder().decode(Request.self, from: Data(line.utf8)) else {
        send(Answer(id: 0, ok: false, why: "that line was not a request"))
        continue
    }
    do {
        if loaded == nil { loaded = try await load(URL(filePath: CommandLine.arguments[1])) }
    } catch {
        send(Answer(id: request.id, ok: false, why: "the voice did not start: \(error)"))
        exit(1)
    }
    let (voice, sounds) = loaded!
    do {
        // Cut again here, so this program never reads out text of any length.
        let text = Speech.clean(request.text, limit: 300)
        var samples: [Float] = [], words: [SpokenWord] = []
        let pieces = Pieces.cut(text)
        for (i, piece) in pieces.enumerated() {
            let result = try await voice.synthesizeDetailed(text: piece, voice: request.voice)
            // 0 is the silence before and after each piece, which also parts words.
            let marks = String(result.inputIds.map { $0 == 0 ? " " : sounds[$0] ?? "?" })
            let quiet = Pieces.quiet(result.samples)
            let from = i == 0 ? 0 : quiet.start, upTo = result.samples.count - (i == pieces.count - 1 ? 0 : quiet.end)
            let begins = Double(samples.count - from) / 24_000
            samples += result.samples[from..<upTo]
            let ends = Double(samples.count) / 24_000
            words += WordTimes.words(text: piece, sounds: marks, durations: result.predictedDurations.map(Double.init),
                                     seconds: Double(result.samples.count) / 24_000)
                .map { SpokenWord(text: $0.text, start: min(max($0.start + begins, 0), ends), end: min($0.end + begins, ends)) }
        }
        let audio = wav(samples)
        send(Answer(id: request.id, ok: true, bytes: audio.count, words: words), audio)
    } catch {
        send(Answer(id: request.id, ok: false, why: "\(error)"))
    }
}
