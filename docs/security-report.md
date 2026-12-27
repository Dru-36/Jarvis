# Security report: the outside code behind Jarvis

25 December 2026. Jarvis isn't built yet. This covers the code we would bring in.

## Verdict

**Yes, we can use it, under three conditions.** The only outside project we need is [FluidAudio](https://github.com/FluidInference/FluidAudio), which gives Jarvis his voice. I found no spying and no known security holes, and it never crashed in my tests. I did find three weaknesses in how it downloads files. These conditions close all three:

1. We use exactly version 0.18.8, snapshot `7e73ea3099706a21cf06e478c4440d1e9cdd0830`, with one ready-made part taken out.
2. His voice runs as a separate program with no internet access.
3. We check every downloaded file against our own list before using it.

Everything else is either built into your Mac or is Claude Code, which you already use.

## Where your data goes

| What | Where it goes | How sure we are |
|---|---|---|
| What you say (microphone) | Stays on this Mac. Apple's built-in speech recognition turns it into text. | [Apple's statement](https://developer.apple.com/videos/play/wwdc2025/277/). I didn't measure it. |
| His voice | Stays on this Mac. | Measured: he still spoke with the internet cut off. |
| Watching your sessions and projects | Stays on this Mac, and only reads. | Not built yet, so the plan has tests for it. |
| Quick answers, like "what's running?" | Stay on this Mac. Plain code writes them, with no AI. | Not built yet, so the plan has tests for it. |
| Deeper questions | **Leave this Mac.** The question, and the session or project details needed to answer it, go to Anthropic through your Claude account. | Certain. Your Claude Code sessions already work this way. |

His voice files are downloaded once, from the public site Hugging Face.

## What I attacked and what happened

| Test | Result | What happened |
|---|---|---|
| Does it contact anyone it shouldn't? | Passed | I logged its connections while it finished downloading and spoke. It used two addresses, both Hugging Face's. I found no tracking code. |
| Does it work with the internet cut off and your files out of reach? | Passed | It made each 6-second line in about 0.4 seconds. |
| Can the voice program get around its lock-down? | Passed, after a fix | With my first rules it could still ask another app, such as Chrome, to open something. With the final rules it couldn't do that, reach the internet, read a private file, start a program or write into its own app. It still spoke normally. |
| Does it have known security holes? | Passed | None are listed in two public databases (OSV and GitHub's). |
| Does it pull in other people's code? | Passed | Our test build uses no outside packages and links only to Apple's libraries. |
| Can a bad download write outside its own folder? | Passed | I tried 8 ways. None got out. |
| Can an access key be stolen by redirecting a download? | Passed | The key wasn't passed on. |
| Are altered voice files caught? | Passed | It refused an altered voice file and an altered file list. |
| Are altered pronunciation files caught? | **Failed** | It accepted an altered file of the same size. |
| Can an access key be stolen through a "next page" link? | **Failed** | The key was sent to another server. |
| Can a bad server send far too much data? | **Failed** | It took in 100 MB where it expected 243 bytes, and only then refused the file. |
| Can hostile text crash him? | Passed | No crash on 125 hostile texts cut to 60 characters: he spoke 113 and refused 12. No crash either when his text-reading step was given all 125 at full length, up to 21,000 characters. |
| Are the voice files the ones the publisher released? | Passed | All 80 files we need match the publisher's own fingerprints. |
| Are there hidden memory errors, the kind attackers exploit? | Partly tested | No errors in the 86 checks that finished. The longest texts ran out of time. |

## The three weaknesses, and what closes them

| Weakness | What could go wrong | What our plan does |
|---|---|---|
| Altered pronunciation files are accepted | Someone who got into the download could swap a file unnoticed. | We never use its downloader. We fetch from our own list of 80 fixed addresses, each with a fingerprint, a code that changes if the file does. If one doesn't match, his voice won't start. |
| An access key can leak | If a Hugging Face key were set on your Mac, a bad server could get it. None was set where I tested. | The voice program is never given that key. We don't need one. |
| Downloads have no size limit | A bad server could fill your disk. | Our own one-time download stops each file at its known size. The voice program itself never has internet at all. I tested that: he set himself up and spoke with it blocked. |

The plan also covers two smaller points. It clears the settings that could point downloads at a different site. It also caps each spoken reply at about 300 characters, because the voice would otherwise read out text of any length.

## What I learned about Claude Code's approvals

Jarvis will start tasks through Claude Code, so I tested whether it really asks first. I used made-up files and refused every request.

| Test | Result | What happened |
|---|---|---|
| "Manual" mode | Passed | It asked before every edit, delete and push. After a no, nothing changed. |
| "Accept edits" mode | **Failed** | It deleted a file without asking. |
| Reading a file outside its folder, in its restricted mode | Passed | It refused. |

So Jarvis's tasks will always use manual mode, and the restricted mode when he only needs to read. **This also matters for your own sessions:** in "accept edits" mode, Claude can delete files in the project without asking you.

## What we won't use

I read the code of these three but never ran it. None has a known security hole in its latest version, but each asks you to trust far more code than we need.

- **mlx-audio** needs 61 packages. In three places, opening a downloaded file could run code hidden inside it.
- **Kokoro's original version** needs 91 packages, and its demo accepts connections from anyone on your network.
- **kokoro-onnx** needs 13 packages, including a ready-made speech program we can't look inside.

## What I didn't check

- **Apple's word** that speech recognition stays on this Mac.
- **A ready-made library that comes with FluidAudio**, called NemoTextProcessing. I couldn't look inside it, so we take it out. His voice builds and speaks without it, with the internet blocked.
- **What is inside the voice files.** They are the publisher's originals, but I didn't study their contents.
- **Connections during its whole download.** I fetched most of the voice files directly to save time, so the log covers the last 18 MB and the speaking. This matters less now, because we won't use its downloader.
- **How he sounds.** You can judge that in the mockups.
- **Future versions of FluidAudio, and Jarvis's own code.** Jarvis needs his own security check before you first use him.

No test can prove there are no flaws. This one lowers the risk.

## Rules for later

1. Stay on this exact snapshot. A [fix that stops files escaping their folder](https://github.com/FluidInference/FluidAudio/issues/1255) was finished on 20 December 2026, the day this version came out, so don't use anything older.
2. Repeat [these tests](security-tests) before every upgrade.
3. Use macOS 26.6 or later. Older versions contain an [Apple bug](https://github.com/FluidInference/FluidAudio/issues/844) that can occasionally crash his voice.
