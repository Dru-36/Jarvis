import Foundation
import JarvisCore
import Testing
@testable import Brain

@Suite struct ClockAndWorkMode {
    @Test(arguments: ["Get into work mode.", "Hey Jarvis, get into work mode", "Let's go into work mode", "Can you switch to work mode, please?", "Work mode", "Go back to work mode now",
                      "turn on work mode", "Turn work mode on", "Get in to workmode", "Enter working mode"])
    func work(_ said: String) { #expect(hear(said) == .workMode(true)) }

    @Test(arguments: ["Leave work mode", "Get out of work mode", "Exit work mode, please", "Turn off work mode", "Turn work mode off", "Normal mode", "Go back to normal mode", "Switch to the normal view",
                      "Back to full view", "Okay, stop work mode"])
    func normal(_ said: String) { #expect(hear(said) == .workMode(false)) }

    @Test(arguments: ["Don't leave work mode", "What is work mode?", "Don't get into work mode", "How does work mode work?", "Add a work mode to ledger"])
    func onlyTalkingAboutIt(_ said: String) { for on in [true, false] { #expect(hear(said) != .workMode(on)) } }

    @Test(arguments: [
        ("What time is it?", Clock.time), ("What's the time", .time), ("Hey Jarvis, what's the time right now?", .time), ("Can you tell me the time?", .time), ("Tell me what time it is", .time),
        ("Do you have the time?", .time), ("What is the current time?", .time), ("What's today's date?", .date), ("What's the date today?", .date), ("What day is it today?", .date), ("What day is it?", .date),
        ("What is today?", .date), ("Which day of the week is it?", .date), ("What year is it?", .date), ("What's the date and time?", .both), ("Tell me the time and date", .both),
        ("What day is tomorrow?", .day(1)), ("What's tomorrow's date?", .day(1)), ("What day was yesterday?", .day(-1)),
    ])
    func clock(_ said: String, _ clock: Clock) { #expect(hear(said) == .clock(clock)) }

    @Test(arguments: ["What time is it in Tokyo?", "What's the time complexity of quicksort?", "What time does the game start?", "What day is Christmas?", "What's the date of the moon landing?", "What time is lunch?"])
    func otherTimes(_ said: String) {
        if case .clock = hear(said) { Issue.record("\(said) is not about the clock") }
    }

    @Test func answers() {
        let at = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 21, minute: 5))!
        func say(_ q: Question) -> String? { Answer.reply(q, sessions: mockup, project: nil, now: at, style: Style())?.say }
        #expect(say(.clock(.time)) == "It's 9:05 PM, sir.")
        #expect(say(.clock(.date)) == "It's Thursday, 31 December 2026, sir.")
        #expect(say(.clock(.both)) == "It's 9:05 PM on Thursday, 31 December 2026, sir.")
        #expect(say(.clock(.day(1))) == "Tomorrow is Friday, 1 January, sir.")
        #expect(say(.clock(.day(-1))) == "Yesterday was Wednesday, 30 December, sir.")
        #expect(say(.workMode(true)) == "Work mode it is, sir. Say normal mode when you want me back in full.")
        #expect(say(.workMode(false)) == "Back to normal, sir.")
    }
}
