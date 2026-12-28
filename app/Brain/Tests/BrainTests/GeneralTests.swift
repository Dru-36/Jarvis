import Foundation
import JarvisCore
import Testing
@testable import Brain

private let sessions = [
    SessionFact(id: "1", folder: "/x/kite-shop", project: "kite-shop", title: "Bookings rewrite", state: .finished, since: .now),
    SessionFact(id: "2", folder: "/x/ledger-api", project: "ledger-api", title: "Payouts", state: .working, since: .now),
]
private func isGeneral(_ s: String, follows: Bool = false) -> Bool { General.isGeneral(s, sessions: sessions, follows: follows) }
private func isSimple(_ s: String) -> Bool { General.isSimple(s, sessions: sessions) }

@Test(arguments: [
    "Why is the sky blue?", "How does a heat pump work?", "What is a firewall?", "Who invented the telephone?", "What's the capital of Peru?",
    "Can you explain compound interest?", "Explain to me how vaccines work.", "Tell me about the French Revolution.", "What is the difference between RAM and storage?",
    "How far away is the moon?", "Is a tomato a fruit?", "Hey Jarvis, why do cats purr?", "When was the first aeroplane flight?", "Which planet is the largest?",
    "How do noise cancelling headphones work?", "What does inflation mean?", "Why do leaves change colour in autumn?", "Define the word entropy.", "Does hot water freeze faster than cold water?",
    "What is machine learning?", "How many bones are in the human body?", "Explain how batteries store energy.", "Could you tell me how rainbows form?", "What causes thunder?",
    "Where do volcanoes come from?", "What is a mortgage?", "How do planes stay in the air?", "Are whales mammals?", "Why does bread rise?", "Tell me how a microwave heats food.",
])
func general(said: String) { #expect(isGeneral(said)) }

/// Not one of these may leave for a free model by itself.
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
    #expect(!isGeneral(said) && !isSimple(said))
}

/// Without a judge only these forms go. The rest may be general too, but then Claude Opus has to agree.
@Test(arguments: [
    "What is a firewall?", "What is machine learning?", "What's inflation in simple words?", "What is the capital of Peru?", "What does RAM stand for?", "Define the word entropy.",
    "Who wrote The Old Man and the Sea?", "Who invented the telephone?", "When did the Second World War end?", "How does a heat pump work?", "How do vaccines work?", "Hey Jarvis, what is a mortgage?",
    "How many teaspoons are in a tablespoon?", "How far away is the moon?", "Is a tomato a fruit?", "Why is the sky blue?", "What is the difference between baking soda and baking powder?", "How far is the moon?",
])
func simple(said: String) { #expect(isSimple(said)) }

@Test(arguments: [
    // Someone's own, though no word says so.
    "What was the doctor's advice about the knee?", "Why does the checkout fail on Safari?", "What is the limit?", "What is Falcon?", "Who is Priya?", "What does the contract say?", "How much did Priya say the wedding hall costs?",
    "Which of the two designs is better?", "What is Priya's address?", "How does the login work?", "What are the numbers?", "What is wrong with Rohan?", "When was the meeting?", "Who wrote the last commit?", "What does ledger do?", "How do refunds in kite shop work?",
    // Not the same next month.
    "What is the price of gold today?", "What is the latest iPhone?", "Will it rain in Pune tomorrow?", "Who is the prime minister of Japan right now?",
    // No short answer, or a mistake would matter.
    "Why do two phase commits block, and how does Raft avoid that?", "What is a safe dose of ibuprofen?", "What is the best way to migrate a large live database without downtime?", "Compare a fixed and a floating mortgage.",
])
func notSimple(said: String) { #expect(!isSimple(said)) }

@Test(arguments: [("Ask Gemini why the sky is blue.", General.Who.gemini, "Why the sky is blue.", false), ("Hey Jarvis, can you ask Gemini about heat pumps?", .gemini, "Tell me about heat pumps?", false),
                  ("Ask Gemini to explain my contract", .gemini, "Explain my contract", false), ("Ask Gemini, think harder about black holes", .gemini, "Black holes", true),
                  ("ask grok to write a poem about kite shop", .groq, "Write a poem about kite shop", false), ("Ask Groq if tea has caffeine", .groq, "If tea has caffeine", false),
                  ("Ask Cloud Flare what a kite is", .cloudflare, "What a kite is", false), ("Ask Cloudflare what a kite is", .cloudflare, "What a kite is", false),
                  ("Ask Claude why tea cools", .claude, "Why tea cools", false), ("Please ask cloud why tea cools", .claude, "Why tea cools", false)])
func byName(said: String, who: General.Who, question: String, strong: Bool) {
    #expect(General.named(said) == General(who: who, question: question, strong: strong))
}
@Test func namingItIsNotAsking() {
    for s in ["Ask Gemini.", "What is Gemini?", "Should I ask Groq about it?", "Did you ask Claude?", "Use clouds in the logo", "Use cloud storage for this?", "Ask Gemini, think harder"] { #expect(General.named(s) == nil) }
}
@Test func followUps() {
    for s in ["And why is that?", "Why?", "How does it do that?"] { #expect(isGeneral(s, follows: true) && !isGeneral(s)) }
    #expect(!isGeneral("And why does kite shop do that?", follows: true) && !isGeneral("Is that why my project failed?", follows: true))
}
@Test func thinkHarder() {
    #expect(General.harder("Think harder: why is the sky blue?") == "Why is the sky blue?")
    #expect(General.harder("Jarvis, think harder about the retry limit") == "The retry limit")
    for s in ["Think harder.", "Please think harder about that.", "Think a bit harder about it"] { #expect(General.harder(s) == "") }
    for s in ["I think harder work pays", "What did you think?", "Think about my idea"] { #expect(General.harder(s) == nil) }
}
