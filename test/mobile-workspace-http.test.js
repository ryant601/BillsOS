'use strict';
const fs=require('node:fs'),os=require('node:os'),path=require('node:path'),net=require('node:net'),cp=require('node:child_process'),assert=require('node:assert/strict'),test=require('node:test');
test('production HTTP boundaries isolate widget access and native edits survive canonical persistence',{timeout:15000},async()=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'billsos-native-workspace-'));let child;
 try{
  const port=await new Promise(resolve=>{const s=net.createServer();s.listen(0,'127.0.0.1',()=>{const p=s.address().port;s.close(()=>resolve(p));});});
  fs.writeFileSync(path.join(dir,'bills.json'),JSON.stringify({bills:[{id:'sample-bill',name:'Sample bill',amount:100,dueDay:10,startMonth:'2026-12'}],income:[],oneTimeEvents:[]}));
  const env={...process.env,PORT:String(port),BILLS_DATA_DIR:dir,BILLS_READONLY_FILE:path.join(dir,'readonly.json'),BILLS_OWNER_USERNAME:'test-owner',BILLS_OWNER_PASSWORD:'synthetic-only',BILLS_SESSION_SECRET:'synthetic-session',BILLS_VIEWER_USERNAME:'test-viewer',BILLS_VIEWER_PASSWORD:'synthetic-viewer'};
  child=cp.spawn(process.execPath,['-r','./q1-2027-calendar-seed-preload.js','-r','./rest-2027-calendar-seed-preload.js','-r','./att-deck-calendar-fix-preload.js','-r','./payment-splits-preserve-preload.js','-r','./readonly-calendar-preload.js','-r','./html-hotfix-loader.js','-r','./cache-coherence-preload.js','server.js'],{cwd:path.resolve(__dirname,'..'),env,stdio:['ignore','pipe','pipe']});
  await new Promise((resolve,reject)=>{const timer=setTimeout(()=>reject(Error('Startup timed out')),10000);child.once('exit',()=>{clearTimeout(timer);reject(Error('Server exited'));});child.stdout.on('data',d=>{if(/listening|running|BillsOS/i.test(String(d))){clearTimeout(timer);resolve();}});});
  const access=require('../access-control').createAccessControl(env),owner='billsos_session='+access.createSession(access.authenticate('test-owner','synthetic-only')),viewer='billsos_session='+access.createSession(access.authenticate('test-viewer','synthetic-viewer'));
  const call=async(endpoint,body,cookie=owner,token='')=>fetch('http://127.0.0.1:'+port+endpoint,{method:body?'POST':'GET',headers:{cookie,authorization:'Bearer '+token,'Content-Type':'application/json'},...(body?{body:JSON.stringify(body)}:{})});
  assert.equal((await call('/api/mobile/workspace',null,'')).status,401);
  assert.equal((await call('/api/mobile/reports',null,'')).status,401);
  assert.equal((await call('/api/mobile/reports',null,viewer)).status,200);
  assert.equal((await call('/api/mobile/floor',{floor:950},viewer)).status,403);
  for(const file of ['mobile-history.js','mobile-workspace.js','mobile-widget.js'])assert.equal((await call('/'+file)).status,404);
  const current=await (await call('/api/mobile/calendar')).json();
  const change={id:'2026-12-10|Sample bill|-100',date:'2027-01-03',amount:90,notes:'Native note',revision:current.revision,sourceVersion:current.sourceVersion};
  const preview=await (await call('/api/mobile/occurrence-preview',change)).json();assert.ok(preview.fingerprint);
  const saved=await call('/api/mobile/occurrence',{...change,fingerprint:preview.fingerprint});assert.equal(saved.status,200);
  const days=(await saved.json()).days,row=days.find(d=>d.date==='2027-01-03').items.find(r=>r.id===change.id);assert.equal(row.amount,-90);assert.equal(row.notes,'Native note');
  const workspace=await (await call('/api/mobile/workspace')).json();assert.ok(workspace.history.length);
  const pairing=await (await call('/api/mobile/widget-link',{})).json();
  const connected=await call('/api/widget/connect',{code:pairing.code},'');assert.equal(connected.status,200);const {token}=await connected.json();
  assert.equal((await call('/api/widget/summary',null,'',token)).status,200);
  assert.equal((await call('/api/mobile/calendar',null,'',token)).status,401);
  assert.equal((await call('/api/mobile/reports',null,'',token)).status,401);
  assert.equal((await call('/api/mobile/completion',{id:change.id,completed:true,revision:current.revision},'',token)).status,401);
  await call('/api/mobile/widget-revoke',{});assert.equal((await call('/api/widget/summary',null,'',token)).status,401);
 }finally{if(child){child.kill();await new Promise(resolve=>child.once('exit',resolve));}fs.rmSync(dir,{recursive:true,force:true});}
});
