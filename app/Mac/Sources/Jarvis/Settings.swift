import Carbon
import Ears
import Foundation

/// The only things Jarvis ever saves.
struct Settings: Codable, Equatable {
    var muted = false
    var voice = "bm_george"
    var key = KeyChoice.standard
    var address: String? = "sir"
    var wake = true             // listens for "Hey Jarvis" while he waits
    var loginSet = false        // he has added himself to the login items once; from then on it is the owner's choice

    var news = true             // speaks up when a session finishes, fails or needs the owner

    /// Who decides which model a question deserves, after the plain rules.
    enum Judge: String, Codable, CaseIterable {
        case opus, sonnet, rules
        var name: String { switch self { case .opus: "Claude Opus"; case .sonnet: "Claude Sonnet"; case .rules: "" } }
    }
    var judge = Judge.opus
    var freeOff: [String] = []  // free services that have a key and still get nothing by themselves

    init(muted: Bool = false) { self.muted = muted }

    /// A form of address goes into what Claude is told, so it is only ever a short plain name. Nil when nothing is left.
    static func tidy(_ raw: String) -> String? {
        let kept = raw.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) || "'’-.".unicodeScalars.contains($0)
        }
        let name = String(String.UnicodeScalarView(kept)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let short = name.prefix(30).trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? nil : short
    }

    enum CodingKeys: CodingKey { case muted, voice, key, address, wake, loginSet, news, judge, freeOff }
    // Written out even when empty, so "nothing" is not mistaken for "never chosen".
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(muted, forKey: .muted)
        try c.encode(voice, forKey: .voice)
        try c.encode(key, forKey: .key)
        try c.encode(address, forKey: .address)
        try c.encode(wake, forKey: .wake)
        try c.encode(loginSet, forKey: .loginSet)
        try c.encode(news, forKey: .news)
        try c.encode(judge, forKey: .judge)
        try c.encode(freeOff, forKey: .freeOff)
    }
    // Settings saved by an older Jarvis lack the newer fields.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? muted
        voice = try c.decodeIfPresent(String.self, forKey: .voice) ?? voice
        key = try c.decodeIfPresent(KeyChoice.self, forKey: .key) ?? key
        if c.contains(.address) { address = try c.decodeIfPresent(String.self, forKey: .address) }
        wake = try c.decodeIfPresent(Bool.self, forKey: .wake) ?? wake
        loginSet = try c.decodeIfPresent(Bool.self, forKey: .loginSet) ?? loginSet
        news = try c.decodeIfPresent(Bool.self, forKey: .news) ?? news
        judge = (try? c.decodeIfPresent(Judge.self, forKey: .judge)) ?? judge
        freeOff = try c.decodeIfPresent([String].self, forKey: .freeOff) ?? freeOff
    }
}

@MainActor protocol SettingsStore: AnyObject {
    func load() -> Settings
    func save(_ settings: Settings)
}

@MainActor final class SavedSettings: SettingsStore {
    func load() -> Settings {
        guard let data = UserDefaults.standard.data(forKey: "settings"),
              var settings = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        settings.address = settings.address.flatMap(Settings.tidy)
        if !TalkKeys.all.contains(settings.key) { settings.key = .standard }
        return settings
    }
    func save(_ settings: Settings) {
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "settings") }
    }
}

/// The keys the menu offers.
enum TalkKeys {
    private static let named: [(code: Int, modifiers: Int, name: String)] = [
        (kVK_ANSI_J, controlKey | optionKey, "Control + Option + J"),
        (kVK_Space, controlKey | optionKey, "Control + Option + Space"),
        (kVK_ANSI_K, controlKey | optionKey, "Control + Option + K"),
        (kVK_ANSI_J, controlKey | optionKey | cmdKey, "Control + Option + Command + J"),
        (kVK_F5, controlKey, "Control + F5"),
        (kVK_F13, 0, "F13"),
    ]
    static let all = named.map { KeyChoice(code: UInt32($0.code), modifiers: UInt32($0.modifiers)) }
    static func name(_ key: KeyChoice) -> String {
        all.firstIndex(of: key).map { named[$0].name } ?? "The talk key"
    }
}

struct Voices: Equatable {
    var id: String
    var name: String

    static let all = [Voices(id: "bm_george", name: "George"), Voices(id: "bm_fable", name: "Fable"),
                      Voices(id: "bm_lewis", name: "Lewis"), Voices(id: "bm_daniel", name: "Daniel")]

    /// The voices that our own list names and whose file is there.
    static func offered(files: URL, list: URL) -> [Voices] {
        struct List: Decodable { struct Entry: Decodable { var path: String }; var files: [Entry] }
        guard let data = try? Data(contentsOf: list), let known = try? JSONDecoder().decode(List.self, from: data) else { return [] }
        return all.filter { voice in
            known.files.contains {
                $0.path.hasSuffix("/voices/\(voice.id).bin")
                    && FileManager.default.fileExists(atPath: files.appending(path: $0.path).path)
            }
        }
    }
}
