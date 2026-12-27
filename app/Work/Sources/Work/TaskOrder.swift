import Foundation

/// What the owner says about a task that is running or has ended. The whole sentence has to fit.
public enum TaskOrder: Equatable, Sendable {
    case stop, undo, carryOn, status

    public static func find(_ said: String) -> TaskOrder? {
        var words = said.lowercased().replacingOccurrences(of: "[\u{2019}']", with: "", options: .regularExpression).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let polite: Set<String> = ["jarvis", "sir", "please", "ok", "okay", "now", "hey", "can", "could", "you", "then", "um", "uh"]
        while let first = words.first, polite.contains(first) { words.removeFirst() }
        while let last = words.last, polite.contains(last) { words.removeLast() }
        let text = words.joined(separator: " "), task = "(the|that|this|your|my)( last)? (task|job)( in .+)?"
        func fits(_ pattern: String) -> Bool { text.range(of: "^(\(pattern))$", options: .regularExpression) != nil }
        if fits("(stop|cancel|abort|end|kill|halt)( working on)? \(task)") { return .stop }
        if fits("(undo|revert|roll back|take back) \(task)|put (the|those|my) files back") { return .undo }
        if fits("(carry on|go on|continue|resume|keep going)( with)? \(task)") { return .carryOn }
        if fits("(hows|how is) \(task)( (going|doing|coming along|getting on))?|(whats|what is) (the status of )?\(task)( doing)?|is \(task) (done|finished|ready|still running)( yet)?|(whats|what is) happening with \(task)") { return .status }
        return nil
    }
}
