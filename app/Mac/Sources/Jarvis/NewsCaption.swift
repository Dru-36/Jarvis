import AppKit

/// One line of news at the top of the screen. It takes no key and no click, and goes by itself.
@MainActor final class NewsCaption {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let label = NSTextField(wrappingLabelWithString: "")
    private var leaving: Task<Void, Never>?

    init() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        let back = NSVisualEffectView()
        back.material = .hudWindow
        back.state = .active
        back.appearance = NSAppearance(named: .darkAqua)
        back.wantsLayer = true
        back.layer?.cornerRadius = 16
        back.layer?.masksToBounds = true
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.maximumNumberOfLines = 3
        back.addSubview(label)
        panel.contentView = back
    }

    func show(_ text: String, for time: Duration = .seconds(8)) {
        guard let screen = NSScreen.main else { return }
        label.stringValue = text
        let size = label.sizeThatFits(NSSize(width: 480, height: 200)), around = NSSize(width: 22, height: 12)
        let frame = NSSize(width: ceil(size.width) + 2 * around.width, height: ceil(size.height) + 2 * around.height)
        let area = screen.visibleFrame
        panel.setFrame(NSRect(x: area.midX - frame.width / 2, y: area.maxY - frame.height - 12, width: frame.width, height: frame.height), display: false)
        label.frame = NSRect(x: around.width, y: around.height, width: ceil(size.width), height: ceil(size.height))
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        fade(to: 1, 0.2)
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: time)
            if Task.isCancelled { return }
            self?.fade(to: 0, 0.3)
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { self?.panel.orderOut(nil) }
        }
    }

    private func fade(to alpha: CGFloat, _ seconds: Double) {
        NSAnimationContext.runAnimationGroup {
            $0.duration = seconds
            panel.animator().alphaValue = alpha
        }
    }
}
