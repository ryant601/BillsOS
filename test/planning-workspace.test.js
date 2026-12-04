'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const {summary,mutate,register,weekStart}=require('../planning-workspace');
const {applyCalendarStatePatch}=require('../bills-data-integrity');
const {editOccurrence,editSource}=require('../mobile-workspace');
const {projection,comparePlan}=require('../credit-card-manager');
function fixture(){return {updatedAt:'v1',bills:[{id:'citi',name:'Citi',amount:100,dueDay:10,startMonth:'2026-12',endMonth:'2027-02'},{id:'fund',name:'Fund Spending Account',amount:400,dueDay:12,startMonth:'2026-12'}],income:[{id:'pay',name:'Salary',amount:2000,schedule:'biweekly',startDate:'2026-12-04'}],oneTimeEvents:[{id:'open',name:'Opening',type:'balance-opening-adjustment',date:'2026-06-01',amount:1000,requestedBalance:1000},{id:'refund',name:'Refund',type:'income',date:'2026-12-03',amount:50}]};}
const pocket=(id,location='bill-pay',balance=100)=>({action:'pocket',id,name:'Home renovations',target:1000,balance,targetDate:'2027-03-10',location});
test('paycheck windows group salary dates, exclude the following paycheck and count funding once',()=>{
 const data=fixture();data.income.push({id:'partner',name:'Partner salary',amount:500,schedule:'biweekly',startDate:'2026-12-04'});
 const saved=mutate({},pocket('reno'),data,{},'2026-12-03'),before=JSON.stringify(data),result=summary(data,saved,{},'2026-12-03');
 assert.equal(result.current.start,'2026-12-03');assert.equal(result.current.end,'2026-12-03');assert.equal(result.current.income,50);assert.equal(result.current.headroom,0);
 assert.equal(result.upcoming.start,'2026-12-04');assert.equal(result.upcoming.end,'2026-12-17');assert.equal(result.upcoming.income,2500);assert.equal(result.upcoming.outflow,500);assert.equal(result.upcoming.headroom,2000);assert.equal(result.upcoming.items.filter(r=>r.name==='Fund Spending Account').length,1);
 assert.equal(JSON.stringify(data),before);assert.equal(summary(data,saved,{},'2026-12-04').current.end,'2026-12-17');
});
test('external savings do not reduce bill-pay flexibility; bill-pay pockets and cushion are protected without changing forecast',()=>{
 const data=fixture(),plain=summary(data,{}, {},'2026-12-04');let state=mutate({},pocket('external','external',500),data,{},'2026-12-04');state=mutate(state,pocket('internal','bill-pay',100),data,{},'2026-12-04');
 const r=summary(data,state,{},'2026-12-04');assert.equal(r.earmarked,100);assert.equal(r.current.headroom,plain.current.headroom-100);assert.equal(r.current.lowest,plain.current.lowest);assert.equal(r.pockets[0].monthlyNeeded,125);assert.equal(r.pockets[1].monthlyNeeded,225);
 const tooMuch=mutate(state,pocket('internal','bill-pay',9000),data,{},'2026-12-04');const short=summary(data,tooMuch,{},'2026-12-04').current;assert.equal(short.headroom,0);assert.ok(short.shortfall>0);
});
test('canonical cross-month overrides, paid flags, splits, and corrections remain in totals',()=>{
 let data=fixture();data=editOccurrence(data,{id:'2026-12-10|Citi|-100',date:'2027-01-03',amount:100,notes:'Move'});
 data.oneTimeEvents.push({id:'reset',name:'Balance reset',type:'balance-opening-adjustment',date:'2026-12-06',amount:9999,requestedBalance:2500,notes:'Requested balance $2,500.00'});
 data=applyCalendarStatePatch(data,{baseRevision:1,calendarState:{completed:{'2026-12-12|Fund Spending Account|-400':1}}});
 const result=summary(data,{}, {},'2026-12-04');assert.equal(result.current.outflow,400);assert.equal(result.current.income,2000);assert.equal(result.current.adjustments,-550);assert.equal(result.current.items.find(r=>r.sourceId==='fund').completed,true);
 assert.equal(result.week.unpaid.some(r=>r.id.includes('Fund Spending')),false);assert.equal(result.months[0].committed,400);assert.equal(result.months[1].committed,600);
 const split=editOccurrence(fixture(),{id:'2026-12-10|Citi|-100',date:'2026-12-05',amount:33.33,notes:'',split:{date:'2026-12-10',amount:66.67}});
 assert.equal(summary(split,{}, {},'2026-12-04').months[0].committed,500);
});
test('weekly reviews record evidence, accept an overdrawn balance, and never reset projected cash',()=>{
 const data=fixture(),before=JSON.stringify(data),input={action:'review',balance:-10,balanceChecked:true,paymentsChecked:true,outlookChecked:true};
 const saved=mutate({},input,data,{},'2026-12-04');assert.equal(saved.reviews[0].balance,-10);assert.equal(saved.reviews[0].week,'2026-11-29');assert.equal(weekStart('2027-01-01'),'2026-12-27');assert.equal(saved.reviews[0].forecast,projection(data).find(d=>d.date==='2026-12-04').ending);assert.equal(JSON.stringify(data),before);
 assert.throws(()=>mutate({}, {...input,outlookChecked:false},data,{},'2026-12-04'),/three review steps/);
});
test('pocket undo is isolated and will not overwrite a later edit to the same pocket',()=>{
 const data=fixture();let saved=mutate({},pocket('a'),data,{},'2026-12-04'),id=saved.history[0].id;saved=mutate(saved,pocket('b'),data,{},'2026-12-04');
 const undone=mutate(saved,{action:'undo',id},data,{},'2026-12-04');assert.deepEqual(undone.pockets.map(p=>p.id),['b']);
 saved=mutate(saved,pocket('a','bill-pay',200),data,{},'2026-12-04');assert.throws(()=>mutate(saved,{action:'undo',id},data,{},'2026-12-04'),/changed again/);
 assert.throws(()=>mutate({}, {...pocket('a'),balance:0.001},data,{},'2026-12-04'),/two decimals/);
 assert.throws(()=>mutate({}, {...pocket('a'),targetDate:'2027-02-30'},data,{},'2026-12-04'),/valid date/);
});
test('kept scenarios are generated server-side, fingerprint-checked, and do not schedule payments',()=>{
 const data=fixture(),cards={cards:[{id:'cc',name:'Citi',sourceBillId:'citi',balance:1000,balanceAsOf:'2026-12-01',apr:20,payment:100}]};
 const compare=(d,input)=>comparePlan(d,input,{readStore:()=>cards,currentDate:()=> '2026-12-04'}),input={planId:'scenario-test-123456789',start:'2027-03-10',months:1,extra:0,lump:500,buffer:0},result=compare(data,input),before=JSON.stringify(data);
 const saved=mutate({}, {action:'scenario',name:'Relief',strategy:'relief',input,fingerprint:result.fingerprint,plan:{monthlyRelief:9999}},data,{},'2026-12-04',compare);
 assert.equal(saved.scenarios[0].plan.monthlyRelief,result.scenarios.find(s=>s.strategy==='relief').monthlyRelief);assert.equal(JSON.stringify(data),before);
 assert.throws(()=>mutate({}, {action:'scenario',name:'Old',strategy:'relief',input,fingerprint:'stale'},data,{},'2026-12-04',compare),/changed/);
});
test('planning requires owner and exact planning, calendar, and source versions',()=>{
 let data=fixture(),saved={pockets:[],revision:0},writes=0;const routes=new Map();register({get(p,f){routes.set('GET '+p,f);},post(p,f){routes.set('POST '+p,f);}},{readBills:()=>data,readPlanning:()=>saved,readCompleted:()=>({}),writePlanning:s=>{saved=s;writes++;},currentDate:()=> '2026-12-04'});
 const call=(body,role='owner')=>{const res={code:200,setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};routes.get('POST /api/planning')({body,billsosSession:{role}},res);return res;};
 const input={...pocket('a'),revision:0,calendarRevision:0,sourceVersion:'v1'};
 assert.equal(call(input,'viewer').code,403);assert.equal(call({...input,sourceVersion:null}).code,409);assert.equal(call({...input,calendarRevision:1}).code,409);assert.equal(call(input).code,200);assert.equal(call(input).code,409);assert.equal(writes,1);
 data.updatedAt='v2';assert.equal(call({...input,revision:1}).code,409);
});
test('bill details validate website and dates while preserving shared schedules',()=>{
 const data=fixture(),updated=editSource(data,{collection:'bills',id:'citi',amount:100,dueDay:10,paymentAccount:'Bill-pay checking',billerURL:'https://example.com/pay',promoEnd:'2027-03-10'});
 assert.equal(updated.bills[0].paymentAccount,'Bill-pay checking');assert.equal(updated.bills[0].billerURL,'https://example.com/pay');assert.deepEqual(updated.income,data.income);
 for(const url of ['javascript:alert(1)','https://user:password@example.com'])assert.throws(()=>editSource(data,{collection:'bills',id:'citi',amount:100,dueDay:10,billerURL:url}),/https/);
});
test('debt comparisons protect bill-pay pockets and reject a stale save after an earmark changes',()=>{
 const manager=require('../credit-card-manager'),data=fixture(),cards={revision:0,cards:[{id:'cc',name:'Citi',sourceBillId:'citi',balance:1000,balanceAsOf:'2026-12-01',apr:20,payment:100}]};
 let saved={pockets:[{id:'reserve',location:'bill-pay',balance:500},{id:'reno',location:'external',balance:9000}]},writes=0;const routes=new Map();
 manager.register({get(p,f){routes.set(p,f);},post(p,f){routes.set(p,f);}},{readStore:()=>cards,writeStore:()=>{},readBills:()=>data,writeBills:()=>{writes++;},readPlanning:()=>saved,currentDate:()=> '2026-12-04'});
 const input={planId:'reserve-preview-123456',start:'2026-12-04',months:1,extra:0,lump:500,buffer:950};
 const compare=()=>manager.comparePlan(data,input,{readStore:()=>cards,readPlanning:()=>saved,currentDate:()=> '2026-12-04'});
 const original=compare();assert.equal(original.buffer,1450);assert.equal(original.cashFloor,950);assert.equal(original.earmarked,500);
 saved.pockets[0].balance=2500;const updated=compare();assert.equal(updated.buffer,3450);assert.notEqual(updated.fingerprint,original.fingerprint);assert.equal(updated.scenarios.find(s=>s.strategy==='relief').safe,false);
 const res={code:200,status(n){this.code=n;return this;},json(v){this.value=v;}};
 routes.get('/api/credit-cards/debt-scenarios/save')({body:{input,planId:input.planId,strategy:'relief',fingerprint:original.fingerprint}},res);assert.equal(res.code,409);assert.equal(writes,0);
});
test('hiding a Manage item persists separately from schedules, paid flags and cash flow, and supports restore and undo',()=>{
 const data=applyCalendarStatePatch(fixture(),{baseRevision:0,calendarState:{completed:{'2026-12-10|Citi|-100':1}}}),original=structuredClone(data),before=projection(data);
 const input={action:'source-visibility',id:'citi',collection:'bills',hidden:true};
 let saved=mutate({},input,data,{},'2026-12-04');
 assert.deepEqual(saved.hiddenSources,[{id:'bills|citi',sourceId:'citi',collection:'bills'}]);
 assert.deepEqual(summary(data,JSON.parse(JSON.stringify(saved)),{},'2026-12-04').hiddenSources,saved.hiddenSources);
 assert.deepEqual(data,original);assert.deepEqual(projection(data),before);
 const restored=mutate(saved,{...input,hidden:false},data,{},'2026-12-04');assert.deepEqual(restored.hiddenSources,[]);
 const undone=mutate(saved,{action:'undo',id:saved.history[0].id},data,{},'2026-12-04');assert.deepEqual(undone.hiddenSources,[]);
 saved=mutate(saved,pocket('pocket'),data,{},'2026-12-04');assert.equal(saved.hiddenSources.length,1);
 for(const bad of [{...input,collection:'__proto__'},{...input,id:'missing'},{...input,hidden:'true'},{...input,id:'__billsos_system_rules__'}])assert.throws(()=>mutate({},bad,data,{},'2026-12-04'),/saved item|no longer/);
 assert.throws(()=>mutate({},{...input,id:'open',collection:'oneTimeEvents'},data,{},'2026-12-04'),/no longer/);
});
