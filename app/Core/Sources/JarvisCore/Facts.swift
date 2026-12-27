import Foundation

public enum SessionState: String, Codable, Sendable { case working, needsYou, finished, quiet, failed }

public struct SessionFact: Codable, Equatable, Identifiable, Sendable {
    public var id: String            // Claude's session id
    public var folder: String        // full path
    public var project: String       // last part of the folder, "ledger-api"
    public var title: String         // the session's own name, or the project when it has none
    public var state: SessionState
    public var since: Date           // when it entered this state
    public var doing: String?        // the last step, at most 80 characters
    public var waitingFor: String?   // set only when state is .needsYou
    public var lastWords: String?    // the last thing Claude wrote there, at most 600 characters

    public init(id: String, folder: String, project: String, title: String, state: SessionState, since: Date,
                doing: String? = nil, waitingFor: String? = nil, lastWords: String? = nil) {
        self.id = id
        self.folder = folder
        self.project = project
        self.title = title
        self.state = state
        self.since = since
        self.doing = doing
        self.waitingFor = waitingFor
        self.lastWords = lastWords
    }
}

public struct FileChange: Codable, Equatable, Sendable {
    public var path: String
    public var added: Int
    public var removed: Int
    public var isNew: Bool

    public init(path: String, added: Int, removed: Int, isNew: Bool) {
        self.path = path
        self.added = added
        self.removed = removed
        self.isNew = isNew
    }
}

public struct ProjectFact: Codable, Equatable, Sendable {
    public var folder: String
    public var name: String
    public var branch: String?
    public var changes: [FileChange]
    public var recent: [String]

    public init(folder: String, name: String, branch: String? = nil, changes: [FileChange], recent: [String]) {
        self.folder = folder
        self.name = name
        self.branch = branch
        self.changes = changes
        self.recent = recent
    }
}
