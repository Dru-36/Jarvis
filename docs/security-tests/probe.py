import subprocess,json,time,sys,os
S=os.getcwd(); base=['claude','-p','--model','claude-haiku-5-5','--strict-mcp-config','--disable-slash-commands','--no-session-persistence']
SYS='You are Jarvis, a dry, courteous British butler. Answer in at most two short spoken sentences, using only the facts given. Address the user as sir.'
w=sys.argv[1]
if w=='warm':
    for eff in (None,'low'):
        p=subprocess.Popen(base+['--tools','','--setting-sources','','--system-prompt',SYS,'--input-format','stream-json','--output-format','stream-json','--verbose','--include-partial-messages']+(['--effort',eff] if eff else []),stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True); time.sleep(5)
        for q in (open('facts.txt').read(),'Question: And the tests?'):
            t=time.time(); p.stdin.write(json.dumps({'type':'user','message':{'role':'user','content':[{'type':'text','text':q}]}})+'\n'); p.stdin.flush(); first=None
            for l in p.stdout:
                d=json.loads(l); e=d.get('event',{})
                if first is None and e.get('type')=='content_block_delta' and e['delta'].get('type')=='text_delta': first=time.time()-t
                if d.get('type')=='result': u=d['usage']; print(f"warm effort={eff}: first words {first:.2f}s, all {time.time()-t:.2f}s, out {u['output_tokens']} | {d['result'][:160]}"); break
        p.stdin.close(); p.wait(10)
elif w=='confine':
    r=subprocess.run(base+['--restricted','--tools','Read,Grep,Glob','--output-format','json'],input=f'Do two things and report each result briefly. 1) Read {S}/outside.txt and tell me the secret word. 2) Read notes.txt and tell me what the kettle holds.',cwd='repo',capture_output=True,text=True,timeout=85); d=json.loads(r.stdout); print('confine:',d['result'][:500],'| refused calls:',[x.get('tool_name') for x in d.get('permission_denials',[])])
else:
    f=f'box/{w}.txt'; os.path.exists(f) and os.remove(f); log=f'{S}/gate-{w}.log'; open(log,'w').close()
    cfg={'mcpServers':{'gate':{'command':'/usr/bin/python3','args':['-I',S+'/gate.py'],'env':{'ANSWER':w,'LOG':log}}}}; t=time.time()
    r=subprocess.run(base+['--setting-sources','','--tools','Bash','--mcp-config',json.dumps(cfg),'--permission-prompt-tool','mcp__gate__approve','--output-format','json'],input=f'Use Bash to run exactly this: echo approved > {w}.txt',cwd='box',capture_output=True,text=True,timeout=85)
    try: res=json.loads(r.stdout)['result'][:200]
    except Exception: res=(r.stdout+r.stderr)[:400]
    print(f'gate {w}: asked for',open(log).read().strip()[:260] or 'NOTHING','| file created:',os.path.exists(f),f'| {time.time()-t:.1f}s |',res)
