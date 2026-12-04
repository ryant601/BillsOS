'use strict';
const crypto=require('node:crypto');
const {projection,comparePlan}=require('./credit-card-manager');
const {calendarState,snapshot}=require('./mobile-api');
const engine=require('./cashflow-engine');
const {analyze}=require('./reports');
const cents=n=>Math.round(Number(n)*100), dollars=n=>n/100;
const today=()=>new Date().toLocaleDateString('en-CA',{timeZone:'America/New_York'});
const clean=s=>String(s??'').trim();
function amount(v){if(v==null||v===''||!Number.isFinite(Number(v))||Number(v)<0||Number(v)>1000000||Math.abs(Number(v)*100-cents(v))>0.00001)throw Error('Use an amount from $0 to $1,000,000 with at most two decimals.');return dollars(cents(v));}
function date(v){if(!/^20\d\d-\d\d-\d\d$/.test(v||'')||!Number.isFinite(Date.parse(v))||new Date(v).toISOString().slice(0,10)!==v)throw Error('Choose a valid date.');return v;}
function name(v){const s=clean(v);if(!s||s.length>100)throw Error('Enter a name up to 100 characters.');return s;}
function weekStart(d){return engine.addDays(d,-new Date(d+'T12:00:00Z').getUTCDay());}
function state(raw={}){return {revision:0,pockets:[],reviews:[],scenarios:[],favorites:[],hiddenSources:[],history:[],...structuredClone(raw)};}
function summary(data,raw,legacy={},asOf=today()){
 const saved=state(raw),days=projection(data),s=calendarState(data,legacy),floor=Number(s.recommendationPreferences?.mobileFloor?.value??950),base=days.find(d=>d.date===asOf);
 const pockets=saved.pockets.map(p=>{const gap=Math.max(0,cents(p.target)-cents(p.balance)),months=Math.max(1,(Number(p.targetDate.slice(0,4))-Number(asOf.slice(0,4)))*12+Number(p.targetDate.slice(5,7))-Number(asOf.slice(5,7))+1);return {...p,remaining:dollars(gap),monthlyNeeded:dollars(Math.ceil(gap/months)),overdue:p.targetDate<asOf&&gap>0};});
 const corrections=new Set(analyze({data,months:[{key:asOf.slice(0,7),rows:days.flatMap(d=>d.items),days:[]}]}).months[0].rows.filter(r=>r.kind==='adjustment').map(r=>r.date+'|'+r.sourceId+'|'+r.name));
 const cashItem=r=>r.type!=='balance-opening-adjustment'&&!corrections.has(r.iso+'|'+(r.sourceId||'')+'|'+r.name);
 const earmarked=pockets.filter(p=>p.location==='bill-pay').reduce((n,p)=>n+cents(p.balance),0);
 const payIds=new Set((data.income||[]).filter(r=>r.active!==false).map(r=>r.id));
 const payDays=days.filter(d=>d.date>=asOf&&d.items.some(r=>r.amount>0&&payIds.has(r.sourceId)));
 function window(start,end,label){const a=days.filter(d=>d.date>=start&&d.date<=end);if(!a.length)return null;const low=a.reduce((x,y)=>x.ending<=y.ending?x:y);const items=a.flatMap(d=>d.items.filter(r=>cashItem(r)).map(r=>({...r,date:d.date,id:r.originalKey,completed:!!s.completed[r.originalKey]})));
 const income=items.filter(r=>r.amount>0).reduce((n,r)=>n+cents(r.amount),0),outflow=items.filter(r=>r.amount<0).reduce((n,r)=>n-cents(r.amount),0);
 return {label,start,end:a.at(-1).date,opening:a[0].beginning,income:dollars(income),outflow:dollars(outflow),ending:a.at(-1).ending,lowest:low.ending,lowestDate:low.date,floor,earmarked:dollars(earmarked),headroom:dollars(Math.max(0,cents(low.ending)-cents(floor)-earmarked)),shortfall:dollars(Math.max(0,cents(floor)+earmarked-cents(low.ending))),items,days:a.map(d=>({date:d.date,ending:d.ending})),adjustments:dollars(cents(a.at(-1).ending)-cents(a[0].beginning)-income+outflow)};}
 const next=payDays[0],after=payDays[1],through=days.at(-1)?.date||asOf;
 const until=next&&next.date>asOf?engine.addDays(next.date,-1):asOf;
 const current=window(asOf,next?.date===asOf?(after?engine.addDays(after.date,-1):through):next?until:engine.addDays(asOf,13),'Current cash');
 const upcoming=next&&next.date>asOf?window(next.date,after?engine.addDays(after.date,-1):through,'Next paycheck'):null;
 const billIds=new Set((data.bills||[]).filter(b=>b.active!==false).map(b=>b.id)),events=new Map((data.oneTimeEvents||[]).map(r=>[r.id,r]));
 const months=[...new Set(days.filter(d=>d.date.slice(0,7)>=asOf.slice(0,7)).map(d=>d.date.slice(0,7)))].map(month=>{const a=days.filter(d=>d.date.startsWith(month)),items=a.flatMap(d=>d.items.filter(r=>r.amount<0&&cashItem(r)).map(r=>({...r,date:d.date}))),committed=items.filter(r=>billIds.has(r.sourceId)||billIds.has(events.get(r.sourceId)?.splitSourceBillId));return {month,committed:dollars(committed.reduce((n,r)=>n-cents(r.amount),0)),outflow:dollars(items.reduce((n,r)=>n-cents(r.amount),0)),lowest:Math.min(...a.map(d=>d.ending)),items:committed};});
 const endings=(data.bills||[]).filter(b=>b.active!==false&&/^202[67]-\d\d$/.test(b.endMonth||'')&&b.endMonth>=asOf.slice(0,7)).map(b=>({id:b.id,name:b.name,endMonth:b.endMonth,amount:Math.abs(Number(b.amount)),lastPayment:days.flatMap(d=>d.items.filter(r=>r.sourceId===b.id||events.get(r.sourceId)?.splitSourceBillId===b.id).map(r=>d.date)).sort().at(-1)||null}));
 const nextWeek=engine.addDays(weekStart(asOf),7),reviewDays=days.filter(d=>d.date>=asOf&&d.date<=engine.addDays(nextWeek,6));
 const unpaid=reviewDays.flatMap(d=>d.items.filter(r=>r.amount<0&&cashItem(r)&&!s.completed[r.originalKey]).map(r=>({id:r.originalKey,name:r.name,date:d.date,amount:r.amount})));
 const low=reviewDays.reduce((a,b)=>!a||b.ending<a.ending?b:a,null),lastReview=saved.reviews.at(-1)||null;
 return {...saved,pockets,asOf,calendarRevision:s.revision,sourceVersion:data.updatedAt||null,forecastUpdatedAt:s.updatedAt||data.updatedAt||null,through,earmarked:dollars(earmarked),forecastCash:base?.ending??null,current,upcoming,months,endings,week:{start:weekStart(asOf),end:engine.addDays(weekStart(asOf),6),lastReview,unpaid,low:low?{date:low.date,ending:low.ending}:null},history:saved.history.slice().reverse().map(({id,label,at,undone})=>({id,label,at,undone:!!undone}))};
}
function mutate(raw,input,data,legacy,asOf,compare){
 const next=state(raw),action=input.action;let collection,key,before,after,label;
 if(action==='pocket'){
  collection='pockets';key=clean(input.id)||crypto.randomUUID();if(!/^[a-zA-Z0-9-]{1,80}$/.test(key))throw Error('Reopen this pocket.');before=next.pockets.find(p=>p.id===key)||null;
  if(!before&&next.pockets.length>=50)throw Error('Keep up to 50 savings pockets.');
  if(!['bill-pay','external'].includes(input.location))throw Error('Choose where this money is held.');
  after={id:key,name:name(input.name),target:amount(input.target),balance:amount(input.balance),targetDate:date(input.targetDate),location:input.location,updatedAt:new Date().toISOString()};label=(before?'Updated ':'Created ')+after.name;
 }else if(action==='remove-pocket'||action==='remove-scenario'){
  collection=action==='remove-pocket'?'pockets':'scenarios';key=clean(input.id);before=next[collection].find(p=>p.id===key);if(!before)throw Error('This item no longer exists.');after=null;label='Removed '+before.name;
 }else if(action==='review'){
  if(input.balanceChecked!==true||input.paymentsChecked!==true||input.outlookChecked!==true)throw Error('Complete all three review steps.');
  if(input.balance==null||input.balance==='')throw Error('Enter the balance you checked.');
  collection='reviews';key=crypto.randomUUID();before=null;const forecast=projection(data).find(d=>d.date===asOf)?.ending??null;
  after={id:key,week:weekStart(asOf),date:asOf,at:new Date().toISOString(),balance:(Number(input.balance)<0?-1:1)*amount(Math.abs(Number(input.balance))),forecast,difference:forecast==null?null:dollars(cents(input.balance)-cents(forecast)),calendarRevision:calendarState(data,legacy).revision};label='Reviewed week of '+after.week;
 }else if(action==='scenario'){
  if(next.scenarios.length>=12)throw Error('Remove a saved scenario before adding another.');
  if(!input.input||JSON.stringify(input.input).length>12000||!/^[a-zA-Z0-9-]{16,80}$/.test(String(input.input.planId||'')))throw Error('Compare valid scenario inputs first.');
  const result=compare(data,input.input),plan=result.scenarios.find(p=>p.strategy===input.strategy);if(!plan)throw Error('Compare a scenario first.');
  if(input.fingerprint!==result.fingerprint)throw Error('The forecast or account balances changed. Compare again before keeping this scenario.');
  const base=result.scenarios.find(p=>p.strategy==='baseline');collection='scenarios';key=crypto.randomUUID();before=null;
  after={id:key,name:name(input.name),at:new Date().toISOString(),input:structuredClone(input.input),strategy:plan.strategy,through:result.through,calendarRevision:calendarState(data,legacy).revision,sourceVersion:data.updatedAt||null,fingerprint:result.fingerprint,plan,interestSaved:dollars(cents(base.interest)-cents(plan.interest)),coverage:{excluded:result.excluded,unlinked:result.unlinked,omitted:result.omitted,lmccAssumed:result.lmccAssumed}};label='Kept scenario: '+after.name;
 }else if(action==='source-visibility'){
  const id=clean(input.id),sourceCollection=clean(input.collection);
  if(typeof input.hidden!=='boolean'||!['bills','income','oneTimeEvents'].includes(sourceCollection)||id.startsWith('__billsos_'))throw Error('Choose a saved item to hide or restore.');
  const source=(data[sourceCollection]||[]).find(r=>r.id===id&&r.type!=='balance-opening-adjustment');
  if(!source)throw Error('This item no longer exists. Refresh Manage.');
  collection='hiddenSources';key=sourceCollection+'|'+id;before=next.hiddenSources.find(r=>r.id===key)||null;
  after=input.hidden?{id:key,sourceId:id,collection:sourceCollection}:null;
  label=(input.hidden?'Hid ':'Restored ')+source.name+(input.hidden?' from Manage':' in Manage');
 }else if(action==='favorite'){
  const id=clean(input.id);if(![...(data.bills||[]),...(data.income||[]),...(data.oneTimeEvents||[])].some(r=>r.id===id&&!id.startsWith('__billsos_')))throw Error('Choose a saved item.');
  collection='favorites';key=id;before=next.favorites.find(p=>p.id===id)||null;after=input.favorite===true?{id}:null;label=after?'Favorited an item':'Removed favorite';
 }else if(action==='undo'){
  const entry=next.history.find(e=>e.id===input.id&&!e.undone);if(!entry)throw Error('This change is no longer available.');
  const current=next[entry.collection].find(p=>p.id===entry.key)||null;if(JSON.stringify(current)!==JSON.stringify(entry.after))throw Error('This item changed again. Review it before undoing.');
  next[entry.collection]=next[entry.collection].filter(p=>p.id!==entry.key);if(entry.before)next[entry.collection].push(entry.before);entry.undone=true;next.revision++;return next;
 }else throw Error('Choose a planning action.');
 next[collection]=next[collection].filter(p=>p.id!==key);if(after)next[collection].push(after);
 next.reviews=next.reviews.slice(-60);next.history=[...next.history,{id:crypto.randomUUID(),collection,key,before,after,label,at:new Date().toISOString()}].slice(-30);next.revision++;return next;
}
function register(app,deps){
 const {readBills,readCompleted,readPlanning,writePlanning,currentDate=today}=deps;
 const compare=(data,input)=>comparePlan(data,input,{readStore:deps.readCards,readLiabilities:deps.readLiabilities,readPlanning,readCompleted,currentDate});
 app.get('/api/planning',(req,res)=>{res.setHeader('Cache-Control','no-store');try{res.json({...summary(readBills(),readPlanning(),readCompleted(),currentDate()),viewOnly:req.billsosSession.role!=='owner'});}catch(e){res.status(500).json({error:'Could not load planning. Your saved information is unchanged.'});}});
 app.post('/api/planning',(req,res)=>{res.setHeader('Cache-Control','no-store');if(req.billsosSession.role!=='owner')return res.status(403).json({error:'View only access cannot change planning.'});try{const data=readBills(),raw=readPlanning(),input=req.body||{},legacy=readCompleted();if(input.revision!==(raw.revision||0)||input.calendarRevision!==calendarState(data,legacy).revision||input.sourceVersion!==(data.updatedAt||null))return res.status(409).json({error:'Your plan changed on another device. Refresh, review, and save again.'});const next=mutate(raw,input,data,legacy,currentDate(),compare);writePlanning(next);res.json({...summary(data,next,legacy,currentDate()),viewOnly:false});}catch(e){res.status(400).json({error:e.message});}});
}
module.exports={summary,mutate,register,weekStart};
