import Carbon

public struct KeyChoice: Codable, Equatable, Sendable {
    public var code: UInt32        // a virtual key code, as in kVK_ANSI_J
    public var modifiers: UInt32   // Carbon flags: controlKey, optionKey, cmdKey, shiftKey

    public init(code: UInt32, modifiers: UInt32) {
        self.code = code
        self.modifiers = modifiers
    }

    /// Control + Option + J
    public static let standard = KeyChoice(code: UInt32(kVK_ANSI_J), modifiers: UInt32(controlKey | optionKey))
}

public enum TalkKeyError: Error, Sendable { case taken, failed(OSStatus) }

/// The talk key, heard from any app. Needs no permission. Events arrive through the app's run loop.
@MainActor public final class TalkKey {
    public var down: (() -> Void)?
    public var up: (() -> Void)?

    private static var lastID: UInt32 = 0
    private static let signature: OSType = 0x4A52_5653   // "JRVS"

    private var handler: EventHandlerRef?
    private var registered: EventHotKeyRef?
    private var choice: KeyChoice?
    private var held = false
    private(set) var id: UInt32 = 0

    public init() {}

    /// Switches to this key. If it can't be had, throws and leaves the old key working.
    /// Only a key that another program holds for itself alone is reported as taken:
    /// macOS lets an ordinary registration be shared without telling either side.
    public func use(_ k: KeyChoice) throws {
        if k == choice { return }
        try listenForEvents()
        Self.lastID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(k.code, k.modifiers, EventHotKeyID(signature: Self.signature, id: Self.lastID),
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else {
            throw status == OSStatus(eventHotKeyExistsErr) ? TalkKeyError.taken : TalkKeyError.failed(status)
        }
        // Changing the key while it is held must not leave the microphone open.
        release()
        if let registered { UnregisterEventHotKey(registered) }
        registered = ref
        choice = k
        id = Self.lastID
    }

    private func listenForEvents() throws {
        guard handler == nil else { return }
        let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let callback: EventHandlerUPP = { _, event, context in
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, let context else { return OSStatus(eventNotHandledErr) }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let pointer = UInt(bitPattern: context)
            // Carbon delivers these on the main thread.
            let mine = MainActor.assumeIsolated {
                Unmanaged<TalkKey>.fromOpaque(UnsafeRawPointer(bitPattern: pointer)!).takeUnretainedValue()
                    .happened(key, pressed: pressed)
            }
            return mine ? noErr : OSStatus(eventNotHandledErr)
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), callback, kinds.count, kinds,
                                         Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { throw TalkKeyError.failed(status) }
    }

    private func happened(_ key: EventHotKeyID, pressed: Bool) -> Bool {
        guard key.signature == Self.signature, key.id == id else { return false }
        if !pressed { release() }
        else if !held {
            held = true
            down?()
        }
        return true
    }

    private func release() {
        guard held else { return }
        held = false
        up?()
    }

    isolated deinit {
        if let registered { UnregisterEventHotKey(registered) }
        if let handler { RemoveEventHandler(handler) }
    }
}
