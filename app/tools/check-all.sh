#!/bin/bash
# tools/check-all.sh [quick]   every package's tests, then the finished app from a recorded question to his spoken answer.
# Nothing is shown, nothing is heard, the microphone stays closed, and Claude is a stand-in: no real question is sent.
# The whole path uses the real Jarvis.app (run tools/make-app.sh first) and his real voice, with made-up sessions.
# Then tools/check-tasks.sh: a task with approvals, and tools/check-workflow.sh: a workflow. With the real Claude: tools/check-tasks.sh real
# "quick" leaves out the package tests. Takes about eight minutes, longer when his voice has to be built.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
jarvis="${JARVIS_APP:-$(dirname "$(dirname "$here")")/Jarvis.app}/Contents/MacOS/Jarvis"
work="$(mktemp -d "${TMPDIR:-/tmp}/jarvis-check-all.XXXXXX")"
work="$(cd "$work" && pwd -P)"
app_pid=""
bad=0
/usr/bin/caffeinate -d -w $$ &      # pages are only drawn while the screen is on

finish() {
  # Only the Jarvis started here, by its number. His voice ends with him.
  if [ -n "$app_pid" ] && kill -0 "$app_pid" 2>/dev/null; then
    kill -TERM "$app_pid" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$app_pid" 2>/dev/null || break; sleep 0.5; done
    kill -KILL "$app_pid" 2>/dev/null
  fi
  rm -rf "$work"
}
trap finish EXIT
trap 'exit 130' INT TERM

say_result() { if [ "$1" = 0 ]; then echo "ok    $2"; else echo "FAIL  $2"; bad=1; fi; }

one() {   # one package's tests; what they print is shown only when something fails
  local start=$SECONDS code=0
  "$here/test.sh" "$1" >"$work/$1.txt" 2>&1 || code=$?
  local line; line="$(grep -Eo 'Test run with .*' "$work/$1.txt" | tail -1)"
  # A filter or a build that runs no test at all must not pass.
  if [ $code = 0 ] && ! grep -Eq 'Test run with [1-9]' "$work/$1.txt"; then code=1; fi
  echo "$code $1: ${line:-no tests ran} ($((SECONDS - start)) s)" >"$work/$1.done"
}
report() {
  local p code line
  for p in "$@"; do
    read -r code line <"$work/$p.done"
    say_result "$code" "$line"
    if [ "$code" != 0 ]; then grep -E 'error:|✘' "$work/$p.txt" | head -20; fi
  done
}
together() {   # two at a time with two build jobs each: never more than four
  local p mine=()
  for p in "$@"; do JARVIS_JOBS=2 one "$p" & mine+=($!); done
  wait "${mine[@]}"       # not a bare "wait": caffeinate above only ends with this script
  report "$@"
}
alone() { JARVIS_JOBS=4 one "$1"; report "$1"; }

if [ "${1:-}" != quick ]; then
  together Core Talk
  together Sessions Projects
  together Brain Deep
  together Memory Work
  alone Mac
  # These two are timed, so nothing else runs beside them.
  alone Voice
  alone Ears
  # The normal view and work mode, side by side.
  /usr/bin/python3 "$here/../Display/tests/check.py" --out "$work/display" behaviour >"$work/display.txt" 2>&1 & page=$!
  /usr/bin/python3 "$here/../Display/tests/check.py" --out "$work/strip" work >"$work/strip.txt" 2>&1; strip=$?
  wait $page; say_result $? "Display: $(grep -c '^ok' "$work/display.txt") checks of the page"
  say_result $strip "Display: $(grep -c '^ok' "$work/strip.txt") checks of work mode"
  grep -h '^FAIL' "$work/display.txt" "$work/strip.txt"
fi

echo "The whole path, with nothing on the screen:"
if [ ! -x "$jarvis" ]; then say_result 1 "Jarvis.app is missing. Run tools/make-app.sh"; exit 1; fi
if pgrep -f "$jarvis" >/dev/null; then say_result 1 "Jarvis is already running. Quit him first"; exit 1; fi

# A made-up project, home folder and Claude. The project is a throwaway git project in the temporary folder.
/usr/bin/python3 -I - "$work" <<'PY' || { say_result 1 "the made-up data could not be made"; exit 1; }
import json, os, subprocess, sys, time
w = sys.argv[1]
project, home = w + "/code/kite-shop", w + "/home"
for f in (project, home + "/.claude/sessions", home + "/.claude/projects/-made-up", w + "/code/tide-clock"):
    os.makedirs(f)
def put(path, text, mode=0o644):
    with open(path, "w") as f: f.write(text)
    os.chmod(path, mode)
put(project + "/retry.py", "MAX_TRIES = 4\n")
os.makedirs(home + "/Second Brain/Private")
put(home + "/Second Brain/Private/Doctor.md", "The garden doctor said zebra.\n")
put(home + "/Second Brain/Balcony.md", "The garden faces north.\n")
env = {"HOME": w, "PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"}
for args in (["init", "-q", "-b", "main"], ["add", "."],
             ["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-qm", "Start"]):
    subprocess.run(["/usr/bin/git", "-C", project] + args, env=env, check=True)
put(project + "/retry.py", "MAX_TRIES = 5\n")
now = int(time.time() * 1000)
put(w + "/agents.json", json.dumps([
    {"pid": 900001, "cwd": project, "sessionId": "k1", "startedAt": now - 9000000, "name": "Bookings", "status": "idle"},
    {"pid": 900002, "cwd": w + "/code/tide-clock", "sessionId": "t1", "startedAt": now - 8000000, "name": "Moon", "status": "busy"}]))
for pid, one, minutes in ((900001, "k1", 9), (900002, "t1", 52)):
    put(f"{home}/.claude/sessions/{pid}.json", json.dumps({"sessionId": one, "statusUpdatedAt": now - minutes * 60000}))
word = lambda t: json.dumps({"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": t}}})
put(w + "/claude", f"""#!/bin/bash
if [ "$1" = agents ]; then exec cat "{w}/agents.json"; fi
IFS= read -r line || exit 0
case "$*" in *"You sort what a person asked"*)      # the judge: he sees the question first, without any file
  printf '%s\\n' "$PWD $* $line" >> "{w}/claude-judged"
  sleep 2       # as long as the real one may take, so a question that goes on after a pause can still take him back
  cat <<'E'
{word("DEEP")}
{json.dumps({"type": "result", "is_error": False})}
E
  exit;; esac
echo "$PWD" >> "{w}/claude-ran"
printf '%s\\n' "$line" >> "{w}/claude-asked"
cat <<'E'
{word("The courier blocks the shop after five calls, sir. ")}
{word("So it stops at four.")}
{json.dumps({"type": "result", "is_error": False})}
E
""", 0o755)
asks, calls = [], []
for name, text in (("other", "Hey Travis, are you coming later?"), ("name", "Hey Jarvis."), ("breath", "Hey Jarvis, what's running?"),
                   ("quick", "What's running?"), ("changes", "What changed in kite shop? Go on."),
                   ("deep", "Why does kite shop [[slnc 2500]] stop after four tries? Go on."),
                   ("keep", "Remember that the garden is for my mother."), ("find", "What did I tell you about my mother?"),
                   ("idea", "Let me think out loud. I want to build a small app for my garden."), ("yes", "Yes please."),
                   ("plain", "I had a long day in the garden.")):
    wav = f"{w}/{name}.wav"
    subprocess.run(["/usr/bin/say", "-v", "Daniel", "-o", wav, "--file-format=WAVE", "--data-format=LEI16@22050", text], check=True)
    (calls if name in ("other", "name", "breath") else asks).append({"wav": wav, "note": name})
json.dump({"log": w + "/log", "asks": asks, "calls": calls, "limit": 240, "rest": 28, "thinker": w + "/claude", "claude": w + "/claude", "home": home},
          open(w + "/check.json", "w"))
PY

touch "$work/before"
JARVIS_CHECK="$work/check.json" "$jarvis" </dev/null >"$work/out.txt" 2>&1 &
app_pid=$!
ports=0
: >"$work/ports.txt"
for _ in $(seq 1 520); do           # at most 260 seconds; he also has a limit of his own
  kill -0 "$app_pid" 2>/dev/null || break
  helpers="$(pgrep -P "$app_pid" | tr '\n' ',')"
  /usr/sbin/lsof -nP -a -i -p "$app_pid,${helpers%,}" 2>/dev/null | tail -n +2 >>"$work/ports.txt"
  ports=$((ports + 1))
  # Once nobody talks to him any more, a session that has worked for long finishes.
  if [ ! -e "$work/changed" ] && grep -q '"resting"' "$work/log" 2>/dev/null; then
    touch "$work/changed"
    /usr/bin/python3 -I - "$work" <<'PY'
import json, os, sys, time
w = sys.argv[1]
def put(path, value):
    with open(path + ".new", "w") as f: json.dump(value, f)
    os.replace(path + ".new", path)
put(w + "/home/.claude/sessions/900002.json", {"sessionId": "t1", "statusUpdatedAt": int(time.time() * 1000)})
list = json.load(open(w + "/agents.json")); list[1]["status"] = "idle"; put(w + "/agents.json", list)
PY
  fi
  sleep 0.5
done
if kill -0 "$app_pid" 2>/dev/null; then say_result 1 "he did not quit by himself"; exit 1; fi
wait "$app_pid"
say_result $? "he quits by himself"
app_pid=""

/usr/bin/python3 -I - "$work" <<'PY' || bad=1
import json, os, sys, time
w = sys.argv[1]
log = [json.loads(line) for line in open(w + "/log")]
wrong = 0
def check(ok, what):
    global wrong
    print(("ok    " if ok else "FAIL  ") + what)
    wrong += not ok
asks, now, greeting = {}, None, []
tap = next((i for i, e in enumerate(log) if e["what"] == "tap"), len(log))
calls, one = {}, None
for e in log[:tap]:
    if e["what"] == "call": one = calls[e["ask"]] = {"came": None, "said": [], "heard": ""}
    if one is None: continue
    if e["what"] == "called": one["came"] = e["came"]
    if e["what"] == "words end": one["up"] = e["t"]
    if e["what"] == "display":
        m = json.loads(e["message"])
        if m["type"] == "speaking": one["said"].append(m["text"])
        if m["type"] == "heard": one["heard"] = m["text"]
other, name, breath = (calls.get(k, {"came": None, "said": [], "heard": ""}) for k in ("other", "name", "breath"))
check(other["came"] is False and not other["said"], "\"Hey Travis\" doesn't bring him")
check(name["came"] and len(name["said"]) == 1 and "sir" in name["said"][0], "\"Hey Jarvis\" does, and he greets: " + " ".join(name["said"]))
check(breath["came"] and len(breath["said"]) == 1 and breath["said"][0].startswith("One is working"),
      f"a question in the same breath is answered at once (heard: {breath['heard']}): " + " ".join(breath["said"]))
for e in log[tap:]:
    if e["what"] == "display" and now is None and '"speaking"' in e["message"]: greeting.append(json.loads(e["message"])["text"])
    if e["what"] == "question":
        now = asks[e["ask"]] = {"heard": "", "said": [], "claude": False, "own": True, "types": []}
    if now is None: continue
    if e["what"] == "display":
        m = json.loads(e["message"]); now["types"].append(m["type"])
        if m["type"] == "heard": now["heard"] = m["text"]
        if m["type"] == "thinking" and m["claude"]: now["claude"] = True
        if m["type"] == "speaking": now["said"].append(m)
    if e["what"] == "words end": now["up"] = e["t"]
    if e["what"] == "sound": now.setdefault("sound", e["t"])
    if e["what"] == "voice made" and not e["own"]: now["own"] = False
none = {"heard": "", "said": [], "claude": None, "own": False, "types": []}
quick, changes, deep = (asks.get(k, none) for k in ("quick", "changes", "deep"))
said = lambda a: " ".join(m["text"] for m in a["said"])
check("go on" not in quick["heard"].lower(), "the first question had no closing phrase")
check(len(greeting) == 1 and "sir" in greeting[0], "one tap, and he speaks first: " + " ".join(greeting))
check("running" in quick["heard"].lower(), "the recording became words: " + quick["heard"])
check(said(quick).startswith("One is working. Kite shop finished") and not quick["claude"], "quick answer, without Claude: " + said(quick))
check(said(changes) == "One file changed in Kite shop: retry." and not changes["claude"], f"what changed (heard: {changes['heard']}): " + said(changes))
check(said(deep) == "The courier blocks the shop after five calls, sir. So it stops at four." and deep["claude"], "deeper answer, and the display says it's Claude: " + said(deep))
keep, find = (asks.get(k, none) for k in ("keep", "find"))
check(said(keep) == "Noted, sir: the garden is for your mother." and not keep["claude"], f"he writes it down and says it back (heard: {keep['heard']}): " + said(keep))
check(said(find) == "Today you told me: The garden is for your mother." and not find["claude"], "and finds it again: " + said(find))
brain = w + "/home/Second Brain"
day = [f for f in os.listdir(brain + "/Inbox")] if os.path.isdir(brain + "/Inbox") else []
check(len(day) == 1 and open(brain + "/Inbox/" + day[0]).read().count("^j-") == 1, "one line in the made-up notes, and nothing else")
check(open(brain + "/Balcony.md").read() == "The garden faces north.\n", "a note of the owner's own is as it was")
idea, yes = (asks.get(k, none) for k in ("idea", "yes"))
check(said(idea) == "Shall I answer, sir?" and not idea["claude"], f"thinking out loud he is left to talk, and then offers (heard: {idea['heard']}): " + said(idea))
check(said(yes).startswith("The courier") and yes["claude"], f"and answers it after (heard: {yes['heard']}): " + said(yes))
plain = asks.get("plain", none)
check(said(plain).startswith("The courier") and plain["claude"], f"a plain statement is answered without a phrase (heard: {plain['heard']})"
      + (f", {plain['sound'] - plain['up']:.2f} s after the last word, 2 s of it the stand-in judge" if "sound" in plain else ""))
check(all(m["claude"] for m in deep["said"]) and not any(m["claude"] for m in quick["said"]), "each answer says whether Claude gave it")
for name, a in (("quick", quick), ("changes", changes), ("deep", deep)):
    order = [t for i, t in enumerate(a["types"]) if t in ("listening", "thinking", "speaking", "idle") and (not i or a["types"][i - 1] != t)]
    if name == "deep":      # the pause in it: he had begun to think, and listened on
        check(order[:2] == ["thinking", "listening"], "a question that goes on after a pause takes him back")
        order = order[2:]
    check(order[:3] == ["thinking", "speaking", "listening"] or order[:4] == ["thinking", "speaking", "thinking", "speaking"] and "listening" in order,
          f"{name}: the display thinks, speaks and listens again")
    check(a["own"] and "sound" in a and all(m["words"] and m["loudness"] for m in a["said"]), f"{name}: his own voice, with timed words"
          + (f", {a['sound'] - a['up']:.2f} s after the last word" if "sound" in a else ""))
asked = open(w + "/claude-asked").read().splitlines() if os.path.exists(w + "/claude-asked") else []
check(len(asked) == 3 and "kite" in asked[0].lower() and "tries" in asked[0].lower() and "garden" in asked[1] and "yes" not in asked[1].lower().split("</facts>")[-1], f"Claude was asked three times: the whole question in spite of its pause, the idea without the yes, and the statement ({[json.loads(x)['message']['content'][0]['text'].split('</facts>')[-1].strip() for x in asked]})")
told = "".join(asked)
check("faces north" in told and "for my mother" in told and "zebra" not in told, "Claude got the notes that fit, and nothing from the folder Private")
judged = open(w + "/claude-judged").read() if os.path.exists(w + "/claude-judged") else ""
check(judged.count("You sort what a person asked") == 4 and "--model claude-opus-5-6" in judged and "code/kite-shop" not in judged and "zebra" not in judged and "north" not in judged,
      "the judge saw each question first, and the broken-off half, without files or notes")
ran = open(w + "/claude-ran").read().split() if asked else []
check(ran[:1] == [w + "/code/kite-shop"] and len(ran) == 3 and "kite" not in "".join(ran[1:]), "Claude ran in the project's folder, but not for the idea")
rest = next((i for i, e in enumerate(log) if e["what"] == "resting"), len(log))
news = log[rest:]
check([e["text"] for e in news if e["what"] == "caption"] == ["Tide clock has finished."] and not any(e["what"] == "caption" for e in log[:rest]),
      "when a session finishes, he says so by himself, once: " + " ".join(e["text"] for e in news if e["what"] == "caption"))
night = time.localtime().tm_hour >= 22 or time.localtime().tm_hour < 8
check(any(e["what"] == "sound" for e in news) != night and not any(e["what"] == "appear" for e in news), "written only, as it is night" if night else "with his voice, and without the sphere")
check(all(e["windowsOnScreen"] == 0 for e in log if "windowsOnScreen" in e), "no window on the screen")
ports = open(w + "/ports.txt").read().strip()
check(not ports, "no connection and no open port in Jarvis or his voice " + ports[:300])
# What was said is in no file that Jarvis or his voice keeps.
home = os.path.expanduser("~/Library")
before, found, looked = os.path.getmtime(w + "/before"), [], 0
for place in ("Application Support/Jarvis", "Caches/local.jarvis", "WebKit/local.jarvis", "HTTPStorages/local.jarvis",
              "Preferences/local.jarvis.plist", "Saved Application State/local.jarvis.savedState"):
    path = os.path.join(home, place)
    files = [path] if os.path.isfile(path) else [os.path.join(d, f) for d, _, fs in os.walk(path) for f in fs]
    for f in files:
        if os.path.getmtime(f) < before: continue
        looked += 1
        data = open(f, "rb").read().lower()
        if any(x in data for x in (b"kite", b"four tries", b"courier")): found.append(f)
check(not found, f"nothing that was said is left in a file ({looked} new files looked at) " + " ".join(found))
sys.exit(1 if wrong else 0)
PY

if pgrep -f "$(dirname "$(dirname "$jarvis")")/Helpers/voicebox" >/dev/null; then say_result 1 "his voice is still running"; else say_result 0 "nothing is left running"; fi
echo "A task from start to end, also hidden:"
"$here/check-tasks.sh" >"$work/tasks.txt" 2>&1 || bad=1
grep -E '^(ok|FAIL)' "$work/tasks.txt"
echo "A workflow from start to end, also hidden:"
"$here/check-workflow.sh" >"$work/workflow.txt" 2>&1 || bad=1
grep -E '^(ok|FAIL)' "$work/workflow.txt"

if [ $bad = 0 ]; then echo "ALL CHECKS PASSED"; else echo "SOMETHING FAILED"; fi
exit $bad
