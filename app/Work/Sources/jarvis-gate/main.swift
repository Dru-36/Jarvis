import Foundation

// Claude Code asks this program before every step that isn't free. It passes the question on to Jarvis and his answer back.
// It decides nothing. Without a clear yes from Jarvis the answer is no.

// "jarvis-gate links <file>" is the wall around web research: it notes the links that a search returned, and lets only those be opened.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "links" { links(CommandLine.arguments[2]) }

func links(_ list: String) -> Never {
    let most = 12, perSite = 3       // pages in one step
    func lines(_ file: String) -> [String] { (try? String(contentsOfFile: file, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? [] }
    /// One write to the end, so that two at once don't lose each other's lines.
    func add(_ text: String, to path: String) -> Bool {
        let file = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o600), bytes = Array((text + "\n").utf8)
        return file >= 0 && write(file, bytes, bytes.count) == bytes.count
    }
    /// As bytes: Swift calls two spellings of one letter equal, a web site doesn't.
    func same(_ a: String, _ b: String) -> Bool { Array(a.utf8) == Array(b.utf8) }

    let call = (try? JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile())) as? [String: Any] ?? [:]
    let event = call["hook_event_name"] as? String, tool = call["tool_name"] as? String, input = call["tool_input"] as? [String: Any]
    if event == "PostToolUse", tool == "WebSearch" {
        // Only the search service's own result fields: the words of the search itself are in there too, and Claude chose those.
        let results = (call["tool_response"] as? [String: Any])?["results"] as? [Any] ?? []
        let found = results.compactMap { ($0 as? [String: Any])?["content"] as? [Any] }.joined().compactMap { ($0 as? [String: Any])?["url"] as? String }
            .filter { ($0.hasPrefix("https://") || $0.hasPrefix("http://")) && $0.utf8.count <= 2000 && !$0.contains(where: \.isWhitespace) }
        exit(found.isEmpty || add(found.joined(separator: "\n"), to: list) ? 0 : 1)
    }
    guard event == "PreToolUse" else { exit(2) }
    var why: String?
    if tool == "WebSearch" {
        // Claude Code tells every session the account's e-mail address. It has no place in a search.
        guard let words = input?["query"] as? String, words.range(of: #"\S(@|%40)\S"#, options: .regularExpression) == nil else { exit(refuse("No addresses in a search.")) }
        exit(0)
    }
    let url = input?["url"] as? String ?? "", opened = list + ".opened", site = URL(string: url)?.host()?.lowercased() ?? ""
    if !lines(list).contains(where: { same($0, url) }) { why = "Only links exactly as your search returned them can be opened." }
    else if !add(url, to: opened) { why = "That can't be opened now." }
    else {
        // Written down first and counted after, so that two at once are both counted.
        let all = lines(opened)
        if all.count(where: { same($0, url) }) > 1 { why = "You have opened that one already." }
        else if all.count(where: { URL(string: $0)?.host()?.lowercased() == site }) > perSite { why = "You have opened enough of that site." }
        else if all.count > most { why = "You have opened enough pages. Finish with what you have." }
    }
    if let why { exit(refuse(why)) }
    exit(answer(["permissionDecision": "allow", "permissionDecisionReason": "From the search"]))
}

func refuse(_ why: String) -> Int32 { answer(["permissionDecision": "deny", "permissionDecisionReason": why]) }
/// The exit code: 2 also means no.
func answer(_ decision: [String: Any]) -> Int32 {
    guard let data = try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": decision.merging(["hookEventName": "PreToolUse"]) { $1 }]) else { return 2 }
    FileHandle.standardOutput.write(data)
    return 0
}

let environment = ProcessInfo.processInfo.environment
let desk = environment["JARVIS_DESK"] ?? "", token = environment["JARVIS_TOKEN"] ?? ""
let printing = NSLock()

func send(_ id: Any, _ result: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "result": result]) else { return }
    data.append(10)
    printing.withLock { try? FileHandle.standardOutput.write(contentsOf: data) }
}

func ask(_ arguments: [String: Any]) -> [String: Any] {
    let no: [String: Any] = ["behavior": "deny", "message": "Jarvis can't be reached, so the answer is no. Stop here."]
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = Array(desk.utf8) + [0]
    guard path.count > 1, path.count <= MemoryLayout.size(ofValue: address.sun_path),
          let tool = arguments["tool_name"] as? String, let input = arguments["input"] as? [String: Any],
          var question = try? JSONSerialization.data(withJSONObject: ["token": token, "tool": tool, "input": input]) else { return no }
    question.append(10)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
    let line = socket(AF_UNIX, SOCK_STREAM, 0)
    defer { close(line) }
    var on: Int32 = 1
    setsockopt(line, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    let joined = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(line, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    guard line >= 0, joined == 0 else { return no }
    let sent = question.withUnsafeBytes { bytes -> Bool in
        var done = 0
        while done < bytes.count {
            let n = write(line, bytes.baseAddress! + done, bytes.count - done)
            if n <= 0 { if n < 0, errno == EINTR { continue }; return false }
            done += n
        }
        return true
    }
    guard sent else { return no }
    var answer = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
    while answer.last != 10 {
        let n = read(line, &buffer, buffer.count)
        if n < 0, errno == EINTR { continue }
        if n <= 0 { return no }
        answer.append(contentsOf: buffer[0..<n])
    }
    guard let reply = try? JSONSerialization.jsonObject(with: answer) as? [String: Any], let behavior = reply["behavior"] as? String else { return no }
    return behavior == "allow" && reply["updatedInput"] is [String: Any] || behavior == "deny" ? reply : no
}

while let text = readLine() {
    guard let message = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let id = message["id"] else { continue }
    let params = message["params"] as? [String: Any] ?? [:]
    switch message["method"] as? String {
    case "initialize":
        send(id, ["protocolVersion": params["protocolVersion"] ?? "2025-06-18", "capabilities": ["tools": [String: Any]()], "serverInfo": ["name": "gate", "version": "1"]])
    case "tools/list":
        send(id, ["tools": [["name": "approve", "description": "Asks the owner",
                             "inputSchema": ["type": "object", "properties": ["tool_name": ["type": "string"], "input": ["type": "object"], "tool_use_id": ["type": "string"]],
                                             "required": ["tool_name", "input"]] as [String: Any]]]])
    case "tools/call":
        nonisolated(unsafe) let arguments = params["arguments"] as? [String: Any] ?? [:], id = id
        // Beside the others: a question may wait for ten minutes.
        Thread.detachNewThread {
            let answer = (try? JSONSerialization.data(withJSONObject: ask(arguments))) ?? Data(#"{"behavior":"deny","message":"No."}"#.utf8)
            send(id, ["content": [["type": "text", "text": String(decoding: answer, as: UTF8.self)]]])
        }
    default: send(id, [:])
    }
}
