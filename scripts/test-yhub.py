#!/usr/bin/env python3
"""Controlled server tests only. Never loads local achievement data."""
import json,subprocess,uuid,pathlib,time,concurrent.futures
BASE='https://pressure-api.yhub.net'
STATE=pathlib.Path('build/pressure-work/test-users.json')
def call(path,body=None,token=None,method=None):
    headers='header = "Content-Type: application/json"\n'
    if token: headers+='header = "Authorization: Bearer '+token+'"\n'
    args=['curl','-sS','--config','-','-X',method or ('POST' if body is not None else 'GET'),BASE+path,'-w','\n%{http_code}']
    if body is not None: args+=['--data-binary',json.dumps(body)]
    r=subprocess.run(args,input=headers,text=True,capture_output=True,check=True)
    raw,status=r.stdout.rsplit('\n',1)
    return int(status),json.loads(raw) if raw else {}
def checked(name,path,body=None,token=None,expect=(200,201),method=None):
    status,r=call(path,body,token,method)
    for attempt in range(8):
        if status!=429: break
        time.sleep(10); status,r=call(path,body,token,method)
    assert status in expect,(name,status,{k:v for k,v in r.items() if k not in ['token','user']})
    print(name,status,flush=True);return r
if __name__=='__main__':
    if STATE.exists(): users=json.loads(STATE.read_text())
    else:
        users=[]
        for i in range(3):
            email='pressure-test-'+str(uuid.uuid4())+'@example.invalid'; password=uuid.uuid4().hex+'Aa1!'
            r=checked('register','/api/auth/register',{'email':email,'password':password,'name':'Pressure test'})
            users.append({'token':r.get('token',r.get('data',{}).get('token')),'email':email,'password':password,'device':str(uuid.uuid4())})
            STATE.write_text(json.dumps(users));STATE.chmod(0o600)
    for i,u in enumerate(users):
        checked('auth/me','/api/auth/me',token=u['token'])
        r=checked('join','/index.php?action=join',{'nickname':'Pressure test '+str(i),'hardware':{'ramBytes':(96 if i==2 else 16)*1073741824,'chip':'Apple M1 Pro'},'device':u['device']},u['token'])
        u.update(joinedAt=r['joinedAt'],category=r['category']);
        if r.get('recoveryCode'):u['recoveryCode']=r['recoveryCode']
        STATE.write_text(json.dumps(users))
    assert users[0]['category']!=users[2]['category']
    time.sleep(3)
    for u in users:
        batch=u.get('batch') or {'device':u['device'],'id':str(uuid.uuid4()),'start':u['joinedAt'],'end':u['joinedAt']+2000,'load':2000,'idle':0,'ruleVersion':1,'policyVersion':2,'classificationVersion':1}
        u['batch']=batch; STATE.write_text(json.dumps(users))
        checked('submit','/index.php?action=submit',batch,u['token'])
        r=checked('repeat','/index.php?action=submit',batch,u['token']);assert r['duplicate']
        r=checked('own result','/index.php?action=board&device='+u['device'],token=u['token']);assert r['ownMilliseconds']==2000
    u=users[0];batch=u['batch']
    checked('foreign device forbidden','/index.php?action=submit',batch,users[1]['token'],expect=(403,))
    checked('direct table write forbidden','/api/devices',{'payload':{}},u['token'],expect=(401,403))
    checked('overlap forbidden','/index.php?action=submit',dict(batch,id=str(uuid.uuid4())),u['token'],expect=(409,))
    checked('changed retry forbidden','/index.php?action=submit',dict(batch,load=1999),u['token'],expect=(409,))
    checked('unknown rule forbidden','/index.php?action=submit',dict(batch,ruleVersion=99),u['token'],expect=(422,))
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        results=list(pool.map(lambda _:call('/index.php?action=submit',batch,u['token']),range(4)))
    assert all(s in (200,429) for s,r in results);print('parallel duplicate requests', [s for s,r in results])
    r=checked('same rank','/index.php?action=board&device='+u['device'],token=u['token']);assert len(r['rows'])==2 and all(x['rank']==1 for x in r['rows'])
    r=checked('different category','/index.php?action=board&device='+users[2]['device'],token=users[2]['token']);assert len(r['rows'])==1
    r=checked('idle empty','/index.php?action=board&track=idle&device='+u['device'],token=u['token']);assert r['rows']==[]
    print('SERVER SMOKE PASSED; test profiles retained until recovery and cleanup checks')
