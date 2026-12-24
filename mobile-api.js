'use strict';
const {projection}=require('./credit-card-manager');
const history=require('./mobile-history');
const crypto=require('node:crypto');
const {applyCalendarStatePatch,cleanCalendarState,findSystemRow}=require('./bills-data-integrity');
function calendarState(data,legacy={}) {
 const row=findSystemRow(data);let rules={};
 if(row){try{rules=JSON.parse(row.notes||'{}');}catch(_){throw new Error('Calendar settings could not be read');}}
 const saved = rules.calendarState || rules;
 return cleanCalendarState({...saved,completed:saved.completed || legacy});
}
function completionSnapshot(data,legacy={}) {
 const state=calendarState(data,legacy.completed || {});
 return {completed:state.completed,updatedAt:state.updatedAt || legacy.updatedAt || null};
}
function applyWebCompletion(data,completed,legacy={}) {
 const state=calendarState(data,legacy);
 return applyCalendarStatePatch(data,{baseRevision:state.revision,calendarState:{...state,completed}});
}
function removableSources(data) {
 const eligible=new Map(),seen=new Set();
 for(const collection of ['bills','income','oneTimeEvents']){
  for(const item of data[collection]||[]){
   const id=item.id;
   if(!id||String(id).startsWith('__billsos_'))continue;
   if(seen.has(id)){eligible.delete(id);continue;}
   seen.add(id);
   if(collection==='bills')eligible.set(id,collection);
   if(collection!=='oneTimeEvents'||String(id).startsWith('balance-'))continue;
   // Older installment plans and liability payments use signed adjustments.
   const type=String(item.type||'').toLowerCase();
   if(/income|balance|correction|meta/.test(type)||item.requestedBalance!=null||
      item.correctionDirection||/balance correction/i.test(item.name||'')||
      /manual balance correction/i.test(item.notes||''))continue;
   if(type.includes('adjustment') && (!(Number(item.amount??item.value)<0)||['add','increase','positive'].includes(String(item.direction||'').toLowerCase())))continue;
   eligible.set(id,collection);
  }
 }
 return eligible;
}
function snapshot(data,legacy={}) {
 const removable=removableSources(data);
 const state=calendarState(data,legacy);
 const days=projection(data).map(day=>({date:day.date,reconciledIDs:(data.oneTimeEvents||[]).filter(e=>e.date===day.date).flatMap(e=>e.reconciledIDs||[]),openingReviewed:(data.oneTimeEvents||[]).some(e=>(e.id==='balance-beginning-'+day.date && e.openingReviewed===true)||(e.date===day.date&&String(e.id).startsWith('balance-intraday-'))),beginning:day.beginning,ending:day.ending,
  items:day.items.filter(row=>row.type!=='balance-opening-adjustment').map(row=>({id:row.originalKey,canDeleteOccurrence:removable.has(row.sourceId),name:row.name,amount:row.amount,completed:!!state.completed[row.originalKey],canComplete:row.sourceId!=='balance-ending-'+day.date&&!String(row.sourceId).startsWith('balance-intraday-'),notes:state.notesAdjustments[row.originalKey]?.notes??row.notes??'',date:day.date,sourceId:row.sourceId||null,incomeSource:(data.income||[]).some(i=>i.id===row.sourceId)}))}));
 return {sourceVersion:data.updatedAt||null,revision:state.revision,generatedAt:new Date().toISOString(),through:days.at(-1)?.date,days};
}
function newCalendarItem(input) {
 input=input || {};
 const {kind,date,requestId}=input || {};
 const name=String(input.name || '').trim(),amount=Number(input.amount),notes=String(input.notes || '').trim();
 if(!['expense','bill'].includes(kind)||!name||name.length>100||!Number.isFinite(amount)||amount<=0||amount>1000000||Math.abs(amount*100-Math.round(amount*100))>0.00001||notes.length>1000) throw new Error('Enter a name, a positive amount with at most two decimals, and notes up to 1,000 characters.');
 if(!/^20\d{2}-\d{2}-\d{2}$/.test(date || '')||!Number.isFinite(Date.parse(date))||new Date(date).toISOString().slice(0,10)!==date||date<'2026-06-01'||date>'2027-12-31')throw new Error('Choose a date within the calendar through December 2027.');
 if(!/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(requestId || ''))throw new Error('Reopen the form before saving.');
 const payMethod=input.payMethod === 'auto'?'auto':'manual';
 const category=String(input.category || 'Other').trim();
 if(!category || category.length>80)throw new Error('Choose a category.');
 const normalized={kind,date,name,amount:Math.round(amount*100)/100,notes,payMethod,category};
 const mobileRequestHash=crypto.createHash('sha256').update(JSON.stringify(normalized)).digest('hex');
 const row={id:'mobile-'+requestId.toLowerCase(),name,amount:normalized.amount,notes,payMethod,category,mobileRequestHash};
 return {kind,row:kind==='bill'?{...row,active:true,frequency:'monthly',dueDay:Number(date.slice(8)),startMonth:date.slice(0,7)}:{...row,date,amount:-normalized.amount,type:'expense'}};
}
function register(app,{readBills,readCompleted,writeBills}) {
 app.get('/api/mobile/payment-status',(req,res)=>{
  res.setHeader('Cache-Control','no-store');
  try {
   const date=String(req.query.date || ''),name=String(req.query.name || '').trim();
   if(!/^20\d{2}-\d{2}-\d{2}$/.test(date)||!name||name.length>100)return res.status(400).json({error:'Choose a date and payment name.'});
   const data=readBills(),legacy=readCompleted(),state=calendarState(data,legacy);
   const day=snapshot(data,legacy).days.find(day=>day.date===date);
   const matches=(day?.items || []).filter(row=>row.name.toLowerCase().includes(name.toLowerCase())).map(row=>({name:row.name,date,paid:row.completed,webPaid:!!completionSnapshot(data,{completed:legacy}).completed[row.id],paymentId:row.id}));
   res.json({statusCheck:'shared-checkmarks-20261203',revision:state.revision,matches});
  }catch(_){res.status(500).json({error:'Could not read payment status.'});}
 });
 app.get('/api/mobile/calendar',(req,res)=>{
  res.setHeader('Cache-Control','no-store');
  try{res.json({...snapshot(readBills(),readCompleted()),viewOnly:req.billsosSession.role!=='owner'});}catch(_){res.status(500).json({error:'Could not load the calendar.'});}
 });
 app.post('/api/mobile/items',(req,res)=>{
  res.setHeader('Cache-Control','no-store');
  if(req.billsosSession.role!=='owner')return res.status(403).json({error:'View only access cannot add items.'});
  let item;
  try{item=newCalendarItem(req.body);}catch(error){return res.status(400).json({error:error.message});}
  try{
   const data=readBills(),legacy=readCompleted(),state=calendarState(data,legacy);
   const existing=[...(data.bills || []),...(data.oneTimeEvents || [])].find(row=>row.id===item.row.id);
   if(existing){
    if(existing.mobileRequestHash!==item.row.mobileRequestHash)return res.status(409).json({error:'This submission was already saved with different details. Close and reopen the form to add another item.'});
    return res.json({...snapshot(data,legacy),viewOnly:false});
   }
   if(!Number.isInteger(req.body.revision)||req.body.revision!==state.revision)return res.status(409).json({error:'The calendar changed. Refresh from this form, review the details, and save again.'});
   const field=item.kind==='bill'?'bills':'oneTimeEvents';
   const next={...data,[field]:[...(data[field] || []),item.row]};
   // Increment the same calendar revision used by both clients, preserving all maps.
   const saved=writeBills(history.record(data,applyCalendarStatePatch(next,{baseRevision:state.revision,calendarState:state}),'Added '+item.row.name,legacy));
   res.json({...snapshot(saved,legacy),viewOnly:false});
  }catch(_){res.status(500).json({error:'Could not confirm this item. Refresh and retry; repeated saves do not add duplicates.'});}
 });
 app.post('/api/mobile/completion',(req,res)=>{
  res.setHeader('Cache-Control','no-store');
  if(req.billsosSession.role!=='owner')return res.status(403).json({error:'View only access cannot change payments.'});
  try{
   const {id,completed,revision}=req.body || {};
   if(typeof id!=='string'||id.length>600||typeof completed!=='boolean'||!Number.isInteger(revision))return res.status(400).json({error:'Choose a payment and refresh before saving.'});
   const data=readBills(),state=calendarState(data,readCompleted());
   if(revision!==state.revision)return res.status(409).json({error:'The calendar changed. Refresh and try again.'});
   const rows=snapshot(data,readCompleted()).days.flatMap(day=>day.items).filter(row=>row.id===id);
   if(rows.length!==1 || !rows[0].canComplete)return res.status(400).json({error:'This payment is no longer available. Refresh the calendar.'});
   // Patch one flag into the latest complete state; never replace other devices’ edits.
   const saved=writeBills(history.record(data,applyCalendarStatePatch(data,{baseRevision:state.revision,calendarState:{...state,completed:{...state.completed,[id]:completed?1:0}}}),'Changed paid status: '+rows[0].name,readCompleted()));
   res.json({...snapshot(saved,readCompleted()),viewOnly:false});
  }catch(_){res.status(500).json({error:'Payment was not confirmed. Refresh before retrying.'});}
 });
}
module.exports={removableSources,register,snapshot,calendarState,completionSnapshot,applyWebCompletion,newCalendarItem};
