import Foundation
import JarvisCore

/// The free services, each with the owner's own key.
public enum FreeService: String, CaseIterable, Codable, Sendable {
    case groq, cloudflare, gemini
    public var name: String { switch self { case .groq: "Groq"; case .cloudflare: "Cloudflare"; case .gemini: "Gemini" } }
}

/// In the order in which they are asked: those that keep least come first.
public enum FreeModel: String, CaseIterable, Codable, Sendable {
    case groqLarge = "openai/gpt-oss-120b", groqSmall = "openai/gpt-oss-20b", gemma = "@cf/google/gemma-4-26b-a4b-it"
    case geminiLight = "gemini-3.5-flash-lite", geminiStrong = "gemini-3.8-flash"
    public var service: FreeService {
        switch self { case .groqLarge, .groqSmall: .groq; case .gemma: .cloudflare; case .geminiLight, .geminiStrong: .gemini }
    }
    static let usual: [FreeModel] = [.groqLarge, .groqSmall, .gemma, .geminiLight]
}

public enum FreeError: Error, Equatable, Sendable {
    case badKey, usedUp(until: Date, today: Bool), unreachable, offline
    case refused        // the model won't answer this question
    case brokeOff       // after it had begun
    case noneLeft(today: Bool)      // nobody on the list could answer; `today`: each because its day is used up
}

public struct Exchange: Equatable, Sendable {
    public var asked: String, answered: String
    public init(asked: String, answered: String) { self.asked = asked; self.answered = answered }
}

/// One general question to one free model. What is sent is only ever the question, fixed instructions and earlier questions
/// that went to a free model too. Nothing about sessions, projects or the owner comes near this file.
struct FreeAnswer: Sendable {
    enum Part: Equatable, Sendable { case left(Int), sentence(String) }

    /// The only addresses that Jarvis himself can reach.
    static func address(_ model: FreeModel, account: String) -> URL {
        switch model.service {
        case .groq: URL(string: "https://api.groq.com/openai/v1/chat/completions")!
        case .cloudflare: URL(string: "https://api.cloudflare.com/client/v4/accounts/\(account)/ai/v1/chat/completions")!
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model.rawValue):streamGenerateContent?alt=sse")!
        }
    }
    /// Not `Character.text`: that is for weighing the owner's ideas, and made these models agree or disagree with a plain question.
    static let instructions = "You are Jarvis, a voice assistant with a British butler's manners and a dry wit. You get plain general "
        + "questions. Start with the answer itself. A question is not a claim, so don't open by agreeing, disagreeing, praising or "
        + "correcting. Only when the question rests on a mistake, say so and give the right picture. You are heard, not read: plain "
        + "words, no markup, no jargon, at most two short sentences for a fact and at most four for an explanation. Write numbers with "
        + "digits, with a comma for thousands, like 10,080. One dry turn of phrase is welcome when it fits, about the subject and "
        + "never about the user, and never in place of a fact. Leave out what you aren't sure of, or say that you aren't sure. Don't "
        + "name a source, person or date unless you are certain. Don't end with a question or an offer. You can't look anything up. When an answer depends on news, prices, scores, weather or "
        + "anything else that changes, say that you can't check it, and don't guess. You can't carry out work, so never say that you will or did."

    /// What the owner pasted, or nil when it can't be a key. Cloudflare needs the account's number too: "number:token".
    static func tidy(_ raw: String, _ service: FreeService) -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let form = service == .cloudflare ? #"^[0-9a-f]{32}:[A-Za-z0-9._-]{20,200}$"# : #"^[A-Za-z0-9._-]{20,200}$"#
        return key.range(of: form, options: .regularExpression) == nil ? nil : key
    }

    let model: FreeModel
    private let key: String, account: String
    private let polite: String
    private let now: @Sendable () -> Date
    private let session: URLSession

    /// Of the form of address only "sir" and "ma'am" are sent. A name stays here.
    init(_ model: FreeModel, key: String, address: String?, protocols: [AnyClass]? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.model = model
        self.now = now
        let halves = key.split(separator: ":", maxSplits: 1).map(String.init)
        (account, self.key) = model.service == .cloudflare && halves.count == 2 ? (halves[0], halves[1]) : ("", key)
        polite = ["sir", "ma'am"].contains(address) ? " Address the user as \(address!)." : ""
        let settings = URLSessionConfiguration.ephemeral        // nothing is kept on disk
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.waitsForConnectivity = false
        settings.timeoutIntervalForRequest = 12
        settings.timeoutIntervalForResource = 40
        if let protocols { settings.protocolClasses = protocols }
        session = URLSession(configuration: settings, delegate: NoDetours(), delegateQueue: nil)
    }

    /// Finished, cleaned sentences, as they come. Ending the stream ends the request.
    func answer(_ question: String, earlier: [Exchange]) -> AsyncThrowingStream<Part, Error> {
        let (stream, out) = AsyncThrowingStream<Part, Error>.makeStream()
        let task = Task {
            defer { session.finishTasksAndInvalidate() }
            do {
                try await run(request(question, earlier: earlier), out)
                out.finish()
            } catch let error as FreeError {
                out.finish(throwing: error)
            } catch let error as URLError where [.notConnectedToInternet, .dataNotAllowed].contains(error.code) {
                out.finish(throwing: FreeError.offline)
            } catch {
                out.finish(throwing: FreeError.unreachable)
            }
        }
        out.onTermination = { _ in task.cancel() }
        return stream
    }

    func request(_ question: String, earlier: [Exchange]) throws -> URLRequest {
        let turns = earlier.suffix(3).filter { !$0.answered.isEmpty }.flatMap { [("user", $0.asked), ("model", $0.answered)] } + [("user", question)]
        var request = URLRequest(url: Self.address(model, account: account))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The key is never in the address, where it could end up in a log.
        if model.service == .gemini { request.setValue(key, forHTTPHeaderField: "x-goog-api-key") } else { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.setValue("Jarvis", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let rules = Self.instructions + polite
        if model.service == .gemini {
            request.httpBody = try encoder.encode(Google(systemInstruction: .init(role: nil, parts: [.init(text: rules)]), contents: turns.map { .init(role: $0.0, parts: [.init(text: $0.1)]) },
                                                         generationConfig: .init(thinkingConfig: .init(thinkingLevel: model == .geminiLight ? "MINIMAL" : "LOW"))))
        } else {
            var body = Chat(model: model.rawValue, messages: [.init(role: "system", content: rules)] + turns.map { .init(role: $0.0 == "model" ? "assistant" : "user", content: $0.1) })
            if model.service == .groq { (body.reasoning_effort, body.include_reasoning) = ("low", false) } else { body.chat_template_kwargs = ["enable_thinking": false] }
            request.httpBody = try encoder.encode(body)
        }
        return request
    }

    private func run(_ request: URLRequest, _ out: AsyncThrowingStream<Part, Error>.Continuation) async throws {
        let (bytes, response) = try await session.bytes(for: request)
        guard let answer = response as? HTTPURLResponse else { throw FreeError.unreachable }
        guard answer.statusCode == 200 else {
            var text = ""
            for try await line in bytes.lines { text += line; if text.count > 4000 { break } }
            throw problem(answer, text)
        }
        if let left = answer.value(forHTTPHeaderField: "x-ratelimit-remaining-requests").flatMap({ Int($0) }) { out.yield(.left(left)) }
        var words = Sentences(), whole = false        // whole: the service says that it finished by itself
        for try await line in bytes.lines where line.hasPrefix("data:") {
            let data = Data(line.dropFirst(5).utf8)
            var ended = false
            if model.service == .gemini {
                guard let part = try? JSONDecoder().decode(GooglePart.self, from: data) else { continue }
                if part.promptFeedback?.blockReason != nil { throw FreeError.refused }
                let candidate = part.candidates?.first
                for piece in candidate?.content?.parts ?? [] where piece.thought != true { for s in words.add(piece.text ?? "") { out.yield(.sentence(s)) } }
                ended = candidate?.finishReason != nil
                whole = candidate?.finishReason == "STOP"
                if ["SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST"].contains(candidate?.finishReason), words.spoken == 0 { throw FreeError.refused }
            } else {
                guard let choice = try? JSONDecoder().decode(ChatPart.self, from: data).choices?.first else { continue }
                for s in words.add(choice.delta?.content ?? "") { out.yield(.sentence(s)) }
                ended = choice.finish_reason != nil
                whole = choice.finish_reason == "stop"
                if choice.finish_reason == "content_filter", words.spoken == 0 { throw FreeError.refused }
            }
            if words.isFull || ended { break }
        }
        // Half a sentence isn't passed on, and never passes for a whole answer.
        if !words.isFull, !whole || words.isOpen { throw words.spoken == 0 ? FreeError.unreachable : .brokeOff }
        for sentence in words.flush() { out.yield(.sentence(sentence)) }
        if words.spoken == 0 { throw FreeError.unreachable }
    }

    /// What a refusal of the service means, and for how long.
    func problem(_ answer: HTTPURLResponse, _ text: String) -> FreeError {
        switch answer.statusCode {
        case 429:
            func soon(_ seconds: Double?) -> FreeError { .usedUp(until: now().addingTimeInterval(min(max(seconds ?? 60, 1), 86_400)), today: (seconds ?? 0) > 900) }
            switch model.service {
            case .groq: return soon(answer.value(forHTTPHeaderField: "retry-after").flatMap { Double($0) })
            case .cloudflare: return text.contains("3036") ? .usedUp(until: Self.midnight(after: now(), in: "UTC"), today: true) : soon(nil)
            case .gemini:
                if text.contains("PerDay") { return .usedUp(until: Self.midnight(after: now(), in: "America/Los_Angeles"), today: true) }
                let wait = text.range(of: #"(?<="retryDelay": ?")[0-9]+"#, options: .regularExpression).flatMap { Double(text[$0]) }
                return soon(wait)
            }
        case 401, 403: return .badKey
        case 400 where text.localizedCaseInsensitiveContains("api key") || text.contains("API_KEY"): return .badKey     // Google's way of saying it
        default: return .unreachable        // also when a model is no longer offered: the next one may do
        }
    }
    static func midnight(after date: Date, in zone: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar.nextDate(after: date, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime)!
    }

    private struct Chat: Encodable {
        struct Message: Encodable { var role: String; var content: String }
        var model: String, messages: [Message], stream = true, max_completion_tokens = 700
        var reasoning_effort: String?, include_reasoning: Bool?, chat_template_kwargs: [String: Bool]?
    }
    private struct ChatPart: Decodable {
        struct Choice: Decodable { struct Delta: Decodable { var content: String? }; var delta: Delta?; var finish_reason: String? }
        var choices: [Choice]?
    }
    private struct Google: Encodable {
        struct Content: Encodable { var role: String?; var parts: [Text] }
        struct Text: Encodable { var text: String }
        struct Config: Encodable { struct Thinking: Encodable { var thinkingLevel: String }; var thinkingConfig: Thinking }
        var systemInstruction: Content
        var contents: [Content]
        var generationConfig: Config
    }
    private struct GooglePart: Decodable {
        struct Candidate: Decodable {
            struct Content: Decodable { struct Piece: Decodable { var text: String?; var thought: Bool? }; var parts: [Piece]? }
            var content: Content?
            var finishReason: String?
        }
        struct Feedback: Decodable { var blockReason: String? }
        var candidates: [Candidate]?
        var promptFeedback: Feedback?
    }
}

/// The key goes to one address. Nobody can send it on to another.
private final class NoDetours: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
}
