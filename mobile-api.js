'use strict';
const {projection}=require('./credit-card-manager');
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
function snapshot(data,legacy={}) {
 const state=calendarState(data,legacy);
 const days=projection(data).map(day=>({date:day.date,beginning:day.beginning,ending:day.ending,
  items:day.items.filter(row=>row.type!=='balance-opening-adjustment').map(row=>({id:row.originalKey,name:row.name,amount:row.amount,completed:!!state.completed[row.originalKey],canComplete:row.amount<0 && row.type!=='balance-correction'}))}));
 return {revision:state.revision,generatedAt:new Date().toISOString(),through:days.at(-1)?.date,days};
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
   const saved=writeBills(applyCalendarStatePatch(data,{baseRevision:state.revision,calendarState:{...state,completed:{...state.completed,[id]:completed?1:0}}}));
   res.json({...snapshot(saved,readCompleted()),viewOnly:false});
  }catch(_){res.status(500).json({error:'Payment was not confirmed. Refresh before retrying.'});}
 });
}
module.exports={register,snapshot,calendarState,completionSnapshot,applyWebCompletion};
