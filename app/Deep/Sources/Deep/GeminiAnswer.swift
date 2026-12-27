import Foundation
import JarvisCore

public enum GeminiError: Error, Equatable, Sendable { case badKey, usedUp, unreachable, refused }

/// General questions, answered by Google's free service. What is sent may be read there, so it is only ever the question,
/// fixed instructions and earlier questions that went there too. Nothing about sessions, projects or the owner comes near this file.
public struct GeminiAnswer: Sendable {
    public struct Exchange: Equatable, Sendable {
        public var asked: String, answered: String
        public init(asked: String, answered: String) { self.asked = asked; self.answered = answered }
    }

    static let host = "generativelanguage.googleapis.com"
    static let light = "gemini-3.5-flash-lite", strong = "gemini-3.8-flash"
    static let instructions = Character.text + " You can't look anything up. When an answer depends on news, prices, scores, weather or "
        + "anything else that changes, say that you can't check it, and don't guess. You can't carry out work, so never say that you will or did."

    private let key: String
    private let polite: String
    private let session: URLSession

    /// Of the form of address only "sir" and "ma'am" are sent. A name stays here.
    public init(key: String, address: String?) { self.init(key: key, address: address, protocols: nil) }

    init(key: String, address: String?, protocols: [AnyClass]?) {
        self.key = key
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
    public func answer(_ question: String, earlier: [Exchange], strong: Bool) -> AsyncThrowingStream<String, Error> {
        let (stream, out) = AsyncThrowingStream<String, Error>.makeStream()
        let task = Task {
            defer { session.finishTasksAndInvalidate() }
            do {
                try await run(request(question, earlier: earlier, model: strong ? Self.strong : Self.light), out)
                out.finish()
            } catch let error as GeminiError {
                out.finish(throwing: error)
            } catch {
                out.finish(throwing: GeminiError.unreachable)
            }
        }
        out.onTermination = { _ in task.cancel() }
        return stream
    }

    func request(_ question: String, earlier: [Exchange], model: String) throws -> URLRequest {
        var turns: [Body.Content] = []
        for e in earlier.suffix(3) where !e.answered.isEmpty {
            turns += [Body.Content(role: "user", parts: [.init(text: e.asked)]), Body.Content(role: "model", parts: [.init(text: e.answered)])]
        }
        turns.append(Body.Content(role: "user", parts: [.init(text: question)]))
        var request = URLRequest(url: URL(string: "https://\(Self.host)/v1beta/models/\(model):streamGenerateContent?alt=sse")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")     // not in the address, where it could end up in a log
        request.setValue("Jarvis", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        request.httpBody = try encoder.encode(Body(
            systemInstruction: .init(role: nil, parts: [.init(text: Self.instructions + polite)]), contents: turns,
            generationConfig: .init(thinkingConfig: .init(thinkingLevel: model == Self.light ? "MINIMAL" : "LOW"))))
        return request
    }

    private func run(_ request: URLRequest, _ out: AsyncThrowingStream<String, Error>.Continuation) async throws {
        let (bytes, response) = try await session.bytes(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            if code == 429 { throw GeminiError.usedUp }
            if code == 401 || code == 403 { throw GeminiError.badKey }
            if code == 400 {        // a wrong key is reported this way too
                var text = ""
                for try await line in bytes.lines { text += line; if text.count > 4000 { break } }
                throw text.localizedCaseInsensitiveContains("api key") || text.contains("API_KEY") ? GeminiError.badKey : .refused
            }
            throw code >= 500 ? GeminiError.unreachable : .refused
        }
        var words = Sentences()
        for try await line in bytes.lines where line.hasPrefix("data:") {
            guard let part = try? JSONDecoder().decode(Part.self, from: Data(line.dropFirst(5).utf8)) else { continue }
            if part.promptFeedback?.blockReason != nil { throw GeminiError.refused }
            let candidate = part.candidates?.first
            for piece in candidate?.content?.parts ?? [] where piece.thought != true {
                for sentence in words.add(piece.text ?? "") { out.yield(sentence) }
            }
            if words.isFull || candidate?.finishReason != nil { break }
        }
        for sentence in words.flush() { out.yield(sentence) }
        if words.spoken == 0 { throw GeminiError.refused }
    }

    private struct Body: Encodable {
        struct Content: Encodable { var role: String?; var parts: [Text] }
        struct Text: Encodable { var text: String }
        struct Config: Encodable { struct Thinking: Encodable { var thinkingLevel: String }; var thinkingConfig: Thinking }
        var systemInstruction: Content
        var contents: [Content]
        var generationConfig: Config
    }
    private struct Part: Decodable {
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
