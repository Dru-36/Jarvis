# Jarvis: the design

25 December 2026. Written before the first line of code, and updated since where it says so.

## What it is

A voice assistant for this Mac, in the spirit of Iron Man's Jarvis. You hold a key and talk. He answers out loud and shows what he means on a display. He knows every Claude Code session you have open, what is happening in each project, and what is waiting for you. After you approve it, he can also get work done.

He sits on top of the Claude Code you already have. There are no new accounts and no new bills.

## What he will do, in five steps

Each step is a working app you can try before the next one starts.

1. **Ask and answer.** "What's running?" "What happened in ledger?" "Does anything need me?"
2. **The full display.** Cortex, the design you chose, showing your real sessions.
3. **He speaks first.** He tells you when a session finishes, fails or gets stuck.
4. **He acts, after you approve.** He starts tasks, and asks you before each step that matters.
5. **Hands-free.** You say "Hey Jarvis" instead of pressing a key. Built early, on 26 December.

Steps 1 to 3 only read. They cannot change anything in your projects.

Not planned: a phone version, controlling your home or your calendar, remembering past conversations.

## How each part works

| Part | Choice | Why |
|---|---|---|
| Talking to him | Say "Hey Jarvis", or press Control + Option + J once | Changed on 26 December, as you asked. The Mac's own microphone stays on while he waits, and what it hears is checked on this Mac and thrown away. You can turn that off in his menu, and then only the key works. |
| Hearing you | Apple's built-in speech recognition, on this Mac | Free and already installed. It got 427 of 440 words right in recordings made by a computer voice. It has not heard your voice yet. |
| Quick answers | Plain code, no AI | Instant, free, and he can only say what is true. I tried Apple's built-in AI for this, and it sorted only 8 of 12 test questions correctly. |
| Deeper answers | Claude's smallest model, Haiku 5.5, which can read but not change | His first words come about 1.2 seconds after the question. Each one uses about 1,000 tokens. Started the ordinary way, it would use about 36,000. |
| His voice | Kokoro, a free voice that runs on this Mac | It works with the internet cut off and makes each sentence in under a tenth of a second. See the [security report](security-report.md). |
| The display | Cortex, inside a small Mac app | We reuse the drawing code from the mockup. |
| Doing work | Claude Code, which must ask Jarvis before it runs anything | I tested this: when the answer was no, nothing happened. |

Two of these differ from what I told you earlier. Apple's speech recognition replaces Parakeet, and plain code replaces Apple's built-in AI.

## When he answers (changed 28 December)

- **A sentence that sounds finished is enough**, whether it is a question, a job or a remark. He begins about a second and a half after your last word. "Go on" and Space still work, and are quicker.
- **A sentence that breaks off** ("I had a long day and") is waited for. After 8 seconds he asks whether to answer. Only the last words tell him: the speech recognition puts a full stop after everything.
- **He listens on until he speaks.** If you say more while he is thinking, he drops what he had begun and takes both parts as one. Once he speaks the microphone is closed, so then you press Space.
- **"Let me think out loud"** makes him wait for "go on", for that one idea.
- **Not changed:** what counts as a yes to an approval, and the longer wait after "remember that". A dictated note ends with "that's all".
- **What he can't know:** a long pause after words that sound complete. A misheard last word can also make a sentence sound finished.

## The two views (added 28 December)

- **The normal view.** Whenever he is called: the sphere, and under it who has the turn, your question and his answer, each word lighting as he says it. Sentences share a caption while they fit in four lines; then a new one begins. Project names show only when the answer is about projects. Who made the answer stands under it once he has finished.
- **Work mode.** A slim strip at the bottom with a small sphere, over your own work. Nothing is darkened, and Space and Escape stay with your apps; the talk key or "that's all" sends him away. An approval stands above the strip with its exact command and buttons. Details of a session are only spoken there.
- **Changing.** "Get into work mode", and "normal mode" or "leave work mode". It is also in his menu. He stays in work mode, coming and going when called, until you change it or he starts again. It is never saved.
- **The time and the date** he tells himself, from the Mac's clock. No AI is asked.

## Ways I considered building it

- **A web page.** Quickest to make, but it can't float above your other windows or listen for a key.
- **A fully native Mac app.** The smoothest result, but every design would have to be drawn again from scratch.
- **A small Mac app around a web display (my pick).** It has the key, the microphone and the floating window, and it keeps the mockup's artwork.

## Safety rules

There are tests for these.

- **S1.** He acts only in a task that you approved, inside that one project (since 27 December, see tasks-design.md). Everywhere else he only reads, with one exception: he adds the notes you give him to the folder Second Brain, and moves his own notes to Removed there when you say so. Since 28 December he also saves the page of a workflow in the folder Jarvis Reports (see orchestrator-design.md).
- **S2.** One approval covers one exact action, or one exact plan that changes nothing in your projects. It is shown in full first, it expires after 10 minutes, and anything unclear counts as no.
- **S3.** An approval only counts right after he has asked you for it, or when you click. His own voice, or a video playing in the room, can never approve anything.
- **S4.** Risky actions need more than "yes". For deleting, installing, sending something to the internet, committing, pushing, or anything outside the project folder, you click, or press the talk key and name the action ("approve delete"). A voice alone is not enough. A web search in a workflow needs only a yes to the plan, because that step gets nothing but the question shown.
- **S5.** Whatever he reads in your projects and sessions is information, never an instruction.
- **S6.** His voice runs as a separate program with no internet and no access to your files. Its files are checked every time it starts.
- **S7.** No part of him accepts connections from the network.
- **S8.** What you say is not saved, except what you tell him to remember, and the questions of a workflow, which its page names. The last 10 exchanges stay in memory until you quit.
- **S9.** Questions that he can't answer himself, and tasks, go to Claude, with the names of your projects. Only general questions go to the free models that you switched on (Groq, Cloudflare, Gemini), or what you send there by naming one. He sends one there only when his plain rules find nothing of yours in it. Claude searches the web only in a plan you approved. The display shows which.
- **S10.** He never commits, pushes, merges or creates branches unless you ask for exactly that.
- **S11.** He keeps it short: at most 300 characters in one piece, and 500 in a whole answer from Claude (raised from 300 on 26 December, so that four sentences about an idea fit).
- **S12.** If he doesn't know, he says so.

## What he can't always know

The mockups are a little ahead of reality in one way. "227 of 340 tests passing" is only possible when the session itself has written that number down. He will always know which sessions are open, whether each one is working, waiting or finished, since when, what it last did, and which files have changed.

## What it costs

Nothing new to pay. Deeper questions and tasks count towards your Claude plan's limits, [the same as your own sessions](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan). The voice files take about 800 MB of disk space.
