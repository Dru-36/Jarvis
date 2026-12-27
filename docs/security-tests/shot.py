# Drives headless Chrome over its debugging pipe-less HTTP/WebSocket port to photograph exact moments. Standard library only.
import asyncio,base64,json,os,socket,struct,subprocess,sys,tempfile,time,urllib.request
def ws(url):
    h,p=url[5:].split('/',1); host,port=h.split(':'); s=socket.create_connection((host,int(port)),60); k=base64.b64encode(os.urandom(16)).decode()
    s.sendall(f'GET /{p} HTTP/1.1\r\nHost: {h}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {k}\r\nSec-WebSocket-Version: 13\r\n\r\n'.encode()); b=b''
    while b'\r\n\r\n' not in b: b+=s.recv(1)
    return s
def send(s,m):
    d=json.dumps(m).encode(); n=len(d); mask=os.urandom(4); head=b'\x81'+(bytes([128|n]) if n<126 else bytes([254])+struct.pack('>H',n) if n<65536 else bytes([255])+struct.pack('>Q',n)); s.sendall(head+mask+bytes(c^mask[i%4] for i,c in enumerate(d)))
def rx(s,n):
    b=b''
    while len(b)<n:
        c=s.recv(n-len(b))
        if not c: raise EOFError
        b+=c
    return b
def recv(s):
    out=b''
    while True:
        a,b=rx(s,2); n=b&127
        if n==126: n=struct.unpack('>H',rx(s,2))[0]
        elif n==127: n=struct.unpack('>Q',rx(s,8))[0]
        out+=rx(s,n)
        if a&128: return json.loads(out)
class C:
    def __init__(s,sock): s.s=sock; s.i=0; s.log=[]
    def call(s,m,**p):
        s.i+=1; send(s.s,{'id':s.i,'method':m,'params':p})
        while True:
            r=recv(s.s)
            if r.get('id')==s.i: return r.get('result',r)
            if r.get('method') in('Runtime.exceptionThrown','Runtime.consoleAPICalled','Log.entryAdded'): s.log.append(json.dumps(r['params'])[:700])
def main(html,out,w,h,shots,dpr):
    port=20000+os.getpid()%20000; prof=tempfile.mkdtemp(); p=subprocess.Popen(['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome','--headless=new',f'--remote-debugging-port={port}',f'--user-data-dir={prof}','--no-first-run','--disable-background-networking','--disable-component-update','--disable-sync','--use-angle=metal','--enable-gpu','--hide-scrollbars','--mute-audio','about:blank'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    try:
        for _ in range(60):
            try: t=json.load(urllib.request.urlopen(f'http://127.0.0.1:{port}/json')); break
            except Exception: time.sleep(.2)
        c=C(ws([x for x in t if x['type']=='page'][0]['webSocketDebuggerUrl'])); c.call('Runtime.enable'); c.call('Page.enable'); c.call('Emulation.setDeviceMetricsOverride',width=w,height=h,deviceScaleFactor=dpr,mobile=False)
        c.call('Page.navigate',url='file://'+html+'#shot'); time.sleep(1.2)
        for name,js in shots:
            t0=time.time(); r=c.call('Runtime.evaluate',expression=f'(async()=>{{{js}}})()',awaitPromise=True,returnByValue=True); 
            if 'exceptionDetails' in r: print(name,'ERROR',r['exceptionDetails'].get('exception',{}).get('description','')[:1500])
            d=c.call('Page.captureScreenshot',format='jpeg',quality=88); open(f'{out}/{name}.jpg','wb').write(base64.b64decode(d['data'])); print(name,r.get('result',{}).get('value'),f'{time.time()-t0:.1f}s')
        for l in c.log[:6]: print('LOG',l)
    finally: p.kill(); subprocess.run(['rm','-rf',prof])
a=json.load(open(sys.argv[1])); main(a['html'],a['out'],a.get('w',1470),a.get('h',919),a['shots'],a.get('dpr',1))
