import Foundation

// Claude Code asks this program before every step that isn't free. It passes the question on to Jarvis and his answer back.
// It decides nothing. Without a clear yes from Jarvis the answer is no.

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
