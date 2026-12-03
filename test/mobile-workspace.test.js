'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const api=require('../mobile-workspace'),history=require('../mobile-history');
const {snapshot,calendarState}=require('../mobile-api');
const {applyCalendarStatePatch}=require('../bills-data-integrity');
function fixture(){return {bills:[{id:'card',name:'Citi',amount:100,dueDay:10,startMonth:'2026-12',creditCardId:'test-card'}],income:[{id:'pay',name:'Salary',schedule:'biweekly',startDate:'2026-12-04',amount:2000}],oneTimeEvents:[{id:'open',name:'Opening',type:'balance-opening-adjustment',date:'2026-06-01',amount:5000,requestedBalance:5000}]};}
const id='2026-12-10|Citi|-100';
test('occurrence preview is nonmutating and cross-year move preserves identity, notes and future cash',()=>{
 const data=fixture(),original=structuredClone(data);
 const after=api.editOccurrence(data,{id,date:'2027-01-05',amount:80,notes:'Call issuer'});
 assert.deepEqual(data,original);
 const snap=snapshot(after),row=snap.days.find(d=>d.date==='2027-01-05').items.find(r=>r.id===id);
 assert.equal(row.amount,-80);assert.equal(row.notes,'Call issuer');
 assert.equal(snap.days.find(d=>d.date==='2026-12-10').items.length,0);
 const impact=api.impact(data,after,'2026-12-03');assert.equal(impact.months[0].month,'2026-12');assert.equal(impact.months[0].after-impact.months[0].before,100);
 assert.equal(impact.months.find(m=>m.month==='2027-01').after-impact.months.find(m=>m.month==='2027-01').before,20);
});
test('split keeps exact cents, debt links and original flag identity without duplicating principal',()=>{
 const data=fixture(),after=api.editOccurrence(data,{id,date:'2026-12-05',amount:33.33,notes:'Split',split:{date:'2026-12-10',amount:66.67}});
 const rows=snapshot(after).days.filter(d=>d.date>='2026-12-01'&&d.date<='2026-12-31').flatMap(d=>d.items).filter(r=>r.amount<0);
 assert.equal(rows.length,2);assert.equal(rows.reduce((n,r)=>n+Math.round(-r.amount*100),0),10000);
 assert.equal(after.oneTimeEvents.find(r=>r.id.startsWith('mobile-split')).creditCardId,'test-card');
 assert.throws(()=>api.editOccurrence(data,{id,date:'2026-12-05',amount:30,split:{date:'2026-12-10',amount:60}}),/total|add up/);
});
test('undo preserves unrelated edits and refuses to overwrite a later edit to the same occurrence',()=>{
 let data=fixture(),after=api.editOccurrence(data,{id,date:'2027-01-05',amount:80,notes:'Call issuer'});
 after=history.record(data,after,'Moved Citi');const change=history.entries(after)[0].id;
 after.oneTimeEvents.push({id:'refund',name:'Refund',type:'income',date:'2026-12-12',amount:25});
 const undone=history.undo(after,change);assert.equal(undone.oneTimeEvents.find(r=>r.id==='refund').amount,25);
 assert.equal(snapshot(undone).days.find(d=>d.date==='2026-12-10').items[0].amount,-100);
 const newer=api.editOccurrence(after,{id,date:'2027-01-06',amount:75,notes:'Newer'});
 assert.throws(()=>history.undo(newer,change),/changed again/);
});
test('repricing schedules preserves occurrence overrides and paid states, changing only the chosen source',()=>{
 let data=applyCalendarStatePatch(fixture(),{baseRevision:0,calendarState:{dateAdjustments:{[id]:{date:'2027-01-05'}},amountAdjustments:{[id]:{amount:80}},completed:{[id]:1}}});
 const after=api.editSource(data,{collection:'bills',id:'card',amount:90,dueDay:10,notes:'Updated'});
 const row=snapshot(after).days.find(d=>d.date==='2027-01-05').items.find(r=>r.id==='2026-12-10|Citi|-90');
 assert.equal(row.amount,-80);assert.equal(row.completed,true);assert.deepEqual(after.income,data.income);
});
test('payday window uses recurring income and excludes the next payday, not a one-time refund',()=>{
 const data=fixture();data.oneTimeEvents.push({id:'refund',name:'Refund',date:'2026-12-03',amount:25,type:'income'});
 const result=api.workspace(data,{},'2026-12-03');assert.equal(result.payday.nextDate,'2026-12-04');assert.equal(result.payday.through,'2026-12-03');assert.equal(result.payday.income,25);
});
test('new mobile routes require ownership and both calendar and source versions',()=>{
 let data=fixture();const routes=new Map();api.register({get(p,f){routes.set(p,f);},post(p,f){routes.set(p,f);}},{readBills:()=>structuredClone(data),readCompleted:()=>({}),writeBills:s=>(data=s),currentDate:()=> '2026-12-03'});
 const post=(path,body,role='owner')=>{const res={code:200,setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};routes.get('/api/mobile/'+path)({body,billsosSession:{role}},res);return res;};
 const input={id,date:'2027-01-05',amount:80,notes:'Moved',revision:0,sourceVersion:null};
 assert.equal(post('occurrence-preview',input,'viewer').code,403);
 assert.equal(post('occurrence-preview',{...input,revision:1}).code,409);
 const preview=post('occurrence-preview',input);assert.equal(preview.code,200);assert.ok(preview.value.fingerprint);
 assert.equal(post('occurrence',{...input,fingerprint:'stale'}).code,400);
 assert.equal(post('occurrence',{...input,fingerprint:preview.value.fingerprint}).code,200);
 assert.equal(history.entries(data).length,1);
 data.updatedAt='newer-source';assert.equal(post('source',{collection:'bills',id:'card',amount:90,dueDay:10,revision:calendarState(data).revision,sourceVersion:null}).code,409);
});

test('an older full web save cannot erase the server-owned undo journal',()=>{
 const {prepareFullWrite}=require('../bills-data-integrity');
 const before=fixture(),after=history.record(before,api.editOccurrence(before,{id,date:'2026-12-12',amount:100,notes:''}),'Moved');
 const merged=prepareFullWrite(after,before);assert.equal(history.entries(merged).length,1);
});

test('changing a monthly due day retains the paid flag on its new occurrence key',()=>{
 const data=applyCalendarStatePatch(fixture(),{baseRevision:0,calendarState:{completed:{[id]:1}}});
 const after=api.editSource(data,{collection:'bills',id:'card',amount:100,dueDay:15});
 const moved=snapshot(after).days.find(d=>d.date==='2026-12-15').items[0];assert.equal(moved.completed,true);
});
