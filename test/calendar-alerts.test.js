const {test}=require('node:test'),assert=require('node:assert/strict');
const alerts=require('../calendar-alerts');
const data={bills:[{id:'card',name:'Example card',amount:100,dueDay:10,startMonth:'2026-12'}],income:[],oneTimeEvents:[]};
const id='2026-12-10|Example card|-100';
const paid=require('../mobile-api').applyWebCompletion(data,{[id]:1});
const date='2026-12-10';
test('Eastern slots include DST, Monday and daily separately, with bounded retry windows',()=>{
 const kind=stamp=>alerts.slot(new Date(stamp+'Z')).kind;
 assert.equal(kind('2026-12-07T12:00'),'weekly');
 assert.equal(kind('2026-12-08T12:00'),null);
 assert.equal(kind('2026-07-06T11:00'),'weekly');
 assert.equal(kind('2026-07-06T11:30'),'daily');
 assert.equal(kind('2026-07-06T12:00'),'relief');
 assert.equal(kind('2026-07-06T12:30'),null);
});
test('canonical unpaid rows, Sunday boundary, positive confirmations, private by default',()=>{
 const day=alerts.prepare(data,{}, {kind:'daily',date});
 assert.deepEqual(day.rows.map(r=>r.id),[id]);
 assert.equal(alerts.prepare(data,{}, {kind:'weekly',date:'2026-12-07'}).rows.length,1);
 assert.equal(alerts.prepare(paid,{}, {kind:'daily',date}).rows.length,0);
 const event=alerts.completion(data,paid,{});
 assert.match(event.body,/marked paid/);
 assert.equal(alerts.completion(paid,paid,{}),null);
 assert.equal(alerts.completion(paid,data,{}),null);
 assert.doesNotMatch(JSON.stringify(alerts.payload(event,false)),/Example|100/);
 assert.match(alerts.payload(event,true).alert.body,/Example card/);
 const row=day.rows[0];
 const days=Array.from({length:8},(_,i)=>({date:'2026-12-0'+(i+1),items:i>=6?[row]:[{...row,amount:4},{...row,name:'Transfer'},{...row,canComplete:false}]}));
 assert.equal(alerts.summary(days,days[0].date,'weekly').rows.length,1);
});
test('relief requires an unpaid bill, higher projected minimum and no earlier payment',()=>{
 const days=require('../mobile-api').snapshot(data).days;
 const c={name:'Example card',from:date,to:'2026-12-13',lowestBefore:0,lowestAfter:100,amount:100};
 assert.equal(alerts.relief([{...c,lowestAfter:0},{...c,firstDate:'2026-12-09'}],days,date),null);
 assert.equal(alerts.relief([c],require('../mobile-api').snapshot(paid).days,date),null);
 const event=alerts.relief([c],days,date);
 assert.equal(alerts.payload(event,false).destination,'suggestions');
 assert.doesNotMatch(JSON.stringify(alerts.payload(event,false)),/Example|100/);
});
test('delivery survives restart, respects device preferences and only retries failed devices',async t=>{
 const fs=require('node:fs'),path=require('node:path'),os=require('node:os');
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'alert-test-'));
 t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
 const sent=[];
 function start(){
  let post,run;
  const service=require('../mobile-push').create(dir,{APNS_PRIVATE_KEY:'fixture'},async(d,_,event)=>{
    sent.push(d.platform+'-'+event.kind);
    if (event.kind==='paid') sent.push(event.alert.body);
    return sent.length===1?503:200;
  });
  service.register({post(_,fn){post=fn},use(fn){run=fn}});
  const request=platform=>({headers:{cookie:'billsos_session='+platform},billsosSession:{role:'owner',expiresAt:Date.parse('2099-01-01')}});
  return {enable:platform=>post({...request(platform),body:{action:'enable',token:(platform==='ios'?'a':'b').repeat(64),platform,paid:platform==='ios',names:true,paidAmounts:true}},{setHeader(){},json(){}}),
   tick:()=>service.tick(()=>({data,legacy:{}}),new Date(date+'T12:30Z')),
   check:()=>run(request('ios'),{},()=>service.changed(data,paid,{}))};
 }
 const s=start();await s.enable('ios');await s.enable('mac');await s.tick();
 await start().tick();await start().tick();start().check();
 assert.deepEqual(sent,['ios-daily','mac-daily','ios-daily','ios-paid','Example card marked paid · $100.00']);
});

test('paid details respect both lock-screen choices and stay out of other alerts',()=>{
 const event=alerts.completion(data,paid,{});
 const body=(names,amounts)=>alerts.payload(event,names,amounts).alert.body;
 assert.equal(body(true,false),'Example card marked paid');
 assert.equal(body(false,true),'Bill marked paid · $100.00');
 assert.equal(body(false,false),event.body);
 const row={name:'Internet',amount:-1234.56};
 event.rows.push(row);
 assert.equal(body(true,true),'2 bills marked paid\nExample card · $100.00\nInternet · $1,234.56');
 event.rows.push(row,row,{name:'Hidden',amount:-12});
 assert.match(body(true,true),/\+1 more$/);
 assert.doesNotMatch(body(true,true),/Hidden/);
 assert.doesNotMatch(alerts.payload({...event,kind:'daily'},true,true).alert.body,/\$/);
});
