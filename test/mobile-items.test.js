'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const {register,snapshot,newCalendarItem,calendarState}=require('../mobile-api');
const {applyCalendarStatePatch}=require('../bills-data-integrity');
const base={kind:'expense',name:'Home repair',amount:125,date:'2026-12-12',requestId:'11111111-1111-4111-8111-111111111111',category:'Household',payMethod:'manual',notes:'Test note'};
function setup(){
 let data={bills:[],income:[],oneTimeEvents:[{id:'opening',name:'Opening',date:'2026-06-01',amount:5000,requestedBalance:5000,type:'balance-opening-adjustment'}]},writes=0;
 data=applyCalendarStatePatch(data,{baseRevision:0,calendarState:{completed:{'existing':1},amountAdjustments:{'prior':{amount:50}}}});
 const routes=new Map();register({get(){},post(path,fn){routes.set(path,fn);}},{readBills:()=>structuredClone(data),readCompleted:()=>({}),writeBills:value=>{data=value;writes++;return value;}});
 return {data:()=>data,writes:()=>writes,post(input,role='owner'){
  const res={code:200,setHeader(){},status(c){this.code=c;return this;},json(value){this.value=value;}};
  routes.get('/api/mobile/items')({body:input,billsosSession:{role}},res);return res;
 }};
}
test('one-time expense uses the shared forecast, preserves edits and is retry-safe',()=>{
 const app=setup(),before=snapshot(app.data());
 const input={...base,revision:before.revision};const saved=app.post(input);
 assert.equal(saved.code,200);assert.equal(app.writes(),1);
 const row=app.data().oneTimeEvents.find(row=>row.id.startsWith('mobile-'));
 assert.equal(row.amount,-125);assert.equal(row.type,'expense');assert.equal(row.date,base.date);
 assert.equal(saved.value.days.find(day=>day.date===base.date).ending,before.days.find(day=>day.date===base.date).ending-125);
 assert.equal(calendarState(app.data()).completed.existing,1);assert.equal(calendarState(app.data()).amountAdjustments.prior.amount,50);
 assert.equal(app.post(input).code,200);assert.equal(app.writes(),1);
 assert.equal(app.post({...input,amount:126}).code,409);assert.equal(app.writes(),1);
});
test('monthly bill starts on first due date and clamps to February month end',()=>{
 const app=setup();const input={...base,kind:'bill',date:'2027-01-31',payMethod:'auto',revision:1};
 const saved=app.post(input);assert.equal(saved.code,200);
 const row=app.data().bills[0];assert.equal(row.dueDay,31);assert.equal(row.startMonth,'2027-01');assert.equal(row.active,true);assert.equal(row.amount,125);assert.equal(row.payMethod,'auto');
 const payments=saved.value.days.flatMap(day=>day.items.filter(item=>item.name===base.name).map(item=>({date:day.date,amount:item.amount})));
 assert.equal(payments[0].date,'2027-01-31');assert.equal(payments[1].date,'2027-02-28');assert.ok(payments.every(item=>item.amount===-125));
});
test('new items reject stale revisions, viewers, invalid dates and invalid amounts',()=>{
 const app=setup();assert.equal(app.post({...base,revision:1},'viewer').code,403);
 assert.equal(app.post({...base,revision:0}).code,409);assert.equal(app.writes(),0);
 for(const extra of [{amount:0},{amount:-1},{amount:1.001},{amount:'bad'},{date:'2027-02-31'},{date:'2028-01-01'},{requestId:'__billsos_system_rules__'},{kind:'unknown'},{name:''},{category:'a'.repeat(81)},{notes:'a'.repeat(1001)}]){
  assert.throws(()=>newCalendarItem({...base,...extra}));
 }
 assert.equal(app.writes(),0);
});
