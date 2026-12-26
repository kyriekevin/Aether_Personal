"""One-time authoring helper. Never overwrite a ticket."""
from pathlib import Path
import sys
base=Path(__file__).resolve().parents[1]/'.scratch/personal-agent/issues'
for line in sys.stdin:
    if not line.strip(): continue
    meta,title,build,problem,solution,stories,design,prior,acs,live,perf,exclude,red,rollback=line.strip().split('|')
    n,slug,prio,blocks=meta.split()
    deps=[]
    for k in blocks.split(','):
        if k=='-':continue
        f,=base.glob(k+'-*.md')
        deps.append(f.read_text().splitlines()[0][2:])
    deps='；'.join(deps) or 'None (can start immediately)'
    actor,*us=stories.split(';')
    assert len(us)>=4 and len(acs.split(';'))>=3 and len(design.split(';'))>=2
    stories='\n'.join(f'{i}. As {actor}, I want {u.split("~")[0]}, so that {u.split("~")[1]}.' for i,u in enumerate(us,1))
    design='\n'.join('* '+s+'。' for s in design.split(';'))
    cases=acs.split(';')+[live+'，留可回放证据','按统一协议测量，'+perf]
    checks='\n'.join(f'* [ ] AC{i} {s}。' for i,s in enumerate(cases,1))
    ticket=f'''# {n}: {title}

**What to build:** {build}。

**Blocked by:** {deps}

**Status:** ready-for-agent

## Problem Statement

{problem}。

## Solution

{solution}。

## User Stories

{stories}

## Implementation Decisions

{design}

## Testing Decisions

{prior}。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

{checks}

## Out of Scope

{exclude}。

## Further Notes

优先级 {prio}。回退：{rollback}。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：{red}。
2. 先打通“{build}”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. {live}。将 AC1 至 AC{len(cases)} 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
'''
    with (base/(n+'-'+slug+'.md')).open('x') as f:f.write(ticket)
    print(n,slug)
