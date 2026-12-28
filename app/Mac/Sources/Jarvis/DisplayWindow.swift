import AppKit
import Carbon
import Ears
import JarvisCore
import WebKit

extension TalkKey: HotKey {}

/// Escape or Space, held as a hot key only between `take` and `giveBack`. Needs no permission and no keyboard focus.
@MainActor final class BorrowedKey {
    var pressed: (() -> Void)?
    private var key: TalkKey?
    private let code: UInt32
    init(_ code: Int) { self.code = UInt32(code) }

    func take() {
        guard key == nil else { return }
        let key = TalkKey()
        key.down = { [weak self] in self?.pressed?() }
        // If another app holds it for itself alone, the talk key still ends the conversation.
        if (try? key.use(KeyChoice(code: code, modifiers: 0))) != nil { self.key = key }
    }

    func giveBack() {
        key?.down = nil
        key = nil           // letting go of it unregisters it
    }
}

private final class Panel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class Web: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The see-through window that shows Cortex over everything, without ever taking the keyboard.
@MainActor final class DisplayWindow: NSObject, Display, WKNavigationDelegate, WKScriptMessageHandler {
    var onEscape: (() -> Void)?
    var onStop: (() -> Void)?
    var onClick: ((_ approve: Bool, _ id: String) -> Void)?

    private let page: URL
    private let panel: Panel
    let web: WKWebView
    private let escape = BorrowedKey(kVK_Escape), space = BorrowedKey(kVK_Space)
    private(set) var loaded = false
    private var waiting: [DisplayMessage] = []      // for a page that is still loading
    private var sessions = DisplayMessage.sessions([])
    private var small = false                       // work mode: the keyboard stays with the owner's apps
    private var catching: [CGRect] = []             // where clicks are his
    private var mouse: Timer?
    private var closing: Task<Void, Never>?
    private(set) var showing = false
    private var approval = false                    // an approval is shown: it stays until it is decided

    /// The page fades out 8 s after "idle", in under half a second.
    private static let stay = Duration.milliseconds(8600)

    private let hidden: Bool

    /// `hidden` is for tests: the page runs, but nothing is ever put on the screen and no key is taken.
    init(page: URL, hidden: Bool = false) {
        self.hidden = hidden
        self.page = page.absoluteURL.standardizedFileURL     // compared with what the page asks for
        let screen = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1470, height: 919)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.inactiveSchedulingPolicy = .none
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = Web(frame: NSRect(origin: .zero, size: screen.size), configuration: config)
        panel = Panel(contentRect: screen, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()

        config.userContentController.add(self, name: "jarvis")
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        web.allowsLinkPreview = false
        web.autoresizingMask = [.width, .height]

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.contentView = web
        escape.pressed = { [weak self] in self?.onEscape?() }
        space.pressed = { [weak self] in self?.onStop?() }
        web.loadFileURL(self.page, allowingReadAccessTo: self.page)
    }

    // MARK: Showing and hiding

    func appear() {
        closing?.cancel()
        closing = nil
        if showing, !hidden, !small { space.take() }
        guard !showing else { return }
        showing = true
        if hidden { return }
        if let screen = NSScreen.main { panel.setFrame(screen.frame, display: false) }
        clearTheDock()
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        holdKeys()
    }

    private func holdKeys() {
        guard showing, !hidden else { return }
        if small { escape.giveBack(); space.giveBack() } else { escape.take(); space.take() }
    }

    private func clearTheDock() {
        guard let screen = NSScreen.main else { return }
        run("jarvis.floor(px)", ["px": Double(screen.visibleFrame.minY - screen.frame.minY)])
    }

    func vanish() {
        guard showing else { return }
        letGo()
        run("jarvis.hide()")
        panel.alphaValue = 0.01
        // The page needs half a second to clear itself, or the old picture would flash up next time.
        close(after: .milliseconds(700))
    }

    /// From here on Escape, Space and every click belong to the owner's apps again.
    private func letGo() {
        showing = false
        approval = false
        escape.giveBack()
        space.giveBack()
        catching = []
        trackMouse()
    }

    private func close(after time: Duration) {
        closing?.cancel()
        closing = Task {
            try? await Task.sleep(for: time)
            guard !Task.isCancelled else { return }
            if showing { letGo() }
            panel.orderOut(nil)
            closing = nil
        }
    }

    /// News while nobody is talking to him: a line of text, never the sphere.
    func announce(_ text: String) {
        if !hidden { caption.show(text) }
    }
    private lazy var caption = NewsCaption()

    // MARK: Talking to the page

    func send(_ message: DisplayMessage) {
        if case .sessions = message { sessions = message }
        if case .view(let on) = message {
            small = on
            holdKeys()
            return run("jarvis.receive(message)", ["message": message.json()])      // a page still loading is told when it is ready
        }
        switch message {
        case .speaking(let reply, _, _): if case .approval = reply.panel { approval = true } else { approval = false }
        case .thinking: approval = false
        default: break
        }
        if case .idle = message, showing, approval { space.giveBack() }     // it may stay for minutes, and the owner has to type
        else if case .idle = message { if showing { close(after: Self.stay) } }
        else if showing, message != sessions { closing?.cancel(); closing = nil }

        if loaded { run("jarvis.receive(message)", ["message": message.json()]) }
        else if case .level = message { return }
        else if message != sessions { waiting = waiting.suffix(20) + [message] }
    }

    private func run(_ script: String, _ arguments: [String: Any] = [:]) {
        guard loaded else { return }
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        clearTheDock()
        send(.view(small: small))
        send(sessions)
        let messages = waiting
        waiting = []
        for message in messages { run("jarvis.receive(message)", ["message": message.json()]) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loaded = false
        catching = []
        trackMouse()
        web.loadFileURL(self.page, allowingReadAccessTo: self.page)
    }

    /// Nothing but his own page, ever.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.targetFrame?.isMainFrame == true && action.request.url?.standardizedFileURL == page && !loaded ? .allow : .cancel
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let text = message.body as? String, let event = DisplayEvent(json: text) else { return }
        switch event {
        case .stop: onStop?()
        case .shape(let rects):
            catching = showing ? rects : []
            trackMouse()
        case .click(let approve, let id): if showing { onClick?(approve, id) }
        }
    }

    // MARK: Clicks

    // A window either catches the mouse or it doesn't, so it is switched as the pointer moves.
    private func trackMouse() {
        guard !catching.isEmpty else {
            mouse?.invalidate()
            mouse = nil
            panel.ignoresMouseEvents = true
            return
        }
        guard mouse == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let at = NSEvent.mouseLocation, frame = self.panel.frame
                let point = CGPoint(x: at.x - frame.minX, y: frame.maxY - at.y)
                let his = self.catching.contains { $0.contains(point) }
                if self.panel.ignoresMouseEvents == his { self.panel.ignoresMouseEvents = !his }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        mouse = timer
    }
}
