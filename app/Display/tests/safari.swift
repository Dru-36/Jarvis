// Runs the built page in Safari's engine, the one the app uses, in a window that is never on any screen.
// swiftc safari.swift -o safari && ./safari display.html steps.json out-folder
// steps.json: [{"js": "...", "wait": 1.5, "shot": "name"}]. The value of each js is printed.
import AppKit
import WebKit

final class Page: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var events: [String] = [], errors: [String] = [], loaded = false
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        if m.name == "jarvis" { events.append(m.body as? String ?? "") } else { errors.append("\(m.body)") }
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { loaded = true }
}

struct Step: Decodable { var js: String?; var wait: Double?; var shot: String? }

func spin(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

let args = CommandLine.arguments
let steps = try JSONDecoder().decode([Step].self, from: Data(contentsOf: URL(filePath: args[2])))
NSApplication.shared.setActivationPolicy(.prohibited)

let page = Page()
let config = WKWebViewConfiguration()
config.websiteDataStore = .nonPersistent()
config.preferences.inactiveSchedulingPolicy = .none
config.userContentController.add(page, name: "jarvis")
config.userContentController.add(page, name: "errors")
config.userContentController.addUserScript(WKUserScript(source: """
    const tell = t => window.webkit.messageHandlers.errors.postMessage(String(t));
    addEventListener('error', e => tell(e.message));
    addEventListener('unhandledrejection', e => tell(e.reason));
    addEventListener('securitypolicyviolation', e => tell('blocked ' + e.violatedDirective));
    for (const k of ['error', 'warn']) console[k] = (...a) => tell(a.join(' '));
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true))

let frame = NSRect(x: 0, y: 0, width: 1470, height: 919)
let web = WKWebView(frame: frame, configuration: config)
web.setValue(false, forKey: "drawsBackground")
// Nobody can see this window, so WebKit would call the page hidden and never run its animation loop.
// For this test only: tell it not to look. The app's window is on screen, so it needs none of this.
if web.responds(to: NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")) { web.setValue(false, forKey: "windowOcclusionDetectionEnabled") }
web.navigationDelegate = page
// Far outside every screen, and fully transparent as well.
let window = NSWindow(contentRect: frame.offsetBy(dx: -30000, dy: -30000), styleMask: .borderless, backing: .buffered, defer: false)
window.alphaValue = 0
window.ignoresMouseEvents = true
window.contentView = web
window.orderFrontRegardless()

let file = URL(filePath: args[1])
web.loadFileURL(file, allowingReadAccessTo: file)
for _ in 0..<100 where !page.loaded { spin(0.1) }

func evaluate(_ js: String) -> String {
    var out: String?
    web.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { result in
        switch result {
        case .success(let value): out = "\(value)"
        case .failure(let error): page.errors.append("\(error)"); out = "error"
        }
    }
    for _ in 0..<300 where out == nil { spin(0.05) }
    return out ?? "no answer"
}

// The picture is laid on black, the way the see-through window looks over a dark screen.
func snapshot(_ name: String) {
    var done = false
    web.takeSnapshot(with: nil) { image, _ in
        defer { done = true }
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { page.errors.append("no picture for \(name)"); return }
        let all = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(all); ctx.draw(cg, in: all)
        let data = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.9])!
        try? data.write(to: URL(filePath: args[3]).appending(path: name + ".jpg"))
    }
    for _ in 0..<200 where !done { spin(0.05) }
}

for step in steps {
    if let js = step.js { print("value \(evaluate(js))") }
    if let wait = step.wait { spin(wait) }
    if let shot = step.shot { snapshot(shot) }
}
print("events \(page.events.count)")
for e in page.errors { print("error \(e)") }
window.orderOut(nil)
exit(page.errors.isEmpty ? 0 : 1)
