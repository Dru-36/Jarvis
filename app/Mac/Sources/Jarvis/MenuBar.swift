import AppKit
import Deep
import JarvisCore

/// The small icon at the top of the screen. The menu is written anew each time it opens.
@MainActor final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let wiring: Wiring
    private let voices: [Voices]
    private let demo: Bool

    init(wiring: Wiring, voices: [Voices], demo: Bool) {
        self.wiring = wiring
        self.voices = voices
        self.demo = demo
        super.init()
        item.button?.image = NSImage(systemSymbolName: "waveform.circle", accessibilityDescription: "Jarvis")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if demo { menu.addItem(text("Demo: these sessions are made up")) }
        let key = TalkKeys.name(wiring.settings.key), wakes = wiring.settings.wake && !demo
        menu.addItem(text(wakes ? "Say \u{201C}Hey Jarvis\u{201D}, or press \(key)" : "Press \(key) and talk"))
        if wakes, wiring.otherAppListens { menu.addItem(text("Another app uses the microphone, so only the key works now")) }
        menu.addItem(text(wiring.workMode ? "Say \u{201C}go on\u{201D} if he is waiting" : "Say \u{201C}go on\u{201D} or press Space if he is waiting"))
        menu.addItem(text(wiring.workMode ? "\(key) sends him away" : "Escape sends him away"))
        for notice in wiring.notices { menu.addItem(text("⚠︎ \(notice)")) }
        menu.addItem(.separator())
        if let project = wiring.waitingProject { menu.addItem(Action("\(project) needs your approval…") { [wiring] in wiring.showWaiting() }) }
        if let project = wiring.runningTask { menu.addItem(Action("Stop the task in \(project)") { [wiring] in wiring.stopTask() }) }
        if wiring.runsWorkflow { menu.addItem(Action("Stop the workflow") { [wiring] in wiring.stopWorkflow() }) }

        let work = Action("Work mode: small, at the bottom") { [wiring] in wiring.setWorkMode(!wiring.workMode) }
        work.state = wiring.workMode ? .on : .off
        menu.addItem(work)
        menu.addItem(submenu("What he can see", seen()))
        if wiring.hasNotes {
            menu.addItem(Action("Open your second brain") { [wiring] in Task { if let folder = await wiring.notesFolder() { NSWorkspace.shared.open(folder) } } })
        }
        if let folder = wiring.reports, FileManager.default.fileExists(atPath: folder.path) {
            menu.addItem(Action("Open your reports") { NSWorkspace.shared.open(folder) })
        }
        menu.addItem(.separator())
        if !demo {
            menu.addItem(choice("Listen for \u{201C}Hey Jarvis\u{201D}", on: wiring.settings.wake) { $0.wake.toggle() })
            let login = Action("Start at login") { LoginItem.isOn ? LoginItem.turnOff() : LoginItem.turnOn() }
            login.state = LoginItem.isOn ? .on : .off
            menu.addItem(login)
        }
        menu.addItem(choice("Tell me when a session finishes or needs me", on: wiring.settings.news) { $0.news.toggle() })
        menu.addItem(choice("Mute", on: wiring.settings.muted) { $0.muted.toggle() })
        let voiceItems = voices.map { voice in
            choice(voice.name, on: wiring.settings.voice == voice.id) { $0.voice = voice.id }
        }
        menu.addItem(submenu("Voice", voiceItems.isEmpty ? [text("His voice files are missing")] : voiceItems))
        menu.addItem(submenu("Talk key", TalkKeys.all.map { key in
            choice(TalkKeys.name(key), on: wiring.settings.key == key) { $0.key = key }
        }))
        menu.addItem(submenu("What he calls you", names()))
        if !demo {
            menu.addItem(submenu("Who judges a question", [
                choice("Claude Opus (best)", on: wiring.settings.judge == .opus) { $0.judge = .opus },
                choice("Claude Sonnet (about half the use)", on: wiring.settings.judge == .sonnet) { $0.judge = .sonnet },
                choice("Only my plain rules", on: wiring.settings.judge == .rules) { $0.judge = .rules },
                .separator(), text("Hard questions go to Opus, simple ones to a free model"),
            ]))
            menu.addItem(submenu("Free models, for simple questions", FreeService.allCases.map { submenu($0.name + (wiring.hasKey($0) ? wiring.on($0) ? "" : " (off)" : " (no key)"), free($0)) }))
        }
        menu.addItem(.separator())
        menu.addItem(Action("Quit Jarvis") { NSApp.terminate(nil) })
    }

    private func seen() -> [NSMenuItem] {
        let words: [SessionState: String] = [.working: "Working", .needsYou: "Needs you", .finished: "Finished", .quiet: "Quiet", .failed: "Failed"]
        let list = wiring.sessions
        var items = [text(list.isEmpty ? "No Claude Code sessions" : list.count == 1 ? "1 Claude Code session" : "\(list.count) Claude Code sessions")]
        items += list.prefix(15).map { text("\($0.project): \(words[$0.state] ?? "")") }
        if list.count > 15 { items.append(text("and \(list.count - 15) more")) }
        return items + [.separator(), text("He also reads a project's changes when you ask about it"), text("Your notes too, in the folder Second Brain"), text("He changes nothing except your notes, the music, and what you approve in a task")]
    }

    private func names() -> [NSMenuItem] {
        let now = wiring.settings.address
        var known: [String?] = ["sir", "ma'am", nil]
        if !known.contains(now) { known.insert(now, at: 0) }
        return known.map { name in choice(name ?? "Nothing", on: now == name) { $0.address = name } }
            + [.separator(), Action("Something else…") { [weak self] in self?.askName() }]
    }

    private func free(_ service: FreeService) -> [NSMenuItem] {
        let what = switch service {
        case .groq: "Usually keeps nothing. May log for 30 days to fix faults, unless you switch that off there"
        case .cloudflare: "Doesn't keep what you ask, and doesn't train on it"
        case .gemini: "Google may read what goes there and use it"
        }
        guard wiring.hasKey(service) else { return [text(what), text("Free with your own key. Don't add a card there"), Action("Add a key…") { [weak self] in self?.askKey(service) }] }
        let itself = Action("Use it for simple questions") { [wiring] in
            wiring.change { if wiring.on(service) { $0.freeOff.append(service.rawValue) } else { $0.freeOff.removeAll { $0 == service.rawValue } } }
        }
        itself.state = wiring.on(service) ? .on : .off
        return [itself, text("\u{201C}Ask \(service.name)\u{201D} always works"), .separator(), text(what), text("Your sessions, projects and notes are never sent along"), .separator(),
                Action("Change the key…") { [weak self] in self?.askKey(service) }, Action("Remove the key") { [wiring] in wiring.setKey(service, nil) }]
    }

    private func askKey(_ service: FreeService) {
        let alert = NSAlert()
        alert.messageText = "Your \(service.name) key"
        let safe = " Don't add a card there: then it can never cost anything. The key is kept in this Mac's Keychain."
        alert.informativeText = switch service {
        case .groq: "Create one at console.groq.com, under API Keys." + safe
        case .cloudflare: "At dash.cloudflare.com, under Workers AI, choose the REST API. It shows your account ID and creates a token." + safe
        case .gemini: "Create one in Google AI Studio, in a project without billing. The key is kept in this Mac's Keychain."
        }
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = service == .cloudflare ? "Token" : "Key"
        let account = NSTextField(frame: NSRect(x: 0, y: 32, width: 300, height: 24))
        account.placeholderString = "Account ID"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: service == .cloudflare ? 56 : 24))
        box.addSubview(field)
        if service == .cloudflare { box.addSubview(account); account.nextKeyView = field }
        alert.accessoryView = box
        alert.window.initialFirstResponder = service == .cloudflare ? account : field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let trimmed = { (f: NSTextField) in f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        let wrong = NSAlert()
        if let key = service.tidy(service == .cloudflare ? trimmed(account) + ":" + trimmed(field) : field.stringValue) {
            if wiring.setKey(service, key) { return }
            wrong.messageText = "The Keychain didn't take the key"
            wrong.informativeText = "Nothing was saved. Please try again."
        } else {
            wrong.messageText = "That doesn't look like a key"
            wrong.informativeText = "Nothing was saved. Copy \(service == .cloudflare ? "the account ID and the whole token" : "the whole key") and try again."
        }
        wrong.runModal()
    }

    /// Without a menu of its own the app would not know Command-V in these boxes.
    static func allowPasting() {
        let main = NSMenu(), item = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    private func askName() {
        let alert = NSAlert()
        alert.messageText = "What should Jarvis call you?"
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = wiring.settings.address ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn, let name = Settings.tidy(field.stringValue) {
            wiring.change { $0.address = name }
        }
    }

    private func text(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.autoenablesItems = false
        for i in items { menu.addItem(i) }
        item.submenu = menu
        return item
    }

    private func choice(_ title: String, on: Bool, _ edit: @escaping (inout Settings) -> Void) -> NSMenuItem {
        let item = Action(title) { [wiring] in wiring.change(edit) }
        item.state = on ? .on : .off
        return item
    }
}

/// A menu item that does something when picked.
private final class Action: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(picked), keyEquivalent: "")
        target = self
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func picked() { run() }
}
