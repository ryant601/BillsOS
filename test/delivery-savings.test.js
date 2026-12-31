const test=require('node:test');
const assert=require('node:assert/strict');
const ledger=require('../bank-ledger');
const plaid=require('../bank-plaid');

test('TD delivery deposits share one goal without changing checking or duplicating alerts',async()=>{
 const db=ledger.empty(),routes={},alerts=[];
 const c={id:'td',itemId:'item',environment:'sandbox',institution:'TD Bank',accessToken:'test',cursor:'old',status:'connected'};
 db.connections.push(c);
 let data=db,stamp=Date.parse('2026-12-31T18:00Z'),added=[],removed=[];
 const accounts=['3829','6189','1234'].map((mask,i)=>({account_id:mask,mask,type:'depository',subtype:i===2?'savings':'checking',balances:{iso_currency_code:'USD',available:10,current:10}}));
 const app={get:(k,f)=>routes['get'+k]=f,post:(k,f)=>routes['post'+k]=f};
 const env={PLAID_CLIENT_ID:'test',PLAID_SECRET:'test',BANK_DATA_ENCRYPTION_KEY:Buffer.alloc(32).toString('base64')};
 plaid.register(app,{env,now:()=>new Date(stamp),store:{read:()=>structuredClone(data),write:d=>data=structuredClone(d)},onDeposit:a=>alerts.push(a),
  call:async (path,input)=>{
   if(path==='/link/token/create'){
    assert.equal(input.access_token,'test');
    assert.equal(input.update.account_selection_enabled,true);
    assert.deepEqual(input.account_filters.depository.account_subtypes,['checking','savings']);
    return {hosted_link_url:'https://secure.plaid.com/link',link_token:'test',expiration:'2026-12-31T19:00Z'};
   }
   if(path==='/accounts/get')return {accounts,item:{item_id:'item'}};
   if(path==='/transactions/refresh')return {};
   assert.equal(path,'/transactions/sync');
   return {added,modified:[],removed,next_cursor:'next',has_more:false,transactions_update_status:'HISTORICAL_UPDATE_COMPLETE'};
  }});
 async function request(key,body){
  let result;
  await routes[(body?'post':'get')+'/api/bank/'+key]({body,query:{},billsosSession:{role:'owner'}},{setHeader(){},status(){return this},json:r=>result=r});
  assert.ok(!result.error,result.error);
  return result;
 }
 await request('link/start',{connectionId:'td',launchMode:'external_browser'});
 const sync=()=>{stamp+=120000;return request('sync',{connectionId:'td'})};
 const payout=(account_id,transaction_id,name)=>({transaction_id,account_id,date:'2026-12-31',name,amount:-10});
 added=[{...payout('1234','p','Walmart Spark'),pending:true},payout('1234','x','Transfer from checking Shipt'),payout('1234','i','interest paid'),payout('3829','b','Shipt'),payout('6189','c','Roadie')];
 data.deliveryGoals={'2026-12':5000};
 const view=await sync();
 assert.equal(view.accounts.length,2);
 assert.equal(data.transactions.length,2);
 const first=await request('delivery');
 assert.equal(first.goals[0].earnedCents,3000);
 assert.equal(first.totals.find(t=>t.key==='all').pendingCents,1000);
 assert.equal(alerts.length,2);
 added=[{...payout('1234','post','Walmart Spark'),pending_transaction_id:'p'}];
 await sync();await sync();
 assert.equal(alerts.length,3);
 assert.equal(alerts[2].savings,true);
 const report=await request('delivery');
 const total=report.totals.find(t=>t.key==='all');
 assert.deepEqual(total.byAccount,{'3829':1000,'6189':1000,'1234':1000});
 assert.equal(total.pendingCents,0);
 const id=report.deposits.find(t=>t.platform==='Spark').id;
 const change=choice=>request('delivery',{id,choice,revision:data.revision});
 assert.equal((await change('excluded')).goals[0].earnedCents,2000);
 assert.equal((await change('Spark')).goals[0].earnedCents,3000);
 added=[];accounts.pop();await sync();
 assert.equal((await request('delivery')).goals[0].earnedCents,2000);
});
