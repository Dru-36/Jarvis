import Foundation
import FluidAudio
setvbuf(stdout, nil, _IOLBF, 0)
let a = CommandLine.arguments
func ms(_ t: ContinuousClock.Instant) -> Int { let d = ContinuousClock.now - t; return Int(d.components.seconds)*1000 + Int(d.components.attoseconds/1_000_000_000_000_000) }
struct Line: Decodable { let id: String; let voice: String; let text: String; let speed: Float? }
let cmd = a.count > 1 ? a[1] : ""
do {
  switch cmd {
  case "speak": // speak <cacheDir> <lines.json> <outDir>
    if ProcessInfo.processInfo.environment["OFFLINE"] == "1" { ModelHub.offlineMode = true }
    let lines = try JSONDecoder().decode([Line].self, from: Data(contentsOf: URL(fileURLWithPath: a[3])))
    let t0 = ContinuousClock.now
    let m = KokoroAneManager(variant: .english, defaultVoice: "bm_george", directory: URL(fileURLWithPath: a[2]), version: .v3)
    try await m.initialize(preloadVoices: Set(lines.map(\.voice)), prewarm: [.stages])
    if a.count > 5 { // British lexicon
      let j = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: a[5]))) as! [String: [String: [String]]]
      var e = [String: String](); for (_, m) in j { for (w, p) in m { e[w] = p.joined() } }
      await m.setEnglishCustomLexicon(e)
    }
    print("ready in \(ms(t0)) ms")
    for l in lines {
      let t = ContinuousClock.now
      let d = try await m.synthesize(text: l.text, voice: l.voice, speed: l.speed ?? 1.0)
      let secs = Double(d.count - 44) / 48000
      try d.write(to: URL(fileURLWithPath: a[4]).appendingPathComponent(l.id + ".wav"))
      print("\(l.id)\t\(l.voice)\tsynth \(ms(t)) ms\taudio \(String(format: "%.2f", secs)) s")
    }
  case "hub": // hub <destDir>   generic downloader against REGISTRY_URL
    try await ModelHub.download(.vad, to: URL(fileURLWithPath: a[2]))
    print("RESULT accepted")
  case "v3":  // pinned voice path against REGISTRY_URL
    let m = KokoroAneManager(variant: .english, defaultVoice: "bm_george", directory: URL(fileURLWithPath: a[2]), version: .v3)
    try await m.initialize(); print("RESULT accepted")
  case "fuzz": // fuzz <cacheDir> <cases.json>
    ModelHub.offlineMode = true
    let cases = try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: a[3])))
    let m = KokoroAneManager(variant: .english, defaultVoice: "bm_george", directory: URL(fileURLWithPath: a[2]), version: .v3)
    try await m.initialize()
    var ok = 0, refused = 0, worst = 0
    let cap = Int(ProcessInfo.processInfo.environment["CAP"] ?? "") ?? Int.max
    print("engine ready")
    for (i, full) in cases.enumerated() {
      let c = String(full.prefix(cap))
      print("case \(i) len \(c.count) \(String(c.unicodeScalars.prefix(24).map { $0.isASCII && $0.value > 31 ? Character($0) : "?" }))")
      let t = ContinuousClock.now
      do { let d = try await m.synthesize(text: c); ok += 1; _ = d.count } catch { refused += 1 }
      let e = ms(t); worst = max(worst, e); print("  -> \(e) ms")
    }
    print("RESULT survived \(cases.count): spoke \(ok), refused cleanly \(refused), slowest \(worst) ms")
  case "parse": // full-length hostile text through the text front end only
    ModelHub.offlineMode = true
    let cases = try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: a[3])))
    let m = KokoroAneManager(variant: .english, defaultVoice: "bm_george", directory: URL(fileURLWithPath: a[2]), version: .v3)
    try await m.initialize(); print("engine ready"); var ok = 0, no = 0, worst = 0, wi = 0
    for (i, c) in cases.enumerated() { let t = ContinuousClock.now; do { _ = try await m.englishPhonemes(for: c); ok += 1 } catch { no += 1 }; let e = ms(t); if e > worst { worst = e; wi = i }; if e > 1500 { print("slow \(i) len \(c.count) \(e) ms :: \(c.prefix(20))") } }
    print("RESULT parsed \(cases.count): ok \(ok), refused \(no), slowest \(worst) ms (case \(wi), \(cases[wi].count) chars)")
  default: print("usage")
  }
} catch { print("RESULT refused: \(error)"); exit(3) }
