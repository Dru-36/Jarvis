import Foundation
import JarvisCore

/// What a step could do. The most serious comes first; its word is the one the owner says.
public enum Kind: Int, CaseIterable, Comparable, Sendable {
    case delete, push, merge, pullRequest, system, install, internet, outside, settings, commit, branch, script, command

    public static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }

    public var word: String {
        switch self {
        case .pullRequest: "pull request"
        default: "\(self)"
        }
    }

    /// "It wants to ..."
    var phrase: String {
        switch self {
        case .delete: "delete something"
        case .push: "push to a server"
        case .merge: "merge or rewrite commits"
        case .pullRequest: "work with a pull request"
        case .system: "change something in the system"
        case .install: "install or fetch a program"
        case .internet: "go online"
        case .outside: "leave the project folder"
        case .settings: "change a settings or key file"
        case .commit: "make a commit"
        case .branch: "work with branches"
        case .script: "run a script it has just changed"
        case .command: "run something I don't know"
        }
    }

    /// An approved step of this kind can't work inside the sandbox.
    var leavesSandbox: Bool { [.push, .pullRequest, .system, .install, .internet, .outside].contains(self) }
}

extension [Kind] {
    /// Only for one plain command, or when Claude asked for it.
    func lifts(single: Bool, asked: Bool) -> Bool { asked || single && contains(where: \.leavesSandbox) }
}

/// Sorts every step Claude wants to take. Anything not known to be harmless is a risk.
public enum RiskCheck {
    public enum Verdict: Equatable, Sendable { case free, ask([Kind]), never }      // no kinds: a plain yes is enough

    public static func verdict(tool: String, input: [String: Any], folder: String) -> Verdict {
        switch tool {
        case "Bash":
            guard let command = input["command"] as? String, !command.isEmpty else { return .never }
            var kinds = Set(self.kinds(command, folder: folder))
            if asksToLeave(input) { kinds.insert(.outside) }
            if let stays = input["run_in_background"], (stays as? Bool) != false { kinds.insert(.command) }
            return .ask(kinds.sorted())
        case "Edit", "Write":
            guard let path = input["file_path"] as? String, isPlain(path) else { return .never }
            guard let real = inside(path, folder) else { return .ask([.outside]) }
            return isProtected(real, folder) ? .ask([.settings]) : .free
        case "Read":
            guard let path = input["file_path"] as? String, isPlain(path) else { return .never }
            guard let real = inside(path, folder) else { return .ask([.outside]) }
            return isProtected(real, folder) ? .ask([.settings]) : .free
        case "Grep", "Glob":
            for name in ["path", "pattern", "glob"] {
                guard let value = input[name] as? String else { continue }
                if name == "path", !isPlain(value) { return .never }
                if name == "path" ? inside(value, folder) == nil : tool == "Glob" && name == "pattern" && (value.hasPrefix("/") || value.hasPrefix("~") || climbs(value)) {
                    return .ask([.outside])
                }
            }
            return .free
        default: return .never
        }
    }

    static func asksToLeave(_ input: [String: Any]) -> Bool { input["dangerouslyDisableSandbox"].map { ($0 as? Bool) != false } ?? false }

    /// One command, without chains, pipes, redirections or anything run inside it.
    static func isSingle(_ command: String) -> Bool { !command.contains { ";&|\n\r`<>(){}".contains($0) } && !command.contains("$") }

    // MARK: Files

    /// Claude may read "a/link/../b" or a leading space in another way than the check does, so such paths are refused.
    static func isPlain(_ path: String) -> Bool {
        !path.isEmpty && !climbs(path) && path == path.trimmingCharacters(in: .whitespacesAndNewlines)
            && !path.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.isDefaultIgnorableCodePoint }
    }

    /// As the disk compares names: ".hu\u{17F}ky" is ".husky".
    private static func folded(_ name: String) -> String { name.precomposedStringWithCompatibilityMapping.folding(options: .caseInsensitive, locale: nil).lowercased() }

    /// The real path when it lies in the folder, with links followed.
    static func inside(_ path: String, _ folder: String) -> String? {
        guard !path.hasPrefix("~"), !path.contains("\0"), let root = real(folder) else { return nil }
        guard let found = real(path.hasPrefix("/") ? path : folder + "/" + path) else { return nil }
        return found == root || found.hasPrefix(root == "/" ? "/" : root + "/") ? found : nil
    }

    /// Follows the links of the part that exists. The rest may not climb.
    static func real(_ path: String) -> String? {
        var rest: [String] = [], at = path
        while true {
            if let found = realpath(at, nil) {
                defer { free(found) }
                let base = String(cString: found)
                return rest.isEmpty ? base : (base == "/" ? "" : base) + "/" + rest.reversed().joined(separator: "/")
            }
            var info = stat()
            if lstat(at, &info) == 0 { return nil }     // a link that leads nowhere, or a place that can't be read
            let last = (at as NSString).lastPathComponent
            if last.isEmpty || last == "/" || last == ".." || last == "." { return nil }
            rest.append(last)
            at = (at as NSString).deletingLastPathComponent
            if at.isEmpty { return nil }
        }
    }

    private static func climbs(_ path: String) -> Bool { path.split(separator: "/").contains("..") }

    private static let settingsFolders: Set<String> = [".git", ".claude", ".github", ".husky", ".vscode", ".idea", ".mcp.json", ".gitmodules", ".gitconfig", ".aws", ".ssh", ".kube", ".gnupg"]

    static func isProtected(_ real: String, _ folder: String) -> Bool {
        let root = self.real(folder) ?? folder
        let parts = real.dropFirst(root.count).split(separator: "/").map { folded(String($0)) }
        return parts.contains { settingsFolders.contains($0) || isKey($0) }
    }

    /// Files that usually hold passwords or keys.
    public static func isKey(_ name: String) -> Bool {
        let name = folded(name)
        if name.hasPrefix(".env") { return ![".env.example", ".env.sample", ".env.template"].contains(name) }
        return [".env", ".pem", ".key", ".p12", ".pfx"].contains { name.hasSuffix($0) }
            || ["id_rsa", "id_ed25519", "id_ecdsa", ".npmrc", ".netrc", ".pypirc", "credentials.json", ".git-credentials", "secrets.yml", "secrets.yaml", "secrets.json"].contains(name)
    }

    /// Files that decide what "npm test" and the like run.
    static func isScript(_ name: String) -> Bool {
        let name = folded(name)
        return ["package.json", "makefile", "gnumakefile", "conftest.py", "build.rs", "package.swift", "cargo.toml", "setup.py", "setup.cfg", "pytest.ini", "pyproject.toml", "tox.ini"].contains(name)
            || name.range(of: #"\.(config|setup)\.[cm]?[jt]s$"#, options: .regularExpression) != nil
    }

    // MARK: Commands

    /// Each with the flags it may have. Other words must be plain paths inside the project.
    private static let known: [(start: [String], flags: Set<String>, more: Bool)] = [
        (["npm", "test"], [], false), (["npm", "run", "test"], [], false), (["npm", "run", "build"], [], false), (["npm", "run", "lint"], [], false),
        (["pytest"], ["-q", "-v", "-vv", "-x"], true), (["swift", "test"], [], false), (["swift", "build"], [], false),
        (["cargo", "test"], [], false), (["cargo", "build"], [], false), (["go", "test"], ["-v"], true), (["go", "build"], [], false),
        (["make", "test"], [], false), (["ls"], ["-l", "-a", "-la", "-al", "-1"], true),
        (["git", "status"], ["--short", "-s"], false), (["git", "diff"], ["--stat"], true), (["git", "log"], ["--oneline", "--stat"], false),
    ]

    /// Nothing for a known test, build or list command that stands alone.
    static func kinds(_ command: String, folder: String) -> [Kind] {
        if isKnown(command, folder: folder) { return [] }
        // Quotes and backslashes can hide a word: r'm', \rm.
        let bare = command.lowercased().filter { !"'\"\\".contains($0) }
        var found = Set<Kind>()
        for (kind, pattern) in signs where bare.range(of: pattern, options: .regularExpression) != nil { found.insert(kind) }
        if leaves(command, folder: folder) { found.insert(.outside) }
        // More than one step, or a program whose doings no word above describes: a friendly word alone would hide the rest.
        let program = bare.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        if found.isEmpty || !isSingle(command) || !described.contains(program) { found.insert(.command) }
        return found.sorted()
    }

    static func isKnown(_ command: String, folder: String) -> Bool {
        guard command.range(of: #"\A[A-Za-z0-9_./:@ -]+\z"#, options: .regularExpression) != nil else { return false }
        let words = command.components(separatedBy: " ")
        guard !words.contains("") else { return false }
        return known.contains { form in
            guard words.starts(with: form.start) else { return false }
            return words.dropFirst(form.start.count).allSatisfy { word in
                if word.hasPrefix("-") { return form.flags.contains(word) }
                return form.more && !climbs(word) && inside(word, folder) != nil
            }
        }
    }

    private static let described: Set<String> = [
        "rm", "/bin/rm", "rmdir", "unlink", "git", "gh", "curl", "wget", "ssh", "scp", "npm", "pnpm", "yarn", "pip", "pip3", "brew", "chmod", "chown", "kill",
        "ls", "cat", "cp", "mv", "mkdir", "touch", "head", "tail", "wc", "open", "launchctl", "defaults",
    ]

    private static func word(_ pattern: String) -> String { "(?<![a-z0-9_-])(\(pattern))(?![a-z0-9_-])" }
    private static let git = #"git(\s+-\S+(\s+[^\s-]\S*)?)*\s+"#

    private static let signs: [(Kind, String)] = [
        (.delete, word(#"rm|rmdir|unlink|shred|trash|truncate|-delete|rmtree|unlinksync|rmsync|\#(git)(clean|rm|reset|restore|stash)|drop\s+(table|database|index|schema|view)|delete\s+from"#)),
        (.delete, #"os\.remove|\.unlink\(|fs\.rm|removeitem"#),
        (.push, word("\(git)push")),
        (.merge, word("\(git)(merge|rebase|cherry-pick|revert|am|filter-branch|update-ref)")),
        (.pullRequest, word("gh")),
        (.commit, word("\(git)(commit|tag|notes)")),
        (.branch, word("\(git)(checkout|switch|branch|worktree)")),
        (.internet, word(#"curl|wget|ssh|scp|sftp|rsync|nc|ncat|netcat|telnet|ftp|open|osascript|\#(git)(fetch|pull|clone|remote|submodule|ls-remote)"#)),
        (.internet, #"[a-z][a-z0-9+.-]*://|/dev/tcp|\bwww\."#),
        (.install, word(#"(npm|pnpm|yarn|bun)\s+(i|ci|install|add|update|upgrade|exec|dlx|create|init)|npx|bunx|pip3?|pipx|uvx?|poetry|conda|brew|gem|cargo\s+(add|install|update)|go\s+(get|install|mod)|swift\s+package"#)),
        (.push, word(#"(npm|pnpm|yarn|bun|cargo)\s+publish|docker\s+push"#)),
        (.system, word("sudo|su|doas|launchctl|defaults|chmod|chown|chflags|xattr|crontab|killall|pkill|kill|security|csrutil|spctl|diskutil|systemsetup|networksetup|pmset|codesign|shutdown|reboot")),
        (.settings, #"(^|[\s/=:>])\.(git|claude|github|husky|vscode|env)([\s/.]|$)|\.(pem|key|p12|pfx)\b"#),
    ]

    /// Whether any word of it points outside the project.
    private static func leaves(_ command: String, folder: String) -> Bool {
        let bare = command.filter { !"'\"\\".contains($0) }
        if bare.contains("$HOME") || bare.contains("${HOME") { return true }
        return bare.split { " \t\n;|&()<>=,`".contains($0) }.map(String.init).contains { word in
            if word == "/dev/null" { return false }
            if word.hasPrefix("~") || climbs(word) { return true }
            return !word.contains("://") && inside(word, folder) == nil     // also through a link in the project
        }
    }
}
