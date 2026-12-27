import CryptoKit
import Foundation
import JarvisCore

/// One thing he can find: a line he wrote down, or a whole note.
public struct Note: Equatable, Sendable {
    public var path: String             // inside the notebook
    public var title: String?
    public var text: String
    public var day: Date?
    public var hidden: Bool             // in a folder called Private: stays on this Mac
    public var isAbout: Bool            // on the page "About me"
    var line: String?                   // the exact line, when it is one line of a file
    var his: Bool                       // he wrote it, and nobody has changed it since
    var words: Set<String>, titleWords: Set<String>
}

/// The owner's second brain: plain text files in one folder. This file is the only one that writes them.
/// He writes when he is told to, and changes or moves only what he wrote himself. Each piece of his carries a mark made
/// from its own words, so as soon as the owner edits it, it counts as the owner's.
public actor Notebook {
    public struct Answer: Equatable, Sendable {
        public var say: [String]
        public var hidden = false       // must not reach Claude later as part of the conversation
        public var asks = false         // waits for yes or no
    }
    enum Trouble: Error { case outside, cannotWrite }

    public nonisolated let folder: URL
    static let about = "About me.md", removed = "Removed"
    static let pageLimit = 2500, noteLimit = 600

    private var read: [String: (changed: Date, size: Int, notes: [Note])] = [:]
    private var last: Note?             // what "forget that" takes back
    private var pending: [Note] = []    // "Shall I take it out?"

    public init(folder: URL) { self.folder = folder.standardizedFileURL }

    // MARK: What he is told

    /// Nil when there is nothing in the notes and the question may be for Claude.
    public func carryOut(_ order: Order, address: String?, now: Date) -> Answer? {
        pending = []
        let sir = address.map { ", \($0)" } ?? ""
        do {
            switch order {
            case .remember(let text, let place):
                if Order.isSecret(text) { return secret(sir) }
                let note = try place == .about ? addToPage(text) : addLine(text, hidden: place == .hidden, now: now)
                last = note
                var say = said(note.text, before: place == .about ? "On your page\(sir):" : place == .hidden ? "Noted, for us only\(sir):" : "Noted\(sir):")
                if note.text.hasPrefix("To ") { say += " I can't remind you by myself yet." }
                if place == .about, page().count >= Self.pageLimit { say = "It's on your page\(sir), but the page is longer than I can keep in mind. Shorten it when you can." }
                return Answer(say: [say], hidden: place == .hidden)
            case .note(let text, let hidden):
                guard text.contains(where: \.isLetter) else {
                    return Answer(say: ["Say it all in one go\(sir): make a note, and then your words. Go on, when you're done."])
                }
                if Order.isSecret(text) { return secret(sir) }
                let note = try addNote(text, hidden: hidden, now: now)
                last = note
                let count = text.split(whereSeparator: \.isWhitespace).count
                return Answer(say: ["Written down\(sir): \(Speech.clean(note.title ?? "", limit: 80)). \(count == 1 ? "One word" : "\(count) words")."], hidden: hidden)
            case .recall(let what, let sure): return recall(what, sure: sure, sir: sir, now: now)
            case .aboutOwner:
                let page = page()
                guard !page.isEmpty else { return Answer(say: ["Your page is still empty\(sir). Say: always remember that, and then what I should know."]) }
                return Answer(say: [Speech.clean(Self.plain(Turned.round(page) ?? page), limit: 300)])
            case .forgetLast:
                guard let note = last else { return Answer(say: ["I've written nothing down since I started\(sir). Tell me what to forget."]) }
                last = nil
                guard try remove(note, now: now) else { return Answer(say: ["You've changed that note since\(sir), so I leave it to you."], hidden: note.hidden) }
                return Answer(say: [said(note.title ?? note.text, before: "Struck out\(sir):")], hidden: note.hidden)
            case .forget(let what): return askToForget(what, sir: sir, now: now)
            }
        } catch {
            return Answer(say: ["I couldn't change your notes\(sir). Look at the folder Second Brain, please."])
        }
    }

    /// What was said right after "Shall I take it out?" Nil when it is neither yes nor no, and then nothing is removed.
    public func confirm(_ heard: String, address: String?, now: Date) -> Answer? {
        guard !pending.isEmpty else { return nil }
        let sir = address.map { ", \($0)" } ?? "", hidden = pending.contains(where: \.hidden)
        guard let yes = Order.isYes(heard) else {
            if ["forget it", "forget that"].contains(Words.all(heard).filter { !["ok", "okay", "please", "sir", "jarvi", "jarvis"].contains($0) }.joined(separator: " ")) {
                return Answer(say: ["Yes, take it out, or no, leave it\(sir)?"], hidden: hidden, asks: true)
            }
            pending = []
            return nil
        }
        let notes = pending
        pending = []
        guard yes else { return Answer(say: ["Then it stays\(sir)."], hidden: hidden) }
        var gone = 0
        for note in notes { if (try? remove(note, now: now)) == true { gone += 1; if last == note { last = nil } } }
        return Answer(say: [gone == notes.count ? "Gone\(sir). It's in the folder Removed, should you miss it."
                                : gone == 0 ? "That didn't work\(sir). Nothing was removed." : "I removed \(gone) of \(notes.count)\(sir). The rest wouldn't budge."], hidden: hidden)
    }

    /// For Claude: the owner's page and at most five notes that fit the question. Never anything from a folder called Private.
    public func facts(for question: String, now: Date) -> String {
        var text = ""
        let page = page()
        if !page.isEmpty { text += "\n\nThe user's page about themselves: \(Self.quoted(page, Self.pageLimit))" }
        let notes = fitting(question)
        if !notes.isEmpty { text += "\n\nFrom the user's own notes, which may or may not matter here:" }
        for n in notes {
            text += "\n- " + (n.day.map { "\(Self.date($0, now: now, always: true))" } ?? "No date") + (n.title.map { ", titled \(Self.quoted($0, 80))" } ?? "")
                + ": " + Self.quoted(Self.best(n, for: Words.subject(question), limit: Self.noteLimit), Self.noteLimit)
        }
        return text
    }

    /// Makes the folder when it isn't there, with an empty page to fill in.
    public func prepare() throws {
        for name in ["", "Inbox", "Notes", "Private", Self.removed] {
            let place = name.isEmpty ? folder : folder.appending(path: name)
            if !FileManager.default.fileExists(atPath: place.path) {
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
        }
        let page = folder.appending(path: Self.about)
        if !FileManager.default.fileExists(atPath: page.path) {
            try append("# About me\n\n%% Jarvis always knows what is on this page, and Claude gets it with your questions. Keep it short: what you do, what you are working on, how you like answers. This hint is not sent. %%\n", to: Self.about)
        }
    }

    // MARK: Writing

    private func addLine(_ raw: String, hidden: Bool, now: Date) throws -> Note {
        try prepare()
        let text = Self.oneLine(raw), day = Self.stamp(now, "yyyy-MM-dd"), place = hidden ? "Private" : "Inbox"
        var path = "\(place)/\(day).md"
        // A file of the owner's with the same name is not his to add to.
        if let there = contents(path), !there.hasPrefix("---\njarvis: day\n") { path = "\(place)/\(day) Jarvis.md" }
        if contents(path) == nil { try append("---\njarvis: day\n---\n# \(Self.stamp(now, "d MMMM yyyy"))\n\n", to: path) }
        let line = Self.marked("\(Self.stamp(now, "HH:mm")) \(text)")
        try append((contents(path)?.hasSuffix("\n") == false ? "\n" : "") + line + "\n", to: path)
        return try written(path, line)
    }

    private func addToPage(_ raw: String) throws -> Note {
        try prepare()
        let line = Self.marked(Self.oneLine(raw))
        try append((contents(Self.about)?.hasSuffix("\n") == false ? "\n" : "") + line + "\n", to: Self.about)
        return try written(Self.about, line)
    }

    private func addNote(_ raw: String, hidden: Bool, now: Date) throws -> Note {
        try prepare()
        let text = Order.capital(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        let title = Self.title(text), body = "# \(title)\n\n\(text)"
        let start = "\(hidden ? "Private" : "Notes")/\(Self.stamp(now, "yyyy-MM-dd")) \(title)"
        let path = free(start)
        try append("---\njarvis: \(Self.mark(body))\ncreated: \(Self.stamp(now, "yyyy-MM-dd HH:mm"))\n---\n\(body)\n", to: path)
        guard let note = notes(in: path).first(where: \.his) else { throw Trouble.cannotWrite }
        return note
    }

    /// Only ever adds at the end, and never follows a link to somewhere else.
    private func append(_ text: String, to path: String) throws {
        let file = try inside(path)
        let fd = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Trouble.cannotWrite }
        defer { close(fd) }
        let data = Data(text.utf8)
        guard data.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress, $0.count) }) == data.count else { throw Trouble.cannotWrite }
        read[path] = nil
    }

    private func written(_ path: String, _ line: String) throws -> Note {
        guard let note = notes(in: path).last(where: { $0.line == line && $0.his }) else { throw Trouble.cannotWrite }
        return note
    }

    /// False when it is no longer his. A copy is in Removed before anything goes.
    private func remove(_ note: Note, now: Date) throws -> Bool {
        read[note.path] = nil
        guard let now_ = notes(in: note.path).last(where: { $0.line == note.line && $0.his }), now_.text == note.text else { return false }
        let file = try inside(note.path)
        try prepare()
        guard let line = note.line else {
            try FileManager.default.moveItem(at: file, to: inside(free("\(Self.removed)/" + (file.deletingPathExtension().lastPathComponent))))
            read[note.path] = nil
            return true
        }
        guard let whole = contents(note.path) else { return false }
        var lines = whole.components(separatedBy: "\n")
        guard let at = lines.lastIndex(where: { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\r")) == line }) else { return false }
        try append("- \(Self.stamp(now, "HH:mm")), from \(note.path): \(line.dropFirst(2).replacingOccurrences(of: #" \^j-[0-9a-f]{8}$"#, with: "", options: .regularExpression))\n",
                   to: "\(Self.removed)/\(Self.stamp(now, "yyyy-MM-dd")).md")
        lines.remove(at: at)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]
        try Data(lines.joined(separator: "\n").utf8).write(to: file, options: .atomic)
        if let mode { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path) }
        read[note.path] = nil
        return true
    }

    private func free(_ start: String) -> String {
        var path = "\(start).md", n = 2
        while FileManager.default.fileExists(atPath: folder.appending(path: path).path) { path = "\(start) \(n).md"; n += 1 }
        return path
    }

    /// A folder in there may be a link that leads out of it.
    private func inside(_ path: String) throws -> URL {
        let file = folder.appending(path: path), root = folder.resolvingSymlinksInPath().path
        guard (file.deletingLastPathComponent().resolvingSymlinksInPath().path + "/").hasPrefix(root + "/") else { throw Trouble.outside }
        return file
    }

    private static func oneLine(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ").replacingOccurrences(of: "%%", with: "%") }
    static func mark(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined() }
    private static func marked(_ s: String) -> String { "- \(s) ^j-\(mark(s))" }

    static func title(_ text: String) -> String {
        let first = text.split(whereSeparator: { ".!?\n:;".contains($0) }).first.map(String.init) ?? text
        let about = first.replacingOccurrences(of: #"(?i)^(about|on) (the |my )?"#, with: "", options: .regularExpression)
        let kept = String(String.UnicodeScalarView(about.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || "-'’".unicodeScalars.contains($0) ? $0 : " " }))
        let words = kept.split(separator: " ")
        let short = String(words.prefix(7).joined(separator: " ").prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        return short.isEmpty ? "Note" : Order.capital(short)
    }

    // MARK: Reading

    private func contents(_ path: String) -> String? {
        let file = folder.appending(path: path)
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true, (values.fileSize ?? 0) <= 1_000_000,
              let data = try? Data(contentsOf: file) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Every note that isn't in Removed. Links are not followed: they could bring something private in under another name.
    func all() -> [Note] {
        // As it stands on the disk, so that "/var" and "/private/var" don't differ.
        let root = folder.resolvingSymlinksInPath().path
        guard let files = FileManager.default.enumerator(at: URL(filePath: root), includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [Note] = [], seen = Set<String>()
        while let file = files.nextObject() as? URL {
            var whole = file.path
            if !whole.hasPrefix(root + "/"), whole.hasPrefix("/private" + root + "/") { whole = String(whole.dropFirst(8)) }
            guard whole.hasPrefix(root + "/") else { continue }
            let path = String(whole.dropFirst(root.count + 1))
            if path.lowercased() == Self.removed.lowercased() { files.skipDescendants(); continue }
            guard ["md", "markdown", "txt"].contains(file.pathExtension.lowercased()), seen.count < 20_000,
                  let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]), values.isRegularFile == true else { continue }
            seen.insert(path)
            let changed = values.contentModificationDate ?? .distantPast, size = values.fileSize ?? 0
            if let known = read[path], known.changed == changed, known.size == size { found += known.notes; continue }
            let new = notes(in: path, changed: changed)
            read[path] = (changed, size, new)
            found += new
        }
        for path in read.keys where !seen.contains(path) { read[path] = nil }
        return found
    }

    private func notes(in path: String, changed: Date? = nil) -> [Note] {
        guard let whole = contents(path) else { return [] }
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let hidden = path.lowercased().split(separator: "/").contains { $0 == "private" || $0 == "private.md" || $0 == "private.txt" || $0 == "private.markdown" }
        let isAbout = path.lowercased() == Self.about.lowercased()
        let dated = name.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression).flatMap { Self.day(String(name[$0])) }

        var body = whole.replacingOccurrences(of: "\r\n", with: "\n"), mark = ""
        if body.hasPrefix("---\n"), let end = body.range(of: "\n---\n", range: body.index(body.startIndex, offsetBy: 3)..<body.endIndex) {
            for line in body[..<end.lowerBound].split(separator: "\n") where line.hasPrefix("jarvis: ") { mark = String(line.dropFirst(8)) }
            body = String(body[end.upperBound...])
        }
        let his = mark == Self.mark(body.trimmingCharacters(in: .whitespacesAndNewlines))
        body = body.replacingOccurrences(of: #"(?s)%%.*?(%%|$)|<!--.*?(-->|$)"#, with: "", options: .regularExpression)

        func make(_ title: String?, _ text: String, day: Date?, line: String?, his: Bool) -> Note {
            let titled = Set(Words.all((title ?? "") + " " + (path as NSString).deletingLastPathComponent.replacingOccurrences(of: "/", with: " ")))
            return Note(path: path, title: title, text: text, day: day, hidden: hidden, isAbout: isAbout, line: line, his: his, words: Set(Words.all(text)).union(titled), titleWords: titled)
        }
        var found: [Note] = [], rest: [String] = []
        for line in body.components(separatedBy: "\n") {
            if let end = line.range(of: #" \^j-[0-9a-f]{8}$"#, options: .regularExpression), line.hasPrefix("- ") {
                let text = String(line[line.index(line.startIndex, offsetBy: 2)..<end.lowerBound])
                let time = text.range(of: #"^\d\d:\d\d "#, options: .regularExpression)
                found.append(make(nil, time.map { String(text[$0.upperBound...]) } ?? text, day: dated, line: line, his: Self.mark(text) == line.suffix(8)))
            } else { rest.append(line) }
        }
        let headings = rest.filter { $0.hasPrefix("#") && $0.contains(" ") }
        let text = rest.filter { !$0.hasPrefix("# ") }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty || found.isEmpty && !headings.isEmpty {
            let title = isAbout ? nil : headings.first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) } ?? name
            found.append(make(title, text.isEmpty ? title ?? "" : text, day: dated ?? changed, line: nil, his: his))
        }
        return found
    }

    /// What he always knows about the owner.
    private func page() -> String {
        notes(in: Self.about).reversed().map(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Finding

    /// Notes with every word that counts. When there are none and `loosely`, those with at least half of them.
    private func search(_ what: String, loosely: Bool, now: Date) -> (notes: [Note], exact: Bool) {
        let when = When.find(what, now: now), terms = Words.subject(when?.rest ?? what)
        if when == nil, terms.isEmpty { return ([], true) }
        let sharp = terms.filter { !Words.vague.contains($0) }, core = sharp.isEmpty ? terms : sharp
        let notes = all().filter { n in when.map { w in n.day.map(w.days.contains) ?? false } ?? true }
        func rank(_ list: [Note]) -> [Note] {
            let scored: [(note: Note, points: Int)] = list.map { n in
                let inText = terms.count { n.words.contains($0) }, inTitle = terms.count { n.titleWords.contains($0) }
                return (n, inText * 2 + inTitle)
            }
            return scored.sorted { $0.points != $1.points ? $0.points > $1.points : ($0.note.day ?? .distantPast) > ($1.note.day ?? .distantPast) }.map(\.note)
        }
        let exact = notes.filter { n in core.allSatisfy(n.words.contains) }
        if !exact.isEmpty || !loosely || core.count < 2 { return (rank(exact), true) }
        return (rank(notes.filter { n in core.filter(n.words.contains).count * 2 >= core.count }), false)
    }

    /// Two words in common, or one that is rare in the notes.
    private func fitting(_ question: String) -> [Note] {
        let notes = all().filter { !$0.hidden && !$0.isAbout }
        let terms = Words.subject(question).filter { !Words.vague.contains($0) }
        guard !notes.isEmpty, !terms.isEmpty else { return [] }
        let count = Dictionary(uniqueKeysWithValues: terms.map { t in (t, notes.count { $0.words.contains(t) }) })
        let scored: [(Note, Double)] = notes.compactMap { n in
            let here = terms.filter(n.words.contains)
            guard here.count >= 2 || here.count == 1 && here[0].count >= 4 && count[here[0]]! <= max(3, notes.count / 20) else { return nil }
            var points = 0.0
            for t in here { points += log(1 + Double(notes.count) / Double(count[t]!)) * (n.titleWords.contains(t) ? 1.5 : 1) }
            return (n, points)
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : ($0.0.day ?? .distantPast) > ($1.0.day ?? .distantPast) }.prefix(5).map(\.0)
    }

    private func recall(_ what: String, sure: Bool, sir: String, now: Date) -> Answer? {
        let (notes, exact) = search(what, loosely: sure, now: now)
        guard !notes.isEmpty else { return sure ? Answer(say: ["I have no note about that\(sir). I only keep what you tell me to remember."]) : nil }
        var say = notes.prefix(3).enumerated().map { i, n in spoken(n, for: what, now: now, limit: notes.count == 1 ? 280 : 200) }
        if !exact { say[0] = "Not quite that\(sir), but this comes close. " + say[0] }
        if notes.count > 3 { say.append(notes.count == 4 ? "There is one more\(sir)." : "There are \(notes.count - 3) more\(sir).") }
        return Answer(say: say, hidden: notes.prefix(3).contains(where: \.hidden))
    }

    private func askToForget(_ what: String, sir: String, now: Date) -> Answer {
        let (notes, _) = search(what, loosely: false, now: now), mine = notes.filter(\.his)
        guard !notes.isEmpty else { return Answer(say: ["I have no note about that\(sir)."]) }
        let hidden = notes.contains(where: \.hidden)
        guard !mine.isEmpty else {
            return Answer(say: ["That is in a note of your own\(sir)\(notes[0].title.map { ", called \(Speech.clean($0, limit: 80))" } ?? ""). I only take out what I wrote."], hidden: hidden)
        }
        guard mine.count <= 3 else { return Answer(say: ["I have \(mine.count) notes about that\(sir). Tell me more exactly which one."], hidden: hidden) }
        pending = mine
        return Answer(say: mine.map { spoken($0, for: what, now: now, limit: 200) } + [mine.count == 1 ? "Shall I take it out\(sir)?" : "Shall I take out all \(mine.count == 2 ? "two" : "three")\(sir)?"], hidden: hidden, asks: true)
    }

    // MARK: Words he says

    private func secret(_ sir: String) -> Answer {
        Answer(say: ["Not that one\(sir). These are ordinary files, and passwords and numbers like that belong in the Passwords app. I've kept nothing."], hidden: true)
    }

    private func said(_ text: String, before: String) -> String {
        guard let turned = Turned.round(text) else { return Speech.clean("\(before) in your words, \(text)", limit: 280) }
        return Speech.clean("\(before) \(turned.prefix(1).lowercased() + turned.dropFirst())", limit: 280)
    }

    private func spoken(_ n: Note, for what: String, now: Date, limit: Int) -> String {
        let text = Self.plain(Self.best(n, for: Words.subject(what), limit: limit))
        if n.isAbout { return Speech.clean("On your page: \(Turned.round(text) ?? text)", limit: limit + 60) }
        let day = n.day.map { Self.date($0, now: now, always: false) }
        if n.line != nil { return Speech.clean("\(day.map { "\($0) you told me" } ?? "You told me"): \(Turned.round(text) ?? text)", limit: limit + 60) }
        return Speech.clean("Your note \(n.title ?? "") says: \(text)", limit: limit + 100)
    }

    /// The part of a long note where the words are.
    static func best(_ n: Note, for terms: [String], limit: Int) -> String {
        guard n.text.count > limit else { return n.text }
        let parts = n.text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let scores = parts.map { p in Set(Words.all(p)).intersection(terms).count }
        let at = scores.firstIndex(of: scores.max() ?? 0) ?? 0
        var text = parts[at], next = at + 1
        while next < parts.count, text.count + parts[next].count < limit { text += "\n" + parts[next]; next += 1 }
        if text.count > limit, let word = terms.first(where: { Words.all(text).contains($0) }), let r = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
            // One endless paragraph, as dictated: begin at the sentence with the word.
            let start = text[..<r.lowerBound].range(of: #"[.!?] "#, options: [.regularExpression, .backwards])?.upperBound ?? text[..<r.lowerBound].lastIndex(where: { ".!?".contains($0) }).map { text.index(after: $0) }
            if let start { text = String(text[start...]).trimmingCharacters(in: .whitespaces) }
        }
        return String(text.prefix(limit))
    }

    /// Obsidian's own signs, which nobody wants to hear.
    static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: #"!?\[\[(?:[^\]|]*\|)?([^\]|]*)\]\]"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^\s*[-*+] \[[ xX]\] "#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?m) \^[\w-]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?<![\w&])#(?=\w)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=[\p{L}\p{N}])[ \t]*\n+"#, with: ". ", options: .regularExpression)
    }

    private static func quoted(_ text: String, _ limit: Int) -> String {
        "\"" + text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit).replacingOccurrences(of: "\"", with: "'") + "\""
    }

    private static func stamp(_ d: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f.string(from: d)
    }
    private static func day(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }
    static func date(_ d: Date, now: Date, always: Bool) -> String {
        let c = Calendar.current
        if !always, c.isDate(d, inSameDayAs: now) { return "Today" }
        if !always, let y = c.date(byAdding: .day, value: -1, to: now), c.isDate(d, inSameDayAs: y) { return "Yesterday" }
        let same = !always && c.component(.year, from: d) == c.component(.year, from: now)
        return (always ? "" : "On ") + stamp(d, same ? "d MMMM" : "d MMMM yyyy")
    }
}
