const fs=require('fs'),os=require('os'),path=require('path'),net=require('net'),cp=require('child_process'),assert=require('assert/strict');
const test=require('node:test');
const root=path.resolve(__dirname,'..');
test('stale browser snapshots cannot clear a native checkoff; explicit web uncheck syncs',{timeout:15000},async()=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'billsos-paid-sync-'));let child;
 try{
 const port=await new Promise(resolve=>{const s=net.createServer();s.listen(0,'127.0.0.1',()=>{const p=s.address().port;s.close(()=>resolve(p));});});
 fs.writeFileSync(path.join(dir,'bills.json'),JSON.stringify({bills:[{id:'planet',name:'Planet Networks',amount:99,dueDay:12,startMonth:'2026-12'}],income:[],oneTimeEvents:[]}));
 const env={...process.env,PORT:String(port),BILLS_DATA_DIR:dir,BILLS_READONLY_FILE:path.join(dir,'readonly.json'),BILLS_OWNER_USERNAME:'test-owner',BILLS_OWNER_PASSWORD:'synthetic-local-password',BILLS_SESSION_SECRET:'synthetic-local-session-secret'};
 child=cp.spawn(process.execPath,['-r','./q1-2027-calendar-seed-preload.js','-r','./rest-2027-calendar-seed-preload.js','-r','./att-deck-calendar-fix-preload.js','-r','./payment-splits-preserve-preload.js','-r','./readonly-calendar-preload.js','-r','./html-hotfix-loader.js','-r','./cache-coherence-preload.js','server.js'],{cwd:root,env,stdio:['ignore','pipe','pipe']});
 await new Promise((resolve,reject)=>{const timeout=setTimeout(()=>reject(Error('Server startup timed out')),10000);child.once('exit',code=>{clearTimeout(timeout);reject(Error('Server exited '+code));});child.stdout.on('data',data=>{if(/listening|running|BillsOS/i.test(String(data))){clearTimeout(timeout);resolve();}});});
 const access=require(path.join(root,'access-control')).createAccessControl(env),cookie='billsos_session='+access.createSession(access.authenticate('test-owner','synthetic-local-password'));
 const call=async(endpoint,body)=>{const r=await fetch('http://127.0.0.1:'+port+endpoint,{method:body?'POST':'GET',headers:{cookie,'Content-Type':'application/json'},...(body?{body:JSON.stringify(body)}:{})});assert.equal(r.status,200,await r.clone().text());return r.json();};
 const before=await call('/api/mobile/calendar'),id='2026-12-12|Planet Networks|-99';
 await call('/api/mobile/completion',{id,completed:true,revision:before.revision});
 const web=await call('/api/checkmarks');assert.equal(web.completed[id],1);
 await call('/api/checkmarks',{completed:{}});
 assert.equal((await call('/api/checkmarks')).completed[id],1);
 const data=await call('/api/bills');
 const patch=await fetch('http://127.0.0.1:'+port+'/api/bills/calendar-state',{method:'PATCH',headers:{cookie,'Content-Type':'application/json'},body:JSON.stringify({baseRevision:data.revision,calendarState:{completed:{}}})});
 assert.equal(patch.status,200);assert.equal((await call('/api/checkmarks')).completed[id],1);
 await call('/api/checkmarks',{changes:{[id]:false}});
 const after=await call('/api/mobile/calendar');assert.equal(after.days.find(d=>d.date==='2026-12-12').items[0].completed,false);

 }finally{if(child){child.kill();await new Promise(resolve=>child.once('exit',resolve));}fs.rmSync(dir,{recursive:true,force:true});}
});
