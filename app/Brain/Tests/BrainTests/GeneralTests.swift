import Foundation
import JarvisCore
import Testing
@testable import Brain

private let sessions = [
    SessionFact(id: "1", folder: "/x/kite-shop", project: "kite-shop", title: "Bookings rewrite", state: .finished, since: .now),
    SessionFact(id: "2", folder: "/x/ledger-api", project: "ledger-api", title: "Payouts", state: .working, since: .now),
]
private func find(_ s: String, itself: Bool = true, follows: Bool = false) -> General? { General.find(s, sessions: sessions, itself: itself, follows: follows) }

@Test(arguments: [
    "Why is the sky blue?", "How does a heat pump work?", "What is a firewall?", "Who invented the telephone?", "What's the capital of Peru?",
    "Can you explain compound interest?", "Explain to me how vaccines work.", "Tell me about the French Revolution.", "What is the difference between RAM and storage?",
    "How far away is the moon?", "Is a tomato a fruit?", "Hey Jarvis, why do cats purr?", "When was the first aeroplane flight?", "Which planet is the largest?",
    "How do noise cancelling headphones work?", "What does inflation mean?", "Why do leaves change colour in autumn?", "Define the word entropy.", "Does hot water freeze faster than cold water?",
    "What is machine learning?", "How many bones are in the human body?", "Explain how batteries store energy.", "Could you tell me how rainbows form?", "What causes thunder?",
    "Where do volcanoes come from?", "What is a mortgage?", "How do planes stay in the air?", "Are whales mammals?", "Why does bread rise?", "Tell me how a microwave heats food.",
])
func general(said: String) { #expect(find(said)?.byName == false) }

/// Not one of these may leave for Google by itself.
@Test(arguments: [
    "What's running?", "What changed in kite shop?", "Why does kite shop stop after four tries?", "How does the ledger handle refunds?", "Why did the bookings fail?",
    "What are the payouts for?", "Why did it do that?", "And why is that?", "What should I say to my boss?", "How much is our revenue this month?", "Why are we losing customers?",
    "What do you think about my idea?", "Is my password strong enough?", "Can you explain this code?", "What is this session doing?", "Why is the build failing?",
    "I want to build a small app for my garden.", "I'm thinking about leaving the company.", "What if we charged per seat instead?", "How do I tell her the news?",
    "Tell me what you think of the plan.", "Fix the login page.", "What did Claude say about the design?", "Why was the last commit so big?", "Which files changed?",
    "Remind me what we decided.", "How are his test results?", "Does anything need me?", "What's in the folder?", "Why does kits shop stop after four tries?",
    "How does ledgers api retry?", "Is the branch ready to merge?", "What is an API?", "", "Go on.", "Yes please.", "Jarvis.", "Blue sky thinking is what the team needs.",
    "Why would a client who pays late every month and never answers the phone still expect a discount when the contract we signed in March clearly says otherwise to everyone?",
])
func privateStays(said: String) {
    #expect(find(said) == nil)
    #expect(find(said, itself: false) == nil)
}

@Test(arguments: [("Ask Gemini why the sky is blue.", "Why the sky is blue.", false), ("Hey Jarvis, can you ask Gemini about heat pumps?", "Tell me about heat pumps?", false),
                  ("Ask Gemini to explain my contract", "Explain my contract", false), ("Ask Gemini, think harder about black holes", "Black holes", true),
                  ("ask gemini to write a poem about kite shop", "Write a poem about kite shop", false), ("Ask Gemini if tea has caffeine", "If tea has caffeine", false)])
func byName(said: String, question: String, strong: Bool) {
    #expect(find(said, itself: false) == General(question: question, strong: strong, byName: true))
}
@Test func namingItIsNotAsking() {
    for s in ["Ask Gemini.", "What is Gemini?", "Should I ask Gemini about it?", "Did you ask Gemini?"] { #expect(find(s, itself: false) == nil) }
}
@Test func followUps() {
    for s in ["And why is that?", "Why?", "How does it do that?"] {
        #expect(find(s, follows: true) != nil)
        #expect(find(s, itself: false, follows: true) == nil)       // only by name means only by name
    }
    #expect(find("And why does kite shop do that?", follows: true) == nil)
    #expect(find("Is that why my project failed?", follows: true) == nil)
}
@Test func thinkHarder() {
    #expect(find("Think harder: why is the sky blue?") == General(question: "Why is the sky blue?", strong: true, byName: false))
    #expect(find("Think harder about my idea.") == nil)
}
