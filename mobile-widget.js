'use strict';
const crypto=require('node:crypto');
const {snapshot}=require('./mobile-api');
const hash=x=>crypto.createHash('sha256').update(String(x)).digest('hex');
function registerPublic(app,{readStore,writeStore,readBills,readCompleted,credential,active=()=>false,now=()=>Date.now()}){
 const attempts=new Map();
 app.post('/api/widget/connect',(req,res)=>{
  res.setHeader('Cache-Control','no-store');
  const ip=req.ip||'unknown',tick=Math.floor(now()/60000),key=ip+tick,count=(attempts.get(key)||0)+1;attempts.set(key,count);if(attempts.size>1000)attempts.clear();
  if(count>10)return res.status(429).json({error:'Please wait before trying again.'});
  try{const store=readStore(),link=(store.links||[]).find(l=>l.pairHash===hash(req.body?.code)&&l.pairExpires>now()&&l.credential===credential()&&(!l.memberId||active(l.memberId)));if(!link)return res.status(401).json({error:'Create a new connection code in BillsOS.'});const token=crypto.randomBytes(32).toString('hex');link.tokenHash=hash(token);delete link.pairHash;delete link.pairExpires;writeStore(store);res.json({token});}catch(_){res.status(500).json({error:'Could not connect the widget.'});}
 });
 app.get('/api/widget/summary',(req,res)=>{
  res.setHeader('Cache-Control','no-store');
  try{const token=String(req.headers.authorization||'').replace(/^Bearer /,''),link=(readStore().links||[]).find(l=>l.tokenHash===hash(token)&&l.expires>now()&&l.credential===credential()&&(!l.memberId||active(l.memberId)));if(!link)return res.status(401).json({error:'Reconnect this widget from BillsOS.'});
   const today=new Date(now()).toLocaleDateString('en-CA',{timeZone:'America/New_York'}),days=snapshot(readBills(),readCompleted()).days;
   const dt=new Date(today+'T12:00:00Z');dt.setUTCDate(dt.getUTCDate()+6-dt.getUTCDay());const end=dt.toISOString().slice(0,10),week=days.filter(d=>d.date>=today&&d.date<=end),low=week.reduce((a,b)=>!a||b.ending<a.ending?b:a,null),next=days.filter(d=>d.date>=today).flatMap(d=>d.items.filter(i=>i.amount<0&&!i.completed).map(i=>({name:i.name,amount:-i.amount,date:d.date})))[0];
   res.json({updatedAt:new Date(now()).toISOString(),next:next||null,weekEnding:week.at(-1)?.ending??null,lowest:low?.ending??null});
  }catch(_){res.status(500).json({error:'Could not load the widget.'});}
 });
}
function registerOwner(app,{readStore,writeStore,credential,now=()=>Date.now()}){
 app.post('/api/mobile/widget-link',(req,res)=>{res.setHeader('Cache-Control','no-store');if(req.billsosSession?.role!=='owner')return res.status(403).json({error:'Owner access required.'});try{const code=crypto.randomBytes(12).toString('hex'),store=readStore();store.links=(store.links||[]).filter(l=>l.expires>now()).slice(-4);store.links.push({memberId:req.billsosSession.memberId,id:crypto.randomUUID(),pairHash:hash(code),pairExpires:now()+600000,expires:now()+90*86400000,credential:credential()});writeStore(store);res.json({code});}catch(_){res.status(500).json({error:'Could not create a connection code.'});}});
 app.post('/api/mobile/widget-revoke',(req,res)=>{if(req.billsosSession?.role!=='owner')return res.status(403).json({error:'Owner access required.'});try{writeStore({links:(readStore().links||[]).filter(l=>l.memberId!==req.billsosSession.memberId)});res.json({revoked:true});}catch(_){res.status(500).json({error:'Could not disconnect widgets.'});}});
}
module.exports={registerPublic,registerOwner};
