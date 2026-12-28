"""Read-only contract check against an installed Spaces package and synthetic data only."""
import json
import pathlib
import subprocess
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent / 'bridge' / 'scripts'))
from spaces_discovery import resolve_spaces_bin


def _read_extension_manifest(bin_path):
    manifest_path = bin_path.parent.parent / 'persona-extension.json'
    if not manifest_path.is_file():
        return None
    data = json.loads(manifest_path.read_text(encoding='utf-8'))
    engines = data.get('engines') if isinstance(data.get('engines'), dict) else {}
    return {
        'id': data.get('id'),
        'version': data.get('version'),
        'extension_protocol': engines.get('extension_protocol'),
    }


def probe():
    bin_path = pathlib.Path(resolve_spaces_bin())
    manifest = _read_extension_manifest(bin_path)
    fixture = {'format': 1, 'seq': 4, 'spaces': [{'id':'s1', 'name':'Demo', 'types':[{'key':'sample','name':'Item','props':[{'key':'n','name':'N','kind':'number'}],'flow':[{'name':'new','phase':'todo'},{'name':'ok','phase':'done'}]}], 'entities':[{'id':'e'+str(i),'type':'sample','title':'Demo '+str(i),'status':'ok','values':{'n':i},'created':'2026-01-01T00:00:00Z','updated':'2026-01-01T00:00:00Z'} for i in (2,3)]}]}
    calls = [('schema',{'space':'s1'}),('query',{'space':'s1','type':'sample','limit':1}),('query',{'space':'s1','type':'sample','limit':1,'offset':1}),('query',{'space':'s1','id':'e2'})]
    msgs = [{'id':1,'method':'initialize','params':{'protocolVersion':'2024-11-05','capabilities':{},'clientInfo':{'name':'local-contract','version':'1'}}},{'method':'notifications/initialized'},{'id':2,'method':'tools/list','params':{}}]
    msgs.extend({'id':i,'method':'tools/call','params':{'name':name,'arguments':args}} for i,(name,args) in enumerate(calls,3))
    with tempfile.TemporaryDirectory() as d:
        env={'HOME':d,'TMPDIR':d,'PATH':'/usr/bin:/bin','PERSONA_SPACES_DATA':d}
        data=pathlib.Path(d)/'spaces.json'
        raw=json.dumps(fixture).encode()
        data.write_bytes(raw)
        p=subprocess.run([str(bin_path),'mcp','--data',d],input=''.join(json.dumps(dict(m,jsonrpc='2.0'))+'\n' for m in msgs),capture_output=True,text=True,env=env,cwd=d,timeout=10,check=True)
        if data.read_bytes()!=raw:
            raise RuntimeError('fixture changed')
        replies={x['id']:x['result'] for x in map(json.loads,p.stdout.splitlines()) if 'id' in x}
        for i in range(3,7):
            if replies[i].get('isError'):
                raise RuntimeError('synthetic request rejected at '+str(i))
        server_info = replies[1].get('serverInfo', {})
        tools={t['name']:sorted(t['inputSchema']['properties']) for t in replies[2]['tools']}
        print('manifest',manifest,'serverInfo',server_info,'tool count',len(tools),'schema',tools['schema'],'query',tools['query'],'entity_write',tools['entity_write'])
        return [replies[i]['structuredContent'] for i in range(3,7)]

if __name__=='__main__':
    schema,a,b,one=probe()
    rows=a['entities']+b['entities']
    if not (schema['id']=='s1' and schema['types'][0]['key']=='sample' and a['total']==b['total']==2 and len(a['entities'])==len(b['entities'])==1 and {e['id'] for e in rows}=={'e2','e3'} and one['total']==1 and one['entities'][0]['id']=='e2' and one['entities'][0]['values']['n']==2):
        raise RuntimeError('unexpected Spaces contract')
    print('PASS synthetic schema, pages 0/1, lookup e2, unchanged fixture. Page keys:',sorted(a))
