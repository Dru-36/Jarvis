"""Joins the mockup sources into one self-contained HTML file. Uses only Python's standard library.

python3 build.py             writes jarvis-mockups.html
python3 build.py --mind      writes jarvis-mind.html, the variations on Mind
python3 build.py --final     writes jarvis-final.html, the mix of Original and Synapse
python3 build.py /some/path  writes a private copy there, so several people can work at once
"""
import json
import pathlib
import sys

here = pathlib.Path(__file__).resolve().parent
src = here / "src"
args = [a for a in sys.argv[1:] if not a.startswith("--")]
final = "--final" in sys.argv
mind = final or "--mind" in sys.argv
out = pathlib.Path(args[0]) if args else here / ("jarvis-final.html" if final else "jarvis-mind.html" if mind else "jarvis-mockups.html")
read = lambda name: (src / name).read_text() if (src / name).exists() else ""
join = lambda *names: "\n".join(read(n) for n in names)

data = join("clips.js", "shots-final.js" if final else "shots-mind.js" if mind else "shots.js")
code = join("engine.js", "story.js", "heads-up.js", "workshop.js", "mind.js", "glass.js", "app.js", *(["minds.js"] if mind else []), *(["cortex.js"] if final else []))
page = read("shell.html").replace("/*CSS*/", join("style.css", "heads-up.css", "workshop.css", "mind.css", "glass.css", *(["minds.css"] if mind else []), *(["cortex.css"] if final else [])))
if mind:
    page = page.replace("Jarvis: four design mockups", "Jarvis: variations on Mind").replace("Four ways Jarvis could look", "Four new takes on Mind").replace("All four tell", "They all tell").replace("<kbd>4</kbd> switch", "<kbd>5</kbd> switch")
page = page.replace("/*JS*/", (data + "\n" + code + "\napp.init();").replace("</script", "<\\/script"))
if final:
    page = page.replace("Jarvis: variations on Mind", "Jarvis: the final mix").replace("Four new takes on Mind", "Original and Synapse, together").replace("<kbd>5</kbd> switch", "<kbd>3</kbd> switch")
out.write_text(page)
print(json.dumps({"file": str(out), "kb": round(len(page.encode()) / 1024)}))
