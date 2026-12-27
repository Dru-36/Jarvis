import Foundation
import Security

/// The owner's own key for Gemini. The Mac's Keychain keeps it; it is in no file or log of ours.
struct GeminiKey: KeyKeeper {
    private var item: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "local.jarvis.gemini", kSecAttrAccount: "key"] }

    /// Looks without opening it, so macOS asks nothing.
    var isThere: Bool {
        SecItemCopyMatching(item.merging([kSecReturnAttributes: true]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
    /// macOS may ask the owner first, after every new build. That can take as long as they like, so never on the main thread.
    func read() async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                var found: CFTypeRef?
                let status = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
                done.resume(returning: status == errSecSuccess ? (found as? Data).map { String(decoding: $0, as: UTF8.self) } : nil)
            }
        }
    }
    func save(_ key: String) -> Bool {
        remove()
        return SecItemAdd(item.merging([kSecValueData: Data(key.utf8), kSecAttrLabel: "Jarvis: Gemini key"]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
    func remove() { SecItemDelete(item as CFDictionary) }

    /// What was pasted, or nil when it can't be a key.
    static func tidy(_ raw: String) -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.range(of: #"^[A-Za-z0-9._-]{20,200}$"#, options: .regularExpression) == nil ? nil : key
    }
}
