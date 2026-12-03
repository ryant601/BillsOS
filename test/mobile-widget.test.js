'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const widget=require('../mobile-widget');
test('widget pairing is one-use, expires, is read-only, and is revoked on credential changes',()=>{
 let saved={links:[]},now=Date.parse('2026-12-03T14:00:00Z'),credential='owner-v1';const routes=new Map();const app={get(p,f){routes.set(p,f);},post(p,f){routes.set(p,f);}};
 const deps={readStore:()=>structuredClone(saved),writeStore:s=>{saved=s;},readBills:()=>({bills:[],income:[],oneTimeEvents:[{id:'sample',name:'Sample payment',date:'2026-12-04',amount:-25,type:'expense'}]}),readCompleted:()=>({}),credential:()=>credential,now:()=>now};
 widget.registerPublic(app,deps);widget.registerOwner(app,deps);
 const call=(path,body={},role='owner',token='')=>{const res={code:200,setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};routes.get(path)({ip:'test',body,billsosSession:{role},headers:{authorization:'Bearer '+token}},res);return res;};
 assert.equal(call('/api/mobile/widget-link',{},'viewer').code,403);
 const pairing=call('/api/mobile/widget-link').value.code;assert.ok(pairing);assert.equal(JSON.stringify(saved).includes(pairing),false);
 const token=call('/api/widget/connect',{code:pairing}).value.token;assert.ok(token);assert.equal(call('/api/widget/connect',{code:pairing}).code,401);
 assert.equal(JSON.stringify(saved).includes(token),false);
 assert.equal(call('/api/widget/summary',{},'owner','bad').code,401);
 const summary=call('/api/widget/summary',{},'owner',token);assert.equal(summary.value.next.name,'Sample payment');assert.equal(summary.value.days,undefined);assert.equal(summary.value.revision,undefined);
 credential='owner-v2';assert.equal(call('/api/widget/summary',{},'owner',token).code,401);credential='owner-v1';
 const expired=call('/api/mobile/widget-link').value.code;now+=600001;assert.equal(call('/api/widget/connect',{code:expired}).code,401);
 call('/api/mobile/widget-revoke');assert.equal(call('/api/widget/summary',{},'owner',token).code,401);
});
