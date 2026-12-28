import Testing
@testable import Talk

@Test(arguments: [
    ("What's running? Go on.", "What's running?"),
    ("what's running go on", "what's running"),
    ("I want an app for my garden, let me know", "I want an app for my garden"),
    ("Maybe it could water itself. Go ahead, Jarvis.", "Maybe it could water itself."),
    ("Is that wise? Over to you, sir", "Is that wise?"),
    ("That's my idea. Your turn now.", "That's my idea."),
    ("It waters the garden and feeds it go on", "It waters the garden and feeds it"),
    ("I would build it if I could. Go on.", "I would build it if I could."),
    // These are part of the question, so Claude should see them.
    ("We could cap the retries. What do you think?", "We could cap the retries. What do you think?"),
    ("Two apps or one? Let me know what you think.", "Two apps or one? Let me know what you think."),
    // Alone they are the question: "go on" after an answer asks for more.
    ("Go on.", "Go on."), ("What do you think?", "What do you think?"),
] as [(String, String)])
func handsOver(said: String, question: String) {
    #expect(HandOver.isDone(said))
    #expect(HandOver.question(in: said) == question)
}

@Test(arguments: [
    "", "What's running?", "I'd like to go on", "We can't go on", "They will let me know",
    "Let me know if the build fails, and then", "Go on holiday", "She said go on and he did", "I think", "Over to you know who",
])
func notYet(said: String) {
    #expect(!HandOver.isDone(said))
    #expect(HandOver.question(in: said) == said)
}

@Test func leavingIsOnlyAWholeSentence() {
    for said in ["That's all.", "That's all, Jarvis", "that will be all sir", "Goodbye.", "Bye Jarvis", "Stop listening", "Thanks, that's all", "That's enough"] {
        #expect(HandOver.isLeaving(said), "\(said)")
    }
    for said in ["", "That's all I know about it", "I think that's all", "The app says goodbye", "stop the build"] {
        #expect(!HandOver.isLeaving(said), "\(said)")
    }
}

@Test(arguments: [
    "What's running?", "what's running", "Hey Jarvis, what are my sessions doing right now", "Is ledger finished", "Tell me about trip planner",
    "Can you give me the rundown", "Ledger is done?", "How is ledger going", "Why did it stop",
])
func plainQuestions(said: String) { #expect(HandOver.isQuestion(said)) }

@Test(arguments: [
    "", "What", "I want to build an app", "What if we build an app for gardens", "So what I'm thinking is", "Maybe it could water them",
    "When someone opens the app", "How about a small app",
    "It should look at the weather and work out which plants need water and then tell people in the morning before they leave the house, but should it do that every day?",
])
func unfinishedIdeas(said: String) { #expect(!HandOver.isQuestion(said)) }

@Test func yesIsAWholeSentence() {
    for said in ["Yes.", "Yes please, Jarvis", "sure", "Okay"] { #expect(HandOver.isYes(said), "\(said)") }
    for said in ["", "Yes and it could also", "No", "Not yet"] { #expect(!HandOver.isYes(said), "\(said)") }
}

@Test(arguments: [
    "I had a long day and", "What would happen if we", "The problem is that my", "So", "Um", "I want to go to the", "It is made of", "Hold on", "Let me think.", "Why does ledger stop because", "First the plants,", "",
])
func brokenOff(said: String) { #expect(HandOver.isUnfinished(said), "\(said)") }

@Test(arguments: [
    "I had a long day at work.", "I want to build an app", "What is it made of?", "Where are you from", "I think so", "Why?", "That's a good idea", "I like that", "Who is it for?", "Tell me a joke", "Come in",
])
func soundsFinished(said: String) { #expect(!HandOver.isUnfinished(said), "\(said)") }

@Test func thinkingOutLoud() {
    for said in ["Let me think out loud.", "Hey Jarvis, let me think aloud for a minute", "I want to think out loud", "Okay, let me talk this through", "Hear me out", "Just let me ramble"] {
        #expect(HandOver.thinksAloud(said) == (true, true), "\(said)")
    }
    #expect(HandOver.thinksAloud("Let me think out loud, I want an app") == (true, false))
    for said in ["What do you think", "I think that's fine", "Let me know what you think", "Thinking out loud is good for you", "Can I think about it", "Let me talk to my brother", "I want to talk about cats", "Can I talk to you"] {
        #expect(!HandOver.thinksAloud(said).yes, "\(said)")
    }
}
