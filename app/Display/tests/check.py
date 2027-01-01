"""Checks the built page the way the app uses it: messages go in through jarvis.receive, the page's own
animation loop does all the drawing, and the test only looks.

python3 check.py [--out FOLDER] [layout] [behaviour] [work] [speed] [safari]     (no names means all five)
"""
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time

here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent.parent / "tools"))
from shots import Chrome, first_alpha  # noqa: E402

args = sys.argv[1:]
out = pathlib.Path(tempfile.gettempdir()) / "jarvis-display-check"
if "--out" in args:
    i = args.index("--out")
    out = pathlib.Path(args[i + 1])
    del args[i:i + 2]
out.mkdir(parents=True, exist_ok=True)
parts = args or ["layout", "behaviour", "work", "speed", "safari"]

subprocess.run([sys.executable, str(here.parent / "build.py")], check=True, stdout=subprocess.DEVNULL)
url = "file://" + str(here.parent / "display.html")
M = json.loads((here / "messages.json").read_text())
failures = []


def check(ok, what):
    print(("ok    " if ok else "FAIL  ") + what, flush=True)
    if not ok:
        failures.append(what)


def fill(m):
    """Turns 'ago' into 'since' milliseconds, as the app sends it."""
    if isinstance(m, list):
        return [fill(x) for x in m]
    if not isinstance(m, dict):
        return m
    d = {k: fill(v) for k, v in m.items() if k != "ago"}
    if "ago" in m:
        d["since"] = int((time.time() - m["ago"]) * 1000)
    return d


def send(c, m):
    c.run(f"jarvis.receive({json.dumps(json.dumps(fill(m)))})")


def sessions(c, n):
    send(c, {"type": "sessions", "list": M["sessions"][str(n)]})


def stats(c):
    return c.run("return jarvis.stats()")


# A stand-in for the owner's own work, behind the page, so the pictures show how see-through it is.
DESKTOP = """
const d = document.createElement('div'); d.id = 'desk'; d.style.cssText = 'position:fixed;inset:0;z-index:-1;background:#f4f4f1;color:#222;font:15px/1.9 Menlo,monospace;padding:30px 60px;white-space:pre;overflow:hidden';
d.textContent = Array.from({length: 40}, (_, i) => '   ' + (i + 1) + '    def settle_batch(account, rows):  return [r for r in rows if r.total > 0]        # your own work, behind him').join('\\n');
document.body.prepend(d);
"""

# Every piece of text he is showing now: where it is and how big.
TEXT = """
const box = [], seen = e => { for (let n = e; n && n !== document.body; n = n.parentElement) { const s = getComputedStyle(n); if (s.display === 'none' || s.visibility === 'hidden' || +s.opacity < .1) return false; } return true; };
const add = (name, e) => { if (e && seen(e) && e.textContent.trim()) { const r = e.getBoundingClientRect(); box.push({ name, x: r.x, y: r.y, w: r.width, h: r.height }); } };
document.querySelectorAll('.m-l').forEach((e, i) => add('label ' + e.querySelector('b').textContent, e));
add('more', document.querySelector('.m-more')); add('panel', document.querySelector('.m-panel'));
const him = document.querySelector('.cap .him'); if (him && him.querySelector('span.on')) add('caption', him); for (const n of ['voice', 'was', 'you', 'picks', 'song', 'mark', 'hint']) add(n, document.querySelector('.cap .' + n));
let small = [], cut = [];
document.querySelectorAll('#words *').forEach(e => { if (!e.childNodes.length || !seen(e) || ![...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim())) return; if (parseFloat(getComputedStyle(e).fontSize) < 13) small.push(e.textContent); });
const p = document.querySelector('.m-panel'); if (p && seen(p)) { if (p.scrollWidth > p.clientWidth + 1) cut.push('panel is wider than its space'); if (p.scrollHeight > p.clientHeight + 1) cut.push('panel is taller than its space'); }
return { box, small, cut, w: innerWidth, h: innerHeight };
"""


def layout_check(c, name):
    r = c.run(TEXT)
    bad = list(r["cut"]) + [f"text under 13px: {t[:30]}" for t in r["small"]]
    b = r["box"]
    for a in b:
        if a["x"] < 0 or a["y"] < 0 or a["x"] + a["w"] > r["w"] + .5 or a["y"] + a["h"] > r["h"] + .5:
            bad.append(f"{a['name']} leaves the screen")
    for i, a in enumerate(b):
        for z in b[i + 1:]:
            if min(a["x"] + a["w"], z["x"] + z["w"]) - max(a["x"], z["x"]) > 2 and min(a["y"] + a["h"], z["y"] + z["h"]) - max(a["y"], z["y"]) > 2:
                bad.append(f"{a['name']} overlaps {z['name']}")
    check(not bad, f"{name}: nothing overlaps, is cut off or is under 13px" + (f" ({'; '.join(bad[:4])})" if bad else ""))


def picture(c, name, wait):
    time.sleep(wait)
    layout_check(c, name)
    c.shot(str(out / f"{name}.jpg"))


def start(c, w, h, dpr=1, desk=True):
    c.open(url, w, h, dpr)
    check(stats(c)["error"] is None, f"page starts at {w}x{h}" + (f" ({stats(c)['error']})" if stats(c)["error"] else ""))
    if desk:
        c.run(DESKTOP)


def finish(c, label):
    check(not c.errors and not c.dialogs, f"{label}: no script errors" + (f" ({(c.errors + c.dialogs)[0][:600]})" if c.errors or c.dialogs else ""))


def layout():
    for w, h in ((1470, 919), (1280, 720), (1728, 1000)):
        tag = f"{w}x{h}"
        with Chrome() as c:
            start(c, w, h)
            for n in (0, 1, 5, 8, 12):
                sessions(c, n)
                send(c, M["listening"])
                send(c, {**M["overview"], "text": "Here they are.", "words": [], "loudness": []})
                send(c, M["idle"])
                picture(c, f"{tag}-idle-{n}", 2.6)
                got = stats(c)
                check(got["count"] == min(n, 8), f"{tag}: {n} sessions make {min(n, 8)} knots")
            more = c.run("const e = document.querySelector('.m-more'); return e.hidden ? '' : e.textContent")
            check(more == "and 4 more", f"{tag}: 12 sessions read 'and 4 more'")
            sessions(c, 5)
            send(c, M["listening"]); send(c, M["level"]); send(c, M["heard"])
            picture(c, f"{tag}-listening", 1.2)
            send(c, M["thinking"])
            picture(c, f"{tag}-thinking", 1.2)
            send(c, M["overview"])
            picture(c, f"{tag}-overview", 3.2)
            for kind in ("session", "waiting", "approval"):
                send(c, M["listening"])
                time.sleep(.6)
                send(c, M[kind])
                picture(c, f"{tag}-{kind}", 3.4)
            sessions(c, 12)
            send(c, M["listening"]); time.sleep(.6); send(c, M["session"])
            picture(c, f"{tag}-session-12", 3.0)
            send(c, M["listening"]); send(c, M["idle"]); send(c, M["news"])
            picture(c, f"{tag}-news", 2.0)
            for name, text in LONG.items():
                send(c, M["listening"]); send(c, {"type": "heard", "text": ASKED}); send(c, {"type": "thinking", "claude": False, "by": "Groq"})
                if name == "one":
                    picture(c, f"{tag}-asking", .8)
                send(c, {"type": "speaking", "text": text, "claude": False, "by": "Groq", "panel": {"kind": "none"}})
                picture(c, f"{tag}-answer-{name}", 1.6)
                check(labels(c) == 0, f"{tag}: a general answer ({name}) shows no project names")
                send(c, M["idle"])
                picture(c, f"{tag}-answered-{name}", 1.0)
            finish(c, tag)


ASKED = "Hey, why do cats purr when they sit on the keyboard and I'm trying to work?"
LONG = {"one": "To show they're content, sir. Or to calm themselves, much like a hummed tune.",
        "four": "A purr starts in the brain, which makes the muscles of the voice box twitch some twenty-five times a second. Each twitch opens and closes "
                "the gap between the vocal cords, so the breath flutters both in and out. Cats do it when they are content, but also when they are hurt "
                "or frightened, perhaps because it calms them. Some researchers think the slow vibration even helps bones to mend, though that is far from proven.",
        "endless": "word " * 110}


def labels(c):
    return c.run("return [...document.querySelectorAll('.m-l')].filter(e => { const s = getComputedStyle(e); return s.display !== 'none' && +s.opacity > .05; }).length")


def work():
    """Work mode: the slim strip over the owner's own work."""
    him = "return document.querySelector('.cap .him').textContent"
    for w, h in ((1470, 919), (1280, 720), (1728, 1000)):
        tag = f"work-{w}x{h}"
        with Chrome() as c:
            start(c, w, h)
            sessions(c, 5)
            c.run("jarvis.floor(70)")
            send(c, {"type": "view", "small": True})
            check(stats(c)["frames"] == 0, f"{tag}: choosing the view alone does not wake him")
            send(c, M["listening"]); send(c, M["level"]); send(c, M["heard"])
            picture(c, f"{tag}-listening", 1.2)
            strip = "const r = document.querySelector('.cap').getBoundingClientRect(); return [r.x, r.y, r.width, r.height, innerWidth, innerHeight]"
            x, y, sw, sh, iw, ih = c.run(strip)
            check(sw <= 700 and sh <= 190 and abs(x + sw / 2 - iw / 2) < 1 and abs(ih - y - sh - 86) < 1, f"{tag}: a slim strip in the middle, clear of the Dock ({sw:.0f}x{sh:.0f})")
            check(first_alpha(c.png()) == 255, f"{tag}: the owner's own work is not darkened")
            for name, text in LONG.items():
                send(c, M["listening"]); send(c, {"type": "heard", "text": ASKED}); send(c, {"type": "thinking", "claude": False, "by": "Groq"})
                if name == "one":
                    picture(c, f"{tag}-asking", .8)
                send(c, {"type": "speaking", "text": text, "claude": False, "by": "Groq", "panel": {"kind": "none"}})
                picture(c, f"{tag}-answer-{name}", 1.6)
                send(c, M["idle"])
                picture(c, f"{tag}-answered-{name}", 1.0)
                check(c.run(strip)[3] <= 190, f"{tag}: the strip stays slim with the answer '{name}' ({c.run(strip)[3]:.0f} high)")
            send(c, {"type": "speaking", "text": "Blinding Lights, sir. Do keep the dancing tasteful.", "claude": False, "panel": {"kind": "none"}, "note": "Blinding Lights, The Weeknd. In Tunebox"})
            picture(c, f"{tag}-song", .6)
            send(c, {"type": "speaking", "text": "Jeff Buckley or Leonard Cohen, sir?", "claude": False, "panel": {"kind": "none"}, "choices": ["Jeff Buckley", "Leonard Cohen"]})
            picture(c, f"{tag}-choices", .6)
            check(c.run(strip)[3] <= 190, f"{tag}: the strip stays slim with a choice")
            pick_second(c, f"{tag}: ")
            rects = [json.loads(t) for t in c.run("return jarvis.sent") if '"shape"' in t][-1]["rects"]
            check(len(rects) == 1 and abs(rects[0][2] - sw) < 3, f"{tag}: the strip catches clicks and nothing else does ({rects})")
            send(c, M["session"])
            picture(c, f"{tag}-session", 1.6)
            check(c.run("return getComputedStyle(document.querySelector('.m-panel')).visibility") == "hidden" and labels(c) == 0, f"{tag}: no panel and no names in the strip")
            long = json.loads(json.dumps(M["approval"]))
            long["panel"]["approval"].update(exact="rm -rf build && echo " + "very-long-argument " * 60, claim="Cleans the build folder. " * 12)
            for name, m in (("approval", M["approval"]), ("approval-long", long)):
                send(c, M["listening"]); send(c, m)
                picture(c, f"{tag}-{name}", 2.0)
                yes = c.run("const r = document.querySelector('.yes').getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]")
                rects = [json.loads(t) for t in c.run("return jarvis.sent") if '"shape"' in t][-1]["rects"]
                check(any(a <= yes[0] <= a + d and b <= yes[1] <= b + e for a, b, d, e in rects) and c.run(f"return document.elementFromPoint({yes[0]}, {yes[1]}).className") == "yes",
                      f"{tag}: {name} has a button that can be clicked")
            send(c, {"type": "view", "small": False})
            send(c, M["overview"])
            picture(c, f"{tag}-back", 2.4)
            check(224 <= stage_alpha(c) <= 255 and c.run("return document.getElementById('gl').getBoundingClientRect().width") == w and labels(c) == 5, f"{tag}: back in the normal view everything is there again")
            send(c, {"type": "view", "small": True}); send(c, M["idle"]); time.sleep(9.5)
            a = stats(c)["frames"]; time.sleep(.5)
            check(not stats(c)["visible"] and stats(c)["frames"] == a, f"{tag}: the strip goes too when nobody talks")
            finish(c, tag)


def pick_second(c, tag):
    """Clicks the second of two buttons, as the owner would."""
    at = "const b = [...document.querySelectorAll('.pick')].map(e => { const r = e.getBoundingClientRect(); return [r.x, r.y, r.width, r.height]; }); return b"
    b = c.run(at)
    rects = [json.loads(t) for t in c.run("return jarvis.sent") if '"shape"' in t][-1]["rects"]
    x, y = b[1][0] + b[1][2] / 2, b[1][1] + b[1][3] / 2
    check(len(b) == 2 and all(r[3] >= 44 for r in b) and any(q[0] <= x <= q[0] + q[2] and q[1] <= y <= q[1] + q[3] for q in rects), f"{tag}two buttons, big enough and inside a shape that catches clicks ({b})")
    before = len([t for t in c.run("return jarvis.sent") if '"click"' in t])
    for _ in range(2):
        for kind in ("mousePressed", "mouseReleased"):
            c.call("Input.dispatchMouseEvent", type=kind, x=x, y=y, button="left", clickCount=1)
    time.sleep(.3)
    clicks = [json.loads(t) for t in c.run("return jarvis.sent") if '"click"' in t][before:]
    check(clicks == [{"type": "click", "approve": True, "id": "choice-1"}] and c.run(at) == [], f"{tag}a click picks once, and the buttons go ({clicks})")


def stage_alpha(c):
    return first_alpha(c.png())


def behaviour():
    with Chrome() as c:
        start(c, 1470, 919, desk=False)
        time.sleep(1)
        check(first_alpha(c.png()) == 0 and stats(c)["frames"] == 0, "before he is called the page is fully see-through and draws nothing")
        sessions(c, 5)
        time.sleep(.5)
        check(stats(c)["frames"] == 0, "a session list alone does not wake him")
        send(c, M["listening"])
        time.sleep(1.5)
        a = first_alpha(c.png())
        check(224 <= a <= 232, f"shown, the dark veil is 88% (alpha {a} of 255)")

        mark = "const e = document.querySelector('.cap .mark'); return !!e && getComputedStyle(e).display !== 'none' && getComputedStyle(e).opacity === '1' ? e.textContent : ''"
        who = "return document.querySelector('.cap .voice span').textContent"
        for name, by in (("session", "From Claude"), ("overview", ""), ("session", "From Claude"), ("approval", "")):
            send(c, M[name])
            time.sleep(.5)
            check(c.run(mark) == "" and c.run(who) == "Jarvis", f"while he speaks nobody else is named ({name})")
            send(c, M["idle"]); time.sleep(.9)
            check(c.run(mark) == by, f"afterwards the maker reads '{by}' ({name}: '{c.run(mark)}')")

        for message, says in (({"type": "thinking", "claude": False, "by": "Groq"}, "Asking Groq"), ({"type": "thinking", "claude": True}, "Asking Claude"), ({"type": "thinking", "claude": False}, "Thinking"), (M["listening"], "Listening")):
            send(c, message); time.sleep(.3)
            check(c.run(who) == says and c.run(mark) == "", f"he says '{says}' ({c.run(who)})")
        send(c, M["heard"]); time.sleep(.2)
        check(c.run(who) == "You", "while the owner talks it reads 'You'")

        # An answer comes in sentences. They stand together while they fit, under the question.
        part = lambda text, **more: {"type": "speaking", "text": text, "claude": False, "by": "Groq", "panel": {"kind": "none"}, **more}
        texts = "return ['was', 'you', 'him'].map(n => { const e = document.querySelector('.cap .' + n); return getComputedStyle(e).display === 'none' ? '' : e.textContent; })"
        send(c, {"type": "thinking", "claude": False, "by": "Groq"})
        send(c, part("Because of the air, sir.")); time.sleep(.3)
        check(c.run(texts) == ["", "what's happening in ledger", "Because of the air, sir."], f"the question stays above the answer ({c.run(texts)})")
        send(c, part("Blue light scatters most.")); time.sleep(.3)
        check(c.run(texts)[2] == "Because of the air, sir. Blue light scatters most.", f"the next sentence joins the first ({c.run(texts)[2]})")
        send(c, part("The rest of it goes straight on, which is why the sun itself looks yellow and why the sky turns red when the light has a long way to go through all of that air.")); time.sleep(.3)
        check(c.run(texts)[2].startswith("The rest of it"), "a sentence that doesn't fit begins a new caption")
        send(c, M["idle"]); send(c, M["listening"]); send(c, {"type": "heard", "text": "and at night"}); time.sleep(.3)
        got = c.run(texts)
        check(got[0].startswith("The rest of it") and got[1:] == ["and at night", ""], f"his last words stay, dimmed, over the next question ({got})")
        send(c, {"type": "thinking", "claude": False}); send(c, part("Then there is no light to scatter.")); time.sleep(.3)
        check(c.run(texts) == ["", "and at night", "Then there is no light to scatter."], "and go when he answers it")

        # Music: what he is doing, the song under his words at once, and two buttons when he has to ask.
        send(c, {"type": "heard", "text": "play hallelujah"}); send(c, {"type": "thinking", "claude": False, "doing": "Finding it for Tunebox"}); time.sleep(.3)
        check(c.run(who) == "Finding it for Tunebox", f"he shows what he is doing ({c.run(who)})")
        send(c, part("One moment, sir.", by=None)); send(c, M["idle"]); send(c, {"type": "thinking", "claude": False, "doing": "Finding it for Tunebox"}); time.sleep(.3)
        check(c.run(who) == "Finding it for Tunebox" and c.run(texts)[1] == "play hallelujah", f"also after he has said something, with the request still there ({c.run(texts)})")
        song = "const e = document.querySelector('.cap .song'); return getComputedStyle(e).display === 'none' ? '' : e.textContent"
        send(c, part("Hallelujah, sir.", by=None, note="Hallelujah, <b>Jeff</b> Buckley. In Tunebox")); time.sleep(.3)
        check(c.run(song) == "Hallelujah, <b>Jeff</b> Buckley. In Tunebox", f"the song stands under his words while he speaks ({c.run(song)})")
        layout_check(c, "song"); c.shot(str(out / "song.jpg"))
        send(c, M["listening"]); send(c, part("Jeff Buckley or Leonard Cohen, sir?", by=None, choices=["Jeff Buckley", "Leonard Cohen"])); time.sleep(.4)
        check(c.run(song) == "", "the song goes with the next words")
        layout_check(c, "choices"); c.shot(str(out / "choices.jpg"))
        send(c, M["listening"]); time.sleep(.3)
        pick_second(c, "")

        # In a conversation his last answer stays while he listens, until the owner says something new.
        shown = "const v = s => { const e = document.querySelector(s); return !!e && getComputedStyle(e).display !== 'none' && e.textContent !== '' }; return [v('.cap .him'), v('.cap .you'), jarvis.scene.live.panel() !== null]"
        send(c, M["session"]); time.sleep(.3); send(c, M["listening"]); time.sleep(.3)
        check(c.run(shown) == [True, True, True] and stats(c)["mode"] == "listening", f"the question, his answer and panel stay while he listens ({c.run(shown)})")
        idea = " ".join(f"word{i}" for i in range(400))
        send(c, {"type": "heard", "text": idea}); time.sleep(.3)
        check(c.run(shown) == [False, True, False], f"they go when the owner talks again ({c.run(shown)})")
        you = c.run("return document.querySelector('.cap .you').textContent")
        check(you.endswith("word399") and len(you) < 160, f"of a long idea the newest words are shown ({len(you)} letters)")
        lit = "const e = document.querySelector('.cap .hint'), r = e.getBoundingClientRect(); return [getComputedStyle(e).opacity === '1', r.bottom <= innerHeight]"
        check(not c.run(lit)[0], "no hint while the owner is talking")
        time.sleep(2); send(c, {"type": "heard", "text": idea + "."}); time.sleep(2.6)
        check(c.run(lit) == [True, True], f"after four quiet seconds he shows how to hand over ({c.run(lit)})")
        layout_check(c, "long-idea")
        c.shot(str(out / "hint.jpg"))
        send(c, {"type": "heard", "text": idea + " more"}); time.sleep(.5)
        check(not c.run(lit)[0], "the hint goes when the owner talks on")

        # Approve: one click event, buttons off, and the clickable parts reported.
        send(c, M["listening"]); send(c, M["approval"])
        time.sleep(1.5)
        rects = [json.loads(x) for x in c.run("return jarvis.sent") if '"shape"' in x][-1]["rects"]
        yes = c.run("const r = document.querySelector('.yes').getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]")
        check(any(x <= yes[0] <= x + w and y <= yes[1] <= y + h for x, y, w, h in rects), "the Approve button is inside a shape that catches clicks")
        for kind in ("mousePressed", "mouseReleased"):
            c.call("Input.dispatchMouseEvent", type=kind, x=yes[0], y=yes[1], button="left", clickCount=1)
        time.sleep(.4)
        clicks = [json.loads(x) for x in c.run("return jarvis.sent") if '"click"' in x and "choice-" not in x]
        check(clicks == [{"type": "click", "approve": True, "id": "a-1"}], f"clicking Approve sends one click ({clicks})")
        check(c.run("return [...document.querySelectorAll('.acts button')].every(b => b.disabled)"), "the buttons are off after a click")
        c.shot(str(out / "approved.jpg"))

        # An approval that nobody has decided stays, also while the owner talks. A decided one goes like everything else.
        send(c, M["listening"]); send(c, M["approval"]); time.sleep(1)
        send(c, M["listening"]); send(c, {"type": "heard", "text": "approve"}); time.sleep(.6)
        check(c.run("return !!live.panel() && live.panel().kind === 'approval'"), "the approval stays in view while the owner answers")
        send(c, M["idle"]); time.sleep(10)
        check(stats(c)["visible"], "an undecided approval doesn't fade after 8 seconds")
        c.run("jarvis.choose(false, 'a-1')"); time.sleep(10)
        check(not stats(c)["visible"], "once decided it does")
        send(c, M["listening"])

        # Hostile and awkward titles.
        nasty = {"html": "<img src=x onerror=alert(1)>", "long": "Rewrite the whole importer so that it copes with every odd file we ever get x",
                 "emoji": "Ship it \U0001F680\U0001F525\u2728 " * 5, "arabic": "إصلاح المدفوعات المكررة في واجهة دفتر الحسابات قبل نهاية الأسبوع القادم",
                 "word": "a" * 80}
        for name, title in nasty.items():
            one = dict(M["sessions"]["5"][0], title=title, project=title, doing=title)
            send(c, {"type": "sessions", "list": [one] + M["sessions"]["5"][1:]})
            send(c, M["listening"]); send(c, {**M["overview"], "text": "Here they are.", "words": [], "loudness": []}); send(c, M["idle"])
            time.sleep(1.8)
            label = c.run("return [...document.querySelectorAll('.m-l b')].map(e => e.textContent)")
            check(title in label, f"title '{name}' shows on its label as plain text")
            layout_check(c, f"label-{name}")
            panel = json.loads(json.dumps(M["session"]))
            panel["panel"]["session"].update(title=title, project=title, doing=title)
            panel["panel"]["project"].update(branch=title, changes=[{"path": "src/" + title, "added": 1, "removed": 2, "isNew": True}])
            send(c, panel)
            time.sleep(1.6)
            check(c.run("return document.querySelector('.m-panel h2').textContent") == title, f"title '{name}' shows in the panel as plain text")
            layout_check(c, f"panel-{name}")
            c.shot(str(out / f"title-{name}.jpg"))
        check(c.run("return document.querySelectorAll('#words img').length") == 0 and not c.dialogs, "no title became markup or ran")
        send(c, "not json")
        c.run("jarvis.receive('{'); jarvis.receive('null'); jarvis.receive('{\"type\":\"unknown\"}')")

        # A long command with a hidden character, on the smallest screen: all of it can be read, and the buttons stay in view.
        c.size(1280, 720, 1)
        long = json.loads(json.dumps(M["approval"]))
        long["panel"]["approval"].update(exact="rm -rf build \u202e&& echo " + "very-long-argument " * 60, claim="Cleans the build folder. " * 12,
                                         project="a-project-with-a-very-long-name-that-wraps-onto-two-lines")
        send(c, M["listening"]); send(c, long)
        time.sleep(2.5)
        got = c.run("const p = document.querySelector('.m-panel'), pre = p.querySelector('pre'), y = p.querySelector('.acts').getBoundingClientRect(), r = p.getBoundingClientRect();"
                    "return { text: pre.textContent, note: !p.querySelector('.longer').hidden, inView: y.top >= r.top && y.bottom <= r.bottom + 1 }")
        check("\u27e8U+202E\u27e9" in got["text"] and "\u202e" not in got["text"], "a character that turns text around is written out")
        check(got["note"] and got["text"].count("very-long-argument") == 60, "a long command is all there, and he says there is more to scroll")
        check(got["inView"], "Approve and Refuse stay in view with a long command at 1280x720")
        c.shot(str(out / "approval-long.jpg"))
        c.size(1470, 919, 1)

        # A short stall must not cost sharpness.
        c.size(1470, 919, 2)
        sessions(c, 5)
        send(c, M["listening"])
        time.sleep(2.5)
        c.run("for (let i = 0; i < 12; i++) { const t = performance.now(); while (performance.now() - t < 80); await new Promise(r => requestAnimationFrame(r)); }")
        time.sleep(3)
        check(stats(c)["dpr"] == 2, f"a brief hiccup leaves full sharpness (dpr {stats(c)['dpr']})")

        # Reduced motion.
        c.call("Emulation.setEmulatedMedia", features=[{"name": "prefers-reduced-motion", "value": "reduce"}])
        send(c, M["listening"]); send(c, M["session"])
        time.sleep(1.5)
        c.shot(str(out / "reduced-motion.jpg"))
        check(stats(c)["visible"], "with reduced motion he still answers")
        c.call("Emulation.setEmulatedMedia", features=[])

        # Ten seconds after idle, nothing is drawn.
        send(c, M["idle"])
        time.sleep(7)
        check(stats(c)["visible"], "he is still there 7 seconds after idle")
        time.sleep(3)
        a = stats(c)["frames"]
        time.sleep(1)
        b = stats(c)
        check(b["frames"] == a and not b["running"], f"ten seconds after idle it draws 0 frames a second ({b['frames'] - a})")
        c.size(1470, 919, 1)
        time.sleep(.3)
        check(first_alpha(c.png()) == 0, "hidden, the page is fully see-through")
        send(c, M["listening"])
        time.sleep(.6)
        check(stats(c)["running"], "the next key press wakes him again")
        finish(c, "behaviour")


def speed():
    probe = ("const t = []; let last = performance.now(); await new Promise(done => { const f = now => { t.push(now - last); last = now; "
             "t.length < %d ? requestAnimationFrame(f) : done(); }; requestAnimationFrame(f); }); t.shift(); t.sort((a, b) => a - b); "
             "return { p50: t[t.length >> 1], p95: t[Math.floor(t.length * .95)], max: t[t.length - 1], n: t.length }")
    with Chrome() as c:
        start(c, 1470, 919, 2)
        for name, n, kind in (("5 sessions, speaking", 5, "overview"), ("the strip, speaking", 5, "strip"), ("8 sessions, speaking", 8, "overview"), ("session open, speaking", 5, "session")):
            sessions(c, n)
            send(c, M["listening"])
            send(c, {"type": "view", "small": kind == "strip"})
            send(c, M["overview" if kind == "strip" else kind])
            time.sleep(1.6)
            r = c.run(probe % 300)
            s = stats(c)
            check(r["p95"] < 20 and s["mode"] == "speaking" and s["dpr"] == (1.5 if kind == "strip" else 2),
                  f"{name} at 1470x919 Retina: median {r['p50']:.1f} ms, 95% under {r['p95']:.1f} ms, slowest {r['max']:.1f} ms, dpr {s['dpr']}")
        finish(c, "speed")


def safari():
    """The same page in Safari's engine, which is what the app uses."""
    work = pathlib.Path(tempfile.mkdtemp(prefix="jarvis-safari-"))
    try:
        subprocess.run(["swiftc", "-swift-version", "5", str(here / "safari.swift"), "-o", str(work / "safari")], check=True, capture_output=True)
        call = lambda m: f"jarvis.receive({json.dumps(json.dumps(fill(m)))});"
        steps = [{"js": call({"type": "sessions", "list": M["sessions"]["5"]}) + "return jarvis.stats().error || 'started'"}]
        for n in (1, 5, 8):
            steps.append({"js": call({"type": "sessions", "list": M["sessions"][str(n)]}) + call(M["listening"]) + call(M["idle"]) + "return 1",
                          "wait": 3, "shot": f"safari-idle-{n}"})
        for kind in ("overview", "session", "waiting", "approval"):
            steps.append({"js": call({"type": "sessions", "list": M["sessions"]["5"]}) + call(M["listening"]) + "return 1", "wait": .6})
            steps.append({"js": call(M[kind]) + "return 1", "wait": 3.4, "shot": f"safari-{kind}"})
        for small, name in ((True, "strip"), (False, "back")):
            steps.append({"js": call({"type": "view", "small": small}) + call(M["listening"]) + call(M["heard"]) + call(M["overview"]) + "return 1", "wait": 2.5, "shot": f"safari-{name}"})
        steps.append({"js": "const a = jarvis.frames; await new Promise(r => setTimeout(r, 1000)); return jarvis.frames - a"})
        steps.append({"js": "return 'dpr ' + jarvis.stats().dpr + ' of ' + devicePixelRatio + ', ' + document.visibilityState"})
        steps.append({"js": call(M["idle"]) + "return 1", "wait": 10})
        steps.append({"js": "const a = jarvis.frames; await new Promise(r => setTimeout(r, 1000)); return jarvis.frames - a"})
        (work / "steps.json").write_text(json.dumps(steps))
        r = subprocess.run([str(work / "safari"), str(here.parent / "display.html"), str(work / "steps.json"), str(out)],
                           capture_output=True, text=True, timeout=120)
        lines = r.stdout.splitlines()
        values = [x[6:] for x in lines if x.startswith("value ")]
        errors = [x for x in lines if x.startswith("error ")]
        check(r.returncode == 0 and not errors and values[:1] == ["started"], f"Safari's engine: no script errors {errors[:3] or r.stderr[-300:]}")
        check(len(values) > 3 and int(values[-4]) > 20, f"Safari's engine: its own loop draws while he speaks ({values[-4]} frames in a second, {values[-3]})")
        check(len(values) > 2 and values[-1] == "0", f"Safari's engine: ten seconds after idle it draws 0 frames a second ({values[-1]})")
        check(any(x.startswith("events ") and x != "events 0" for x in lines), "Safari's engine: the page's messages reach the app's handler")
    finally:
        shutil.rmtree(work, ignore_errors=True)


for part in parts:
    {"layout": layout, "behaviour": behaviour, "work": work, "speed": speed, "safari": safari}[part]()
print(f"pictures in {out}")
print("ALL CHECKS PASSED" if not failures else f"{len(failures)} CHECKS FAILED")
sys.exit(1 if failures else 0)
