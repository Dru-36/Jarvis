#!/bin/bash
# tools/get-voice.sh   fetches his voice (459 MB, once) and checks every file against our own list.
# FluidAudio's own downloader is never used. A file that is already right is not fetched again.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tests="$here/../../docs/security-tests"
voice="${1:-$HOME/Library/Application Support/Jarvis/voice}"
exec /usr/bin/env -i HOME="$HOME" PATH=/usr/bin:/bin /usr/bin/python3 -I - "$tests" "$voice" <<'PY'
import array, concurrent.futures, hashlib, json, os, subprocess, sys

tests, voice = sys.argv[1], sys.argv[2]
with open(os.path.join(tests, "voice-files.json")) as f:
    files = [x for x in json.load(f)["files"] if x["from"] in ("download", "converted", "index")]

def sha(data):
    return hashlib.sha256(data).hexdigest()

def right(path, size, digest):
    try:
        if os.path.islink(path) or os.path.getsize(path) != size:
            return False
        h = hashlib.sha256()
        with open(path, "rb") as f:
            for part in iter(lambda: f.read(1 << 20), b""):
                h.update(part)
        return h.hexdigest() == digest
    except OSError:
        return False

def fetch(url, size):
    """At most `size` bytes: curl is stopped as soon as the server sends more."""
    curl = subprocess.Popen(
        ["/usr/bin/curl", "-q", "-sSfL", "--proto", "=https", "--proto-redir", "=https",
         "--connect-timeout", "20", "--speed-limit", "1000", "--speed-time", "60", url],
        stdout=subprocess.PIPE)
    data = curl.stdout.read(size + 1)
    if len(data) > size:
        curl.kill()
        curl.wait()
        raise ValueError("more than the listed size")
    if curl.wait() != 0:
        raise ValueError("download failed (curl %d)" % curl.returncode)
    if len(data) != size:
        raise ValueError("less than the listed size")
    return data

def floats(data):
    rows = json.loads(data)
    out = array.array("f")
    for i in range(1, 511):
        out.extend(rows[str(i)])
    if sys.byteorder != "little":
        out.byteswap()
    return out.tobytes()

def get(x):
    path = os.path.join(voice, x["path"])
    if right(path, x["bytes"], x["sha256"]):
        return None
    for attempt in (1, 2, 3):
        try:
            if x["from"] == "index":
                with open(os.path.join(tests, "index-files", os.path.basename(x["path"])), "rb") as f:
                    data = f.read()
            elif x["from"] == "download":
                data = fetch(x["url"], x["bytes"])
            else:
                data = fetch(x["url"], x["urlBytes"])
                if sha(data) != x["urlSha256"]:
                    raise ValueError("the fetched file has the wrong fingerprint")
                data = floats(data)
            if len(data) != x["bytes"] or sha(data) != x["sha256"]:
                raise ValueError("wrong fingerprint")
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path + ".part", "wb") as f:
                f.write(data)
            os.replace(path + ".part", path)
            print("got", x["path"], flush=True)
            return None
        except Exception as e:
            why = "%s: %s" % (x["path"], e)
    return why

os.makedirs(voice, mode=0o700, exist_ok=True)
with concurrent.futures.ThreadPoolExecutor(12) as pool:
    bad = [w for w in pool.map(get, files) if w]
if bad:
    print("\n".join(bad))
    sys.exit("%d of %d files are missing or wrong" % (len(bad), len(files)))
print("%d files, all match" % len(files))
PY
