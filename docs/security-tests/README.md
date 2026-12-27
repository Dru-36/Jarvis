# Security tests for the voice library

These are the tests behind [the security report](../security-report.md), run on 25 December 2026 against FluidAudio 0.18.8, commit `7e73ea3099706a21cf06e478c4440d1e9cdd0830`. Repeat them before moving to any newer version.

They ran in a temporary folder, so the scripts name a made-up one. Change it before you run them. Never run them on real data.

| File | What it does |
|---|---|
| `harness/` | The small test program that calls the library (`speak`, `hub`, `v3`, `fuzz`, `parse`) |
| `box.sb`, `box-proxy.sb` | The earlier lock-down rules used for the attack tests: no internet, or internet only through the logging proxy |
| `lock.sh` | Tests the final lock-down rules exactly as written in [voice.sb](../../app/Voice/voice.sb): he must speak, and six ways out must be refused |
| `egress_proxy.py` | Writes down every address the library contacts |
| `evil_registry.py`, `evil_v3.py`, `attack.sh` | A fake download server that sends altered files, escaping paths, oversized files and a link that steals the access key |
| `checks.sh` | Runs the checks on the results |
| `fuzz0.json` to `fuzz2.json`, `fuzz.sh`, `fuzz2.sh`, `parse_rel.sh` | 125 hostile texts, and the scripts that feed them in |
| `voice-files.json`, `index-files/` | Every voice file with its fixed address, size and fingerprint |
| `plan.py`, `get.sh` | How the voice files were fetched for the tests |
| `FluidAudio-Package.swift` | The library's build file without the ready-made part we couldn't inspect |
| `gate.py`, `probe.py` | Shows that a Claude Code task waits for approval, and that reading stays inside one folder |
| `shot.py` | Takes pictures of a web page in Chrome without opening a window |
| `story.json`, `story-lines.json`, `lines.json`, `voice.sh` | The mockup's lines and how they were recorded |
