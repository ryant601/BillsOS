'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const {snapshot,register}=require('../mobile-api');
const {projection}=require('../credit-card-manager');
const {applyCalendarStatePatch}=require('../bills-data-integrity');
function fixture(){return {bills:[{id:'card',name:'Citi',amount:100,dueDay:10,startMonth:'2026-12'}],income:[],oneTimeEvents:[{id:'open',name:'Opening',type:'balance-opening-adjustment',date:'2026-06-01',amount:5000,requestedBalance:5000}]};}
test('native snapshot uses the canonical projection including moved dates and adjusted amounts',()=>{
 let data=fixture();const id='2026-12-10|Citi|-100';
 data=applyCalendarStatePatch(data,{baseRevision:0,calendarState:{dateAdjustments:{[id]:{date:'2027-01-03'}},amountAdjustments:{[id]:{amount:80}},completed:{[id]:1}}});
 const mobile=snapshot(data),canonical=projection(data);
 assert.deepEqual(mobile.days.map(d=>d.ending),canonical.map(d=>d.ending));
 const row=mobile.days.find(d=>d.date==='2027-01-03').items[0];
 assert.equal(row.id,id);assert.equal(row.amount,-80);assert.equal(row.completed,true);
 assert.equal(mobile.days.find(d=>d.date==='2026-12-10').items.length,0);
});
test('native paid flags preserve other edits, reject stale writes and enforce view-only access',()=>{
 let data=fixture(),writes=0;const routes=new Map();
 register({get(path,fn){routes.set(path,fn);},post(path,fn){routes.set(path,fn);}}, {readBills:()=>structuredClone(data),readCompleted:()=>({'legacy':1}),writeBills:s=>{writes++;data=s;return s;}});
 const post=(body,role='owner')=>{const res={code:200,setHeader(){},status(c){this.code=c;return this;},json(v){this.value=v;}};routes.get('/api/mobile/completion')({body,billsosSession:{role}},res);return res;};
 const id='2026-12-10|Citi|-100';
 assert.equal(post({id,completed:true,revision:0},'viewer').code,403);
 assert.equal(post({id:'missing',completed:true,revision:0}).code,400);
 const paid=post({id,completed:true,revision:0});assert.equal(paid.code,200);assert.equal(paid.value.revision,1);
 assert.equal(post({id,completed:false,revision:0}).code,409);assert.equal(writes,1);
 assert.equal(post({id,completed:false,revision:1}).code,200);
 const rules=JSON.parse(data.oneTimeEvents.find(e=>e.id==='__billsos_system_rules__').notes);
 assert.equal(rules.calendarState.completed[id],0);assert.equal(rules.calendarState.completed.legacy,1);
});

test('web checkmark reader sees native Planet Networks checkoff and native sees web uncheck',()=>{
 const {completionSnapshot,applyWebCompletion}=require('../mobile-api');
 let data=fixture();data.bills=[{id:'planet',name:'Planet Networks',amount:99,dueDay:12,startMonth:'2026-12'}];
 const id='2026-12-12|Planet Networks|-99';
 const legacy={completed:{'older paid item':1},updatedAt:'2026-12-01T00:00:00Z'};
 const routes=new Map();
 register({get(path,fn){routes.set(path,fn);},post(path,fn){routes.set(path,fn);}}, {readBills:()=>structuredClone(data),readCompleted:()=>completionSnapshot(data,legacy).completed,writeBills:s=>{data=s;return s;}});
 const res={setHeader(){},status(code){this.code=code;return this;},json(value){this.value=value;}};
 routes.get('/api/mobile/completion')({body:{id,completed:true,revision:0},billsosSession:{role:'owner'}},res);
 assert.equal(res.code,undefined);
 const web=completionSnapshot(data,legacy);
 assert.equal(web.completed[id],1);
 assert.equal(web.completed['older paid item'],1);
 assert.notEqual(web.updatedAt,legacy.updatedAt);
 const unpaid={...web.completed};delete unpaid[id];
 data=applyWebCompletion(data,unpaid,web.completed);
 assert.equal(snapshot(data,completionSnapshot(data,legacy).completed).days.find(day=>day.date==='2026-12-12').items[0].completed,false);
 assert.equal(completionSnapshot(data,legacy).completed['older paid item'],1);
 assert.equal(completionSnapshot(data,{completed:{...legacy.completed,[id]:1}}).completed[id],undefined);
});

test('every displayed calendar item can be checked without changing projected cash',()=>{
 let data=fixture();
 data.oneTimeEvents.push(
  {id:'tickpick',name:'Tickpick #3',date:'2026-12-02',amount:-90,type:'adjustment'},
  {id:'kalahari',name:'Kalahari',date:'2026-12-02',amount:-120,type:'balance-correction'},
  {id:'payday',name:'Payday',date:'2026-12-02',amount:1000,type:'income'},
  {id:'transfer',name:'Savings transfer',date:'2026-12-02',amount:-50,type:'transfer'}
 );
 const before=snapshot(data),rows=before.days.find(day=>day.date==='2026-12-02').items;
 assert.equal(rows.length,4);assert.ok(rows.every(row=>row.canComplete));
 const routes=new Map();register({get(p,f){routes.set(p,f);},post(p,f){routes.set(p,f);}},{readBills:()=>data,readCompleted:()=>({}),writeBills:s=>{data=s;return s;}});
 let revision=before.revision;
 for(const row of rows){
  const res={code:200,setHeader(){},status(code){this.code=code;return this;},json(value){this.value=value;}};
  routes.get('/api/mobile/completion')({body:{id:row.id,completed:true,revision},billsosSession:{role:'owner'}},res);
  assert.equal(res.code,200);revision=res.value.revision;
  assert.equal(res.value.days.find(day=>day.date==='2026-12-02').items.find(item=>item.id===row.id).completed,true);
 }
 const after=snapshot(data);
 assert.deepEqual(after.days.map(day=>day.ending),before.days.map(day=>day.ending));
 assert.ok(after.days.find(day=>day.date==='2026-12-02').items.every(row=>row.completed));
});
