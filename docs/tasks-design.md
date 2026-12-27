# Approvals and tasks: short design

27 December 2026. **Approved and built on 27 December.** What differs from this design is under "As built" at the end.

## What you get

You tell Jarvis to do some work in a project. He says back what he understood, and starts only after your yes. A separate Claude session does the work on this Mac. Jarvis brings you every step that needs your decision, and tells you when it is done and what changed.

## How it sounds

> **You:** Hey Jarvis, in kite shop, fix the broken checkout test.
> **Jarvis:** In Kite shop: fix the broken checkout test. Claude may edit files there. I'll ask before it runs anything. Shall I start, sir?
> **You:** Yes.
> **Jarvis:** It wants to run the tests: npm test. May it?
> **You:** Go ahead.
> **Jarvis:** It wants to delete a file, old-checkout.js. That one needs your hand, sir.
> *You click Approve or Refuse.*
> **Jarvis:** Done. The test passes. Two files changed, nothing committed.

"Stop the task" ends it at once. "How is the task going?" works as for any session.

## What needs what

| Step | What you do |
|---|---|
| Starting a task | Say yes after he repeats the project and the job |
| Reading and editing ordinary files inside that project | Nothing more. Your yes to the task covers it |
| Known test, build and list commands | Say yes to each one |
| Deleting, installing, going online, committing, pushing, system settings, anything outside the project, anything he doesn't recognise | Click Approve, or press Control Option J and say the exact words, such as "approve delete" |
| Files with keys or settings (`.env`, `.git`, `.claude`, `.github`) | The same as the line above |

- The display always shows the exact command, not only Claude's description of it.
- Silence, an unclear answer, a crash or 10 minutes without a decision all count as no. The request stays on the display until then.
- He never commits, pushes, merges or makes branches unless you asked for exactly that, and even then you approve it.

## What changed since the first plan

1. **Risky steps need your hand.** The first plan accepted "approve delete" by voice, because you held a key to talk. Now "Hey Jarvis" listens to the whole room, so a voice alone is no longer enough.
2. **Project names first.** He mishears some names. For a task he must be sure: he repeats the project, and if two fit or none does, he asks and shows the list. He never guesses. I would also make him match names by how they sound.
3. **A second wall.** Approved commands also run inside Claude Code's own sandbox: they can only write inside the project and can't go online unless you approved that. This matters because "run the tests" runs whatever the test files say, and Claude may have just edited them. It does not stop a command from reading most of your files.
4. **A way back.** Before Claude edits a file, Jarvis keeps a copy. "Undo the task" puts the edited files back, after asking you. It does not cover what a command itself changed.
5. **Your notes stay out of it.** No task may run in your home folder itself or in Second Brain.

## Limits of the first version

- One task at a time. If one of your own sessions is working in the same project, he says so before he starts.
- You approve at the Mac. Approving Jarvis's requests from your phone needs a safe way in from outside, which deserves its own design. If you walk away, the request runs out, the task stops, and "carry on with the task" picks it up again.
- Tasks count towards your Claude plan's limits. There is nothing new to pay.
- Approving steps in sessions **you** started needs one line in your Claude settings. That is a separate yes, later, with the exact change shown to you.

## Ways I considered

1. **A separate Claude session that must ask Jarvis (my pick).** Tested in December: in "manual" mode it asked before every edit, delete and push, and a no meant nothing happened.
2. **Claude's "accept edits" mode.** Fewer questions, but in my test it deleted a file without asking.
3. **Approve the whole task once, then let it run.** The smoothest, but one misunderstanding could delete or publish something.

## How I would check it

- **First, a proof** in a throwaway project that the sandbox really holds together with the approvals. If it doesn't, I stop and tell you before building further.
- At least 60 commands, including disguised ones such as `npm test; rm -rf .`, each sorted correctly.
- Attacks on the finished thing: hostile text in files and titles, a recording of "yes, go ahead", his own voice, a forged request, two requests at once, and a forced quit in the middle.
- A real task in a throwaway project: the edit happens, the delete asks, a refusal leaves the file alone.
- A separate reviewer with fresh eyes, whose only job is to get a harmful command past you.
- None of your real projects is used, and the microphone stays closed in my tests.

## What changes in the safety rules

- S1 ends: he now also acts, on tasks you approve.
- S4: "you name the action or click" becomes "you click, or press the key and name the action".

## As built

- **Where.** A new package, `app/Work`: `Risk` sorts each step, `Desk` answers the questions, `jarvis-gate` carries them from Claude, `Worker` and `TaskRun` run the task, `Keeper` keeps the copies for undo. The talking part is "MARK: Tasks" in `Wiring.swift`.
- **The proof.** The sandbox held with every request approved: no write outside the project, no private file read, no internet. Claude's own edit and read tools are not in the sandbox; only the approvals stop them, so both walls are needed.
- **When the sandbox opens.** Only for one single command that you approved with your hand and that can't work inside it (install, internet, push, outside), or when Claude asked for it. The display and his words then say so: such a command can reach all your files and the internet.
- **Key files** such as `.env` can't be read by Claude or by a command inside the sandbox, not even after a yes. Files that hold a password in git's settings are closed as well.
- **Stricter than designed.** Tests need your hand when the task has changed the script that they run. A chained command never gets only a friendly name.
- **Only projects with an open Claude session** can be named, as those are the ones he knows. If two sound the same he refuses to guess.

### What the reviewer found, all fixed and tested

1. Undo could write outside the project through a folder that had become a link.
2. A path with ".." could be judged differently from how Claude reads it. Such paths are refused.
3. The key pressed for one step counted for the next.
4. A yes after news counted for the question before the news.
5. A program that left its parent could outlive the task.
6. A friendly word hid the rest of a chained command, and that the sandbox was off.
7. A test whose script the task had changed needed only a plain yes.
8. Undo after "carry on" would have thrown away your own edits from in between.
9. Of two projects that fit, he took one.
10. Some key files were missing from the list.
11. A rules file that is a link to a key file would have been read.
12. Not every part of a step was shown on the display.

The tests also showed that the end of a task could go untold when it came right after a click. Fixed too.

### Limits

- One task at a time. Undo covers files that Claude edited, not what a command changed.
- A command inside the sandbox can still read most of your files (not the key files of the project, your notes or Jarvis's own). It can't send them anywhere, but Claude sees what it prints.
- After a forced quit of Jarvis a task gets no more approvals, and what is left of it ends when he starts again.
- Not tried yet: the owner's own voice.

Check it: `app/tools/check-tasks.sh`, or with the real Claude `app/tools/check-tasks.sh real`.
