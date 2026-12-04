'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const {forecastReport,register}=require('../mobile-workspace');
const {applyCalendarStatePatch}=require('../bills-data-integrity');
const {projection}=require('../credit-card-manager');
function fixture(){return {bills:[{id:'card',name:'Citi',amount:100,dueDay:10,startMonth:'2026-12',endMonth:'2027-02'}],income:[{id:'pay',name:'Salary',amount:2000,schedule:'monthly',startDate:'2026-12-04'}],oneTimeEvents:[{id:'open',name:'Opening',type:'balance-opening-adjustment',amount:1000,requestedBalance:1000,date:'2026-06-01'},{id:'fund',name:'Fund Spending Account',type:'transfer',amount:-400,date:'2026-12-05'},{id:'repair',name:'Repair',type:'adjustment',amount:-50,date:'2026-12-06'},{id:'reset',name:'Balance reset',type:'balance-opening-adjustment',amount:9999,requestedBalance:2000,notes:'Requested balance $2,000.00',date:'2026-12-07'}]};}
test('native reports reuse web classifications and reconcile every canonical month after cross-month edits',()=>{
 const data=applyCalendarStatePatch(fixture(),{baseRevision:0,calendarState:{dateAdjustments:{'2026-12-10|Citi|-100':{date:'2027-01-03'}},amountAdjustments:{'2026-12-10|Citi|-100':{amount:80}}}}),before=JSON.stringify(data),report=forecastReport(data,'2026-12-04'),days=projection(data);
 const dec=report.months.find(m=>m.key==='2026-12');assert.equal(dec.income,2000);assert.equal(dec.expenses,50);assert.equal(dec.transferOut,400);assert.equal(dec.adjustments,-550);assert.equal(dec.ending,2000);assert.equal(dec.rows.find(r=>r.sourceId==='reset').amount,-550);
 const jan=report.months.find(m=>m.key==='2027-01');assert.equal(jan.expenses,180);assert.equal(jan.rows.find(r=>r.date==='2027-01-03'&&r.name==='Citi').amount,-80);
 for(const m of report.months){assert.equal(m.ending,days.filter(d=>d.date.startsWith(m.key)).at(-1).ending);assert.equal(Math.round((m.starting+m.net+m.adjustments)*100),Math.round(m.ending*100));}
 assert.equal(report.endings.length,1);assert.equal(report.endings[0].endMonth,'2027-02');assert.equal(JSON.stringify(data),before);
});
test('native report read route permits authenticated viewer reads and performs no writes',()=>{
 const routes=new Map();let writes=0;
 register({get(p,f){routes.set(p,f);},post(p,f){routes.set(p,f);}},{readBills:fixture,readCompleted:()=>({}),writeBills:()=>{writes++;},currentDate:()=> '2026-12-04'});
 const res={code:200,setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};
 routes.get('/api/mobile/reports')({billsosSession:{role:'viewer'}},res);assert.equal(res.code,200);assert.ok(res.value.months.length);assert.equal(writes,0);assert.equal(res.value.data,undefined);
});
