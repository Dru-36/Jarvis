import Foundation
import FoundationModels

/// Apple's small model on this Mac. Nothing leaves the Mac, but it gets facts wrong more often, so it is the last one asked.
public struct LocalAnswer: Sendable {
    public init() {}
    public var isThere: Bool { SystemLanguageModel.default.isAvailable }

    public func answer(_ question: String, address: String?) -> AsyncThrowingStream<String, Error> {
        let (stream, out) = AsyncThrowingStream<String, Error>.makeStream()
        let task = Task {
            let session = LanguageModelSession(instructions: "You are a helpful assistant that is heard, not read. Answer in at most three short, plain sentences. "
                + "Say so when you aren't sure or can't know." + (address.map { " Address the user as \($0)." } ?? ""))
            var words = Sentences(), seen = ""
            do {
                for try await part in session.streamResponse(to: question) {
                    guard part.content.hasPrefix(seen) else { continue }
                    let more = String(part.content.dropFirst(seen.count))
                    seen = part.content
                    for sentence in words.add(more) { out.yield(sentence) }
                    if words.isFull { break }
                }
                for sentence in words.flush() { out.yield(sentence) }
                out.finish(throwing: words.spoken == 0 ? DeepError.unavailable : nil)
            } catch { out.finish(throwing: DeepError.unavailable) }
        }
        out.onTermination = { _ in task.cancel() }
        return stream
    }
}
