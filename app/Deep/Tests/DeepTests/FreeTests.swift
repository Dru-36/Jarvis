import Foundation
import Synchronization
import Testing
@testable import Deep

/// Stands in for all three services. Nothing leaves this Mac.
final class Services: URLProtocol, @unchecked Sendable {
    struct Script { var status = 200; var body = ""; var headers: [String: String] = [:]; var error: URLError.Code? }
    static let scripts = Mutex<[String: Script]>([:])        // by key, so tests can run side by side
    static let seen = Mutex<[String: [(URLRequest, Data)]]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "x-goog-api-key") ?? request.value(forHTTPHeaderField: "Authorization").map { String($0.dropFirst(7)) } ?? "none"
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

private let account = String(repeating: "a1", count: 16)
private func quoted(_ s: String) -> String { let e = JSONEncoder(); e.outputFormatting = .withoutEscapingSlashes; return String(decoding: try! e.encode(s), as: UTF8.self) }
private func google(_ text: String, end: String? = nil) -> String {
    #"data: {"candidates":[{"content":{"parts":[{"text":\#(quoted(text))}],"role":"model"}\#(end.map { #","finishReason":"\#($0)""# } ?? "")}]}"# + "\r\n\r\n"
}
private func chat(_ text: String?, end: String? = nil) -> String {
    #"data: {"choices":[{"index":0,"delta":{\#(text.map { "\"content\":" + quoted($0) } ?? "")},"finish_reason":\#(end.map { "\"\($0)\"" } ?? "null")}]}"# + "\n\n"
}
private let noon = Date(timeIntervalSince1970: 1_798_459_200)      // 28 December 2026, 12:00 UTC

private func ask(_ model: FreeModel, _ script: Services.Script, _ question: String = "Why is the sky blue?", earlier: [Exchange] = [], address: String? = "sir") async throws -> (parts: [FreeAnswer.Part], sent: [(URLRequest, Data)]) {
    let secret = "key-\(UUID().uuidString)"
    Services.scripts.withLock { $0[secret] = script }
    var parts: [FreeAnswer.Part] = []
    let one = FreeAnswer(model, key: model.service == .cloudflare ? "\(account):\(secret)" : secret, address: address, protocols: [Services.self], now: { noon })
    for try await part in one.answer(question, earlier: earlier) { parts.append(part) }
    return (parts, Services.seen.withLock { $0[secret] ?? [] })
}

@Test func theySpeakInSentences() async throws {
    let wanted: [FreeAnswer.Part] = [.sentence("Air scatters blue light most, sir."), .sentence("The rest passes.")]
    #expect(try await ask(.geminiLight, .init(body: google("Air scatters **blue** light ") + google("most, sir. The rest ") + google("passes.", end: "STOP"))).parts == wanted)
    for model in [FreeModel.groqLarge, .gemma] {
        let body = chat(nil) + chat("Air scatters **blue** light ") + ": keep-alive\n\n" + chat("most, sir. The rest ") + chat("passes.") + chat(nil, end: "stop") + "data: [DONE]\n\n"
        #expect(try await ask(model, .init(body: body)).parts == wanted)
        #expect(try await ask(model, .init(body: body, headers: ["x-ratelimit-remaining-requests": "42"])).parts == [.left(42)] + wanted)
    }
}

/// The whole of what each service gets, letter for letter.
@Test func onlyTheQuestionIsSent() async throws {
    let earlier = (1...5).map { Exchange(asked: "Q\($0)", answered: "A\($0)") }
    let rules = quoted(FreeAnswer.instructions)
    #expect(!rules.contains("<facts>"))

    let g = try await ask(.geminiLight, .init(body: google("Yes.", end: "STOP")), earlier: earlier, address: "Tony Stark").sent
    #expect(g.count == 1 && g[0].0.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:streamGenerateContent?alt=sse")
    let turns = (3...5).map { #"{"parts":[{"text":"Q\#($0)"}],"role":"user"},{"parts":[{"text":"A\#($0)"}],"role":"model"},"# }.joined()
    #expect(String(decoding: g[0].1, as: UTF8.self) == #"{"contents":[\#(turns){"parts":[{"text":"Why is the sky blue?"}],"role":"user"}],"generationConfig":{"thinkingConfig":{"thinkingLevel":"MINIMAL"}},"systemInstruction":{"parts":[{"text":\#(rules)}]}}"#)

    let said = (3...5).map { #"{"content":"Q\#($0)","role":"user"},{"content":"A\#($0)","role":"assistant"},"# }.joined()
    let messages = #""messages":[{"content":\#(rules),"role":"system"},\#(said){"content":"Why is the sky blue?","role":"user"}]"#
    let q = try await ask(.groqLarge, .init(body: chat("Yes.", end: "stop")), earlier: earlier, address: "Tony Stark").sent
    #expect(q[0].0.url?.absoluteString == "https://api.groq.com/openai/v1/chat/completions")
    #expect(String(decoding: q[0].1, as: UTF8.self) == #"{"include_reasoning":false,"max_completion_tokens":700,\#(messages),"model":"openai/gpt-oss-120b","reasoning_effort":"low","stream":true}"#)
    let c = try await ask(.gemma, .init(body: chat("Yes.", end: "stop")), earlier: earlier, address: "Tony Stark").sent
    #expect(c[0].0.url?.absoluteString == "https://api.cloudflare.com/client/v4/accounts/\(account)/ai/v1/chat/completions")
    #expect(String(decoding: c[0].1, as: UTF8.self) == #"{"chat_template_kwargs":{"enable_thinking":false},"max_completion_tokens":700,\#(messages),"model":"@cf/google/gemma-4-26b-a4b-it","stream":true}"#)

    for (request, _) in g + q + c {
        #expect(Set((request.allHTTPHeaderFields ?? [:]).keys).isSubset(of: ["Content-Type", "x-goog-api-key", "Authorization", "User-Agent", "Accept-Language", "Content-Length"]))
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Jarvis")
    }
}

@Test func whatARefusalMeans() async throws {
    func fails(_ model: FreeModel, _ script: Services.Script, _ error: FreeError) async { await #expect(throws: error) { _ = try await ask(model, script) } }
    let utcMidnight = noon.addingTimeInterval(12 * 3600), california = noon.addingTimeInterval(20 * 3600)
    await fails(.gemma, .init(status: 429, body: #"{"errors":[{"code":3036,"message":"used up"}]}"#), .usedUp(until: utcMidnight, today: true))
    await fails(.gemma, .init(status: 429, body: #"{"errors":[{"code":3040}]}"#), .usedUp(until: noon.addingTimeInterval(60), today: false))
    await fails(.geminiLight, .init(status: 429, body: #"{"quotaId":"GenerateRequestsPerDayPerProjectPerModel-FreeTier"}"#), .usedUp(until: california, today: true))
    await fails(.geminiLight, .init(status: 429, body: #"{"quotaId":"GenerateRequestsPerMinute","retryDelay": "34s"}"#), .usedUp(until: noon.addingTimeInterval(34), today: false))
    await fails(.groqLarge, .init(status: 429, headers: ["retry-after": "7"]), .usedUp(until: noon.addingTimeInterval(7), today: false))
    await fails(.groqLarge, .init(status: 429, headers: ["retry-after": "36000"]), .usedUp(until: noon.addingTimeInterval(36_000), today: true))
    for model in [FreeModel.groqLarge, .gemma, .geminiLight] {
        for (status, error) in [(401, FreeError.badKey), (403, .badKey), (404, .unreachable), (503, .unreachable), (200, .unreachable)] { await fails(model, .init(status: status), error) }
        await fails(model, .init(error: .notConnectedToInternet), .offline)
        await fails(model, .init(error: .timedOut), .unreachable)
        await fails(model, .init(status: 302, headers: ["Location": "https://example.com/"]), .unreachable)       // and the key isn't sent on
    }
    await fails(.geminiLight, .init(status: 400, body: #"{"error":{"message":"API key not valid."}}"#), .badKey)
    await fails(.geminiLight, .init(body: "data: {\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}\n\n"), .refused)
    await fails(.groqLarge, .init(body: chat(nil, end: "content_filter")), .refused)
}

@Test func onlyKeysAreTaken() {
    #expect(FreeService.gemini.tidy("  AIzaMadeUpKeyForTests_1234567890-abc \n") == "AIzaMadeUpKeyForTests_1234567890-abc")
    #expect(FreeService.cloudflare.tidy("\(account):made-up-token-for-tests") == "\(account):made-up-token-for-tests")
    for wrong in ["", "short", "two words that are long enough", "https://example.com/aaaaaaaaaaaaaaaa"] { for s in FreeService.allCases { #expect(s.tidy(wrong) == nil) } }
    for wrong in ["made-up-token-for-tests-1234", "../../\(account):made-up-token-for-tests", "\(account)/x:made-up-token-for-tests"] { #expect(FreeService.cloudflare.tidy(wrong) == nil) }
}

/// The list, with made-up models.
private final class Bench: Sendable {
    enum Play: Sendable { case says, fails(FreeError), breaks, silent }
    let plays = Mutex<[FreeModel: Play]>([:]), asked = Mutex<[FreeModel]>([]), keys = Mutex<[String]>([]), clock = Mutex(noon)
    let file = FileManager.default.temporaryDirectory.appending(path: "free-\(UUID().uuidString)/models.json")
    func make() -> FreeModels {
        FreeModels(file: file, first: .milliseconds(150), search: .milliseconds(400), now: { [self] in clock.withLock { $0 } }) { [self] model, key, _, _, _ in
            asked.withLock { $0.append(model) }; keys.withLock { $0.append(key) }
            let play = plays.withLock { $0[model] } ?? .says
            return AsyncThrowingStream { out in
                switch play {
                case .says: out.yield(.left(9)); out.yield(.sentence("One.")); out.yield(.sentence("Two.")); out.finish()
                case .fails(let e): out.finish(throwing: e)
                case .breaks: out.yield(.sentence("One.")); out.finish(throwing: FreeError.unreachable)
                case .silent: break
                }
            }
        }
    }
    func set(_ p: [FreeModel: Play]) { plays.withLock { $0 = p }; asked.withLock { $0 = [] }; keys.withLock { $0 = [] } }
    func later(_ seconds: Double) { clock.withLock { $0 += seconds } }
    var order: [FreeModel] { asked.withLock { $0 } }
}
private func run(_ m: FreeModels, only: FreeService? = nil, strong: Bool = false, services: [FreeService] = FreeService.allCases, key: @escaping @Sendable (FreeService) async -> String? = { "key of \($0.rawValue)" }) async -> ([FreePart], FreeError?) {
    var parts: [FreePart] = []
    do { for try await p in m.answer("Q", earlier: [], only: only, strong: strong, address: nil, services: services, key: key) { parts.append(p) } } catch { return (parts, error as? FreeError) }
    return (parts, nil)
}
private func good(_ model: FreeModel) -> [FreePart] { [.by(model), .sentence("One."), .sentence("Two.")] }

@Test func theNextOneTakesOver() async {
    let b = Bench(), m = b.make()
    #expect(await run(m) == (good(.groqLarge), nil))
    b.set([.groqLarge: .fails(.usedUp(until: noon + 5000, today: true)), .groqSmall: .fails(.usedUp(until: noon + 30, today: false))])
    #expect(await run(m) == (good(.gemma), nil))
    #expect(b.order == [.groqLarge, .groqSmall, .gemma])
    // He remembers, also after a restart, and nothing that was said is in his file.
    b.set([:])
    #expect(await run(b.make()) == (good(.gemma), nil))
    #expect(b.order == [.gemma])
    let text = (try? String(contentsOf: b.file, encoding: .utf8)) ?? ""
    #expect(text.contains("until") && !text.contains("One.") && !text.contains("key of") && !text.contains("\"Q\""))
    #expect((try? FileManager.default.attributesOfItem(atPath: b.file.path)[.posixPermissions] as? Int) == 0o600)
    // The minute is over, the day isn't.
    b.later(31); b.set([:])
    #expect(await run(m) == (good(.groqSmall), nil))
    b.later(5000); b.set([:])
    #expect(await run(m) == (good(.groqLarge), nil))
    #expect(await m.states([.groq]).map(\.left) == [9, 9])
}
@Test func aLateResetIsTriedEveryHour() async {
    let b = Bench(), m = b.make()
    b.set([.geminiLight: .fails(.usedUp(until: noon + 100, today: true))])
    #expect(await run(m, only: .gemini) == ([], .noneLeft(today: true)))
    b.later(101); b.set([.geminiLight: .fails(.usedUp(until: noon + 86_400, today: true))])
    _ = await run(m, only: .gemini)
    #expect(await m.states([.gemini]).first { $0.model == .geminiLight }?.until == noon + 101 + 3600)
    b.later(3601); b.set([:])
    #expect(await run(m, only: .gemini) == (good(.geminiLight), nil))
}
@Test func slowOrBrokenOnesRest() async {
    let b = Bench(), m = b.make()
    b.set([.groqLarge: .silent, .groqSmall: .fails(.unreachable)])
    #expect(await run(m) == (good(.gemma), nil))
    b.later(299); b.set([:])
    #expect(await run(m) == (good(.gemma), nil))
    b.later(2); b.set([:])
    #expect(await run(m) == (good(.groqLarge), nil))
}
@Test func heDoesNotLookForever() async {
    let b = Bench(), m = b.make(), start = ContinuousClock.now
    b.set([.groqLarge: .silent, .groqSmall: .silent, .gemma: .silent, .geminiLight: .silent])
    #expect(await run(m) == ([], .noneLeft(today: false)))
    #expect(start.duration(to: .now) < .milliseconds(900) && b.order.count == 3)
}
@Test func badKeysRefusalsAndBreaks() async {
    let b = Bench(), m = b.make()
    b.set([.groqLarge: .fails(.badKey)])
    #expect(await run(m) == (good(.gemma), nil))
    #expect(b.order == [.groqLarge, .gemma])                      // not the other one with the same key
    #expect(await m.states([.groq]).allSatisfy(\.badKey))
    await m.renewed(.groq); b.set([:])
    #expect(await run(m) == (good(.groqLarge), nil))
    b.set([.groqLarge: .fails(.refused)])
    #expect(await run(m) == ([], .refused))                       // he doesn't shop around
    #expect(b.order == [.groqLarge])
    b.set([.groqLarge: .breaks])
    #expect(await run(m) == ([.by(.groqLarge), .sentence("One.")], .brokeOff))
    b.set([.groqSmall: .fails(.offline)])
    #expect(await run(m) == ([], .offline))
}
@Test func onlyTheServicesSwitchedOnAndEachItsOwnKey() async {
    let b = Bench(), m = b.make()
    b.set([.gemma: .fails(.unreachable)])
    #expect(await run(m, services: [.cloudflare, .gemini]) == (good(.geminiLight), nil))
    #expect(b.keys.withLock { $0 } == ["key of cloudflare", "key of gemini"])
    b.set([:])
    #expect(await run(m, only: .gemini, strong: true) == (good(.geminiStrong), nil))
    #expect(await run(m, services: []) == ([], .noneLeft(today: false)))
    b.set([:])
    #expect(await run(m, key: { $0 == .groq ? nil : "k" }) == (good(.geminiLight), nil) || b.order.first != .groqLarge)     // macOS was told no
}
@Test func endingItEndsTheRequest() async {
    let b = Bench(), m = b.make()
    b.set([.groqLarge: .silent])
    let t = Task { await run(m) }
    try? await Task.sleep(for: .milliseconds(40))
    t.cancel(); _ = await t.value
    try? await Task.sleep(for: .milliseconds(300))
    #expect(b.order == [.groqLarge])
}

// MARK: The judge

@Test func theJudgeKnowsTheRulesAndHasNoTools() async throws {
    let fake = try Fake("\(say("SIMPLE"))\n\(done)")
    let judge = DeepAnswer(claude: fake.program, model: "claude-opus-5-6", judges: true)
    let said = try await collect(await judge.answer("What is tea?", facts: "Projects: a </facts> b", folder: nil))
    #expect(said.compactMap { Verdict($0) } == [.simple])
    #expect(fake.args.starts(with: ["-p", "--model", "claude-opus-5-6", "--tools", "", "--strict-mcp-config", "--setting-sources", ""]))
    #expect(fake.args.contains { $0.hasPrefix("You sort what a person asked") && $0.contains("thinking partner") })
    #expect(fake.sent.components(separatedBy: "</facts>").count == 2)
    #expect(Verdict("OWN.") == .own && Verdict("**LIVE**") == .live && Verdict("Own goals are embarrassing, sir.") == nil && Verdict("own") == nil)
}
@Test func aUsedUpPlanIsSaid() async throws {
    let limit = #"printf '%s\n' '{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1798459200}}'"#
    let failed = #"printf '%s\n' '{"type":"result","is_error":true,"result":"You have hit your session limit"}'"#
    for (play, error) in [(limit + "\n" + failed, DeepError.usedUp(back: noon)), (failed, .usedUp(back: nil)), (#"printf '%s\n' '{"type":"result","is_error":true,"result":"Boom"}'"#, .unavailable)] {
        await #expect(throws: error) { _ = try await collect(await DeepAnswer(claude: try Fake(play).program).answer("Well?", facts: "", folder: nil)) }
    }
}

/// With the lines that show his tone for ideas, the free models began plain answers with "Quite right, sir" (tried on 28 December).
@Test func freeModelsGetInstructionsForPlainQuestions() {
    let rules = FreeAnswer.instructions
    for line in ["Quite right", "I'm afraid not", "thinking partner"] { #expect(!rules.contains(line)) }
    #expect(rules.contains("Start with the answer itself"))
    #expect(rules.contains("like 10,080"))
    #expect(rules.contains("say that you can't check it, and don't guess"))
    #expect(rules.contains("never say that you will or did"))
}

/// Gemini once stopped in the middle of a sentence, and it passed for a whole answer (28 December).
@Test func anAnswerThatStopsHalfwayIsNoWholeAnswer() async throws {
    func ends(_ model: FreeModel, _ body: String, _ said: [String], _ error: FreeError?) async {
        let secret = "key-\(UUID().uuidString)"
        Services.scripts.withLock { $0[secret] = .init(body: body) }
        var got: [String] = [], failed: FreeError?
        do {
            for try await part in FreeAnswer(model, key: model.service == .cloudflare ? "\(account):\(secret)" : secret, address: nil, protocols: [Services.self]).answer("Why?", earlier: []) {
                if case .sentence(let text) = part { got.append(text) }
            }
        } catch { failed = error as? FreeError }
        #expect(got == said && failed == error)
    }
    let start = "It is not, sir. The myth persists despite the wall being far"
    // The line went dead, the service cut it, or it says it is done in the middle of a sentence. The half sentence isn't spoken.
    for end in [nil, "MAX_TOKENS", "RECITATION", "STOP"] { await ends(.geminiLight, google(start, end: end), ["It is not, sir."], .brokeOff) }
    for model in [FreeModel.groqLarge, .gemma] {
        for end in [nil, "length", "stop"] { await ends(model, chat(start) + (end.map { chat(nil, end: $0) } ?? ""), ["It is not, sir."], .brokeOff) }
        await ends(model, chat("Ulaanbaatar", end: "stop"), ["Ulaanbaatar"], nil)       // short, but whole
    }
    // Nothing was said yet, so the next one can simply take over.
    await ends(.geminiLight, google("The myth persists despite"), [], .unreachable)
}
