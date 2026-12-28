import Foundation

/// A job of several steps that changes nothing in a project. The owner approves the whole plan, exactly as shown.
public struct FlowPlan: Equatable, Sendable {
    public enum Kind: String, Sendable { case look, read, explain, write }
    public struct Step: Equatable, Sendable {
        public var kind: Kind, ask: String
        public init(_ kind: Kind, _ ask: String) { (self.kind, self.ask) = (kind, ask) }
    }
    public var job: String              // the owner's own words
    public var project: String?, folder: String?
    public var steps: [Step]            // the last one writes, and only that one
    public init(job: String, project: String?, folder: String?, steps: [Step]) { (self.job, self.project, self.folder, self.steps) = (job, project, folder, steps) }

    /// Everything the owner says yes to. `free`: the free models that may explain, such as "Groq or Gemini".
    public func shown(free: String?) -> String {
        steps.enumerated().map { n, step in
            let what = switch step.kind {
            case .look: "Claude searches the web. It is told only: \(step.ask)"
            case .read: "Claude reads \(project ?? "") without the web, and changes nothing. It is asked: \(step.ask)"
            case .explain: "\(free.map { "A free model (\($0)), otherwise Claude," } ?? "Claude") explains. It is told only: \(step.ask)"
            case .write: "Claude writes the page from these results. No files, no web."
            }
            return "\(n + 1). \(what)"
        }.joined(separator: "\n")
    }

    /// The same, short enough to hear.
    public func said(project name: String, free: String?) -> String {
        let count = ["", "One step", "Two steps", "Three steps", "Four steps", "Five steps"][steps.count]
        var parts: [String] = []
        for kind in [Kind.look, .explain, .read, .write] {
            let n = steps.count { $0.kind == kind }
            guard n > 0 else { continue }
            let part = switch kind {
            case .look: n == 1 ? "Claude searches the web" : "Claude does \(n == 2 ? "two" : n == 3 ? "three" : "four") web searches"
            case .explain: "\(free.map { "a free model, \($0), otherwise Claude," } ?? "Claude") explains the general part"
            case .read: "a separate Claude reads \(name)"
            case .write: "another writes the page"
            }
            parts.append(part)
        }
        let list = parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        let apart = steps.contains { $0.kind == .look } && steps.contains { $0.kind == .read } ? " The web one never sees your project." : ""
        return "\(count): \(list).\(apart)"
    }

    // MARK: Checking what Claude suggests

    /// Nil unless it is one of the plans he can carry out. Claude only chooses; it can't add a kind of step, a project or a folder.
    static func read(_ text: String, job: String, project: (name: String, folder: String)?, secrets: [String]) -> FlowPlan? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any],
              let list = object["steps"] as? [[String: Any]], 1...4 ~= list.count else { return nil }
        var steps: [Step] = []
        for one in list {
            guard let kind = (one["kind"] as? String).flatMap(Kind.init), kind != .write, let raw = one["question"] as? String, let ask = plain(raw) else { return nil }
            if kind == .read { guard project != nil, !steps.contains(where: { $0.kind == .read }) else { return nil } }
            else if tells(ask, secrets + [project?.name].compactMap { $0 }) { return nil }
            steps.append(Step(kind, ask))
        }
        let reads = steps.contains { $0.kind == .read }
        return FlowPlan(job: job, project: reads ? project?.name : nil, folder: reads ? project?.folder : nil, steps: steps + [Step(.write, "")])
    }

    /// One line that looks like what it is: nothing invisible, nothing that turns the text around.
    private static func plain(_ text: String) -> String? {
        let bad = text.unicodeScalars.contains { [.control, .format, .privateUse, .unassigned, .surrogate].contains($0.properties.generalCategory) && !"\n\t".unicodeScalars.contains($0) }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return !bad && 3...400 ~= line.count ? line : nil
    }

    /// Whether a question that leaves this Mac holds an address, a path, or one of these names, however it is written.
    static func tells(_ ask: String, _ names: [String]) -> Bool {
        if ask.range(of: #"(?i)\S@\S|\S at \S+ dot \S|(^|[\s"'(])/\w|~/|\$HOME|file:"#, options: .regularExpression) != nil { return true }
        func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased() }
        func words(_ text: String) -> [String] { plain(text).split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let all = words(ask), run = all.joined(), bare = words(ask.replacingOccurrences(of: "['\u{2019}]s\\b", with: "", options: .regularExpression)).joined()
        return names.contains { name in
            let name = words(name).joined()
            guard !name.isEmpty else { return false }
            // A short name is often part of another word.
            return name.count >= 5 ? run.contains(name) || bare.contains(name) : all.contains(name) || all.contains(name + "s")
        }
    }
}

/// What the owner says about a workflow.
public enum FlowOrder: Equatable, Sendable {
    case start(String), stop, status, open, tools

    public static func find(_ said: String) -> FlowOrder? {
        let trimmed = said.trimmingCharacters(in: .whitespacesAndNewlines)
        func fits(_ text: String, _ pattern: String) -> Bool { text.range(of: "^(\(pattern))$", options: .regularExpression) != nil }
        let polite = #"^(?i:(hey|jarvis|sir|please|ok|okay|now|so|and|then|can you|could you|would you|will you|i want you to|i'd like you to|i would like you to|let's|lets)[\s,]+)+"#
        let job = trimmed.replacingOccurrences(of: polite, with: "", options: .regularExpression)
        var words = job.lowercased().replacingOccurrences(of: "[\u{2019}']", with: "", options: .regularExpression).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        while let last = words.last, ["please", "jarvis", "sir", "now"].contains(last) { words.removeLast() }
        let text = words.joined(separator: " "), flow = "(the|that|this|your|my) (workflow|research)"
        if fits(text, "(stop|cancel|abort|end|kill|halt) \(flow)") { return .stop }
        if fits(text, "(hows|how is) \(flow)( (going|doing|coming along|getting on))?|(whats|what is) (the status of )?\(flow)( doing)?|is \(flow) (done|finished|ready|still running)( yet)?") { return .status }
        if fits(text, "(open|show me|show) (the|that|my|your)( last| latest)? (report|page|research)") { return .open }
        if fits(text, "(what|which) (ai )?tools (do|can) you (have|use|know)|what (ai )?tools are there|(what|which) ais (do|can) you (have|use)") { return .tools }
        // An order to look something up, not a sentence that merely holds the word.
        let begins = "(research(?! (is|was|has|had|shows?|showed|says|said|suggests?|seems)\\b)( on| into| about)?|do (some |a bit of |a little )?research( on| into| about)?|start a workflow( to| that| for)?|look up( on the web| online)?) .+"
        let web = "(look up|look into|find out|search|compare) .+", page = ".* (on the web( .+)?|online( .+)?|on the internet( .+)?|and write (me )?(a|up a|the)( short| one page)? (page|report|summary).*)"
        guard fits(text, begins) && !fits(text, "look up .+") || fits(text, web) && fits(text, page), !trimmed.hasSuffix("?") || trimmed != job else { return nil }
        return .start(job)
    }
}

/// What leaves the last step as a page.
enum Report {
    /// The words to say, and the page. Nil when there is no page.
    static func split(_ text: String) -> (short: String, title: String, page: String)? {
        var lines = text.components(separatedBy: .newlines), short = ""
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        if let first = lines.first, let label = first.range(of: #"^[*_ ]*in short[*_ ]*:[*_ ]*"#, options: [.regularExpression, .caseInsensitive]) {
            short = String(first[label.upperBound...])
            lines.removeFirst()
        }
        let page = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard page.count >= 40 else { return nil }
        let title = lines.first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) } ?? "Research"
        return (short, title, page)
    }

    /// The writer has seen both the web and the project, so a link or picture it makes could carry something out when it loads or is clicked.
    /// Nothing bad is searched for. Only a plain "[words](link)" stays, with exactly a link that the search returned; all other text
    /// loses the signs that could make a link, a picture or HTML of it, in any viewer.
    static func clean(_ raw: String, links: Set<String>) -> String {
        let text = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || ![.control, .format].contains($0.properties.generalCategory) })) as NSString
        let known = Set(links.map { Array($0.utf8) })       // as bytes: Swift calls two spellings of one letter equal
        let opening = try! NSRegularExpression(pattern: #"\[([^\[\]\n\\`<]{1,200})\]\((?=https?://)"#)
        var out = "", at = 0
        for match in opening.matches(in: text as String, range: NSRange(location: 0, length: text.length)) where match.range.location >= at {
            let start = match.range.upperBound
            var end = start, link: String?, close = start
            while end < text.length, case let sign = Unicode.Scalar(text.character(at: end)) ?? "x", !sign.properties.isWhitespace, !"\"‹<>|`\\".unicodeScalars.contains(sign) {
                if sign == ")" {
                    let found = text.substring(with: NSRange(location: start, length: end - start))
                    if known.contains(Array(found.utf8)) { link = found; close = end + 1 }
                }
                end += 1
            }
            guard let link else { continue }
            var before = harmless(text.substring(with: NSRange(location: at, length: match.range.location - at)))
            while before.unicodeScalars.last == "!" { before.unicodeScalars.removeLast() }
            out += before + "[" + harmless(text.substring(with: match.range(at: 1))) + "](" + link + ")"
            at = close
        }
        return out + harmless(text.substring(from: at))
    }

    private static func harmless(_ text: String) -> String {
        func change(_ text: String, _ pattern: String, _ with: String) -> String { text.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive]) }
        var text = change(text, #"\]\(\s*[a-z]+:[^)\s]*\)"#, "] (link removed)")
        text = change(text, #"\b[a-z][a-z0-9+.-]*:(//|\\)[^\s|]*"#, "(link removed)")
        var out = String.UnicodeScalarView()
        for sign in text.unicodeScalars { out.append(["[": "［", "]": "］", "<": "‹", ">": ">", "\\": "＼", "@": "＠"][sign] ?? sign) }
        text = change(String(out), "&(?=#|[a-z][a-z0-9]*;)", "＆")
        text = change(text, ":(?=[/／])", "：")
        text = change(text, "/(?=/)", "∕")
        return change(text, #"www\."#, "www ")
    }

    static func fileName(_ title: String, _ now: Date) -> String {
        let day = now.formatted(.iso8601.year().month().day().dateSeparator(.dash).locale(Locale(identifier: "en_US_POSIX")))
        let words = title.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ").prefix(60).trimmingCharacters(in: .whitespaces)
        return "\(day) \(words.isEmpty ? "Research" : words)"
    }
}
