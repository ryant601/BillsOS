'use strict';
const crypto=require('node:crypto');
const {projection}=require('./credit-card-manager');
const {calendarState,snapshot,newCalendarItem,removableSources}=require('./mobile-api');
const {applyCalendarStatePatch}=require('./bills-data-integrity');
const history=require('./mobile-history');
const recommendations=require('./negative-balance-recommendations');
const {accept}=require('./calendar-suggestion-manager');
const engine=require('./cashflow-engine');
const cents=n=>Math.round(Number(n)*100);
const today=()=>new Date().toLocaleDateString('en-CA',{timeZone:'America/New_York'});
function validDate(d){if(!/^20\d\d-\d\d-\d\d$/.test(d||'')||!Number.isFinite(Date.parse(d))||new Date(d).toISOString().slice(0,10)!==d||d<'2026-06-01'||d>'2027-12-31')throw Error('Choose a date within the forecast through December 2027.');return d;}
function money(n,zero=false){if(!Number.isFinite(Number(n))||Number(n)<(zero?0:0.01)||Number(n)>1000000||Math.abs(Number(n)*100-cents(n))>0.00001)throw Error('Enter a valid amount with at most two decimals.');return cents(n)/100;}
function rowFor(data,id){const rows=projection(data).flatMap(d=>d.items).filter(r=>r.originalKey===id);if(rows.length!==1)throw Error('This occurrence is no longer unique. Refresh the calendar.');return rows[0];}
function summarizeImpact(before,after,start){
 const a=before.filter(d=>d.date>=start),b=after.filter(d=>d.date>=start);
 const low=rows=>rows.reduce((x,y)=>y.ending<x.ending?y:x,rows[0]);const months=[...new Set(a.map(d=>d.date.slice(0,7)))].map(month=>{const x=a.filter(d=>d.date.startsWith(month)),y=b.filter(d=>d.date.startsWith(month));return {month,before:x.at(-1).ending,after:y.at(-1).ending,lowestBefore:low(x).ending,lowestAfter:low(y).ending};}).filter(m=>cents(m.before)!==cents(m.after)||cents(m.lowestBefore)!==cents(m.lowestAfter));return {lowestBefore:low(a)?.ending||0,lowestAfter:low(b)?.ending||0,negativeBefore:a.filter(d=>d.ending<0).length,negativeAfter:b.filter(d=>d.ending<0).length,months};
}
function impact(before,after,start){
 return summarizeImpact(projection(before),projection(after),start);
}
function occurrencePreview(data,legacy,input,start){
 const next=editOccurrence(data,input,legacy);
 const before=projection(data),after=projection(next);
 const result={fingerprint:fingerprint(data),impact:summarizeImpact(before,after,start)};
 if(input.includeForecast===true){
  const original=before.find(day=>day.items.some(row=>row.originalKey===input.id)).date;
  const months=[original,input.date,...(input.split?[input.split.date]:[])].map(date=>date.slice(0,7)).sort();
  const proposedByDay=new Map(after.map(day=>[day.date,day.ending]));
  result.forecast=before
   .filter(day=>day.date.slice(0,7)>=months[0]&&day.date.slice(0,7)<=months.at(-1))
   .map(day=>({date:day.date,current:day.ending,proposed:proposedByDay.get(day.date)}));
 }
 return result;
}
function editOccurrence(data,input,legacy={}){
 const row=rowFor(data,input.id),s=calendarState(data,legacy),date=validDate(input.date),amount=money(input.amount,true),notes=String(input.notes||'').trim();
 if(notes.length>1000)throw Error('Keep notes under 1,000 characters.');
 const now=new Date().toISOString(),key=row.originalKey;
 const moving=date!==row.iso;
 if(moving && (data.income||[]).some(i=>i.id===row.sourceId)){
  const target=projection(data).find(day=>day.date===date);
  if(target?.items.some(item=>item.sourceId===row.sourceId && item.originalKey!==key))
   throw Error(row.name+' is already scheduled on '+date+'. Choose a different date.');
  if(input.moveFrom!==row.iso)throw Error('Confirm the paycheck date change in the updated app before saving.');
 }
 const patch={...s,amountAdjustments:{...s.amountAdjustments,[key]:{amount,sourceId:row.sourceId,updatedAt:now}},notesAdjustments:{...s.notesAdjustments,[key]:{notes,updatedAt:now}}};
 if(moving)patch.dateAdjustments={...s.dateAdjustments,[key]:{date,sourceId:row.sourceId,originalDate:key.slice(0,10),status:'moved',updatedAt:now}};
 let next=applyCalendarStatePatch(data,{baseRevision:s.revision,calendarState:patch});
 if(input.split){
  if(row.amount>=0||s.completed[key])throw Error('Only unpaid outflows can be split.');
  const amount2=money(input.split.amount),date2=validDate(input.split.date);
  if(!amount||cents(amount)+cents(amount2)!==cents(-row.amount))throw Error('Both split payments must add up to the current payment amount.');
  const source=[...(data.bills||[]),...(data.oneTimeEvents||[])].find(r=>r.id===row.sourceId)||{};
  next.oneTimeEvents.push({id:'mobile-split-'+crypto.randomUUID(),name:row.name,date:date2,amount:-amount2,type:'adjustment',category:source.category||'',notes,payMethod:source.payMethod||'manual',suggestionSourceKey:key,...((data.bills||[]).some(b=>b.id===row.sourceId)?{splitSourceBillId:row.sourceId}:{}),...Object.fromEntries(['creditCardId','liabilityId','liabilityPeriod','debtAccountId'].filter(k=>source[k]!=null).map(k=>[k,source[k]]))});
 }
 return next;
}
function sources(data){return ['bills','income','oneTimeEvents'].flatMap(collection=>(data[collection]||[]).filter(r=>!String(r.id).startsWith('__billsos_')&&!String(r.id).startsWith('balance-intraday-')&&r.type!=='balance-opening-adjustment'&&r.id!=='balance-ending-'+r.date).map(r=>({...r,collection,amount:Number(r.amount??r.value??0),...(collection==='income'?{startDate:r.startDate||r.start||r.anchorDate||''}:{}),...(collection==='oneTimeEvents'?{date:r.date||r.iso||r.startDate||r.effectiveDate||''}:{})})));}
function editSource(data,input,legacy={}){
 const {collection,id}=input;if(!['bills','income','oneTimeEvents'].includes(collection)||String(id).startsWith('__billsos_'))throw Error('Choose an editable item.');
 const old=(data[collection]||[]).find(r=>r.id===id);if(!old)throw Error('Item no longer exists.');
 // Preserve links, special types, excluded dates and occurrence identities.
 const row={...old,notes:String(input.notes??old.notes??'').trim(),active:input.active!==false};
 if(row.notes.length>1000)throw Error('Keep notes under 1,000 characters.');
 for(const key of ['paymentAccount','billerURL','promoEnd']){const value=String(input[key]??old[key]??'').trim();if(value.length>(key==='billerURL'?500:100))throw Error('Keep bill details shorter.');if(key==='billerURL'&&value){let url;try{url=new URL(value);}catch(_){throw Error('Use a complete https biller address.');}if(url.protocol!=='https:'||url.username||url.password)throw Error('Use an https address without credentials.');}if(key==='promoEnd'&&value&&(!/^20\d\d-\d\d-\d\d$/.test(value)||!Number.isFinite(Date.parse(value))||new Date(value).toISOString().slice(0,10)!==value))throw Error('Use a valid promo end date, YYYY-MM-DD.');row[key]=value;}

 row.amount=money(input.amount);if(collection==='oneTimeEvents')row.amount=(Number(old.amount??old.value??0)<0?-1:1)*row.amount;
 if(collection==='bills'){
  if(input.name!==undefined && input.name!==old.name){
   const name=typeof input.name==='string'?input.name.trim():'';
   if(!name || name.length>100 || /[|<>\r\n]/.test(name))throw Error('Enter a bill name of 1–100 characters without |, < or >.');
   row.name=name;
  }
  row.dueDay=Number(input.dueDay);if(!Number.isInteger(row.dueDay)||row.dueDay<1||row.dueDay>31)throw Error('Choose a due day from 1–31.');
  row.payMethod=input.payMethod==='auto'?'auto':'manual';
  for(const key of ['startMonth','endMonth']){const value=String(input[key]??old[key]??'');if(value&&!/^202[67]-(0[1-9]|1[0-2])$/.test(value))throw Error('Use YYYY-MM for start and end months.');row[key]=value;}
  if(row.endMonth&&row.startMonth>row.endMonth)throw Error('End month must follow start month.');
 }else if(collection==='income'){
  row.schedule=input.schedule||old.schedule||'manual';if(!['monthly','biweekly','semi-monthly-15-30','manual'].includes(row.schedule))throw Error('Choose a supported income schedule.');
  row.startDate=validDate(input.startDate||old.startDate||old.start||old.anchorDate);row.dueDay=Number(input.dueDay||old.dueDay||1);if(!Number.isInteger(row.dueDay)||row.dueDay<1||row.dueDay>31)throw Error('Choose a valid income day.');
 }else{const dates=[...new Set([old.date,old.iso,old.startDate,old.effectiveDate].filter(d=>/^20\d\d-\d\d-\d\d$/.test(d||'')))];if(dates.length>1)throw Error('This entry covers several dates. Edit each occurrence in Calendar.');row.date=validDate(input.date||dates[0]);for(const key of ['iso','startDate','effectiveDate'])if(old[key])row[key]=row.date;}
 const next={...data,[collection]:data[collection].map(r=>r.id===id?row:r)};
 // Occurrence keys include the name, original due date and signed amount.
 const renamed=collection==='bills' && row.name!==old.name;
 const moved=collection==='bills' && row.dueDay!==old.dueDay;
 if(renamed || moved || cents(row.amount)!==cents(old.amount)){
  const state=calendarState(data,legacy);
  const source=renamed && old.active===false
   ? {...data,bills:data.bills.map(b=>b.id===id?{...b,active:true}:b)} : data;
  const items=projection(source).flatMap(day=>day.items);
  const otherKeys=new Set(items.filter(item=>item.sourceId!==id).map(item=>item.originalKey));
  const changedKeys=new Map();
  for(const item of items.filter(item=>item.sourceId===id)){
   const parts=item.originalKey.split('|');
   if(moved){
    const month=parts[0].slice(0,7);
    const [year,m]=month.split('-').map(Number);
    const last=new Date(Date.UTC(year,m,0)).getUTCDate();
    parts[0]=month+'-'+String(Math.min(row.dueDay,last)).padStart(2,'0');
   }
   if(renamed)parts.splice(1,parts.length-2,row.name);
   parts[parts.length-1]=String((Number(parts.at(-1))<0?-1:1)*Math.abs(row.amount));
   const key=parts.join('|');
   if(key!==item.originalKey && (otherKeys.has(key) || otherKeys.has(item.originalKey)))throw Error('Another payment has that name, amount and date. Choose a distinct bill name.');
   changedKeys.set(item.originalKey,key);
   for(const field of ['dateAdjustments','amountAdjustments','notesAdjustments','completed']){
    const map=state[field];
    if(Object.hasOwn(map,item.originalKey)){
     map[key]=map[item.originalKey];
     if(renamed && !otherKeys.has(item.originalKey))delete map[item.originalKey];
    }
   }
  }
  if(renamed)next.oneTimeEvents=(next.oneTimeEvents||[]).map(event=>
   changedKeys.has(event.suggestionSourceKey)?{...event,suggestionSourceKey:changedKeys.get(event.suggestionSourceKey)}:event);
  return applyCalendarStatePatch(next,{baseRevision:state.revision,calendarState:state});
 }
 return next;
}
function suggestions(data,date,floor){const s=calendarState(data),days=projection(data),rows=days.flatMap(d=>d.items);const list=[...recommendations.recommendAhead(rows,days,date,120,floor,s.recommendationPreferences),...recommendations.recommend(rows,{days:days.filter(d=>d.date.startsWith(date.slice(0,7)))},date,floor,s.recommendationPreferences)];return [...new Map(list.filter(c=>!rows.some(r=>r.name===c.name&&r.iso===c.from&&s.completed[r.originalKey])).map(c=>[JSON.stringify(c),c])).values()].slice(0,8);}
function workspace(data,legacy,date=today()){
 const s=calendarState(data,legacy),days=projection(data),payIds=new Set((data.income||[]).filter(r=>r.active!==false).map(r=>r.id));
 const next=days.find(d=>d.date>=date&&d.items.some(r=>r.amount>0&&payIds.has(r.sourceId)&&(d.date>date||!s.completed[r.originalKey])));
 const until=next?engine.addDays(next.date,-1):engine.addDays(date,13),window=days.filter(d=>d.date>=date&&d.date<=until),low=window.reduce((a,b)=>!a||b.ending<a.ending?b:a,null);
 const floor=Number(s.recommendationPreferences?.mobileFloor?.value??950);
 return {revision:s.revision,sources:sources(data),history:history.entries(data).slice().reverse().map(({id,label,at,undone,author,undoneBy})=>({id,label,at,author,undoneBy,undone:!!undone})),floor,
 payday:{nextDate:next?.date||null,through:window.at(-1)?.date||date,income:window.flatMap(d=>d.items).filter(r=>r.amount>0).reduce((a,r)=>a+r.amount,0),outflow:-window.flatMap(d=>d.items).filter(r=>r.amount<0).reduce((a,r)=>a+r.amount,0),lowest:low?.ending??days.find(d=>d.date===date)?.beginning??0,lowestDate:low?.date||date,paydayToday:next?.date===date},viewOnly:false};
}
function forecastReport(data,date=today()){
 const {analyze,scheduledEndings}=require('./reports'),groups=new Map();
 let preceding=0;
 for(const day of projection(data)){
  const key=day.date.slice(0,7);
  if(!groups.has(key))groups.set(key,{key,starting:preceding,ending:day.ending,days:[],rows:[]});
  const group=groups.get(key);group.days.push({date:day.date,ending:day.ending});
  // Report the applied delta of an opening reset, not its legacy placeholder amount.
  let opening=preceding;
  for(const row of day.items){
   if(row.type==='balance-opening-adjustment'){const next=row.requestedBalance==null?opening+Number(row.amount||0):Number(row.requestedBalance);group.rows.push({...row,amount:Math.round((next-opening)*100)/100});opening=next;}
   else group.rows.push(row);
  }
  group.ending=day.ending;preceding=day.ending;
 }
 const report=analyze({data,months:[...groups.values()]});
 return {...report,asOf:date,updatedAt:data.updatedAt||null,endings:scheduledEndings(data.bills||[],report.months[0]?.key||'',report.months.at(-1)?.key||'',date.slice(0,7)).map(b=>({id:b.id,name:b.name,amount:Math.abs(Number(b.amount)),endMonth:b.endMonth}))};
}
// Share the web calendar's per-day correction IDs. A beginning sets a new
// baseline. An ending records only the missing cash movement for that day.
function editBalance(data,input){
 const date=validDate(input.date), {kind,targetCents,expectedCents}=input;
 if(!['beginning','ending'].includes(kind)||!Number.isSafeInteger(targetCents)||Math.abs(targetCents)>100000000)
  throw Error('Choose a starting or ending balance within $1,000,000.');
 const before=projection(data),day=before.find(d=>d.date===date);
 if(!day||cents(day[kind])!==expectedCents)throw Error('This balance changed. Refresh and review the day.');
 if(targetCents===expectedCents)throw Error('Enter a different balance.');
 const opening=kind==='beginning',id='balance-'+kind+'-'+date;
 const rows=data.oneTimeEvents||[],matches=rows.filter(r=>r.id===id),old=matches[0];
 const type=opening?'balance-opening-adjustment':'adjustment';
 if(matches.length>1||(old&&(old.date!==date||old.type!==type)))throw Error('Review the existing correction before editing.');
 const delta=targetCents-expectedCents;
 const amount=(cents(old?.amount??0)+delta)/100;
 const requested=(targetCents<0?'-':'')+'$'+(Math.abs(targetCents)/100).toFixed(2);
 const nextRows=rows.filter(r=>r.id!==id);
 if(opening||amount!==0)nextRows.push({...old,id,date,type,amount,
  name:opening?'Beginning balance adjustment':'Ending balance reconciliation',
  correctionDirection:amount<0?'subtract':'add',
  notes:'Explicit '+kind+' balance adjustment. Requested balance '+requested+'.',
  updatedAt:new Date().toISOString()});
 const next={...data,oneTimeEvents:nextRows},after=projection(next);
 // Reject ambiguous older overrides and never silently move a prior balance.
 for(let i=0;i<before.length;i++){
  const a=before[i],b=after[i];
  if(a.date>date)break;
  const onDay=a.date===date;
  if(cents(b.beginning)!==cents(a.beginning)+(onDay&&opening?delta:0)||
     cents(b.ending)!==cents(a.ending)+(onDay?delta:0))
   throw Error('An existing override conflicts with this correction. Review the day before saving.');
 }
 return next;
}
function fingerprint(data){return crypto.createHash('sha256').update(JSON.stringify(data)).digest('hex');}
function register(app,{readBills,readCompleted,writeBills,currentDate=today}){
 function route(path,fn,read=false){app[read?'get':'post']('/api/mobile/'+path,(req,res)=>{res.setHeader('Cache-Control','no-store');if(!read&&req.billsosSession.role!=='owner')return res.status(403).json({error:'View only access cannot make changes.'});try{const data=readBills(),legacy=readCompleted(),input=req.body||{};if(!read&&!['plan-expense'].includes(path)&&input.revision!==calendarState(data,legacy).revision)return res.status(409).json({error:'The calendar changed. Refresh and review before saving.'});if(!read&&!['plan-expense'].includes(path)&&input.sourceVersion!==(data.updatedAt||null))return res.status(409).json({error:'Schedules changed on another device. Refresh and review before saving.'});res.json(fn(data,legacy,input,req));}catch(e){res.status(400).json({error:e.message});}});}
 function save(data,next,label,legacy){const bumped=calendarState(next).revision===calendarState(data).revision?applyCalendarStatePatch(next,{baseRevision:calendarState(data).revision,calendarState:calendarState(next,legacy)}):next;return {...snapshot(writeBills(history.record(data,bumped,label,legacy)),legacy),viewOnly:false};}
 route('reports',(data)=>forecastReport(data,currentDate()),true);
 route('workspace',(data,legacy,_,req)=>({...workspace(data,legacy,currentDate()),viewOnly:req.billsosSession.role!=='owner'}),true);
 route('relief',(data,legacy)=>({choices:require('./calendar-alerts').prepare(data,legacy,{kind:'relief',date:currentDate()})?.rows || []}),true);
 route('suggestions',(data,_,__,req)=>({choices:suggestions(data,currentDate(),Math.min(2000,Math.max(0,(req.query.floor==null?950:Number(req.query.floor)))))}),true);
 route('occurrence-delete',(data,legacy,input)=>{
  const row=rowFor(data,input.id),collection=removableSources(data).get(row.sourceId);
  if(!collection||row.sourceId!==input.sourceId||(collection==='oneTimeEvents'&&row.amount>0))throw Error('This item cannot be removed. Refresh the calendar.');
  const state=calendarState(data,legacy);
  state.completed={...state.completed};
  delete state.completed[row.originalKey];
  const next=applyCalendarStatePatch(data,{baseRevision:state.revision,calendarState:state});
  if(collection==='bills'){
   // A moved payment is still generated from its original scheduled day.
   const bill=next.bills.find(b=>b.id===row.sourceId);
   bill.excludedDates=[...new Set([...(bill.excludedDates||[]),row.originalKey.slice(0,10)])].sort();
  }else{
   const event=next.oneTimeEvents.find(item=>item.id===row.sourceId);
   const fields=['date','iso','startDate','effectiveDate'];
   for(const field of fields)if(event[field]===row.originalKey.slice(0,10))delete event[field];
   if(!fields.some(field=>event[field]))next.oneTimeEvents=next.oneTimeEvents.filter(item=>item!==event);
  }
  return save(data,next,'Deleted '+row.name+' · '+row.iso,legacy);
 });
 route('occurrence-preview',(data,legacy,input)=>occurrencePreview(data,legacy,input,currentDate()));
 route('occurrence',(data,legacy,input)=>{if(input.fingerprint!==fingerprint(data))throw Error('Preview the current calendar impact again before saving.');const row=rowFor(data,input.id);
  const next=editOccurrence(data,input,legacy);
  const dollars=value=>Math.abs(value).toLocaleString('en-US',{style:'currency',currency:'USD'});
  const label='Edited '+row.name+' · '+row.iso+' '+dollars(row.amount)+' → '+input.date+' '+dollars(input.amount);
  return save(data,next,label,legacy);});
 route('source',(data,legacy,input)=>save(data,editSource(data,input,legacy),'Updated '+((data[input.collection]||[]).find(r=>r.id===input.id)?.name||'schedule'),legacy));
 route('income',(data,legacy,input)=>{const name=String(input.name||'').trim(),requestId=String(input.requestId||'');if(!name||name.length>100||!/^[a-f0-9-]{36}$/i.test(requestId))throw Error('Enter an income name.');const date=validDate(input.date),amount=money(input.amount),id='mobile-income-'+requestId;const old=(data.oneTimeEvents||[]).find(r=>r.id===id);if(old){if(old.name!==name||old.date!==date||old.amount!==amount)throw Error('This submission already has different saved details.');return {...snapshot(data,legacy),viewOnly:false};}return save(data,{...data,oneTimeEvents:[...(data.oneTimeEvents||[]),{id,name,date,amount,type:'income',category:'Income',notes:String(input.notes||'').slice(0,1000)}]},'Added '+name,legacy);});
 function reconcile(data,legacy,input,live){
  const date=validDate(input.date),day=snapshot(data,legacy).days.find(d=>d.date===date);
  const expected=day && cents(day.beginning)+(live?day.items.filter(i=>i.completed||!i.canComplete).reduce((n,i)=>n+cents(i.amount),0):0);
  if(date!==currentDate()||!day||(!live&&day.openingReviewed)||expected!==input.expectedCents)
   throw Error('Refresh today’s opening balance.');
  const {entries,manual,moves}=input;
  if(!Array.isArray(entries)||!Array.isArray(moves)||!Number.isSafeInteger(manual)||
     new Set(entries.map(e=>e.id)).size!==entries.length||new Set(moves).size!==moves.length)
   throw Error('Review your selections.');
  let next=data;
  const details=[];
  for(const id of moves){
   const row=rowFor(next,id);
   if(row.iso<=date||row.amount<=0||!data.income.some(i=>i.id===row.sourceId))throw Error('Review the scheduled income.');
   const original=snapshot(next,legacy).days.find(d=>d.date===row.iso).items.find(i=>i.id===id);
   next=editOccurrence(next,{id,date,amount:row.amount,moveFrom:row.iso,notes:original.notes},legacy);
   details.push('Moved '+row.name+' from '+row.iso);
  }
  let target=input.expectedCents+manual;
  for(const e of entries){
   if(day.reconciledIDs.includes(e.id))throw Error('Already reconciled. Refresh the calendar.');
   if(!Number.isSafeInteger(e.cents)||typeof e.name!=='string'||!e.id)throw Error('Invalid selection.');
   target+=e.cents;
   details.push(e.name.slice(0,60)+' '+(e.cents/100).toFixed(2));
  }
  if(manual)details.push('Other '+(manual/100).toFixed(2));
  if(target!==input.targetCents||!Number.isSafeInteger(target))throw Error('Review the proposed total.');
  if(live && target!==expected){
   const delta=target-expected;
   if(Math.abs(delta)>100000000)throw Error('Review the adjustment amount.');
   const row={id:'balance-intraday-'+crypto.randomUUID(),date,type:'adjustment',name:'Daytime reconciliation',
    amount:delta/100,correctionDirection:delta<0?'subtract':'add',notes:details.join(' · '),
    reconciledIDs:entries.map(e=>e.id),updatedAt:new Date().toISOString()};
   const before=projection(next).find(d=>d.date===date);
   next={...next,oneTimeEvents:[...(next.oneTimeEvents||[]),row]};
   const after=projection(next).find(d=>d.date===date);
   if(cents(after.ending)-cents(before.ending)!==delta||after.beginning!==before.beginning)
    throw Error('Check the projected adjustment.');
  }else if(target!==input.expectedCents){
   next=editBalance(next,{...input,kind:'beginning'});
   const adjustment=next.oneTimeEvents.find(e=>e.id==='balance-beginning-'+date);
   adjustment.openingReviewed=true;
   adjustment.reconciledIDs=entries.map(e=>e.id);
   adjustment.notes+=' '+details.join(' · ');
  }else if(!moves.length)throw Error('Choose an adjustment.');
  return save(data,next,(live?'Daytime review · ':'Opening review · ')+date+' · '+details.join(' · '),legacy);
 }
 route('reconcile',(data,legacy,input)=>reconcile(data,legacy,input,false));
 route('reconcile-now',(data,legacy,input)=>reconcile(data,legacy,input,true));
 route('balance',(data,legacy,input)=>{
  const next=editBalance(data,input);
  const label=(input.kind==='beginning'?'Starting':'Ending')+' balance · '+input.date+' · '+[input.expectedCents,input.targetCents].map(n=>(n/100).toLocaleString('en-US',{style:'currency',currency:'USD'})).join(' → ');
  return save(data,next,label,legacy);
 });
 route('floor',(data,legacy,input)=>{const value=Number(input.floor);if(!Number.isFinite(value)||value<0||value>2000)throw Error('Choose a cushion from $0–$2,000.');return save(data,applyCalendarStatePatch(data,{baseRevision:input.revision,calendarState:{...calendarState(data,legacy),recommendationPreferences:{...calendarState(data,legacy).recommendationPreferences,mobileFloor:{value,updatedAt:new Date().toISOString()}}}}),'Changed cash cushion',legacy);});
 route('accept',(data,legacy,input)=>save(data,accept(data,{choice:input.choice},currentDate(),legacy).data,'Applied payment suggestion',legacy));
 route('undo',(data,legacy,input)=>({...snapshot(writeBills(history.undo(data,input.id)),legacy),viewOnly:false}));
 route('plan-expense',(data,_,input)=>{const start=validDate(input.start),end=validDate(input.end),amount=money(input.amount);if(start<currentDate()||end<start||end>engine.addDays(start,119))throw Error('Choose a window of up to 120 future days.');return {choices:recommendations.planExpense(projection(data),amount,start,end,120,false),revision:calendarState(data).revision,sourceVersion:data.updatedAt||null};});
 route('plan-expense/save',(data,legacy,input)=>{const date=validDate(input.date),amount=money(input.amount);if(date<currentDate())throw Error('Choose a future payment date.');const item=newCalendarItem({...input,kind:'expense'});const existing=(data.oneTimeEvents||[]).find(r=>r.id===item.row.id);if(existing){if(existing.mobileRequestHash!==item.row.mobileRequestHash)throw Error('This submission was already saved with different details. Start a new expense.');return {...snapshot(data,legacy),viewOnly:false};}return save(data,{...data,oneTimeEvents:[...(data.oneTimeEvents||[]),item.row]},'Scheduled '+item.row.name,legacy);});
}
module.exports={register,editOccurrence,editSource,workspace,impact,suggestions,forecastReport};
