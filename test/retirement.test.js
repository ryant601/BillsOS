const test = require('node:test');
const assert = require('node:assert/strict');
const {register,report,update} = require('../retirement');
const empty = {accounts:[],revision:0}, today='2026-12-18';
const input = {action:'create',provider:'TIAA',name:'Work',date:today,balance:'1000.09'};
test('compare aligned retirement snapshots, correct cents, and remove only the requested entry',()=>{
 let data=update(empty,input,today);
 const id=data.accounts[0].id;
 data=update(data,{action:'save',id,date:'2026-11-01',balance:'0'},today);
 data=update(data,{...input,provider:'Fidelity NetBenefits',balance:'250.11'},today);
 assert.deepEqual(report(data).combined,[{date:today,cents:125020,count:2}]);
 data=update(data,{action:'save',id,date:today,balance:'999.99'},today);
 assert.equal(report(data).combined[0].cents,125010);
 assert.equal(data.accounts[0].points.length,2);
 data=update(data,{action:'remove',id,date:today},today);
 assert.equal(report(data).combined.length,0);
 data=update(data,{action:'remove',id,date:'2026-11-01'},today);
 assert.equal(data.accounts.length,1);
 assert.equal(empty.accounts.length,0);
});
test('reject invalid balances, future dates, duplicate plans and unknown accounts',()=>{
 for (const patch of [{date:'2026-02-29'},{date:'2026-12-19'},{balance:'-2'},{balance:'1.111'},{balance:'NaN'},{action:'save',id:'unknown'}])
  assert.throws(()=>update(empty,{...input,...patch},today));
 assert.throws(()=>update(update(empty,input,today),input,today));
});
function setup(){
 let route,data=require('../bank-ledger').empty(),failure=false;
 const env={PLAID_ENV:'production',PLAID_CLIENT_ID:'test',PLAID_SECRET:'fake',BANK_DATA_ENCRYPTION_KEY:Buffer.alloc(32).toString('base64')};
 const calls=[];
 async function call(path,body){
  calls.push({path,body});
  if(path==='/link/token/create')return {hosted_link_url:'https://secure.plaid.com/link',link_token:'hidden_link'};
  if(path==='/link/token/get')return {link_sessions:[{results:{item_add_results:[{public_token:'hidden_public'}]}}]};
  if(path==='/item/public_token/exchange')return {item_id:'hidden_item',access_token:'hidden_token'};
  if(path==='/accounts/get'){
   if(failure)throw Error('hidden_token');
   return {item:{item_id:'hidden_item'},accounts:['investment','depository'].map(type=>({type,account_id:type,balances:{current:300.24,iso_currency_code:'USD'}}))};
  }
  if(path==='/item/remove')return {};
  throw Error('unexpected request');
 }
 const daily=register({get(){},post(_,fn){route=fn;}},{today:()=>today,env,call,store:{read:()=>structuredClone(data),write:d=>{data=structuredClone(d);}}});
 async function request(username,body,role='owner'){
  const res={code:200,setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};
  await route({method:body?'POST':'GET',billsosSession:{username,role},headers:{cookie:username},body:{revision:data.revision,...body}},res);
  assert.doesNotMatch(JSON.stringify(res.value),/hidden_/);
  return res;
 }
 return {request,calls,daily,advance:()=>{data.connections[0].attempt=0;delete data.connections[0].daily;},fail:()=>{failure=true;data.connections[0].attempt=0;}};
}
test('both household members share balances, viewers and stale writes are blocked',async()=>{
 const {request}=setup();
 assert.equal((await request('a',input)).value.revision,1);
 assert.equal((await request('b',{...input,revision:0})).code,409);
 assert.equal((await request('a',undefined,'viewer')).code,403);
 assert.equal((await request('b')).value.accounts.length,1);
});
test('investment link isolates checking, hides tokens, survives provider errors and restricts disconnect',async()=>{
 const {request,calls,fail}=setup();
 const start={action:'start',provider:'Fidelity NetBenefits'};
 assert.equal((await request('a',start)).code,200);
 assert.deepEqual(calls[0].body.products,['investments']);
 assert.equal((await request('b',{action:'finish'})).code,400);
 const linked=(await request('a',{action:'finish'})).value;
 assert.equal(linked.accounts.length,1);
 assert.equal(linked.combined[0].cents,30024);
 assert.equal((await request('a',start)).code,400);
 assert.equal((await request('a',{action:'remove',id:linked.accounts[0].id,date:today})).code,400);
 const disconnect={action:'disconnect',id:linked.connections[0].id};
 assert.equal((await request('b',disconnect)).code,403);
 fail();
 const result=(await request('a',{action:'refresh'})).value;
 assert.ok(result.connections[0].warning);
 assert.equal(result.combined[0].cents,30024);
 assert.equal((await request('a',disconnect)).value.accounts[0].linked,false);
});

test('recognized accounts keep their history after relinking and cannot count twice',async()=>{
 const {request}=setup();
 const start={action:'start',provider:'TIAA'};
 await request('a',start);
 const first=(await request('a',{action:'finish'})).value;
 await request('b',start);
 const second=(await request('b',{action:'finish'})).value;
 assert.equal(second.accounts.length,1);
 assert.equal(second.combined[0].cents,30024);
 await request('a',{action:'disconnect',id:first.connections[0].id});
 await request('a',start);
 const last=(await request('a',{action:'finish'})).value;
 assert.equal(last.accounts.length,1);
 assert.equal(last.accounts[0].id,first.accounts[0].id);
 assert.equal(last.accounts[0].linked,true);
});

test('growth periods clamp month ends and use prior year close',()=>{
 const {periods}=require('../retirement');
 assert.deepEqual(periods('2026-12-18'),{'1M':'2026-11-18','6M':'2026-06-18',YTD:'2025-12-31'});
 assert.equal(periods('2024-03-31')['1M'],'2024-02-29');
 assert.equal(periods('2026-08-31')['6M'],'2026-02-28');
 assert.equal(periods('2026-01-01')['1M'],'2025-12-01');
});
test('automatic collection skips inactive logins and only records once per day',async()=>{
 const {request,calls,daily,advance}=setup();
 await request('a',{action:'start',provider:'TIAA'});
 await request('a',{action:'finish'});
 advance();
 const n=calls.length;
 await daily(()=>['owner:b']);
 assert.equal(calls.length,n);
 await daily(()=>['owner:a']);
 await daily(()=>['owner:a']);
 assert.equal(calls.length,n+1);
 assert.equal((await request('a')).value.combined.length,1);
});
