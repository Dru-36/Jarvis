# Serves the pinned voice repo with one thing altered. mode: manifest | file | voice
import http.server,sys,json,os,re,threading,time
PORT,MODE,ROOT=int(sys.argv[1]),sys.argv[2],sys.argv[3]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_GET(self):
        m=re.search(r'/resolve/[0-9a-f]+/ANE-v3/(.+)$',self.path)
        if not m: self.send_response(404); self.end_headers(); return
        p=os.path.join(ROOT,m[1]); b=open(p,'rb').read() if os.path.exists(p) else b''
        if MODE=='manifest' and m[1]=='manifest.json': b=b.replace(b'"bytes"',b'"bytes" ',1)
        if MODE=='file' and m[1]!='manifest.json': b=bytes([b[0]^1])+b[1:]
        self.send_response(200); self.send_header('Content-Length',str(len(b))); self.end_headers(); self.wfile.write(b)
threading.Thread(target=http.server.ThreadingHTTPServer(('127.0.0.1',PORT),H).serve_forever,daemon=True).start(); time.sleep(40)
