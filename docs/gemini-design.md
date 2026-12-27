# Gemini for general questions: short design

26 December 2026. **Built and tested with a stand-in for Google. No key yet, so nothing has been sent.**

As built, it differs from the text below in three ways:

- It starts in the more private way: only when you say "Ask Gemini". Sending clearly general questions by himself is a switch in the menu, for you to turn on.
- A word that is also in a project's or session's name keeps a question with Claude. With a project called "ledger-api", so does "What is an API?".
- The last check, real questions with your key, is still to do.

## What you get

You ask Jarvis something general, such as "How does a heat pump work?", and he explains it out loud. It costs nothing and doesn't use your Claude allowance. He stays the same thinking partner: he corrects you when you're wrong, and he teaches.

## Who answers what

| You say | Who answers |
|---|---|
| "What's running?" | Jarvis himself, as now |
| "Why did ledger pick that limit?" | Claude, as now |
| "I'm thinking of building..." (ideas, plans) | Claude, as now |
| "Why is the sky blue?" | **Gemini, the light model** |
| "Think harder: ..." and then a general question | **Gemini, the stronger model** |
| "Ask Gemini ..." | **Gemini**, because you said so |
| Anything he isn't sure about | Claude |

A question goes to Gemini by itself only if it is short, clearly a question, names none of your projects, and has no words like "my", "our" or "I". A follow-up such as "and why is that?" goes there too, right after a Gemini answer.

## What Google sees

- **Sent:** the words of that question, fixed instructions on how to answer, and up to three earlier questions and answers that were already with Gemini.
- **Never sent:** your sessions, projects, code, notes, name, voice, or anything you discussed with Claude.
- **Why so strict:** Google's terms for free use say it may use what you send to improve its products, that people may read it, and that you should not send sensitive, confidential or personal information.
- The display says "From Gemini", so you always know.
- "Ask Gemini" sends what you say even if it is personal. That is your choice each time.

## Limits

- **How many:** you told me about 500 a day on one model and 20 on the other. Google doesn't print these numbers; it shows yours in AI Studio. I would use `gemini-3.5-flash-lite` and `gemini-3.8-flash`. Google lists both as stable and free.
- **When they run out, or Gemini can't be reached:** Claude answers instead, and the display says so.
- **News, prices, scores and weather:** not in this version. Free web search is missing from most of the newer models. He will say he can't check, not guess. I would look at this separately.
- **Terms:** Google says this service is for people over 18 and "for professional or business purposes, not for consumer use". Whether your use fits is for you to judge.

## Your key

- You create a free key in Google AI Studio, in a project **without billing**, so there is no card to charge.
- You paste it into a box in Jarvis's menu. It is kept in the Mac's Keychain, never in a file, a log or this chat.
- Until you add a key, everything works as it does today. Removing it switches Gemini off.
- After I rebuild Jarvis, your Mac may ask once whether he may use the key again.

## Ways I considered

1. **Send only clearly general questions (my pick).** Nothing to remember, and doubt goes to Claude. Now and then a general question will still use Claude.
2. **Only when you say "Ask Gemini".** The most private, but you must remember it every time. If you prefer this, it is one switch, and I would include it in the menu.
3. **Send everything except session questions.** Saves the most Claude use, but your ideas would go to Google. I advise against it.

## How I would check it

- A list of about 60 questions, half general and half private. **No private one may go to Gemini.**
- A test that reads the exact text being sent, and fails if it holds anything else.
- Limit reached, no internet, wrong key and slow answers, all with a stand-in for Google.
- With your key and your permission, about ten real general questions, to judge the answers and the speed.
- No outside code is needed: this is one plain web request, made by the app itself.

## What changes in the safety rules

S9 becomes: "Only deeper questions and tasks go to Claude, and only general questions go to Gemini. The display shows which." This is also the first time Jarvis himself connects to the internet. He will be able to reach one Google address and no other.
