import Foundation
import Synchronization
import Testing
@testable import Deep

/// Stands in for Google. Nothing leaves this Mac.
final class Google: URLProtocol, @unchecked Sendable {
    struct Script { var status = 200; var body = ""; var headers: [String: String] = [:]; var error: URLError.Code? }
    static let scripts = Mutex<[String: Script]>([:])        // by key, so tests can run side by side
    static let seen = Mutex<[String: [(URLRequest, Data)]]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "x-goog-api-key") ?? "none"
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&buffer, maxLength: 4096), n > 0 { body.append(contentsOf: buffer[0..<n]) }
        }
        let sent = (request, body)
        Self.seen.withLock { $0[key, default: []].append(sent) }
        let script = Self.scripts.withLock { $0[key] } ?? Script(status: 500)
        if let error = script.error { client?.urlProtocol(self, didFailWithError: URLError(error)); return }
        let answer = HTTPURLResponse(url: request.url!, statusCode: script.status, httpVersion: nil, headerFields: script.headers)!
        client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(script.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func words(_ text: String, end: String? = nil) -> String {
    let quoted = String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
    return #"data: {"candidates":[{"content":{"parts":[{"text":\#(quoted)}],"role":"model"}\#(end.map { #","finishReason":"\#($0)""# } ?? "")}]}"# + "\r\n\r\n"
}
private func ask(_ script: Google.Script, _ question: String = "Why is the sky blue?", earlier: [GeminiAnswer.Exchange] = [], strong: Bool = false,
                 address: String? = "sir") async throws -> (said: [String], sent: [(URLRequest, Data)]) {
    let key = "key-\(UUID().uuidString)"
    Google.scripts.withLock { $0[key] = script }
    let said = try await collect(GeminiAnswer(key: key, address: address, protocols: [Google.self]).answer(question, earlier: earlier, strong: strong))
    return (said, Google.seen.withLock { $0[key] ?? [] })
}

@Test func geminiSpeaksInSentences() async throws {
    let r = try await ask(.init(body: words("Air scatters **blue** light ") + words("most, sir. The rest ") + words("passes.", end: "STOP")))
    #expect(r.said == ["Air scatters blue light most, sir.", "The rest passes."])
    #expect(try await ask(.init(body: words(String(repeating: "This sentence is made up. ", count: 60), end: "STOP"))).said.joined(separator: " ").count <= 500)
}

/// The whole of what Google gets, letter for letter.
@Test func onlyTheQuestionIsSent() async throws {
    let earlier = (1...5).map { GeminiAnswer.Exchange(asked: "Q\($0)", answered: "A\($0)") }
    let r = try await ask(.init(body: words("Yes.", end: "STOP")), earlier: earlier, address: "Tony Stark")
    #expect(r.sent.count == 1)
    let (request, body) = r.sent[0]
    #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:streamGenerateContent?alt=sse")
    #expect(Set((request.allHTTPHeaderFields ?? [:]).keys).isSubset(of: ["Content-Type", "x-goog-api-key", "User-Agent", "Accept-Language", "Content-Length"]))
    #expect(request.value(forHTTPHeaderField: "User-Agent") == "Jarvis")
    let turns = (3...5).map { #"{"parts":[{"text":"Q\#($0)"}],"role":"user"},{"parts":[{"text":"A\#($0)"}],"role":"model"},"# }.joined()
    let rules = String(decoding: try JSONEncoder().encode(GeminiAnswer.instructions), as: UTF8.self)
    #expect(String(decoding: body, as: UTF8.self) == #"{"contents":[\#(turns){"parts":[{"text":"Why is the sky blue?"}],"role":"user"}],"generationConfig":{"thinkingConfig":{"thinkingLevel":"MINIMAL"}},"systemInstruction":{"parts":[{"text":\#(rules)}]}}"#)
    #expect(!String(decoding: body, as: UTF8.self).contains("Stark"))
    #expect(!GeminiAnswer.instructions.contains("<facts>"))
}
@Test func theStrongerOne() async throws {
    let r = try await ask(.init(body: words("Yes.", end: "STOP")), strong: true)
    #expect(r.sent[0].0.url!.path.contains("gemini-3.8-flash:") && String(decoding: r.sent[0].1, as: UTF8.self).contains(#""thinkingLevel":"LOW""#))
}

@Test(arguments: [(429, "", GeminiError.usedUp), (401, "", .badKey), (403, "", .badKey), (503, "", .unreachable), (404, "", .refused),
                  (400, #"{"error":{"message":"API key not valid."}}"#, .badKey), (400, #"{"error":{"message":"Bad field"}}"#, .refused),
                  (200, "", .refused), (200, "data: nonsense\n\n", .refused), (200, "data: {\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}\n\n", .refused)])
func geminiFailures(status: Int, body: String, error: GeminiError) async throws {
    await #expect(throws: error) { _ = try await ask(.init(status: status, body: body)) }
}
@Test func offline() async throws {
    await #expect(throws: GeminiError.unreachable) { _ = try await ask(.init(error: .notConnectedToInternet)) }
}
@Test func theKeyIsNotSentOn() async throws {
    let key = "key-detour"
    Google.scripts.withLock { $0[key] = .init(status: 302, headers: ["Location": "https://example.com/"]) }
    await #expect(throws: GeminiError.self) { _ = try await collect(GeminiAnswer(key: key, address: nil, protocols: [Google.self]).answer("Q", earlier: [], strong: false)) }
    #expect(Google.seen.withLock { $0[key]?.count } == 1)
}
