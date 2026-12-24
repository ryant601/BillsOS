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
 assert.equal(preview.value.forecast,undefined);
 const withForecast=post('occurrence-preview',{...input,includeForecast:true});
 assert.equal(withForecast.code,200);
 assert.equal(withForecast.value.fingerprint,preview.value.fingerprint);
 assert.deepEqual(withForecast.value.impact,preview.value.impact);
 assert.equal(withForecast.value.forecast[0].date,'2026-12-01');
 assert.equal(withForecast.value.forecast.at(-1).date,'2027-01-31');
 const movedDay=withForecast.value.forecast.find(d=>d.date==='2026-12-10');
 const newDay=withForecast.value.forecast.find(d=>d.date==='2027-01-05');
 assert.equal(movedDay.proposed-movedDay.current,100);
 assert.equal(newDay.proposed-newDay.current,20);
 assert.deepEqual(data,fixture());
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

test('both native split parts count toward card estimates and debt scenarios',()=>{
 const {estimateBalances,debtScenarios}=require('../credit-card-manager');
 const data=api.editOccurrence(fixture(),{id,date:'2026-12-05',amount:33.33,notes:'Split',split:{date:'2026-12-10',amount:66.67}});
 // Most bills are linked by tracker sourceBillId rather than an inline creditCardId.
 delete data.bills[0].creditCardId;
 const extra=data.oneTimeEvents.find(r=>r.splitSourceBillId);delete extra.creditCardId;
 const cards=[{id:'card-tracker',name:'Citi',sourceBillId:'card',balance:1000,balanceAsOf:'2026-12-01',apr:0,payment:100}];
 const estimates=estimateBalances(data,cards,{},'2026-12-03');
 assert.equal(estimates[0].months.find(m=>m.month==='2026-12').ending,900);
 const plans=debtScenarios(data,cards,{start:'2026-12-04',months:1,extra:0,lump:0,buffer:0},{},'2026-12-03');
 assert.equal(plans.scenarios[0].monthly.find(m=>m.month==='2026-12').debt,900);
});

test('legacy income anchors and one-time date aliases are normalized without duplicate outflows',()=>{
 const data=fixture();data.income=[{id:'legacy-pay',name:'Salary',schedule:'biweekly',anchorDate:'2026-12-04',amount:2000}];data.oneTimeEvents.push({id:'legacy-expense',name:'Expense',iso:'2026-12-05',type:'expense',amount:-10});
 const workspace=api.workspace(data,{},'2026-12-03');assert.equal(workspace.sources.find(r=>r.id==='legacy-pay').startDate,'2026-12-04');assert.equal(workspace.sources.find(r=>r.id==='legacy-expense').date,'2026-12-05');
 const after=api.editSource(data,{collection:'oneTimeEvents',id:'legacy-expense',date:'2026-12-06',amount:10});
 const rows=snapshot(after).days.flatMap(d=>d.items).filter(r=>r.sourceId==='legacy-expense');assert.equal(rows.length,1);assert.equal(rows[0].date,'2026-12-06');
});
test('retrying a planned expense cannot duplicate it or silently accept different details',()=>{
 let data=fixture();const routes=new Map();api.register({get(p,f){routes.set(p,f);},post(p,f){routes.set(p,f);}},{readBills:()=>structuredClone(data),readCompleted:()=>({}),writeBills:s=>(data=s),currentDate:()=> '2026-12-03'});
 const call=body=>{const res={code:200,setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};routes.get('/api/mobile/plan-expense/save')({body,billsosSession:{role:'owner'}},res);return res;};
 const input={name:'Planned expense',requestId:'d6fa60a7-d5e5-4c08-a979-de82795860f2',date:'2026-12-20',amount:25,revision:0,sourceVersion:null};
 assert.equal(call(input).code,200);input.revision=calendarState(data).revision;
 assert.equal(call(input).code,200);assert.equal(call({...input,amount:30}).code,400);
 assert.equal(data.oneTimeEvents.filter(r=>r.name===input.name).length,1);
});

test('renaming a bill keeps its identity, payment history and occurrence overrides',()=>{
 const original=api.editOccurrence(fixture(),{id,date:'2027-01-05',amount:80,notes:'Keep me'});
 const after=api.editSource(original,{collection:'bills',id:'card',name:'  Citi Rewards  ',amount:100,dueDay:10}, {[id]:1});
 const payment=snapshot(after).days.find(day=>day.date==='2027-01-05').items.find(item=>item.name==='Citi Rewards');
 assert.equal(payment.amount,-80);
 assert.equal(payment.notes,'Keep me');
 assert.equal(after.bills[0].id,'card');
 assert.equal(after.bills[0].creditCardId,'test-card');
 const paid=api.editSource(fixture(),{collection:'bills',id:'card',name:'Citi Rewards',amount:125,dueDay:11},{[id]:1});
 assert.equal(snapshot(paid).days.find(day=>day.date==='2026-12-11').items[0].completed,true);
 for(const name of ['  ','a|b','x'.repeat(101)])assert.throws(()=>api.editSource(fixture(),{collection:'bills',id:'card',name,amount:100,dueDay:10}),/bill name/);
});

test('editing the second biweekly paycheck preserves earlier deposits and balances',()=>{
 const data=fixture();
 data.income[0].startDate='2026-12-11';
 data.income[0].amount=3761;
 const before=snapshot(data).days;
 const input={id:'2026-12-25|Salary|3761',date:'2026-12-25',amount:4260};
 const next=api.editOccurrence(data,input), after=snapshot(next).days;
 const prior=days=>days.filter(d=>d.date<'2026-12-25');
 assert.ok(JSON.stringify(prior(before))===JSON.stringify(prior(after)),'prior days changed');
 const checks=after.find(d=>d.date===input.date).items.filter(i=>i.name==='Salary');
 assert.deepEqual(checks.map(i=>i.amount),[4260]);
 assert.equal(calendarState(next).dateAdjustments[input.id],undefined);
 assert.throws(()=>api.editOccurrence(data,{...input,date:'2026-12-11'}),/already/);
 assert.throws(()=>api.editOccurrence(data,{...input,date:'2026-12-10'}),/confirm/i);
});

function balanceFixture(){
 let data=fixture(),route;
 api.register({get(){},post(path,fn){if(path==='/api/mobile/balance')route=fn;}},{
  readBills:()=>data,readCompleted:()=>({}),writeBills:next=>data=next
 });
 function edit(body,role='owner'){
  let code=200,result;
  route({body:{revision:calendarState(data).revision,sourceVersion:data.updatedAt||null,...body},billsosSession:{role}},
   {setHeader(){},status(n){code=n;return this;},json(v){result=v;}});
  return {code,result};
 }
 return {edit,get data(){return data;}};
}
test('daily balance edits reconcile cents, keep earlier days and bills intact, carry across years and undo',()=>{
 const f=balanceFixture(),date='2026-12-31',before=snapshot(f.data).days;
 const i=before.findIndex(d=>d.date===date),end=Math.round(before[i].ending*100);
 const request={date,kind:'ending',expectedCents:end,targetCents:end-327};
 const first=f.edit(request);assert.equal(first.code,200);
 assert.deepEqual(first.result.days.slice(0,i),before.slice(0,i));
 assert.equal(first.result.days[i].beginning,before[i].beginning);
 assert.equal(first.result.days[i].items.find(r=>r.sourceId==="balance-ending-"+date).canComplete,false);
 assert.equal(Math.round(first.result.days[i+1].beginning*100),end-327);
 assert.equal(f.edit(request).code,400);
 assert.equal(f.edit({...request,expectedCents:end-327,targetCents:end+50}).code,200);
 assert.deepEqual(f.data.oneTimeEvents.filter(r=>r.id==='balance-ending-'+date).map(r=>r.amount),[0.5]);
 const restored=history.undo(f.data,history.entries(f.data).at(-1).id);
 assert.equal(Math.round(snapshot(restored).days[i].ending*100),end-327);
 assert.equal(f.edit({...request,expectedCents:end+50,targetCents:end}).code,200);
 assert.deepEqual(snapshot(f.data).days,before);
});
test('starting balance resets before scheduled bills and protects earlier activity and later baselines',()=>{
 const f=balanceFixture(),date='2026-12-10',before=snapshot(f.data).days,i=before.findIndex(d=>d.date===date);
 const request={date,kind:'beginning',expectedCents:Math.round(before[i].beginning*100),targetCents:-125};
 for(const bad of [{kind:'other'},{date:'2026-02-30'},{targetCents:0.2},{targetCents:null},{targetCents:100000001}])assert.equal(f.edit({...request,...bad}).code,400);
 assert.equal(f.edit(request,'viewer').code,403);
 assert.equal(f.edit({...request,revision:999}).code,409);
 assert.equal(f.edit({...request,sourceVersion:'old'}).code,409);
 assert.deepEqual(snapshot(f.data).days,before);
 const result=f.edit(request).result.days;
 assert.deepEqual(result.slice(0,i),before.slice(0,i));
 assert.equal(result[i].beginning,-1.25);assert.equal(result[i].ending,-101.25);
 assert.deepEqual(result[i].items,before[i].items);
 assert.equal(f.edit({date:before[i-1].date,kind:'ending',expectedCents:Math.round(before[i-1].ending*100),targetCents:0}).result.days[i].beginning,-1.25);
});

test('moving one Pay in 4 installment leaves its same-month sibling and balances intact',()=>{
 const data=fixture();
 for(const day of ['15','29'])data.oneTimeEvents.push({id:'pay4-'+day,name:'Pay in 4',date:'2026-12-'+day,amount:-72.01,type:'expense'});
 const id='2026-12-15|Pay in 4|-72.01';
 const before=snapshot(data).days;
 const moved=api.editOccurrence(data,{id,date:'2026-12-16',amount:72.01});
 const after=snapshot(moved).days;
 const installments=days=>days.flatMap(d=>d.items.filter(i=>i.name==='Pay in 4').map(i=>[d.date,i.amount]));
 assert.deepEqual(installments(after),[['2026-12-16',-72.01],['2026-12-29',-72.01]]);
 for(const [i,d] of before.entries())assert.equal(Math.round(after[i].ending*100),Math.round(d.ending*100)+(d.date==='2026-12-15'?7201:0),d.date);
 const edited=api.editOccurrence(moved,{id,date:'2026-12-15',amount:70});
 assert.deepEqual(installments(snapshot(edited).days),[['2026-12-15',-70],['2026-12-29',-72.01]]);
});

test('an orphaned move cannot follow a different payment, even with the same original date',()=>{
 const data=fixture();
 const moved=api.editOccurrence(data,{id,date:'2026-12-16',amount:75});
 for(const dueDay of [10,20]){
  const replacement={...moved,bills:[{...data.bills[0],id:'other',dueDay}]};
  const days=snapshot(replacement).days;
  const rows=days.flatMap(d=>d.items.filter(r=>r.sourceId==='other'&&d.date.startsWith('2026-12')).map(r=>[d.date,r.amount]));
  assert.deepEqual(rows,[['2026-12-'+dueDay,-100]]);
 }
});
test('ambiguous original keys block a move and never multiply a saved override',()=>{
 const data=fixture(), duplicate={...data.bills[0],id:'other'};
 const moved=api.editOccurrence(data,{id,date:'2026-12-16',amount:75});
 moved.bills.push(duplicate);
 assert.throws(()=>api.editOccurrence(moved,{id,date:'2026-12-17',amount:75}),/unique/);
 assert.deepEqual(snapshot(moved).days.find(d=>d.date==='2026-12-10').items.map(r=>r.amount),[-100,-100]);
});
test('web calendar applies moves only to a unique original key and matching source',()=>{
 const html=require('node:fs').readFileSync(require.resolve('../generated-v5.html'),'utf8');
 const code=html.split('\n').filter(line=>/^function (rowKey|validIso|matchingOverride|applyCardEdits)\(/.test(line)).join('\n');
 const row={iso:'2026-12-10',name:'Citi',amount:-100,sourceId:'card'};
 const apply=require('node:vm').runInNewContext(code+'\napplyCardEdits',{AMOUNT_KEY:0,DATE_KEY:1,projectionAdjustments:k=>k?{[id]:{date:'2026-12-16',sourceId:'card'}}:{}});
 const dates=rows=>Array.from(apply(rows,12,2026),r=>r.iso);
 assert.deepEqual(dates([row,{...row,iso:'2026-12-20'}]),['2026-12-16','2026-12-20']);
 assert.deepEqual(dates([{...row,sourceId:'other'}]),['2026-12-10']);
 assert.deepEqual(dates([row,row]),['2026-12-10','2026-12-10']);
});

test('delete a moved bill by original date, retain next month, and undo',()=>{
 let data=api.editOccurrence(fixture(),{id,date:'2027-01-05',amount:80,notes:'Moved'});
 const routes=new Map();
 api.register({get(){},post(p,f){routes.set(p,f);}},{readBills:()=>structuredClone(data),readCompleted:()=>({}),writeBills:s=>(data=s),currentDate:()=> '2026-12-03'});
 const remove=(body,role='owner')=>{
  const res={code:200,setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};
  routes.get('/api/mobile/occurrence-delete')({body,billsosSession:{role}},res);
  return res;
 };
 const before=snapshot(data),input={id,sourceId:'card',revision:before.revision,sourceVersion:before.sourceVersion};
 assert.equal(before.days.flatMap(d=>d.items).find(r=>r.id===id).canDeleteOccurrence,true);
 assert.equal(remove(input,'viewer').code,403);
 assert.equal(remove({...input,revision:0}).code,409);
 assert.notEqual(remove({...input,id:'2026-12-04|Salary|2000',sourceId:'pay'}).code,200);
 const result=remove(input);
 assert.equal(result.code,200);
 assert.deepEqual(data.bills[0].excludedDates,['2026-12-10']);
 assert.deepEqual(result.value.days.flatMap(d=>d.items),before.days.flatMap(d=>d.items).filter(r=>r.id!==id));
 assert.equal(result.value.days.at(-1).ending,before.days.at(-1).ending+80);
 assert.equal(remove(input).code,409);
 assert.deepEqual(snapshot(history.undo(data,history.entries(data).at(-1).id)).days,before.days);
});

test('Pay in 4 signed installments expose Delete and preserve the other installment',()=>{
 for(const shared of [true,false]){
  let data=fixture();
  const payment={id:'part',name:'Pay in 4',date:'2026-12-15',type:'adjustment',amount:-72.01};
  if(shared)payment.iso='2026-12-29';
  else data.oneTimeEvents.push({...payment,id:'other',date:'2026-12-29'});
  data.oneTimeEvents.push(payment,{...payment,iso:undefined,name:'Balance correction',id:'balance-ending-2026-12-15'},{...payment,id:'deposit',amount:72.01});
  const key='2026-12-15|Pay in 4|-72.01';
  data=api.editOccurrence(data,{id:key,date:'2026-12-18',amount:72.01});
  const before=snapshot(data),items=before.days.flatMap(d=>d.items);
  assert.equal(items.find(r=>r.id===key).canDeleteOccurrence,true);
  assert.ok(items.filter(r=>r.sourceId==='deposit'||r.sourceId.startsWith('balance-')).every(r=>!r.canDeleteOccurrence));
  let remove;
  api.register({get(){},post(path,fn){if(path.endsWith('/occurrence-delete'))remove=fn;}},{readBills:()=>data,readCompleted:()=>({}),writeBills:d=>(data=d)});
  remove({body:{id:key,sourceId:'part',revision:before.revision,sourceVersion:null},billsosSession:{role:'owner'}},
   {setHeader(){},status(n){throw Error(String(n));},json(result){
    assert.deepEqual(result.days.flatMap(d=>d.items),items.filter(r=>r.id!==key));
   }});
  assert.deepEqual(snapshot(history.undo(data,history.entries(data).at(-1).id)).days,before.days);
 }
});

for(const alreadyMoved of [false,true])test('review delivery with early salary, already moved='+alreadyMoved,()=>{
 const date='2026-12-03',routes=new Map();
 let data=fixture();
 const pay=snapshot(data).days.find(d=>d.date==='2026-12-04').items[0];
 if(alreadyMoved)data=api.editOccurrence(data,{id:pay.id,amount:2000,date,moveFrom:'2026-12-04'});
 api.register({get(){},post(p,f){routes.set(p,f);}},{readBills:()=>structuredClone(data),readCompleted:()=>({}),writeBills:s=>(data=s),currentDate:()=>date});
 const before=snapshot(data),start=before.days.find(d=>d.date===date),expectedCents=Math.round(start.beginning*100);
 const body={revision:before.revision,sourceVersion:before.sourceVersion,date,expectedCents,targetCents:expectedCents+13250,manual:0,
 entries:[{id:'a',name:'Spark',cents:8250},{id:'b',name:'Roadie',cents:5000}],moves:alreadyMoved?[]:[pay.id]};
 const res={code:200,setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};
 const post=()=>routes.get('/api/mobile/reconcile')({body,billsosSession:{role:'owner'}},res);
 post();
 assert.equal(res.code,200,res.value.error);
 const day=res.value.days.find(d=>d.date===date);
 assert.equal(day.beginning,start.beginning+132.5);
 assert.equal(day.ending,start.ending+132.5+(alreadyMoved?0:2000));
 assert.equal(day.openingReviewed,true);
 assert.equal(res.value.days.flatMap(d=>d.items).filter(i=>i.id===pay.id).length,1);
 post();assert.equal(res.code,409);
});

test('repeat daytime reviews preserve opening and scheduled bills, count completed items and prevent duplicates',()=>{
 const date='2026-12-10',routes=new Map();
 let data=fixture();
 data=applyCalendarStatePatch(data,{baseRevision:calendarState(data).revision,calendarState:{...calendarState(data),completed:{[id]:true}}});
 api.register({get(){},post(p,f){routes.set(p,f);}},{readBills:()=>structuredClone(data),readCompleted:()=>({}),writeBills:s=>(data=s),currentDate:()=>date});
 const day=()=>snapshot(data).days.find(d=>d.date===date),before=day();
 assert.ok(before.items.some(i=>i.completed));
 function apply(key,expectedCents,cents){
  const snap=snapshot(data),body={date,expectedCents,targetCents:expectedCents+cents,manual:0,moves:[],entries:[{id:key,name:'Activity',cents}],revision:snap.revision,sourceVersion:snap.sourceVersion};
  const res={code:200,setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};
  routes.get('/api/mobile/reconcile-now')({body,billsosSession:{role:'owner'}},res);
  return res;
 }
 const expected=Math.round(before.ending*100);
 const first=apply('deposit',expected,2700);
 assert.equal(first.code,200,first.value.error);
 assert.equal(day().beginning,before.beginning);
 assert.equal(day().ending,before.ending+27);
 assert.equal(apply('deposit',expected+2700,2700).code,400);
 assert.equal(apply('fee',expected+2700,-500).code,200);
 assert.equal(day().ending,before.ending+22);
 assert.equal(day().openingReviewed,true);
});
