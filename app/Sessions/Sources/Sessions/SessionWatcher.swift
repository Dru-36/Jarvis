import Foundation
import JarvisCore

/// Reads the sessions again and again, and speaks up only when something changed.
public actor SessionWatcher {
    private let reader: SessionReader
    private let every: Duration

    public init(reader: SessionReader, every: Duration = .seconds(5)) {
        self.reader = reader
        self.every = every
    }

    /// The first good reading, then each one that differs. A failed reading sends nothing.
    /// Watching stops when the stream is no longer listened to.
    public func updates() -> AsyncStream<[SessionFact]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [SessionFact].self,
                                                            bufferingPolicy: .bufferingNewest(1))
        let task = Task { [reader, every] in
            var last: [SessionFact]?
            while !Task.isCancelled {
                if let facts = try? await reader.read(now: Date()), facts != last {
                    last = facts
                    continuation.yield(facts)
                }
                try? await Task.sleep(for: every)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }
}
