import Testing
import JarvisCore

@Test(arguments: [
    ("**Done.** See `jobs/retry_payouts.py` 🎉", "Done. See retry payouts."),
    ("Read [the guide](https://example.com/x).", "Read the guide."),
    ("Open https://example.com/a?b=1 now", "Open a link now"),
    ("Before\n```\nrm -rf x\n```\nafter", "Before after"),
]) func speechIsPlain(raw: String, spoken: String) { #expect(Speech.clean(raw) == spoken) }
@Test(arguments: [
    ("I edited src/store/map_store.ts today", "I edited map store today"),
    ("Run `git status` with Node.js", "Run git status with Node.js"),
    ("## Summary\n- 12 tests pass\n- 2 fail", "Summary 12 tests pass 2 fail"),
    ("It works — mostly 👍🏽", "It works, mostly"),
]) func moreSpeechIsPlain(raw: String, spoken: String) { #expect(Speech.clean(raw) == spoken) }
@Test func longSpeechStopsAtASentence() {
    let s = Speech.clean(String(repeating: "This is a sentence. ", count: 40))
    #expect(s.count <= 300 && s.hasSuffix("."))
}
@Test func noLimitIsFine() {
    #expect(Speech.clean("All **good** here.", limit: .max) == "All good here.")
}

@Test func manyAccentsOnOneLetterAreCut() {
    let s = Speech.clean("a" + String(repeating: "\u{301}", count: 100_000))
    #expect(s.unicodeScalars.count <= 1200)
}

@Test func longSpeechKeepsEverySentenceThatFits() {
    let s = Speech.clean(String(repeating: "Everything is fine here. ", count: 200))
    #expect(s.count == 299 && s.hasSuffix("fine here."))
}

@Test func longSpeechWithoutSentencesStaysWithinTheLimit() {
    let s = Speech.clean(String(repeating: "word ", count: 100))
    #expect(s.count <= 300 && s.hasSuffix("word."))
}
