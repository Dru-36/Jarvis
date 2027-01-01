import CoreGraphics
import Foundation
import Testing
import JarvisCore

private func same(_ message: DisplayMessage, _ expected: String) throws {
    let got = try JSONSerialization.jsonObject(with: Data(message.json().utf8)) as? NSDictionary
    let want = try JSONSerialization.jsonObject(with: Data(expected.utf8)) as? NSDictionary
    #expect(got != nil && got == want, "\(message.json())")
}

private let session = SessionFact(id: "s1", folder: "/tmp/ledger-api", project: "ledger-api", title: "Retries",
                                  state: .working, since: Date(timeIntervalSince1970: 1_798_200_000), doing: "Running tests")

@Test func sessionsShape() throws {
    try same(.sessions([session]), #"{"type":"sessions","list":[{"id":"s1","project":"ledger-api","title":"Retries","state":"working","since":1798200000000,"doing":"Running tests"}]}"#)
}
@Test func listeningShape() throws { try same(.listening, #"{"type":"listening"}"#) }
@Test func levelShape() throws { try same(.level(0.42), #"{"type":"level","value":0.42}"#) }
@Test func heardShape() throws { try same(.heard("what's happening in"), #"{"type":"heard","text":"what's happening in"}"#) }
@Test func whoAnswersShape() throws { try same(.thinking(claude: false, by: "Groq"), #"{"type":"thinking","claude":false,"by":"Groq"}"#) }
@Test func whatHeDoesShape() throws { try same(.thinking(claude: false, doing: "Finding it"), #"{"type":"thinking","claude":false,"doing":"Finding it"}"#) }
@Test func noteAndChoicesShape() throws {
    try same(.speaking(Reply(say: "Which?", panel: .none, usedClaude: false, note: "A, B", choices: ["A", "B"]), Spoken(wav: Data(), words: [], seconds: 0), loudness: []),
             #"{"type":"speaking","text":"Which?","words":[],"loudness":[],"claude":false,"panel":{"kind":"none"},"note":"A, B","choices":["A","B"]}"#)
}
@Test func thinkingShape() throws { try same(.thinking(claude: true), #"{"type":"thinking","claude":true}"#) }
@Test func speakingShape() throws {
    let project = ProjectFact(folder: "/tmp/ledger-api", name: "ledger-api", branch: "main",
                              changes: [FileChange(path: "a.py", added: 2, removed: 1, isNew: false)], recent: ["Fix"])
    let reply = Reply(say: "Two are working.", about: "s1", panel: .session(session, project), usedClaude: false)
    let spoken = Spoken(wav: Data(), words: [SpokenWord(text: "Two", start: 0.12, end: 0.31)], seconds: 1)
    try same(.speaking(reply, spoken, loudness: [0, 0.2]), #"""
    {"type":"speaking","text":"Two are working.","words":[{"text":"Two","start":0.12,"end":0.31}],"loudness":[0,0.2],"about":"s1","claude":false,
     "panel":{"kind":"session",
      "session":{"id":"s1","folder":"/tmp/ledger-api","project":"ledger-api","title":"Retries","state":"working","since":1798200000000,"doing":"Running tests"},
      "project":{"folder":"/tmp/ledger-api","name":"ledger-api","branch":"main","recent":["Fix"],"changes":[{"path":"a.py","added":2,"removed":1,"isNew":false}]}}}
    """#)
}
@Test func otherPanelShapes() throws {
    let approval = ApprovalRequest(id: "a1", folder: "/tmp/x", project: "x", tool: "Bash", exact: "rm a",
                                   risk: .high(say: "delete"), asked: Date(timeIntervalSince1970: 1))
    let spoken = Spoken(wav: Data(), words: [], seconds: 0)
    for (panel, json) in [
        (Panel.none, #"{"kind":"none"}"#),
        (.overview, #"{"kind":"overview"}"#),
        (.approval(approval), #"{"kind":"approval","approval":{"id":"a1","folder":"/tmp/x","project":"x","tool":"Bash","exact":"rm a","asked":1000,"risk":{"level":"high","say":"delete"}}}"#),
    ] {
        try same(.speaking(Reply(say: "Yes.", panel: panel, usedClaude: true), spoken, loudness: []),
                 #"{"type":"speaking","text":"Yes.","words":[],"loudness":[],"claude":true,"panel":\#(json)}"#)
    }
}
@Test func newsShape() throws { try same(.news("Trip planner has finished."), #"{"type":"news","text":"Trip planner has finished."}"#) }
@Test func idleShape() throws { try same(.idle, #"{"type":"idle"}"#) }
@Test func titlesSurviveQuotesAndEmoji() throws {
    let title = #"He said "go" 🚀 </script>"#
    var s = session
    s.title = title
    let json = DisplayMessage.sessions([s]).json()
    let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
    #expect((parsed?["list"] as? [[String: Any]])?.first?["title"] as? String == title)
    #expect(!json.contains("</script>"))
}
@Test func pageEventsAreRead() {
    #expect(DisplayEvent(json: #"{"type":"stop"}"#) == .stop)
    #expect(DisplayEvent(json: #"{"type":"click","approve":true,"id":"a1"}"#) == .click(approve: true, id: "a1"))
    #expect(DisplayEvent(json: #"{"type":"shape","rects":[[1,2,3,4]]}"#) == .shape([CGRect(x: 1, y: 2, width: 3, height: 4)]))
    for bad in ["", "{}", #"{"type":"click","approve":1,"id":"a1"}"#, #"{"type":"click","id":"a1"}"#, #"{"type":"shape","rects":[[1,2]]}"#] {
        #expect(DisplayEvent(json: bad) == nil)
    }
}

@Test func viewShape() throws { try same(.view(small: true), #"{"type":"view","small":true}"#) }
