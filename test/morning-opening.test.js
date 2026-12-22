'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const {register}=require('../bank-plaid');
const {empty}=require('../bank-ledger');
test('Bills opening uses first live available amount before Eastern noon and keeps decisions for one day',async()=>{
 const data=empty(),routes={};
 data.connections.push({id:'c',environment:'sandbox',itemId:'item',accessToken:'fake',institution:'TD Bank',status:'connected'});
 for(const mask of ['6189','3829'])data.accounts.push({mask,id:mask,providerId:mask,connectionId:'c',authorized:true});
 let now,available;
 const app={post:(path,fn)=>routes[path]=fn,get:(path,fn)=>routes[path]=fn};
 register(app,{now:()=>now,store:{read:()=>structuredClone(data),write:d=>Object.assign(data,d)},
  env:{PLAID_CLIENT_ID:'fake',PLAID_SECRET:'fake',BANK_DATA_ENCRYPTION_KEY:Buffer.alloc(32).toString('base64')},
  call:async()=>({item:{item_id:'item'},accounts:data.accounts.map(a=>({account_id:a.id,type:'depository',subtype:'checking',balances:{iso_currency_code:'USD',current:100,available}}))})});
 async function post(path,body,status=200){
  const res={code:200,setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};
  await routes['/api/bank/'+path]({body,billsosSession:{role:'owner'}},res);
  assert.equal(res.code,status,JSON.stringify(res.value));
 }
 async function check(at,value){now=new Date(at);available=value;await post('balance',{connectionId:'c'});}
 await check('2026-12-22T04:50Z',50);
 await check('2026-12-22T05:00Z',null);
 assert.equal(data.accounts[0].openingCheck,undefined);
 await check('2026-12-22T12:00Z',73);
 const first=data.accounts[0].openingCheck;
 assert.equal(first.cents,7300);
 const res={setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};
 await routes['/api/bank/overview']({query:{accountId:'6189'},billsosSession:{role:'owner'}},res);
 assert.equal(res.value.accounts.find(a=>a.id==='6189').openingCheck.cents,7300);
 assert.equal(first.day,'2026-12-22');
 assert.equal(data.accounts[1].openingCheck,undefined);
 await check('2026-12-22T13:00Z',52);
 assert.equal(data.accounts[0].availableCents,5200);
 assert.deepEqual(data.accounts[0].openingCheck,first);
 const decision={accountId:'6189',checked:first.checked};
 await post('keep-opening',decision);
 await check('2026-12-22T14:00Z',0);
 assert.equal(data.accounts[0].openingCheck.rejected,true);
 await check('2026-12-23T12:00Z',0);
 assert.equal(data.accounts[0].openingCheck.cents,0);
 assert.ok(!data.accounts[0].openingCheck.rejected);
 await post('keep-opening',decision,409);
 await check('2027-07-02T16:00Z',22);
 assert.equal(data.accounts[0].openingCheck.day,'2026-12-23');
});
