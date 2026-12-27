import Foundation
import JarvisCore

/// Reads the lines Claude prints.
struct StreamReader {
    enum End: Equatable { case done, failed, full }

    private var bytes = Data()
    private var words = Sentences()
    private(set) var end: End?

    /// Takes more output. `alive` is true when it shows Claude is working on the answer:
    /// the notices it repeats while it cannot connect do not count.
    mutating func read(_ data: Data) -> (sentences: [String], alive: Bool) {
        bytes.append(data)
        var sentences: [String] = []
        var alive = false
        while end == nil, let newline = bytes.firstIndex(of: 0x0A) {
            let line = bytes[bytes.startIndex..<newline]
            bytes = Data(bytes[(newline + 1)...])
            guard let message = try? JSONDecoder().decode(Line.self, from: line) else { continue }
            switch message.type {
            case "stream_event":
                alive = true
                if message.event?.type == "content_block_delta", let more = message.event?.delta?.text {
                    sentences += words.add(more)
                } else if message.event?.type == "content_block_stop" {
                    sentences += words.flush()
                }
            case "assistant", "user":
                alive = true
            case "result":
                if message.is_error == false {
                    sentences += words.flush()
                    if end == nil { end = words.spoken > 0 ? .done : .failed }
                } else {
                    end = .failed
                }
            default:
                break
            }
            if words.isFull { end = .full }
        }
        return (sentences, alive)
    }

    private struct Line: Decodable {
        struct Event: Decodable {
            struct Delta: Decodable { var text: String? }
            var type: String
            var delta: Delta?
        }
        var type: String
        var event: Event?
        var is_error: Bool?
    }
}
