import Foundation
import JarvisCore

/// Reads the lines Claude prints.
struct StreamReader {
    enum End: Equatable { case done, failed, full }

    private var bytes = Data()
    private var words = Sentences()
    private(set) var end: End?
    private(set) var usedUp = false        // the owner's Claude plan has nothing left
    private(set) var back: Date?           // and when it has again, if Claude says so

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
            case "rate_limit_event":
                if message.rate_limit_info?.status == "rejected" {
                    usedUp = true
                    back = message.rate_limit_info?.resetsAt.map { Date(timeIntervalSince1970: $0) }
                }
            case "assistant", "user":
                alive = true
            case "result":
                if message.is_error == false {
                    sentences += words.flush()
                    if end == nil { end = words.spoken > 0 ? .done : .failed }
                } else {
                    end = .failed
                    if message.result?.range(of: #"(hit|reached) your .*limit|limit reached"#, options: [.regularExpression, .caseInsensitive]) != nil { usedUp = true }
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
        struct Limit: Decodable { var status: String?; var resetsAt: Double? }
        var is_error: Bool?
        var result: String?
        var rate_limit_info: Limit?
    }
}
