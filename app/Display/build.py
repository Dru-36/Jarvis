"""Joins the display into one self-contained file, display.html. Standard library only.

python3 build.py             writes display.html next to this file
python3 build.py /some/path  writes it there instead
"""
import base64
import hashlib
import pathlib
import sys

here = pathlib.Path(__file__).resolve().parent
read = lambda name: (here / name).read_text(encoding="utf-8")
out = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else here / "display.html"

code = "\n".join(read(n) for n in ("engine.js", "design.js", "live.js")).replace("</script", "<\\/script")
css = "\n".join(read(n) for n in ("base.css", "design.css"))
# The browser hashes exactly what sits between the script tags, so the page runs this script and no other.
digest = base64.b64encode(hashlib.sha256(code.encode("utf-8")).digest()).decode()
page = read("shell.html").replace("/*HASH*/", "sha256-" + digest).replace("/*CSS*/", css)
page = page.replace("/*JS*/", code)
out.write_text(page, encoding="utf-8")
print(f"{out} {round(len(page.encode()) / 1024)} KB")
