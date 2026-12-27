import AppKit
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
        menu.addItem(text("Say \u{201C}go on\u{201D} or press Space if he is waiting"))
        menu.addItem(text("Escape sends him away"))
        for notice in wiring.notices { menu.addItem(text("⚠︎ \(notice)")) }
        menu.addItem(.separator())
        if let project = wiring.waitingProject { menu.addItem(Action("\(project) needs your approval…") { [wiring] in wiring.showWaiting() }) }
        if let project = wiring.runningTask { menu.addItem(Action("Stop the task in \(project)") { [wiring] in wiring.stopTask() }) }

        menu.addItem(submenu("What he can see", seen()))
        if wiring.hasNotes {
            menu.addItem(Action("Open your second brain") { [wiring] in Task { if let folder = await wiring.notesFolder() { NSWorkspace.shared.open(folder) } } })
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
        if !demo { menu.addItem(submenu("Gemini, for general questions", gemini())) }
        menu.addItem(.separator())
        menu.addItem(Action("Quit Jarvis") { NSApp.terminate(nil) })
    }

    private func seen() -> [NSMenuItem] {
        let words: [SessionState: String] = [.working: "Working", .needsYou: "Needs you", .finished: "Finished", .quiet: "Quiet", .failed: "Failed"]
        let list = wiring.sessions
        var items = [text(list.isEmpty ? "No Claude Code sessions" : list.count == 1 ? "1 Claude Code session" : "\(list.count) Claude Code sessions")]
        items += list.prefix(15).map { text("\($0.project): \(words[$0.state] ?? "")") }
        if list.count > 15 { items.append(text("and \(list.count - 15) more")) }
        return items + [.separator(), text("He also reads a project's changes when you ask about it"), text("Your notes too, in the folder Second Brain"), text("He changes nothing except your notes, and what you approve in a task")]
    }

    private func names() -> [NSMenuItem] {
        let now = wiring.settings.address
        var known: [String?] = ["sir", "ma'am", nil]
        if !known.contains(now) { known.insert(now, at: 0) }
        return known.map { name in choice(name ?? "Nothing", on: now == name) { $0.address = name } }
            + [.separator(), Action("Something else…") { [weak self] in self?.askName() }]
    }

    private func gemini() -> [NSMenuItem] {
        guard wiring.hasGeminiKey else {
            return [text("Free answers from Google. Needs your own key"), Action("Add a key…") { [weak self] in self?.askKey() }]
        }
        let byName = Action("Only when I say \u{201C}Ask Gemini\u{201D}") { [wiring] in wiring.change { $0.geminiByItself = false } }
        let itself = Action("Also for clearly general questions") { [wiring] in wiring.change { $0.geminiByItself = true } }
        byName.state = wiring.settings.geminiByItself ? .off : .on
        itself.state = wiring.settings.geminiByItself ? .on : .off
        return [byName, itself, .separator(), text("Google may read and use what goes there"), text("Your sessions and projects are never sent along"), .separator(),
                Action("Change the key…") { [weak self] in self?.askKey() }, Action("Remove the key") { [wiring] in wiring.setGeminiKey(nil) }]
    }

    private func askKey() {
        let alert = NSAlert()
        alert.messageText = "Your Gemini key"
        alert.informativeText = "Create one in Google AI Studio, in a project without billing. It is kept in this Mac's Keychain."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let key = GeminiKey.tidy(field.stringValue) { return wiring.setGeminiKey(key) }
        let wrong = NSAlert()
        wrong.messageText = "That doesn't look like a key"
        wrong.informativeText = "Nothing was saved. Copy the whole key from Google AI Studio and try again."
        wrong.runModal()
    }

    /// Without a menu of its own the app would not know Command-V in the two boxes above.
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
