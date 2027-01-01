# Jarvis

A voice assistant for the Mac, in the spirit of the one in the films, that sits on top of [Claude Code](https://claude.com/claude-code). Say "Hey Jarvis, what's running?" and he tells you what your Claude Code sessions are doing. Give him a job in a project and he does it after your yes, asking before each step that matters.

This is a personal project. It is not connected to Marvel, Anthropic, Groq, Cloudflare, Google or Apple.

## What he does

- **Knows your sessions.** Which are working, finished or waiting for you, and what changed in each project. He also tells you by himself.
- **Answers out loud**, with a voice that runs on your Mac. What he knows himself needs no AI. Simple general questions can go to free models (Groq, Cloudflare, Gemini) with your own free keys, and they take over from each other when one is used up. The rest goes to Claude.
- **Stays out of the way.** Say "get into work mode" and he shrinks to a slim strip at the bottom of the screen; "normal mode" brings the whole view back.
- **Researches.** For a job of several steps he tells you his plan first. After your yes, Claude searches the web and reads your project in separate steps, and he saves a one-page report in `~/Jarvis Reports`.
- **Plays music**, if you give him a card for your music app. "Play Blinding Lights", "pause", "next song", "what song is this?" The project comes without a card; [music-design.md](docs/music-design.md) says what goes on one.
- **Remembers** what you tell him to, as plain text notes in `~/Second Brain`.
- **Does tasks.** Ordinary edits inside the project are covered by your yes to the task. Known tests and builds need a spoken yes. Anything risky, such as deleting, installing, going online or committing, needs a click, or the talk key plus the words "approve delete".

## What you need

- A Mac with Apple silicon and macOS 26 (26.6 or later is better), and the Swift 6.2 tools or newer
- Claude Code, signed in. Deeper questions and tasks count towards your plan
- About 800 MB of disk space for the voice

## Build

```sh
app/tools/get-voice.sh    # once: 459 MB of voice files from Hugging Face, each checked by fingerprint
app/tools/make-app.sh     # builds Jarvis.app
open Jarvis.app
```

He is a small icon in the menu bar. Say "Hey Jarvis" or press Control + Option + J. macOS asks for the microphone the first time, and again after every new build. On his first start he adds himself to your login items; you can turn that off in his menu.

## Check

```sh
app/tools/test.sh Work        # the tests of one package
app/tools/check-all.sh        # everything, hidden and silent, about eight minutes. Quit Jarvis first
app/tools/check-tasks.sh real # one short task with the real Claude, in a throwaway project
app/tools/check-workflow.sh   # a research workflow on a made-up project, with a stand-in for Claude
```

The page checks need Google Chrome.

## Privacy and safety

Speech recognition and his voice stay on your Mac. Questions for Claude go to Anthropic with the facts needed to answer them. Groq, Cloudflare and Gemini get nothing until you add a key for them. After that, simple general questions go there, and so does whatever you send by naming one, such as "Ask Groq", or by saying yes when Claude is used up and he offers a free model. A follow-up takes along up to three earlier questions that went to a free model, with their answers, even when another of the services answers it. Google may use what Gemini gets on its free plan. Web searches happen only in a plan or task you approved, or to find a song you ask for. The rules he follows are in [design.md](docs/design.md), how approvals work and where they stop is in [tasks-design.md](docs/tasks-design.md), how questions are routed and research works is in [orchestrator-design.md](docs/orchestrator-design.md), and the check of the outside code is in [security-report.md](docs/security-report.md).

Some approved commands, such as installs, run without the sandbox and can reach all your files. He says so when that is the case. No test proves that there are no flaws, so use him with care.

## Where things are

| Folder | What is in it |
|---|---|
| `app/` | The app, as small Swift packages, and the page it shows (`Display`) |
| `app/Vendor/FluidAudio` | [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8, Apache 2.0. Changed here: its build file, without the ready-made NemoTextProcessing library |
| `designs/` | The mockups. Open one of the HTML files in a browser |
| `docs/` | The designs, the security report and its tests |

## Licence

[MIT](LICENSE), except `app/Vendor/FluidAudio`, which keeps its own [Apache 2.0 licence](app/Vendor/FluidAudio/LICENSE) and [third-party licences](app/Vendor/FluidAudio/ThirdPartyLicenses).
