import Foundation

public enum Panel: Equatable, Sendable {
    case none, overview, session(SessionFact, ProjectFact?), approval(ApprovalRequest)
}

public struct Reply: Equatable, Sendable {
    public var say: String
    public var about: String?
    public var panel: Panel
    public var usedClaude: Bool
    public var usedGemini: Bool

    public init(say: String, about: String? = nil, panel: Panel, usedClaude: Bool, usedGemini: Bool = false) {
        self.say = say
        self.about = about
        self.panel = panel
        self.usedClaude = usedClaude
        self.usedGemini = usedGemini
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
