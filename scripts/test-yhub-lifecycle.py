#!/usr/bin/env python3
import sys,json,uuid,time,importlib
m=importlib.import_module('test-yhub');users=json.loads(m.STATE.read_text())
u=users[0]
new=m.checked('login after restart','/api/auth/login',{'email':u['email'],'password':u['password']})
u['token']=new['token'];m.STATE.write_text(json.dumps(users))
if len(users)<4:
    email='pressure-test-'+str(uuid.uuid4())+'@example.invalid';password=uuid.uuid4().hex+'Aa1!'
    r=m.checked('recovery account','/api/auth/register',{'email':email,'password':password,'name':'Pressure recovery test'})
    users.append({'email':email,'password':password,'token':r['token'],'device':u['device']});m.STATE.write_text(json.dumps(users))
v=users[3]
if not v.get('recovered'):
    r=m.checked('recover profile','/index.php?action=recover',{'recoveryCode':u['recoveryCode']},v['token'])
    v['recoveryCode']=r['recoveryCode'];v['recovered']=True;m.STATE.write_text(json.dumps(users))
m.checked('old session cannot edit transferred device','/index.php?action=submit',u['batch'],u['token'],expect=(403,))
r=m.checked('recovered own result','/index.php?action=board&device='+v['device'],token=v['token']);assert r['ownMilliseconds']==2000
# Controlled impossible inputs never represent user progress.
base=users[1]['batch'];token=users[1]['token']
for name,change in [('negative',{'load':-1}),('future',{'start':base['end']+86400000,'end':base['end']+86402000}),('too long',{'end':base['start']+900001}),('unknown classification',{'classificationVersion':99}),('more than observed',{'load':3000})]:
    m.checked(name,'/index.php?action=submit',dict(base,id=str(uuid.uuid4()),**change),token,expect=(422,))
# Live admin exclusion uses the same server-only managed database token; no client admin credentials.
admin=json.loads(__import__('pathlib').Path('build/pressure-work/server-token.json').read_text())['plain_text_token']
r=m.checked('server rows for moderation','/api/devices',token=admin)
row=next(x for x in r['data'] if x['payload']['device']==users[2]['device'])
p=row['payload'];p['excluded']=True
m.checked('exclude controlled result','/api/devices/'+str(row['id']),{'payload':p},admin,method='PATCH')
m.checked('excluded result state','/index.php?action=board&device='+users[2]['device'],token=users[2]['token'],expect=(403,))
for account in [users[1],users[2],users[3]]:
    m.checked('delete participation','/index.php?action=leave',{},account['token'])
    m.checked('deleted profile cannot read board','/index.php?action=board&device='+account['device'],token=account['token'],expect=(403,))
for table in ['profiles','devices']:
    r=m.checked('empty '+table,'/api/'+table,token=admin);assert r['data']==[]
for account in users:m.checked('logout test session','/api/auth/logout',{},account['token'])
print('LIFECYCLE PASSED: profiles and results deleted; auth identities await bounded maintenance cleanup')
