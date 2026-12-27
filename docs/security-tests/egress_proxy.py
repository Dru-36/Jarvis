# Logs every CONNECT host the sandboxed process asks for. Relays only allow-listed hosts.
import socket,threading,sys,time
PORT=int(sys.argv[1]); LOG=sys.argv[2]; ALLOW=('huggingface.co','.huggingface.co','.hf.co')
def log(m):
    with open(LOG,'a') as f: f.write(time.strftime('%H:%M:%S ')+m+'\n')
def pipe(a,b,c):
    n=0
    try:
        while True:
            d=a.recv(65536)
            if not d: break
            b.sendall(d); n+=len(d)
    except OSError: pass
    c.append(n)
    for s in (a,b):
        try: s.shutdown(socket.SHUT_RDWR)
        except OSError: pass
def h(c):
    try:
        r=b''
        while b'\r\n\r\n' not in r:
            d=c.recv(4096)
            if not d: return
            r+=d
        line=r.split(b'\r\n')[0].decode('latin1'); m,t,_=line.split(' ')
        if m!='CONNECT': log('REFUSED-PLAIN '+line); c.sendall(b'HTTP/1.1 403 no\r\n\r\n'); return
        host,port=t.rsplit(':',1); ok=any(host==a or (a[0]=='.' and host.endswith(a)) for a in ALLOW)
        if not ok: log('BLOCKED '+t); c.sendall(b'HTTP/1.1 403 no\r\n\r\n'); return
        s=socket.create_connection((host,int(port)),30); c.sendall(b'HTTP/1.1 200 ok\r\n\r\n')
        up,down=[],[]; a=threading.Thread(target=pipe,args=(c,s,up)); a.start(); pipe(s,c,down); a.join(); log(f'ALLOWED {t} up={up[0]} down={down[0]}')
    except Exception as e: log('ERR '+repr(e))
    finally: c.close()
s=socket.socket(); s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1); s.bind(('127.0.0.1',PORT)); s.listen(64)
while True: threading.Thread(target=h,args=(s.accept()[0],),daemon=True).start()
