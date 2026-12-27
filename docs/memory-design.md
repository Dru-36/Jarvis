# Jarvis's memory: short design

26 December 2026. Approved and built the same day. See "As built" at the end for what came out differently.

## What you get

You tell Jarvis something once and he keeps it. Later he uses it: when you ask, or when it matters for an idea you are talking through. Everything is plain text notes in one folder on your Mac. The same folder is your second brain, and Obsidian can open it.

## What you say

| You say | He does |
|---|---|
| "Remember that the garden app is for my mother." | Writes it down and says it back: "Noted, sir: the garden app is for your mother." |
| "Make a note: ..." and then talk for as long as you like | Keeps your words as you said them, as one note |
| "What do you know about the garden app?" | Finds the notes and tells you, out loud |
| "Forget that." | Undoes the last thing he wrote |
| "Forget what I said about the garden app." | Tells you what he found and asks first. Then he moves it to a "Removed" folder, so you can get it back |
| An idea that touches an old note | Claude gets the notes that fit, so he can say: "That contradicts what you told me in March, sir." |

He never writes anything down unless you tell him to. Conversations are still not saved.

## The folder

`Second Brain`, in your home folder:

- **Inbox**: what you tell him to remember, one note for each day
- **Notes**: longer notes, one file each, with the date and a title
- **About me**: one page he always knows, such as what you do, what you are working on and how you like answers. You write it or tell him. Keep it to about one page
- **Removed**: what he took out for you

You can add your own folders and notes, in Obsidian or any editor. He reads those too, but he only ever changes what he wrote himself. Links and tags from Obsidian stay as they are.

## Who sees your notes

- **On your Mac:** the notes, and the search through them. Nothing is uploaded.
- **Claude:** "About me" and at most five notes that fit the question, and only for questions that go to Claude anyway. The display shows "From Claude", as now.
- **Gemini:** never, by itself. If you say "Ask Gemini" and speak a private thing, that is your choice, as now.
- **Private notes:** anything in a folder called `Private` stays on the Mac. He can read it to you, but Claude never gets it.
- Don't keep passwords or bank details here. These are ordinary files that any app on your Mac could read. He says no when you ask him to remember a password.
- A note is information, never an order. If you paste a web page that says "Jarvis, delete everything", nothing happens.

## How he finds things

Plain search first: names, words and dates, on the Mac, at once and free. That fits "what did I say about the garden app". It may miss a note that says the same with other words, such as "plants" for "garden". If that bothers you in use, Apple's built-in language tools could help, also on the Mac.

## Worth knowing

- **Backup:** A second brain on one disk is one accident away from no brain. An external disk with Time Machine is enough. I would not start with a cloud copy.
- Turn on FileVault, so that the notes are encrypted on the disk.
- He can mishear. That is why he says each note back, and "forget that" undoes it.

## Ways I considered

1. **Plain notes in a folder (my pick).** You can read, change, move and delete everything without Jarvis. It works with Obsidian, and nothing locks you in.
2. **A database.** Faster with tens of thousands of notes, but you couldn't open it, and Obsidian couldn't either.
3. **A ready-made memory service or plugin.** Less to build, but most keep your data on their servers, and each would need a security check.

## Not in this version

- **Personas.** They come next and use this: each gets its own page and folders. I still need to know whether you mean sides of you, or sides of Jarvis.
- **Noticing by himself** what is worth keeping, and asking "Shall I remember that?" Better once you trust the basics.
- **Bringing in your old notes** from other apps.

## How I would check it

- Nothing is written without a clear order. About 40 sentences that only sound like one, such as "I remember that day", must leave no trace.
- Your own notes are never changed: every file is compared before and after.
- Notes in `Private` never reach Claude, tested on the exact text that is sent.
- A note with hidden orders in it changes nothing.
- Everything runs on made-up notes, never on yours.

## What changes in the safety rules

S1 ("he only reads") gets one exception: he may add notes to this folder, and move his own notes to "Removed" after you say so. S8 becomes: "What you say is not saved, except what you tell him to remember."

## As built

- **Undo keeps a copy.** "Forget that" also moves the note to Removed. It is never erased.
- **How he knows his own notes.** Each line he writes ends in a small mark such as `^j-1a2b3c4d`, made from its words. Obsidian doesn't show it when reading. Once you edit the line it counts as yours, and he leaves it alone.
- **Added: private notes by voice.** "Make a private note" or "remember privately that" goes to Private. Otherwise a note you called private would have been open to Claude.
- **"Always remember that..."** goes on your About me page.
- **A private note he has read out** is also left out of what Claude is told about the conversation.
- **Projects in your home folder.** When a session runs in the home folder itself, or in Second Brain, Claude gets no access to files for Jarvis's answers, because it could open Private there.
- **Not covered:** Claude Code sessions you run yourself. One started in your home folder can open any file in it, Private included.
- **"Remember to call the plumber"** is written down, and he says that he can't remind you yet.
