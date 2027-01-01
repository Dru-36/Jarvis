import Foundation

public enum Panel: Equatable, Sendable {
    case none, overview, session(SessionFact, ProjectFact?), approval(ApprovalRequest)
}

public struct Reply: Equatable, Sendable {
    public var say: String
    public var about: String?
    public var panel: Panel
    public var usedClaude: Bool
    public var by: String?          // the model that answered, for the display
    public var note: String?        // one small line under his words, such as the song that is on
    public var choices: [String]    // buttons for a question with two answers

    public init(say: String, about: String? = nil, panel: Panel, usedClaude: Bool, by: String? = nil, note: String? = nil, choices: [String] = []) {
        self.say = say
        self.about = about
        self.panel = panel
        self.usedClaude = usedClaude
        self.by = by
        self.note = note
        self.choices = choices
    }
}

public struct SpokenWord: Codable, Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

public struct Spoken: Equatable, Sendable {
    public var wav: Data
    public var words: [SpokenWord]
    public var seconds: Double

    public init(wav: Data, words: [SpokenWord], seconds: Double) {
        self.wav = wav
        self.words = words
        self.seconds = seconds
    }
}

public protocol Speaker: Sendable {
    func prepare() async throws
    func speak(_ text: String) async throws -> Spoken
}
