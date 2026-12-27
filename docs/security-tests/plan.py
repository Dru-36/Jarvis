# Builds curl config chunks for the pinned voice files; anything already present with the right size is skipped.
import json,sys,os,urllib.request as u
R=sys.argv[1]; REPO='https://huggingface.co/FluidInference/kokoro-82m-coreml/resolve'; API='https://huggingface.co/api/models/FluidInference/kokoro-82m-coreml/tree'
REV='8707eee7982d47e7d8010b20af482dff78ef3ca4'; BASE='006395f65025af251858b1ab0a7178a6a1e73f9f'; VF='89102029b6d998c48a76a613805905a9704f1055'
root=f'{R}/cache/kokoro-82m-coreml/ANE-v3/{REV}/en'; out=[]
def add(url,dst,size):
    if not(os.path.exists(dst) and os.path.getsize(dst)==size): out.append((size,url,dst))
m=json.load(open(f'{R}/tmp/manifest.json'))
for f in m['files']:
    p=f['path']
    if (p.split('/')[0] in('fast','decoder') and '.mlpackage/' in p) or p in('fast/native-source.json','vocab.json') or ('/' not in p and p.endswith('.bin')): add(f'{REPO}/{REV}/ANE-v3/{p}',f'{root}/{p}',f['bytes'])
def tree(rev):
    return [x for x in json.load(u.urlopen(u.Request(f'{API}/{rev}/ANE?recursive=1',headers={'User-Agent':'curl/8'}),timeout=30)) if x['type']=='file']
keep=('KokoroAlbert.mlpackage','KokoroPostAlbert.mlpackage','KokoroProsody_v2.mlmodelc','KokoroNoise_v2.mlpackage','KokoroVocoder.mlpackage','KokoroTail_v2.mlmodelc')
for x in tree(BASE):
    q=x['path'][4:]
    if q.split('/')[0] in keep: add(f"{REPO}/{BASE}/{x['path']}",f'{root}/base/{q}',x['size'])
for x in tree(VF):
    q=x['path'][4:]
    if q.split('/')[0]=='KokoroVocoder_v2.mlmodelc': add(f"{REPO}/{VF}/{x['path']}",f'{root}/base/{q}',x['size'])
out.sort(reverse=True); print(len(out),'files',round(sum(o[0] for o in out)/1e6),'MB',file=sys.stderr)
for s,url,dst in out: print(url+'\t'+dst)
