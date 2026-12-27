import Foundation

/// Reads the end of a conversation file, which can be hundreds of megabytes, without reading it whole.
struct TailReader {
    struct Tail {
        var doing: String?
        var lastWords: String?
        var windows: [Int] = []   // the sizes that were read
    }

    static let sizes = [256 << 10, 1 << 20, 4 << 20]

    /// Reads a larger window only while the smaller one holds nothing Claude wrote.
    static func read(_ file: URL) -> Tail {
        var tail = Tail()
        guard let handle = try? FileHandle(forReadingFrom: file) else { return tail }
        defer { try? handle.close() }
        guard let length = try? handle.seekToEnd() else { return tail }
        for size in sizes {
            tail.windows.append(size)
            // One byte early, so a line that starts exactly at the window is not taken for a cut one.
            let start = length > UInt64(size) ? length - UInt64(size) - 1 : 0
            guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd() else { break }
            scan(data, startsMidway: start > 0, into: &tail)
            if tail.doing != nil || tail.lastWords != nil || start == 0 { break }
        }
        return tail
    }

    private static func scan(_ data: Data, startsMidway: Bool, into tail: inout Tail) {
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        lines.removeLast()                       // nothing, or a line still being written
        if startsMidway, !lines.isEmpty { lines.removeFirst() }
        let marker = Data(#""assistant""#.utf8)
        for line in lines.reversed() {
            if tail.doing != nil && tail.lastWords != nil { return }
            guard line.range(of: marker) != nil,
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  object["type"] as? String == "assistant", object["isSidechain"] as? Bool != true,
                  let message = object["message"] as? [String: Any],
                  let blocks = message["content"] as? [[String: Any]] else { continue }
            for block in blocks.reversed() {
                switch block["type"] as? String {
                case "tool_use" where tail.doing == nil:
                    if let name = block["name"] as? String {
                        tail.doing = describe(tool: name, input: block["input"] as? [String: Any] ?? [:])
                    }
                case "text" where tail.lastWords == nil:
                    let words = (block["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !words.isEmpty { tail.lastWords = String(words.prefix(600)) }
                default:
                    break
                }
            }
        }
    }

    /// The last step in a few plain words, at most 80 characters.
    static func describe(tool: String, input: [String: Any]) -> String {
        func file(_ verb: String) -> String {
            let path = input["file_path"] as? String ?? ""
            return "\(verb) \(path.isEmpty ? "a file" : (path as NSString).lastPathComponent)"
        }
        let step: String
        switch tool {
        case "Bash":
            let said = (input["description"] as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            step = said.isEmpty ? "Running a command" : said
        case "Edit", "Write": step = file("Editing")
        case "Read": step = file("Reading")
        case "Grep", "Glob": step = "Searching the code"
        case "Agent", "Task": step = "Working with a helper"
        case "WebSearch", "WebFetch": step = "Looking something up"
        default: step = "Using \(tool)"
        }
        return String(step.prefix(80))
    }
}
