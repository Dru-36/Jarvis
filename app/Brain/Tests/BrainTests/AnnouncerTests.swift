import Foundation
import JarvisCore
import Testing
@testable import Brain

private let t0 = Date(timeIntervalSince1970: 1_798_200_000)
private func s(_ project: String, _ state: SessionState, _ since: TimeInterval, id: String? = nil, for what: String? = nil) -> SessionFact {
    SessionFact(id: id ?? project, folder: "/x/\(project)", project: project, title: "Secret title", state: state, since: t0 + since, waitingFor: what)
}
/// Reads each list in turn, and gives what he says to the last one.
private func said(_ steps: ([SessionFact], TimeInterval)...) -> String? {
    var a = Announcer(), last: Reply?
    for (list, at) in steps { last = a.news(list, now: t0 + at) }
    return last?.say
}

@Test func finishedAfterRealWork() {
    #expect(said(([s("trip-planner", .working, 0)], 0), ([s("trip-planner", .finished, 200)], 210)) == "Trip planner has finished.")
}
@Test func shortWorkIsSilent() {
    #expect(said(([s("a", .working, 0)], 0), ([s("a", .finished, 100)], 110)) == nil)
}
@Test func quietAtStart() {
    #expect(said(([s("a", .needsYou, -900), s("b", .finished, -5), s("c", .failed, -5)], 0)) == nil)
    #expect(said(([s("a", .needsYou, -900)], 0), ([s("a", .needsYou, -900)], 60)) == nil)
}
@Test func failed() { #expect(said(([s("home-lab", .working, 0)], 0), ([s("home-lab", .failed, 10)], 15)) == "Home lab has failed.") }

@Test func needsYouOnlyWhenNobodyAnswers() {
    let wait = [s("atlas-web", .needsYou, 100, for: "permission to continue")]
    var a = Announcer()
    _ = a.news([s("atlas-web", .working, 0)], now: t0)
    #expect(a.news(wait, now: t0 + 105) == nil)
    #expect(a.isWaiting)
    #expect(a.news(wait, now: t0 + 121)?.say == "Atlas web needs permission to continue.")
    #expect(!a.isWaiting)
    #expect(a.news(wait, now: t0 + 500) == nil)             // never twice
    // Answered at once: nothing to say.
    #expect(said(([s("a", .working, 0)], 0), ([s("a", .needsYou, 50)], 55), ([s("a", .working, 60)], 65)) == nil)
}
@Test func aQuestionInTheMiddleDoesNotShortenTheWork() {
    #expect(said(([s("a", .working, 0)], 0), ([s("a", .needsYou, 100)], 101), ([s("a", .working, 110)], 111), ([s("a", .finished, 150)], 151)) == "A has finished.")
}
@Test func severalInOneSentence() {
    let start = ["trip-planner", "kite-shop", "atlas-web", "ledger"].map { s($0, .working, 0) }
    #expect(said((start, 0), ([s("trip-planner", .finished, 300), s("kite-shop", .finished, 301), s("atlas-web", .needsYou, 250, for: "permission")], 302))
            == "Trip planner and Kite shop have finished, and Atlas web needs you.")
    #expect(said((start, 0), (start.map { s($0.project, .finished, 300) }, 302)) == "Four projects have finished.")
    // Two sessions of one project are one name.
    #expect(said(([s("a", .working, 0, id: "1"), s("a", .working, 0, id: "2")], 0), ([s("a", .finished, 300, id: "1"), s("a", .finished, 300, id: "2")], 301)) == "A has finished.")
}
@Test func newAndGoneSessions() {
    #expect(said(([], 0), ([s("a", .finished, 5)], 6)) == nil)
    #expect(said(([], 0), ([s("a", .working, 5)], 6), ([s("a", .finished, 500)], 501)) == "A has finished.")
    #expect(said(([s("a", .working, 0)], 0), ([], 500)) == nil)
}
