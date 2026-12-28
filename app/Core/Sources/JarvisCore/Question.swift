import Foundation

public enum Question: Equatable, Sendable {
    case overview, needsMe
    case status(session: String), changes(session: String)      // SessionFact.id
    case ask(String, session: String?)                          // needs Claude
    case work(String, session: String?)                         // wants something done
    case approve, refuse, stop
    case clock(Clock)
    case workMode(Bool)                                         // the slim strip, or the whole view again
}

public enum Clock: Equatable, Sendable { case time, date, both, day(Int) }      // .day(1): tomorrow

public enum Risk: Codable, Equatable, Sendable { case normal, high(say: String) }   // .high(say: "delete")

public struct ApprovalRequest: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var folder: String
    public var project: String
    public var tool: String          // "Bash", "Edit", "Task"
    public var exact: String         // the full command, or the file and the change
    public var claim: String?        // how Claude describes it, always shown as Claude's own words
    public var risk: Risk
    public var asked: Date
    public var note: String?         // Jarvis's own warning, for example that nothing holds this command back

    public init(id: String, folder: String, project: String, tool: String, exact: String,
                claim: String? = nil, risk: Risk, asked: Date, note: String? = nil) {
        self.id = id
        self.folder = folder
        self.project = project
        self.tool = tool
        self.exact = exact
        self.claim = claim
        self.risk = risk
        self.asked = asked
        self.note = note
    }
}

public enum Decision: Codable, Equatable, Sendable { case allow, deny(String) }
