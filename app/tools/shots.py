"""Drives Chrome without a window, with a throwaway profile, to run a page and photograph it. Standard library only.

As a module:  with Chrome() as c: c.open(url, 1470, 919, 2); c.run("return 1+1"); c.shot("a.png")
As a command: python3 shots.py page.html out.png [width height]
"""
import base64
import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
import urllib.request
import zlib

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"


class Chrome:
    def __init__(self):
        self.profile = tempfile.mkdtemp(prefix="jarvis-shots-")
        # Chrome's battery saver draws only 30 frames a second below 20% battery, and the checks would blame the page.
        with open(os.path.join(self.profile, "Local State"), "w") as f:
            json.dump({"performance_tuning": {"battery_saver_mode": {"state": 0}}}, f)
        self.proc = subprocess.Popen(
            [CHROME, "--headless=new", "--remote-debugging-port=0", f"--user-data-dir={self.profile}", "--no-first-run",
             "--disable-background-networking", "--disable-component-update", "--disable-sync", "--use-angle=metal",
             "--enable-gpu", "--hide-scrollbars", "--mute-audio", "about:blank"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.errors, self.dialogs, self.id = [], [], 0
        try:
            port_file, targets = os.path.join(self.profile, "DevToolsActivePort"), []
            for _ in range(150):
                try:
                    port = int(open(port_file).read().split()[0])
                    targets = [t for t in json.load(urllib.request.urlopen(f"http://127.0.0.1:{port}/json")) if t["type"] == "page"]
                    if targets:
                        break
                except Exception:
                    pass
                time.sleep(.1)
            self.sock = self._connect(targets[0]["webSocketDebuggerUrl"])
            for domain in ("Runtime", "Page", "Log"):
                self.call(domain + ".enable")
        except BaseException:
            self.close()
            raise

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()

    def close(self):
        self.proc.terminate()
        try:
            self.proc.wait(10)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
        shutil.rmtree(self.profile, ignore_errors=True)

    # A small WebSocket client, enough for Chrome's debugging protocol.
    def _connect(self, url):
        hostport, path = url[5:].split("/", 1)
        host, port = hostport.split(":")
        s = socket.create_connection((host, int(port)), 60)
        key = base64.b64encode(os.urandom(16)).decode()
        s.sendall(f"GET /{path} HTTP/1.1\r\nHost: {hostport}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                  f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n".encode())
        head = b""
        while b"\r\n\r\n" not in head:
            head += s.recv(1)
        return s

    def _send(self, message):
        data, mask = json.dumps(message).encode(), os.urandom(4)
        n = len(data)
        size = bytes([128 | n]) if n < 126 else bytes([254]) + struct.pack(">H", n) if n < 65536 else bytes([255]) + struct.pack(">Q", n)
        key = (mask * (n // 4 + 1))[:n]
        body = (int.from_bytes(data, "big") ^ int.from_bytes(key, "big")).to_bytes(n, "big")
        self.sock.sendall(b"\x81" + size + mask + body)

    def _read(self, n):
        chunks = bytearray()
        while len(chunks) < n:
            c = self.sock.recv(n - len(chunks))
            if not c:
                raise EOFError("Chrome closed the connection")
            chunks += c
        return bytes(chunks)

    def _receive(self):
        out = bytearray()
        while True:
            a, b = self._read(2)
            n = b & 127
            if n == 126:
                n = struct.unpack(">H", self._read(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self._read(8))[0]
            out += self._read(n)
            if a & 128:
                return json.loads(out)

    def call(self, method, **params):
        self.id += 1
        mine = self.id
        self._send({"id": mine, "method": method, "params": params})
        while True:
            r = self._receive()
            if r.get("id") == mine:
                if "error" in r:
                    raise RuntimeError(f"{method}: {r['error']}")
                return r.get("result", {})
            kind, p = r.get("method"), r.get("params", {})
            if kind == "Runtime.exceptionThrown":
                self.errors.append(json.dumps(p["exceptionDetails"])[:900])
            elif kind == "Runtime.consoleAPICalled" and p.get("type") in ("error", "warning", "assert"):
                self.errors.append(json.dumps(p.get("args"))[:900])
            elif kind == "Log.entryAdded" and p["entry"]["level"] in ("error", "warning") and "GPU stall" not in p["entry"]["text"]:
                self.errors.append(p["entry"]["text"][:900])
            elif kind == "Page.javascriptDialogOpening":
                self.dialogs.append(p.get("message"))
                self.id += 1
                self._send({"id": self.id, "method": "Page.handleJavaScriptDialog", "params": {"accept": True}})

    def size(self, width, height, dpr=1):
        self.call("Emulation.setDeviceMetricsOverride", width=width, height=height, deviceScaleFactor=dpr, mobile=False)

    def open(self, url, width=1470, height=919, dpr=1):
        self.size(width, height, dpr)
        # See-through stays see-through in the pictures.
        self.call("Emulation.setDefaultBackgroundColorOverride", color={"r": 0, "g": 0, "b": 0, "a": 0})
        self.call("Page.navigate", url=url)
        for _ in range(100):
            time.sleep(.1)
            if self.run("return document.readyState === 'complete' && location.href !== 'about:blank'"):
                return

    def run(self, js):
        r = self.call("Runtime.evaluate", expression=f"(async()=>{{{js}}})()", awaitPromise=True, returnByValue=True)
        if "exceptionDetails" in r:
            raise RuntimeError(r["exceptionDetails"].get("exception", {}).get("description", "script error")[:1500])
        return r.get("result", {}).get("value")

    def png(self):
        return base64.b64decode(self.call("Page.captureScreenshot", format="png")["data"])

    def shot(self, path):
        jpeg = path.endswith((".jpg", ".jpeg"))
        data = self.call("Page.captureScreenshot", format="jpeg" if jpeg else "png", **({"quality": 90} if jpeg else {}))["data"]
        with open(path, "wb") as f:
            f.write(base64.b64decode(data))


def first_alpha(png):
    """The alpha of the top left pixel of a PNG, or 255 when the picture has no alpha."""
    at, idat, kind = 8, b"", 6
    while at < len(png):
        n, tag = struct.unpack(">I4s", png[at:at + 8])
        if tag == b"IHDR":
            kind = png[at + 17]
        if tag == b"IDAT":
            idat += png[at + 8:at + 8 + n]
        at += 12 + n
    if kind != 6:
        return 255
    # The first pixel of the first row has no neighbours, so every PNG row filter leaves it as it is.
    return zlib.decompressobj().decompress(idat, 8)[4]


if __name__ == "__main__":
    page, out = os.path.abspath(sys.argv[1]), sys.argv[2]
    w, h = (int(sys.argv[3]), int(sys.argv[4])) if len(sys.argv) > 4 else (1470, 919)
    with Chrome() as c:
        c.open("file://" + page, w, h)
        time.sleep(1)
        c.shot(out)
        for e in c.errors:
            print("ERROR", e)
