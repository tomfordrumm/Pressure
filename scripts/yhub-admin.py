#!/usr/bin/env python3
"""Deployment helper. Load environment before invoking; credentials never printed."""
import os,json,subprocess,sys,pathlib
BASE=os.environ['YHUB_API_URL'].rstrip('/')
def request(method,path,payload=None):
    config='header = "Authorization: Bearer '+os.environ['YHUB_ACCESS_TOKEN']+'"\n'
    args=['curl','-sS','--config','-','-X',method,BASE+path,'-H','Accept: application/json','-H','Content-Type: application/json','-w','\n%{http_code}']
    if payload is not None:
        f=pathlib.Path('build/pressure-work/request.json'); f.write_text(json.dumps(payload)); f.chmod(0o600); args+=['--data-binary','@'+str(f)]
    r=subprocess.run(args,input=config,text=True,capture_output=True,check=True)
    body,status=r.stdout.rsplit('\n',1)
    if int(status)>=400: raise RuntimeError('YHub HTTP '+status+' '+body[:1000])
    return json.loads(body) if body else {}
if __name__=='__main__':
    op=sys.argv[1]; state=pathlib.Path('build/pressure-work/site.json')
    if op=='create':
        result=request('POST','/sites',{'domain':'pressure-api','files':[{'path':'index.php','content':'<?php header("Content-Type: application/json"); echo json_encode(["service"=>"Pressure", "status"=>"setup"]);'}]}); state.write_text(json.dumps(result)); print(json.dumps(result))
    elif op=='status':
        print(json.dumps(request('GET','/sites/'+str(json.loads(state.read_text())['data']['id']))))
    elif op=='schema':
        sid=str(json.loads(state.read_text())['data']['id']); print(json.dumps(request('PUT','/sites/'+sid+'/database',json.loads(pathlib.Path('backend/schema.json').read_text()))))
    elif op=='token':
        sid=str(json.loads(state.read_text())['data']['id']); r=request('POST','/sites/'+sid+'/database/tokens',{'name':'Pressure server only','abilities':['read','write']}); p=pathlib.Path('build/pressure-work/server-token.json'); p.write_text(json.dumps(r)); p.chmod(0o600); print('Server token saved privately; id',r['data']['id'])
    elif op=='deploy':
        sid=str(json.loads(state.read_text())['data']['id']); token=json.loads(pathlib.Path('build/pressure-work/server-token.json').read_text())['plain_text_token']; url=json.loads(state.read_text())['data']['url']
        files=[{'path':p.name,'content':p.read_text()} for p in pathlib.Path('backend').glob('*.php') if not p.name.endswith('-test.php')]
        if '--test-cleanup' in sys.argv: files.append({'path':'cleanup.php','content':pathlib.Path('scripts/cleanup-yhub-test-users.php').read_text()})
        files += [{'path':'yhub.php','content':pathlib.Path('backend/vendor/yhub.php').read_text()},{'path':'config.php','content':'<?php return '+"['url'=>"+repr(url)+",'token'=>"+repr(token)+'];'}]
        print(json.dumps(request('POST','/sites/'+sid+'/deployments',{'files':files})))
