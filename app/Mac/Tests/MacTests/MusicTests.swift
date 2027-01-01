import Foundation
import JarvisCore
import Testing
import Work
@testable import Jarvis

/// A made-up music app, all open and allowed unless a test says otherwise.
actor FakeMusic: Playing {
    nonisolated let card = MusicCard(name: "Tunebox", bundle: "com.example.tunebox", heard: ["tunebox", "tune box"], site: "tunes.example.com", link: "x", address: "y", scripts: [:])
    var log: [String] = [], finds: [Song] = [], memory: [String: Song] = [:], instead: Song?, problem: MusicError?, asks = false, slow = Duration.zero, on: Song?, level = 50
    func set(finds: [Song] = [], memory: [String: Song] = [:], instead: Song? = nil, problem: MusicError? = nil, asks: Bool = false, slow: Duration = .zero, on: Song? = nil) {
        (self.finds, self.memory, self.instead, self.problem, self.asks, self.slow, self.on) = (finds, memory, instead, problem, asks, slow, on)
    }
    private func order(_ name: String) throws { log.append(name); if let problem { throw problem } }
    func known(_ wanted: String) async -> Song? { memory[wanted] }
    func find(_ wanted: String) async throws -> [Song] { log.append("find \(wanted)"); try await Task.sleep(for: slow); return finds }
    func forgetLast() async -> Bool { log.append("forget"); return on != nil }
    func asksFirst() async -> Bool { asks }
    func play(_ song: Song, for wanted: String) async throws -> Song { try order("play \(song.title) for \(wanted)"); on = instead ?? song; return on! }
    func open() async throws { try order("open") }
    func resume() async throws -> Song? { try order("resume"); return on }
    func pause() async throws { try order("pause") }
    func skip(back: Bool) async throws -> Song? { try order(back ? "back" : "next"); return on }
    func playing() async throws -> Song? { try order("what"); return on }
    func volume(_ change: @Sendable (Int) -> Int) async throws { level = change(level); try order("volume \(level)") }
    func soften() async { log.append("soften") }
    func restore() async { log.append("restore") }
    var orders: [String] { log.filter { !["soften", "restore", "open"].contains($0) } }
}

@MainActor @Suite(.serialized) struct Music {
    let music = FakeMusic()
    let lights = Song(address: "t:track:1", title: "Blinding Lights - Remastered", artist: "The Weeknd, Somebody")
    let two = [Song(address: "t:track:2", title: "Hallelujah", artist: "Jeff Buckley"), Song(address: "t:track:3", title: "Hallelujah", artist: "Leonard Cohen")]

    @Test func findsPlaysAndGoes() async {
        await music.set(finds: [lights])
        let rig = Rig(music: music)
        await rig.ask("Play Blinding Lights on Tunebox.")
        await until("to be done") { rig.wiring.mode == .idle && rig.answers.count == 2 }
        #expect(await music.orders == ["find blinding lights", "play Blinding Lights - Remastered for blinding lights"])
        #expect(rig.answers[0].say == "One moment, sir.")
        #expect(rig.answers[1].say.hasPrefix("Blinding Lights") && rig.answers[1].note == "Blinding Lights, The Weeknd. In Tunebox")
        #expect(rig.display.log.contains(.thinking(claude: false, doing: "Finding it for Tunebox")))
        // Claude was never asked, and isn't told afterwards.
        #expect(await rig.thinker.questions.isEmpty)
        #expect(rig.wiring.exchanges.last?.hidden == true)
        // Softly from the first word to the last.
        await until("to be loud") { await self.music.log.last == "restore" }
        let log = await music.log
        #expect(log.filter { $0 == "soften" }.count == 1 && log.first == "soften")
    }
    @Test func aKnownSongNeedsNoSearchAndNoInternet() async {
        await music.set(memory: ["blinding lights": lights])
        let rig = Rig(music: music)
        rig.around.online = false
        await rig.ask("Play Blinding Lights")
        await until("to play") { rig.answers.count == 1 && rig.wiring.mode == .idle }
        #expect(await music.orders.count == 1)
        await rig.ask("Play Thriller")
        await until("to say so") { rig.answers.contains { $0.say == "There's no internet connection, sir. So I can't look it up." } }
        #expect(await music.orders.count == 1)
    }
    @Test func theMicrophoneClosesBeforeTheMusicStarts() async {
        await music.set(memory: ["blinding lights": lights])
        let rig = Rig(simplePause: .milliseconds(60), music: music)
        await rig.listening()
        await rig.ears.say(.partial("Play Blinding Lights"))
        await until("to play") { await !self.music.orders.isEmpty }
        #expect(await rig.ears.log.last == "cancel")
        await until("to go") { rig.wiring.mode == .idle }
        #expect(await music.orders.count == 1)
    }
    @Test func twoAreAskedAboutAndAnsweredByVoice() async {
        await music.set(finds: two)
        let rig = Rig(music: music)
        await rig.ask("Play Hallelujah")
        await until("to ask") { rig.answers.last?.choices == ["Jeff Buckley", "Leonard Cohen"] }
        #expect(rig.answers.last?.say == "Jeff Buckley or Leonard Cohen, sir?")
        await rig.listening()
        #expect(await music.orders == ["find hallelujah"])
        await rig.ears.say(.partial("Leonard Cohen"))           // needs no "go on"
        await until("to play") { await self.music.orders.count == 2 }
        #expect(await music.on == two[1])
    }
    @Test func orByAClick() async {
        for speaking in [true, false] {
            let music = FakeMusic()
            await music.set(finds: two)
            let rig = Rig(music: music)
            await rig.listening()
            if speaking { rig.sound.auto = false }
            await rig.ask("Play Hallelujah")
            if speaking { await until("one moment") { rig.answers.count == 1 }; rig.sound.finish() }
            await until("to ask") { rig.answers.last?.choices.count == 2 }
            if !speaking { await rig.listening() }
            rig.sound.auto = true
            rig.display.onClick!(true, "choice-7")
            rig.display.onClick!(true, "choice-0")
            rig.display.onClick!(true, "choice-1")          // the second click is too late
            await until("to play") { await music.orders.count == 2 }
            #expect(await music.on == two[0])
        }
    }
    @Test func somethingElseInsteadOfAnAnswer() async {
        await music.set(finds: two)
        let rig = Rig(music: music)
        await rig.ask("Play Hallelujah")
        await until("to ask") { rig.answers.last?.choices.count == 2 }
        await rig.ask("What's running?")
        await until("the answer") { rig.answers.last?.panel == .overview }
        await rig.listening()
        rig.display.onClick!(true, "choice-0")
        await rig.ask("No")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await music.orders == ["find hallelujah"])
    }
    @Test func simpleOrders() async {
        for (said, order, answer) in [("Pause the music", "pause", "Paused, sir."), ("Next song", "next", "Blinding Lights, sir."), ("What song is this?", "what", "That's Blinding Lights by The Weeknd, sir."),
                                      ("Turn it up", "volume 65", "Louder it is, sir."), ("Volume 30", "volume 30", "Volume at 30, sir."), ("Resume the music", "resume", "As you were, sir.")] {
            let music = FakeMusic()
            await music.set(on: lights)
            let rig = Rig(music: music)
            await rig.ask(said)
            await until("to answer \(said)") { rig.answers.last?.say == answer && rig.wiring.mode == .idle }
            #expect(await music.orders == [order])
        }
    }
    /// The first real try: the words weren't taken for music, and Claude said that he can't play any.
    @Test func neverSaysHeCant() async {
        let rig = Rig(music: music)
        await rig.ask("Are you able to play music?")
        await until("yes") { rig.answers.last?.say == "I can, sir. Say play and the name of a song, and I'll put it on in Tunebox." }
        await rig.ask("Play my liked songs")
        await until("no lists") { rig.answers.last?.say == "I can't see your own lists in Tunebox, sir. Give me a song, an artist or an album." }
        #expect(await music.orders.isEmpty)
        await rig.ask("My cousin wonders about you and concerts")
        await until("Claude") { await rig.thinker.questions.count == 1 }
        let asked = await rig.thinker.questions
        #expect(asked[0].facts.contains("You can play music in Tunebox"))
    }
    @Test func aWrongSongIsForgottenAndHeListens() async {
        await music.set(on: lights)
        let rig = Rig(music: music)
        await rig.ask("That's the wrong song")
        await until("to say so") { rig.answers.last?.say == "My mistake, sir. Say it again with the artist's name." }
        await rig.listening()
        #expect(await music.orders == ["forget"])
    }
    @Test func whatGoesWrongIsSaid() async {
        for (problem, words) in [(MusicError.notAllowed, "Automation"), (.missing, "can't find Tunebox"), (.closed, "isn't open"), (.failed, "didn't work")] {
            let music = FakeMusic()
            await music.set(problem: problem)
            let rig = Rig(music: music)
            await rig.ask("Pause the music")
            await until("to say \(words)") { rig.answers.last?.say.contains(words) == true }
        }
        await music.set(finds: [])
        let rig = Rig(music: music)
        await rig.ask("Play the song Gibberish")
        await until("nothing") { rig.answers.last?.say == "I couldn't find gibberish, sir. Try it with the artist's name." }
        await music.set(finds: [lights], instead: two[0])
        await rig.ask("Play Blinding Lights")
        await until("another song") { rig.answers.last?.say == "That one wouldn't play. It has put on Hallelujah by Jeff Buckley instead, sir." }
    }
    @Test func heSaysWhyTheMacAsks() async {
        await music.set(memory: ["blinding lights": lights], asks: true)
        let rig = Rig(music: music)
        await rig.ask("Play Blinding Lights")
        await until("to play") { rig.wiring.mode == .idle && rig.answers.count == 2 }
        #expect(rig.answers[0].say == "Your Mac will ask whether I may control Tunebox, sir. Please choose Allow.")
    }
    @Test func sentAwayWhileHeLooksHePlaysNothing() async {
        await music.set(finds: [lights], slow: .milliseconds(300))
        let rig = Rig(music: music)
        await rig.ask("Play Blinding Lights")
        await until("to look") { await !self.music.orders.isEmpty }
        rig.wiring.escape()
        try? await Task.sleep(for: .milliseconds(500))
        let (orders, last) = (await music.orders, await music.log.last)
        #expect(orders == ["find blinding lights"] && last == "restore")
    }
    @Test func whileHeLooksTheDisplaySaysSo() async {
        await music.set(finds: [lights], slow: .milliseconds(300))
        let rig = Rig(music: music)
        await rig.ask("Play Blinding Lights")
        await until("to play") { rig.answers.count == 2 }
        let log = rig.display.log, said = log.firstIndex { if case .speaking(let r, _, _) = $0 { r.say == "One moment, sir." } else { false } }!
        #expect(log[(said + 1)...].first == .thinking(claude: false, doing: "Finding it for Tunebox"))
    }
    @Test func withoutTheAppNothingChanges() async {
        let rig = Rig()
        await rig.ask("Play Blinding Lights")
        await until("Claude") { await rig.thinker.questions.count == 1 }
    }
}
