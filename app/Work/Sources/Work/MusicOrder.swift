import Foundation

/// What the owner wants from the music app. The whole sentence has to fit; anything else is no order.
public enum MusicOrder: Equatable, Sendable {
    case play(String), open, pause, resume, next, previous, what, louder(Bool), volume(Int), wrong, able

    /// `names`: the music app's name, also the way it is misheard.
    public static func find(_ said: String, names: [String]) -> MusicOrder? {
        // "I need some energy. Play Thriller." Or the other way round. But not "Mr. Brightside", nor "Thriller. By Michael Jackson."
        let cut = said.replacingOccurrences(of: "(?<=[\\p{L}\\p{N}]{3})[.?!]+\\s+(?=\\p{Lu})(?!By\\b)", with: "\n", options: .regularExpression)
        let parts = cut.split(separator: "\n").map(String.init).filter { !split($0).isEmpty }
        if parts.count > 1, split(said).count <= 40 {
            for part in [parts.last!, parts.first!] { if case .play(let wanted)? = one(part, names: names) { return .play(wanted) } }
        }
        return one(said, names: names)
    }

    private static func one(_ said: String, names: [String]) -> MusicOrder? {
        var words = split(said)
        guard words.count <= 24 else { return nil }
        func trimStart() { while let opener = openers.first(where: { words.starts(with: $0) }), words.count > opener.count { words.removeFirst(opener.count) } }
        func trimEnd() { while let end = trailers.first(where: { words.count > $0.count && words.suffix($0.count).elementsEqual($0) }) { words.removeLast(end.count) } }
        func marked(_ text: String) -> String {
            names.map { split($0).joined(separator: " ") }.sorted { $0.count > $1.count }.filter { !$0.isEmpty }.reduce(text) { replace($0, "\\b\(NSRegularExpression.escapedPattern(for: $1))\\b", "M") }
        }
        // A question about what he can do, before "can you" goes.
        let thing = "(the |my |some |any )?(music|songs?|M)( app)?( (on|in|from|with) (this mac|my mac|M))?( for me)?"
        if fits(replace(marked(words.joined(separator: " ")), "^((hey|hi|ok|okay|so|well|and) )?(jarvis )?", ""),
                "(are you able to|do you know how to|is it possible( for you)? to) (play|control|use|open|put on) \(thing)|(do you have( any)? (access|a connection) to|are you connected to|do you (play|support|work with)) \(thing)|can you (control|access|use|connect to|work with) \(thing)|what can you do with \(thing)") { return .able }
        trimStart()
        // "Now" may be the end of a title.
        let now = words.last == "now" && words.dropLast().last != "right"
        trimEnd()

        // "M" stands for the app. Said with "on" it only tells where, so it goes.
        var text = words.joined(separator: " "), named = false
        text = marked(text)
        if text.contains("M") { named = true }
        text = replace(text, "^M( app)? (?=(please |can you |could you )?(play|pause|stop|skip|next|resume|open)\\b)", "")
        if fits(text, "(turn|switch|put) on (the )?M( app)?") { return .resume }
        if named { text = replace(text, " and (then )?(play|start) (it|that|them)$", "") }
        if fits(text, "(open|open up|launch|start|start up|go to) (the )?M( app)?") { return .open }
        text = replace(text, "^(open|open up|launch|start|start up|go to|go into|use|using|with|on|in) (the )?M( app)?( and| then)* ", "")
        let atEnd = fits(text, ".*M( app)?")
        text = replace(text, " (on|in|from|with|using|through|via|over) (the |my )?M( app)?$", "")
        if text.contains("M"), !fits(text, ".*\\bM( app)?") { return nil }
        words = text.split(separator: " ").map(String.init)
        trimStart(); trimEnd()
        text = words.joined(separator: " ")

        // Other ways to say "play".
        text = replace(text, "^((would you |do you )?mind|how about|what about|try|start|you) (?=playing |putting on |to play |should play )", "")
        text = replace(text, "^(playing|to play|should play) ", "play ")
        text = replace(text, "^(putting on|switch on|turn on|throw on|get) (?=.*\\b(music|songs?|tunes?|album|playlist|M)\\b)", "play ")
        text = replace(text, "^(put|turn|switch) (.*\\b(?:music|songs?|tunes?|M)) on$", "play $2")
        if named { text = replace(text, "^(played|plays|pay|search( for)?|look up|look for|find|queue up|queue|put(?! on)) (me )?", "play ") }
        text = replace(text, "^((i|we) )?(need|feel like|am in the mood for|im in the mood for|would like|id like|want) (?=(to hear |to listen to )?(some |a |an )?(.* )?(music|songs?|tunes?)$)", "play ")
        text = replace(text, "^play (to hear|to listen to|hearing|listening to) ", "play ")

        let music = "(music|song|track|tune|playback|M)", this = "(the |this |that |my |some )?"
        if fits(text, "(pause|stop|stop playing|pause playing|switch off|turn off) \(this)\(music)|pause( it| that| this)?|stop playing( it)?") { return .pause }
        if fits(text, "(resume|unpause|continue|carry on|carry on with|keep playing|start|play|restart) \(this)\(music)|resume|unpause|(play|start playing|put on)( me)?( some| the| my| any| a)? (music|songs?|tunes?|something|anything|M)|(hear|listen to)( some| the| my| any| a)? (music|songs?|tunes?)|play|start playing|press play") { return .resume }
        if fits(text, "((play|go to|skip to|jump to|put on) )?(the )?next( (song|track|one|tune))?|skip( (it|this|that|the))?( (song|track|one|tune))?|(a |play )?(different|another) (song|track|one)( please)?") { return .next }
        if fits(text, "((play|go to|go back to|back to|skip to) )?(the )?(previous|last) (song|track|one|tune)( again)?|go back (a|one) (song|track)") { return .previous }
        if fits(text, "(whats|what is|what) (this|that|the)( \(music))?( (called|playing|name))?( on M)?|(what|which) \(music) (is )?(this|that|it|playing|on)( playing| on)?( is| is it)?|(whats|what is|what song is)( that| this)?( currently)? playing( on M)?|(who|whos|who is) (sings|singing) (this|that|it)( \(music))?|(whats|what is) the name of (this|that|the) \(music)") , !fits(text, "(whats|what is|what) (this|that|the)") { return .what }
        if let n = firstMatch(text, "^(?:(?:set|turn|put|bring) )?(?:the )?(?:music |song |M )?volume (?:up |down )?(?:to |at )?([0-9]{1,3})(?: percent)?$").flatMap({ Int($0) }), n <= 100 { return .volume(n) }
        let it = "(it|the music|the volume|the song|music|volume|this|that|M)"
        if fits(text, "(turn|crank) \(it) up( a (bit|little))?|turn up \(it)( a (bit|little))?|(a (bit|little) )?louder|(play|make) \(it) (a (bit|little) )?louder|volume up") { return .louder(true) }
        if fits(text, "turn \(it) down( a (bit|little))?|turn down \(it)( a (bit|little))?|(a (bit|little) )?(softer|quieter)|(play|make) \(it) (a (bit|little) )?(softer|quieter)|lower \(it)|volume down") { return .louder(false) }
        if fits(text, "(no )?(thats|that is|that was|this is|its|it is) (not|the wrong|a wrong|not the)( the)?( right)? (song|track|one|version)( i (meant|wanted|asked for))?|(the )?wrong (song|track|one|version)|(no )?not (that|this) (song|track|one|version)") { return .wrong }

        guard let wanted = firstMatch(text, "^(?:play|put on|start playing|listen to|hear)(?: me| us)? (.+)$").map({ now && !atEnd ? $0 + " now" : $0 }) else { return nil }
        if text.contains("M") { return nil }
        let sure = named || fits(wanted, ".*\\b(song|music|track|album|playlist|soundtrack|remix)s?\\b.*")
        // "Put on the kettle" and "listen to me" are no music, unless he says so.
        if !sure, !text.hasPrefix("play "), !text.hasPrefix("start playing ") { return nil }
        if !sure, fits(wanted, "(it|that|this|along|with|at|around|out|down|up|back|nice|dumb|dead|safe|fair|hard|ball|for|against|to|in|and|or|like|hooky|possum)( .*)?|(the |a )?(devils advocate|chess|cards|football|cricket|tennis|golf|poker|hide and seek|tic tac toe|noughts and crosses|twenty questions)( .*)?|(a|an|the|my|his|her|your) (small |big |key |important )?(role|part|game|trick|joke|prank|video|recording|voicemail|message|podcast|film|movie)( .*)?") { return nil }
        let clean = replace(wanted, "^(the |a |this |that )?(song|track|tune)( for me| for us)?( called| named)? ", "")
        return clean.isEmpty || fits(clean, "(the|a|an|some|by|my)") ? nil : .play(clean)
    }

    /// Which of two he means: a name, or its place. Nil when the words fit neither or both.
    public static func choice(_ said: String, of songs: [Song]) -> Int? {
        var words = split(said)
        while let opener = openers.first(where: { words.starts(with: $0) }), words.count > opener.count { words.removeFirst(opener.count) }
        guard !songs.isEmpty, !words.isEmpty, words.count <= 12 else { return nil }
        if let exact = songs.firstIndex(where: { split($0.artist) == words }) { return exact }
        let text = words.joined(separator: " "), end = "( one| song| version)?( please)?"
        if fits(text, "(the )?(first|former)\(end)|(number )?one|either( one| of them)?|any( of them)?|(you )?(choose|pick|decide)( one)?|i dont (mind|care)|both") { return 0 }
        if songs.count > 1, fits(text, "(the )?(second|latter|last|other)\(end)|(number )?two") { return 1 }
        let named = songs.indices.map { i -> Int in
            let others = Set(songs.indices.filter { $0 != i }.flatMap { split(songs[$0].artist) })
            return split(songs[i].artist).filter { name in name.count > 2 && !others.contains(name) && words.contains { near($0, name) } }.count
        }
        guard let most = named.max(), most > 0, named.filter({ $0 == most }).count == 1 else { return nil }
        return named.firstIndex(of: most)
    }

    /// The same word, or one that is easily misheard for it.
    static func near(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard min(a.count, b.count) >= 5, abs(a.count - b.count) <= 2 else { return false }
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...a.count {
            var before = row[0]; row[0] = i
            for j in 1...b.count { let here = row[j]; row[j] = min(row[j] + 1, row[j - 1] + 1, before + (a[i - 1] == b[j - 1] ? 0 : 1)); before = here }
        }
        return row[b.count] <= (b.count >= 8 ? 2 : 1)
    }

    private static let openers = ["jarvis", "sir", "hey", "hi", "please", "can you", "could you", "would you", "will you", "can we", "ok", "okay", "now", "and", "then", "so", "um", "uh", "well", "alright", "right",
                                  "i want you to", "id like you to", "i want to", "i would like to", "id like to", "i wanna", "lets", "go ahead and", "just", "no"].map { $0.split(separator: " ").map(String.init) }
    private static let trailers = ["please", "for me", "right now", "now", "thanks", "thank you", "jarvis", "sir", "would you", "will you", "can you", "could you"].map { $0.split(separator: " ").map(String.init) }

    static func split(_ said: String) -> [String] {
        said.lowercased().replacingOccurrences(of: "[\u{2019}']", with: "", options: .regularExpression).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    private static func fits(_ text: String, _ pattern: String) -> Bool { text.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil }
    private static func replace(_ text: String, _ pattern: String, _ with: String) -> String { text.replacingOccurrences(of: pattern, with: with, options: .regularExpression) }
    private static func firstMatch(_ text: String, _ pattern: String) -> String? {
        guard let found = try? NSRegularExpression(pattern: pattern).firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(found.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
