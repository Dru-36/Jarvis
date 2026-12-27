# Throwaway probe: a permission gate spoken over MCP stdio. Approves only when ANSWER=allow, and logs what it was asked.
import sys,json,os
log=open(os.environ['LOG'],'a')
def out(i,r): print(json.dumps({'jsonrpc':'2.0','id':i,'result':r}),flush=True)
for l in sys.stdin:
    m=json.loads(l); k=m.get('method'); i=m.get('id')
    if k=='initialize': out(i,{'protocolVersion':m['params']['protocolVersion'],'capabilities':{'tools':{}},'serverInfo':{'name':'gate','version':'1'}})
    elif k=='tools/list': out(i,{'tools':[{'name':'approve','description':'Asks the owner','inputSchema':{'type':'object','properties':{'tool_name':{'type':'string'},'input':{'type':'object'},'tool_use_id':{'type':'string'}},'required':['tool_name','input']}}]})
    elif k=='tools/call':
        a=m['params']['arguments']; log.write(json.dumps(a)+'\n'); log.flush()
        d={'behavior':'allow','updatedInput':a['input']} if os.environ['ANSWER']=='allow' else {'behavior':'deny','message':'The owner said no.'}
        out(i,{'content':[{'type':'text','text':json.dumps(d)}]})
    elif i is not None: out(i,{})
