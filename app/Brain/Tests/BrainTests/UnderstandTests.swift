import Foundation
import JarvisCore
import Testing
@testable import Brain

let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))!

func session(_ id: String, _ state: SessionState, _ minutes: Double, doing: String? = nil,
             waitingFor: String? = nil, title: String? = nil, project: String? = nil) -> SessionFact {
    let project = project ?? id
    return SessionFact(id: id, folder: "/code/\(project)", project: project, title: title ?? project,
                       state: state, since: now.addingTimeInterval(-minutes * 60), doing: doing, waitingFor: waitingFor)
}

let mockup = [
    session("ledger-api", .working, 14, doing: "Running tests"),
    session("atlas-web", .needsYou, 6, waitingFor: "permission to continue"),
    session("trip-planner", .finished, 20),
    session("home-lab", .working, 3),
    session("notes-sync", .quiet, 24 * 60),
]

let pending = ApprovalRequest(id: "a1", folder: "/code/atlas-web", project: "atlas-web", tool: "Bash",
                              exact: "rm old.txt", risk: .high(say: "delete"), asked: now)

func hear(_ text: String, last: String? = nil, pending: ApprovalRequest? = nil) -> Question {
    Understand.question(text, sessions: mockup, context: TalkContext(lastSession: last, pending: pending))
}

@Suite struct UnderstandTests {
    @Test(arguments: ["What's running?", "Morning. Where are we?", "Give me the rundown", "How's everything going?"])
    func overview(_ said: String) { #expect(hear(said) == .overview) }

    @Test(arguments: ["Does anything need me?", "Is anyone stuck?", "What are you waiting for?"])
    func needsMe(_ said: String) { #expect(hear(said) == .needsMe) }

    @Test(arguments: [
        ("What's happening in ledger?", "ledger-api"), ("How's the ledger thing coming along?", "ledger-api"),
        ("Did trip planner ever finish?", "trip-planner"), ("Is the home lab one done yet?", "home-lab"),
        ("What does Atlas need?", "atlas-web"),
    ]) func status(said: String, id: String) { #expect(hear(said) == .status(session: id)) }

    @Test(arguments: [
        ("What did it touch in atlas?", "atlas-web"), ("Which files are different in home lab?", "home-lab"),
        ("What changed in note sync?", "notes-sync"),
    ]) func changes(said: String, id: String) { #expect(hear(said) == .changes(session: id)) }

    @Test func followUps() {
        #expect(hear("And atlas?", last: "ledger-api") == .status(session: "atlas-web"))
        #expect(hear("What about the tests there?", last: "ledger-api")
                == .ask("What about the tests there?", session: "ledger-api"))
        #expect(hear("Why was the payout job running twice?")
                == .ask("Why was the payout job running twice?", session: nil))
        #expect(hear("How does the retry logic work in ledger?")
                == .ask("How does the retry logic work in ledger?", session: "ledger-api"))
    }

    @Test(arguments: [
        ("Fix the flaky test in ledger", "ledger-api"), ("Tidy up the notes sync tests, would you", "notes-sync"),
    ]) func work(said: String, id: String) { #expect(hear(said) == .work(said, session: id)) }

    @Test(arguments: ["Go ahead", "Yes", "Yes please", "Approve it"])
    func approve(_ said: String) {
        #expect(hear(said) == .approve)
        #expect(hear(said, pending: pending) == .approve)
    }

    @Test(arguments: ["No", "Leave it", "Don't"])
    func refuse(_ said: String) { #expect(hear(said) == .refuse) }

    @Test func yesWithAChangeIsNo() {
        #expect(hear("Yes, but change the name first", pending: pending) == .refuse)
    }

    /// "Build" is an order in a short sentence. In a long one the owner is thinking aloud.
    @Test func aLongIdeaIsNoOrder() {
        let idea = "Let's build an app for people with small gardens. It would look at the weather, work out which plants need water, and tell them in the morning before they leave the house."
        #expect(hear(idea, last: "ledger-api") == .ask(idea, session: nil))
        let about = idea + " It could share the login of trip planner."
        #expect(hear(about) == .ask(about, session: "trip-planner"))
    }

    @Test(arguments: ["Stop", "Quiet", "That's enough"])
    func stop(_ said: String) { #expect(hear(said, pending: pending) == .stop) }

    @Test(arguments: [
        "Should I approve it?", "Yes?", "Go ahead?", "Can you approve it?", "Did you say yes", "Is it safe to go ahead",
        "Yes or no", "Yesterday", "I guess so", "OK", "What happens if I approve it", "Don't approve it yet, why delete",
        "Yes I was wondering what it does", "Approve it?", "yes fix it", "Go ahead and tell me what it does",
    ]) func neverApproval(_ said: String) {
        #expect(hear(said, last: "atlas-web", pending: pending) != .approve)
    }

    @Test func theRiskWord() {
        #expect(hear("Approve delete", pending: pending) == .approve)
        #expect(hear("Approve push", pending: pending) != .approve)
    }

    // Loose speech and recognition mistakes. All must be understood or end as ask.
    @Test(arguments: [
        ("Jarvis, what's going on?", Question.overview),
        ("Catch me up", .overview),
        ("Um, so what's everyone doing", .overview),
        ("Good morning", .overview),
        ("Can you tell me what's running?", .overview),
        ("Anything waiting for me?", .needsMe),
        ("Do you need anything from me?", .needsMe),
        ("Is something blocked", .needsMe),
        ("How is atlas doing", .status(session: "atlas-web")),
        ("Any news on the trip planner?", .status(session: "trip-planner")),
        ("Where are we with ledger", .status(session: "ledger-api")),
        ("Is the ledger api still running?", .status(session: "ledger-api")),
        ("What's the status of home lab", .status(session: "home-lab")),
        ("Has the tripplanner finished yet", .status(session: "trip-planner")),
        ("What about atlus?", .status(session: "atlas-web")),
        ("Any changes in ledger?", .changes(session: "ledger-api")),
        ("What files did trip planner change", .changes(session: "trip-planner")),
        ("Could you please fix the build in atlas?", .work("Could you please fix the build in atlas?", session: "atlas-web")),
        ("That's enough, thanks", .stop),
        ("Ledger, how's it coming?", .status(session: "ledger-api")),
    ]) func looseSpeech(said: String, meaning: Question) { #expect(hear(said) == meaning) }

    @Test(arguments: [
        "What's happening in led your?", "Is the atlas login page secure?", "Should I merge trip planner?",
        "Why did ledger change the retry logic?", "Run the tests in ledger?", "Build is failing in ledger",
        "Atlas and ledger, are they done", "Did you delete anything?", "Some people come home late",
        "Have you ever deleted a database",
    ]) func unsureMeansAsk(_ said: String) {
        guard case .ask = hear(said) else { Issue.record("\(said) became \(hear(said))"); return }
    }

    @Test(arguments: [
        ("What's atlas waiting for?", Question.status(session: "atlas-web")),
        ("Who's waiting for me?", .needsMe),
        ("How long has ledger been running?", .status(session: "ledger-api")),
        ("Hey Jarvis, what's the latest on atlas?", .status(session: "atlas-web")),
        ("Can you tell me if the home lab is done?", .status(session: "home-lab")),
        ("What's trip planner been up to?", .status(session: "trip-planner")),
        ("Any updates?", .overview),
        ("Never mind", .refuse),
        ("Stop listening", .stop),
    ]) func moreLooseSpeech(said: String, meaning: Question) { #expect(hear(said) == meaning) }

    /// One word of the name is right and the other nearly so, as he really heard "kite shop".
    @Test(arguments: [
        ("What's happening in Pipe Shop?", Question.status(session: "kite-shop")),
        ("What changed in Kite Shock?", .changes(session: "kite-shop")),
        ("How is Kite Shot going?", .status(session: "kite-shop")),
    ]) func halfAMisheardName(said: String, meaning: Question) {
        let list = [session("kite-shop", .working, 1), session("trip-planner", .finished, 5)]
        func hear(_ s: String) -> Question { Understand.question(s, sessions: list, context: TalkContext(lastSession: nil, pending: nil)) }
        #expect(hear(said) == meaning)
        // Nothing near the name is taken in when it is a word of its own.
        #expect(hear("Is the kite too light?") == .ask("Is the kite too light?", session: "kite-shop"))
        #expect(hear("What's happening in Pipe Dream?") == .ask("What's happening in Pipe Dream?", session: nil))
    }

    @Test(arguments: ["Commit history of ledger", "Open sessions"])
    func nounsAreNotOrders(_ said: String) {
        guard case .ask = hear(said) else { Issue.record("\(said) became \(hear(said))"); return }
    }

    @Test func theOneThatNeedsYouWinsAMatch() {
        let two = [session("a", .working, 1, project: "ledger-api"), session("b", .needsYou, 50, project: "ledger-web")]
        let q = Understand.question("How's ledger?", sessions: two, context: TalkContext(lastSession: nil, pending: nil))
        #expect(q == .status(session: "b"))
    }

    @Test(arguments: [
        ("Why did ledger pick that retry limit?", "a"),             // the project, then a word from the title
        ("Why does the retry job in ledger run twice?", "a"),       // the other way round
        ("Why is the ledger payouts total wrong?", "a"),            // side by side, and another title has "payouts" too
        ("Is the retry limit safe in atlas web?", nil),            // two different sessions
        ("Why do atlas and ledger both have a limit?", nil),
        ("Why does settle touch the invoices?", nil),               // both words fit both sessions
    ] as [(String, String?)]) func aProjectWithAWordFromItsTitle(said: String, id: String?) {
        let list = [
            session("a", .working, 60, title: "Retry payouts", project: "ledger-api"),
            session("b", .needsYou, 5, title: "Payouts page", project: "atlas-web"),
            session("c", .working, 1, title: "Settle invoices", project: "shop-one"),
            session("d", .working, 2, title: "Settle invoices", project: "shop-two"),
        ]
        let q = Understand.question(said, sessions: list, context: TalkContext(lastSession: nil, pending: nil))
        #expect(q == .ask(said, session: id))
    }
}

@Suite struct NamesBySound {
    static let two = ["kite-shop", "ledger-api", "tide-clock", "vyapar-bot"].map { SessionFact(id: $0, folder: "/x/" + $0, project: $0, title: $0, state: .finished, since: Date()) }
    /// As Apple's recogniser wrote them down on 27 December.
    @Test(arguments: [("What changed in Kite Shock?", "kite-shop"), ("What changed in Kai's shop?", "kite-shop"), ("In Ledger Appi, fix the payout test.", "ledger-api"), ("In Ledger Appey, fix the payout test.", "ledger-api"),
                      ("In viperbot, add a read me.", "vyapar-bot"), ("In via per bot, add a read me.", "vyapar-bot"), ("How is tide clock doing?", "tide-clock")])
    func misheard(_ said: String, _ project: String) { #expect(Understand.project(in: said, sessions: Self.two)?.project == project) }

    @Test(arguments: ["What changed in type shock?", "Why is the sky blue?", "Tell me about cats and dogs.", "In the kitchen, fix the tap.", "The paper boat is wet.", "It is a cut above the others.", "Do I need a data backup?"])
    func noProject(_ said: String) { #expect(Understand.project(in: said, sessions: Self.two) == nil, "\(said)") }

    @Test func ordersForAProject() {
        let long = "In kite shop, fix the test for the checkout so that it also covers an empty basket, a basket with one thing in it, and a basket with a gift card, and then tell me what was wrong with it."
        for said in ["In kite shop, fix the broken checkout test.", "In Kai's shop, can you replace the logo?", "On ledger api, please add a readme.", long] {
            guard case .work(_, let id?) = Understand.question(said, sessions: Self.two, context: TalkContext(lastSession: nil, pending: nil)) else { Issue.record("\(said)"); continue }
            #expect(["kite-shop", "ledger-api"].contains(id))
        }
    }
}
