'use strict';
const crypto=require('node:crypto');
const actor=new (require('node:async_hooks').AsyncLocalStorage)();
const {findSystemRow,applyCalendarStatePatch}=require('./bills-data-integrity');
const copy=x=>x==null?null:structuredClone(x);
const equal=(a,b)=>JSON.stringify(a??null)===JSON.stringify(b??null);
function rules(data){return JSON.parse(findSystemRow(data)?.notes||'{}');}
function state(data){const r=rules(data);return r.calendarState||r;}
function entries(data){return rules(data).mobileHistory||[];}
function put(data,history){const row=findSystemRow(data);row.notes=JSON.stringify({...rules(data),mobileHistory:history.slice(-20)});return data;}
function record(before,after,label,legacy={}){
 const changes=[];
 for(const collection of ['bills','income','oneTimeEvents']){
  const a=new Map((before[collection]||[]).filter(r=>r.id!=='__billsos_system_rules__').map(r=>[r.id,r]));
  const b=new Map((after[collection]||[]).filter(r=>r.id!=='__billsos_system_rules__').map(r=>[r.id,r]));
  for(const key of new Set([...a.keys(),...b.keys()]))if(!equal(a.get(key),b.get(key)))changes.push({collection,key,before:copy(a.get(key)),after:copy(b.get(key))});
 }
 for(const collection of ['dateAdjustments','amountAdjustments','notesAdjustments','completed','recommendationPreferences']){
  const a=state(before)[collection]||(collection==='completed'?legacy:{}),b=state(after)[collection]||{};
  for(const key of new Set([...Object.keys(a),...Object.keys(b)]))if(!equal(a[key],b[key]))changes.push({collection,key,before:copy(a[key]),after:copy(b[key])});
 }
 if(!changes.length)return after;
 return put(after,[...entries(before),{id:crypto.randomUUID(),label,author:actor.getStore(),at:new Date().toISOString(),changes}]);
}
function undo(data,id){
 const history=copy(entries(data)),entry=history.find(e=>e.id===id&&!e.undone);
 if(!entry)throw Error('This change is no longer available to undo.');
 const next=copy(data),s=copy(state(data)),now=new Date().toISOString();
 for(const c of entry.changes){
  if(['bills','income','oneTimeEvents'].includes(c.collection)){
   const rows=next[c.collection]||[],found=rows.find(r=>r.id===c.key);
   if(!equal(found,c.after))throw Error('This item changed again. Review it before making another edit.');
   next[c.collection]=rows.filter(r=>r.id!==c.key);if(c.before)next[c.collection].push(c.before);
  }else{
   const map=s[c.collection]||{};
   if(!equal(map[c.key],c.after))throw Error('This item changed again. Review it before making another edit.');
   map[c.key]=c.collection==='completed'?(c.before||0):{...(c.before||{deleted:true}),updatedAt:now};s[c.collection]=map;
  }
 }
 entry.undone=true;entry.undoneBy=actor.getStore();
 return put(applyCalendarStatePatch(next,{baseRevision:state(data).revision||0,calendarState:s}),history);
}
module.exports={actor,record,undo,entries};
