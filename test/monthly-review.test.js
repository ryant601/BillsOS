'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const ledger=require('../bank-ledger');
const now=()=>new Date('2027-01-12T16:00:00Z');
function fixture(){
 const data=ledger.empty();
 data.connections.push({id:'c',environment:'sandbox',updateStatus:'HISTORICAL_UPDATE_COMPLETE'});
 data.accounts.push({id:'a',connectionId:'c',authorized:true});
 data.selectedAccountId='a';
 function add(date,extra={}){
  data.transactions.push({id:String(data.transactions.length),accountId:'a',connectionId:'c',date,
   merchant:'Sample Market',providerCategory:'GENERAL_MERCHANDISE',amountCents:100,...extra});
 }
 return {data,add};
}
test('monthly history uses the entire ledger, parent categories and historical rules without writing',()=>{
 const {data,add}=fixture();
 add('2025-12-01');
 for(let i=0;i<510;i++)add('2026-11-10',i<3?{userCategory:'Fast Food'}:{});
 add('2026-11-11',{amountCents:-75,userCategory:'Dining'});
 add('2026-11-12',{merchant:'Other Market',userCategory:'Groceries'});
 for(const extra of [{pending:true},{hiddenFromCategories:true},{active:false},{accountId:'b'}])add('2026-11-10',extra);
 const original=structuredClone(data);
 const view=ledger.present(data,{environment:'sandbox'},{history:'monthly',start:'2026-11-01'},now());
 assert.equal(view.transactions.length,500);
 assert.equal(view.requiredReviews,0);
 assert.equal(view.monthlyHistory.length,1);
 assert.equal(view.monthlyHistory[0].partial,false);
 assert.deepEqual(view.monthlyHistory[0].categories.map(g=>[g.name,g.cents]),[['Dining',50925],['Shopping',100]]);
 assert.deepEqual(original,data);
});
test('posted review persists across cycles and rejects parent, stale and unauthorized saves',async()=>{
 const {data,add}=fixture();
 add('2026-12-19');
 add('2026-12-20',{ruleCategory:'Groceries',ruleSource:'learned'});
 add('2027-01-01',{pending:true});
 add('2027-01-02',{userCategory:'Dining'});
 add('2027-01-03',{userCategory:'Fast Food'});
 add('2027-01-04',{amountCents:-200,userKind:'income',userCategory:'Delivery income',deliveryPlatform:'Spark'});
 let state=data;
 const routes={},route=(path,fn)=>routes[path]=fn;
 require('../bank-plaid').register({get:route,post:route},{now,env:{},store:{read:()=>structuredClone(state),write:d=>state=d}});
 async function request(body,role='owner'){
  let result;
  const res={setHeader(){},status(n){this.code=n;return this},json(r){result=r}};
  await routes['/api/bank/'+(body?'transaction':'overview')]({billsosSession:{role,username:'test'},query:{period:'cycle'},body},res);
  return res.code||result;
 }
 const first=await request();
 assert.equal(first.requiredReviews,3);
 const body={id:first.reviewItem.id,revision:0,review:true,category:'Shopping'};
 assert.equal(await request(body),400);
 body.category='Groceries';
 assert.equal(await request(body,'viewer'),403);
 assert.equal((await request(body)).requiredReviews,2);
 assert.equal(await request(body),409);
 assert.equal((await request({...body,revision:1,id:'3',category:'Fast Food'})).requiredReviews,1);
 assert.equal((await request({...body,revision:2,id:'5',category:'Delivery income'})).requiredReviews,0);
 assert.equal(state.transactions[5].deliveryPlatform,'Spark');
});
