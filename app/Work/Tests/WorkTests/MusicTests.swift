import Foundation
import Synchronization
import Testing
@testable import Work

/// A made-up music app.
let tunebox = MusicCard(name: "Tunebox", bundle: "com.example.tunebox", heard: ["tunebox", "tune box"], site: "tunes.example.com",
                        link: #"^https?://tunes\.example\.com/(track|album|artist)/([A-Za-z0-9]{6})(?:[?#].*)?$"#, address: "tunebox:$1:$2",
                        scripts: ["play": "PLAY", "resume": "RESUME", "pause": "PAUSE", "next": "NEXT", "previous": "PREVIOUS", "now": "NOW", "volume": "VOLUME", "setVolume": "SETVOLUME"])

@Suite struct MusicOrders {
    func find(_ said: String) -> MusicOrder? { MusicOrder.find(said, names: tunebox.heard) }

    @Test(arguments: [
        ("Play Blinding Lights on Tunebox.", "blinding lights"), ("Hey Jarvis, can you play Hallelujah?", "hallelujah"), ("Open Tunebox and play Bohemian Rhapsody by Queen, please.", "bohemian rhapsody by queen"),
        ("I want to listen to some Arijit Singh on tune box", "some arijit singh"), ("Play the song Yesterday", "yesterday"), ("Play the album Abbey Road for me", "album abbey road"), ("Put on some jazz music", "some jazz music"),
        ("Play something relaxing", "something relaxing"), ("Play With or Without You on Tunebox", "with or without you"), ("In Tunebox, play Up by Cardi B", "up by cardi b"), ("Play Don't Stop Me Now", "dont stop me now"),
        ("Play 7 Rings", "7 rings"), ("Play Let It Be.", "let it be"), ("Put on Thriller on Tunebox", "thriller"), ("Let's play Under Pressure", "under pressure"), ("Play Next to Me", "next to me"), ("Tunebox, play Believer.", "believer"), ("Would you mind playing some jazz music", "some jazz music"), ("Find Blinding Lights on Tunebox and play it", "blinding lights"), ("Search for Thriller on Tunebox", "thriller"),
        ("Played Thriller on Tunebox", "thriller"), ("I've had a long day. Can you play Thriller on Tunebox?", "thriller"), ("Play Thriller. I need some energy.", "thriller"), ("Play Mr. Brightside.", "mr brightside"), ("Play Thriller. By Michael Jackson.", "thriller by michael jackson"), ("Hey, can you play the rap on Tunebox?", "the rap"), ("Can you play this song for me called Blinding Lights", "blinding lights"), ("How about playing some jazz music?", "some jazz music"), ("Play Stop in the Name of Love", "stop in the name of love"),
    ]) func plays(_ said: String, _ wanted: String) {
        // "the album" keeps its kind, without the "the" it doesn't matter.
        guard case .play(let text)? = find(said) else { Issue.record("\(said): \(String(describing: find(said)))"); return }
        #expect(text.replacingOccurrences(of: "the album", with: "album") == wanted)
    }
    @Test(arguments: [
        ("Pause.", MusicOrder.pause), ("Pause the music", .pause), ("Stop the music, please", .pause), ("Pause Tunebox", .pause), ("Stop playing", .pause), ("Resume the music", .resume), ("Play some music", .resume), ("Play Tunebox", .resume),
        ("Play", .resume), ("Can you play a song for me?", .resume), ("Play a song on Tunebox", .resume), ("Open Tunebox and play a song", .resume), ("Play some songs", .resume), ("Put some music on", .resume), ("Turn on the music", .resume), ("I want to listen to some music", .resume),
        ("I'd like to hear some music", .resume), ("Turn on Tunebox", .resume), ("Would you mind playing some music?", .resume), ("I'm in the mood for some music", .resume), ("Can you play music?", .resume), ("Are you able to play music?", .able), ("Can you control Tunebox?", .able), ("Do you have access to Tunebox?", .able), ("Do you play music?", .able), ("Next song", .next), ("Skip this one", .next), ("Skip", .next), ("Play the next song", .next), ("Go back to the previous song", .previous), ("Play the last song again", .previous),
        ("What song is this?", .what), ("What's playing?", .what), ("Who sings this?", .what), ("What's this song called?", .what), ("What is playing on Tunebox right now?", .what), ("Turn it up", .louder(true)), ("Turn the music down a bit", .louder(false)), ("Louder", .louder(true)),
        ("Set the volume to 40%", .volume(40)), ("Volume 70", .volume(70)), ("That's the wrong song", .wrong), ("No, that's not the song I meant", .wrong), ("Not that version", .wrong), ("Open Tunebox", .open), ("Could you open Tunebox for me?", .open),
    ]) func simple(_ said: String, _ order: MusicOrder) { #expect(find(said) == order, "\(said)") }

    @Test(arguments: [
        "What's running?", "Stop", "Stop the task", "Carry on with the task", "Play devil's advocate", "Play with the idea of a garden app", "Play it safe", "Play chess with me", "He plays a role in this", "It plays a big part", "Play a role in this",
        "Put on the kettle", "Listen to me", "Fix the music player in kite shop", "How does Tunebox make money?", "Is Tunebox better than a radio?", "What is this?", "What's the status?", "In kite shop, play the recording", "Open kite shop", "Open the report",
        "Start the workflow", "Next to the garden there is a shed", "Remember that I like jazz", "I had a long day in the garden", "What did I miss?", "Continue", "Go on", "Who is this?", "Set the volume to 400", "Turn off the lights", "What is the music industry worth?",
        "Write a song about kites", "I played football yesterday", "Resume the task", "No", "I need a song for the kite shop video", "Can you use the music player test in kite shop?", "Find the bug in kite shop", "Turn on the lights", "I want to write a song", "Start the tests. Then tell me what changed.", "Do you have a minute?", "Can you handle the music bug?", "Yes please", "What changed in kite shop?", "Build a music app", "Play",
    ]) func others(_ said: String) { if said != "Play" { #expect(find(said) == nil, "\(said): \(String(describing: find(said)))") } }

    @Test func whichOfTwo() {
        let two = [Song(address: "a", title: "Hallelujah", artist: "Jeff Buckley"), Song(address: "b", title: "Hallelujah", artist: "Leonard Cohen")]
        for (said, n) in [("Jeff Buckley.", 0), ("The Buckly one", 0), ("Cohen please", 1), ("the second one", 1), ("The first.", 0), ("you choose", 0), ("Play the one by Leonard Cohen", 1)] { #expect(MusicOrder.choice(said, of: two) == n, "\(said)") }
        for said in ["What's running?", "Neither", "Buckley or Cohen"] { #expect(MusicOrder.choice(said, of: two) == nil, "\(said)") }
    }
}

/// Stands in for macOS and the music app.
final class FakeBox: Sendable {
    struct State { var open = true, playing = true, on = 0, volume = 80, allowed: Bool? = true, log: [String] = [], replaces: String?, launches = 0 }
    let state = Mutex(State())
    let songs = ["tunebox:track:AAAAAA\nOld Song\nSomebody", "tunebox:track:BBBBBB\nBlinding Lights\nThe Weeknd", "tunebox:track:CCCCCC\nThird\nNobody"]
    var volume: Int { state.withLock { $0.volume } }
    var log: [String] { state.withLock { $0.log } }
    func run(_ script: String, _ arguments: [String]) throws -> String {
        try state.withLock { s in
            if script.contains("is running) as text") { return s.open ? "true\n" : "false\n" }
            guard s.allowed != false else { throw MusicError.notAllowed }
            guard s.open else { return "closed\n" }
            let command = script.split(separator: "\n")[3]
            if command != "NOW", command != "VOLUME" { s.log.append(([String(command)] + arguments).joined(separator: " ")) }
            switch command {
            case "PLAY": s.playing = true; s.on = songs.firstIndex { $0.hasPrefix(s.replaces ?? arguments[0]) } ?? 2
            case "RESUME": s.playing = true
            case "PAUSE": s.playing = false
            case "NEXT": s.on = (s.on + 1) % 3
            case "PREVIOUS": s.on = (s.on + 2) % 3
            case "VOLUME": return "\(s.volume)\n"
            case "SETVOLUME": s.volume = Int(arguments[0])!
            case "NOW": return (s.playing ? "playing\n" : "paused\n") + songs[s.on] + "\n"
            default: break
            }
            return "\n"
        }
    }
}

@Suite struct MusicHands {
    let box = FakeBox(), place = FileManager.default.temporaryDirectory.appending(path: "music-\(UUID().uuidString)")
    let lights = Song(address: "tunebox:track:BBBBBB", title: "Blinding Lights", artist: "The Weeknd")
    func hand(claude: URL? = nil, gate: URL = URL(filePath: "/usr/bin/true"), limit: Duration = .seconds(20)) -> MusicHand {
        MusicHand(card: tunebox, claude: claude, gate: gate, place: place, limit: limit, patience: .milliseconds(300), run: { [box] in try box.run($0, $1) },
                  allowed: { [box] in box.state.withLock { $0.allowed } }, launch: { [box] in box.state.withLock { $0.open = true; $0.launches += 1 } })
    }

    @Test func playsAndRemembers() async throws {
        let hand = hand()
        #expect(try await hand.play(lights, for: "Blinding lights!") == lights)
        #expect(box.log == ["PLAY tunebox:track:BBBBBB"])
        #expect(await hand.known("blinding lights") == lights)
        #expect(await self.hand().known("blinding lights") == lights)        // also after a restart
        #expect(await hand.forgetLast())
        #expect(await self.hand().known("blinding lights") == nil)
        #expect(await !hand.forgetLast())
        let mode = try FileManager.default.attributesOfItem(atPath: place.appending(path: "found.json").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
    @Test func anotherSongIsToldAndNotRemembered() async throws {
        box.state.withLock { $0.replaces = "tunebox:track:CCCCCC" }
        let hand = hand(), on = try await hand.play(lights, for: "blinding lights")
        #expect(on.title == "Third" && !MusicHand.fits(on, lights))
        #expect(await hand.known("blinding lights") == nil)
    }
    @Test func opensTheAppFirst() async throws {
        box.state.withLock { $0.open = false }
        let hand = hand()
        await #expect(throws: MusicError.closed) { try await hand.pause() }
        #expect(box.state.withLock { $0.launches } == 0)
        _ = try await hand.play(lights, for: "x")
        #expect(box.state.withLock { $0.launches } == 1)
    }
    @Test func softWhileSomebodyTalks() async throws {
        let hand = hand()
        await hand.soften()
        #expect(box.volume == 20)
        await hand.soften()
        #expect(box.volume == 20)
        try await hand.volume { $0 - 20 }
        #expect(box.volume == 20)           // still soft
        await hand.restore()
        #expect(box.volume == 60)
        await hand.restore()
        #expect(box.volume == 60)
        // A crash in between: the next one puts it back.
        await hand.soften()
        #expect(box.volume == 15)
        await self.hand().restore()
        #expect(box.volume == 60)
        // Turned up by hand meanwhile, it stays.
        await hand.restore(); let other = self.hand()
        await other.soften()
        box.state.withLock { $0.volume = 90 }
        await other.restore()
        #expect(box.volume == 90)
    }
    @Test func aSongThatStartsWhileHeTalksStartsSoftly() async throws {
        box.state.withLock { $0.playing = false }
        let hand = hand()
        await hand.soften()
        #expect(box.volume == 80)           // nothing was playing
        _ = try await hand.play(lights, for: "x")
        #expect(box.log.first == "SETVOLUME 20" && box.volume == 20)
        await hand.restore()
        #expect(box.volume == 80)
    }
    @Test func withoutPermissionListeningTouchesNothing() async throws {
        box.state.withLock { $0.allowed = false }
        let hand = hand()
        await hand.soften(); await hand.restore()
        #expect(box.log.isEmpty && box.volume == 80)
        await #expect(throws: MusicError.notAllowed) { _ = try await hand.play(lights, for: "x") }
    }
    @Test func skipsAndTells() async throws {
        let hand = hand()
        #expect(try await hand.skip(back: false)?.title == "Blinding Lights")
        #expect(try await hand.skip(back: true)?.title == "Old Song")
        #expect(try await hand.playing()?.title == "Old Song")
        try await hand.pause()
        #expect(try await hand.playing() == nil)
        #expect(try await hand.resume()?.title == "Old Song")
    }

    @Test func onlyRealPagesCount() {
        let page = "https://tunes.example.com/track/BBBBBB"
        func read(_ text: String, _ links: [String]) -> [Song] { MusicHand.read(text, card: tunebox, links: links) }
        func one(_ link: String, _ artist: String = "A") -> String { #"{"link":"\#(link)","title":"T","artist":"\#(artist)"}"# }
        #expect(read("Here: {\"matches\":[\(one(page + "?si=1"))]}", [page]).map(\.address) == ["tunebox:track:BBBBBB"])
        #expect(read("{\"matches\":[\(one(page))]}", []).isEmpty)                                // made up
        for bad in ["https://evil.example.com/track/BBBBBB", "tunebox:track:BBBBBB", "https://tunes.example.com/track/BBBBBB\\\" & do shell script \\\"x", "https://tunes.example.com/track/BBBBBB\\nhttps://x", "https://tunes.example.com/show/BBBBBB"] {
            #expect(read("{\"matches\":[\(one(bad))]}", [page, bad]).isEmpty, "\(bad)")
        }
        let other = "https://tunes.example.com/track/CCCCCC"
        #expect(read("{\"matches\":[\(one(page, "A")),\(one(other, "B"))]}", [page, other]).count == 2)
        #expect(read("{\"matches\":[\(one(page, "A")),\(one(other, "a, C"))]}", [page, other]).count == 1)      // the same artist twice is no choice
        #expect(read("no", [page]).isEmpty)
        #expect(MusicHand.plain("Kesariya (From \"Brahmastra\")") == "Kesariya" && MusicHand.plain("Let It Be - Remastered 2009") == "Let It Be" && MusicHand.plain("(Untitled)") == "(Untitled)")
    }
    @Test func aBadCardIsNoCard() throws {
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        #expect(MusicCard.read(in: place) == nil)
        var bad = tunebox; bad.bundle = "x\" to do shell script \"y"
        try JSONEncoder().encode(bad).write(to: place.appending(path: "a.json"))
        #expect(MusicCard.read(in: place) == nil)
        try JSONEncoder().encode(tunebox).write(to: place.appending(path: "b.json"))
        #expect(MusicCard.read(in: place) == tunebox)
    }
    /// A stand-in for Claude that "searches" and writes the links down as the gate would.
    @Test func findsWithoutTellingAnythingElse() async throws {
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let claude = place.appending(path: "claude"), told = place.appending(path: "told")
        try """
            #!/bin/bash
            { printf '%s\\n' "$PWD" "$@"; cat; } > "\(told.path)"
            echo "https://tunes.example.com/track/BBBBBB" > "\(place.path)/search/links"
            echo '{"type":"result","subtype":"success","is_error":false,"result":"{\\"matches\\":[{\\"link\\":\\"https://tunes.example.com/track/BBBBBB\\",\\"title\\":\\"Blinding Lights\\",\\"artist\\":\\"The Weeknd\\"}]}"}'
            """.write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        #expect(try await hand(claude: claude).find("blinding lights") == [lights])
        let text = try String(contentsOf: told, encoding: .utf8)
        #expect(text.hasSuffix("Website: tunes.example.com\nWanted: blinding lights") && text.contains("--restricted\n--tools\nWebSearch\n") && text.split(separator: "\n").first!.hasSuffix("/search/empty"))
        await #expect(throws: MusicError.noClaude) { _ = try await hand().find("x") }
    }
    @Test func aSearchThatHangsIsStopped() async throws {
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let claude = place.appending(path: "claude")
        try "#!/bin/bash\nsleep 30\n".write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        let hand = hand(claude: claude, limit: .milliseconds(300)), start = ContinuousClock.now
        await #expect(throws: MusicError.failed) { _ = try await hand.find("x") }
        #expect(ContinuousClock.now - start < .seconds(6))
    }
    @Test func whatMacOSSays() {
        #expect(MusicHand.problem("execution error: Not authorized to send Apple events to Tunebox. (-1743)") == .notAllowed)
        #expect(MusicHand.problem("Can’t get application id \"com.example.tunebox\". (-1728)") == .missing)
        #expect(MusicHand.problem("Something else (-50)") == .failed)
    }
}
