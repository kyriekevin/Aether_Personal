"""Validate local specs and show dependency-ready tickets. No write or network."""
import argparse,re
from pathlib import Path
root=Path(__file__).resolve().parents[1]
plan=root/'.scratch/personal-agent'
parser=argparse.ArgumentParser()
parser.add_argument('--done',default='')
parser.add_argument('--ticket')
args=parser.parse_args()
def require(ok,msg):
    if not ok: raise SystemExit('FAIL '+msg)
sections=['Problem Statement','Solution','User Stories','Implementation Decisions','Testing Decisions','Out of Scope','Further Notes']
files={}; titles={}; graph={}; count=0; stories=0
for path in [plan/'spec.md']+sorted((plan/'issues').glob('*.md')):
    text=path.read_text()
    for s in sections:
        require(text.count('## '+s+'\n')==1,path.name+' '+s)
    us=re.findall(r'^\d+\. As .+, I want .+, so that .+',text,re.M)
    require(len(us)>=4,path.name+' stories')
    if path==plan/'spec.md': continue
    stories+=len(us)
    num=path.name[:2]; title=text.splitlines()[0][2:]
    require(num==f'{len(files)+1:02d}' and title.startswith(num+': '),path.name+' numbering')
    for key in ['**What to build:** ','**Status:** ready-for-agent','## Acceptance criteria','## Gemini execution','P95','回退']:
        require(key in text,path.name+' '+key)
    deps=re.search(r'^\*\*Blocked by:\*\* (.+)$',text,re.M).group(1)
    graph[num]=set()
    if deps!='None (can start immediately)':
        for dep in deps.split('；'):
            k=dep[:2]; require(titles.get(k)==dep and k not in graph[num],path.name+' invalid dependency '+dep)
            graph[num].add(k)
    ac=re.findall(r'^\* \[[ xX]\] AC(\d+) .+',text,re.M)
    require(len(ac)>=5 and list(map(int,ac))==list(range(1,len(ac)+1)),path.name+' AC')
    count+=len(ac); files[num]=path; titles[num]=title
require(len(files)>=12,'missing tickets')
index=(root/'README.md').read_text()
for p in files.values(): require(str(p.relative_to(root)) in index,p.name+' missing link')
for url in re.findall(r'\]\(([^)]+)\)',index):
    if not url.startswith('https:'): require((root/url).exists(),'broken link '+url)
done=set(filter(None,args.done.split(',')))
require(done<=files.keys(),'unknown completed ticket')
for n in sorted(done):require(graph[n]<=done,n+' missing predecessors '+','.join(sorted(graph[n]-done)))
front=[n for n in files if n not in done and graph[n]<=done]
if args.ticket:
    n=args.ticket; require(n in files,'unknown ticket'); require(n in front,n+' already done or blocked by '+','.join(sorted(graph[n]-done)))
    print('Read /Users/zyz/dev/Aether_Forge/skills/pstack/poteto-mode/worker.md before anything else.')
    print(f'只实施 PA-{n}。工作区 {root}，读 GEMINI.md、README.md、PRODUCT.md、BASELINE.md、父规格和 {files[n]}。复核依赖回执后按本票 Gemini execution 做 TDD。只用合成数据，不动真实 Persona 或外部仓库，不发布。按 AC 交实测回执，阻塞如实报告，停在本票。')
else:
    print(f'PASS {len(files)} tickets / {sum(map(len,graph.values()))} edges / {stories} ticket stories / {count} AC / forward-only DAG / index links')
    print('frontier:',', '.join(front) or 'empty')
