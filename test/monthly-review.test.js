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
test('explicit review persists across cycles and rejects parent, stale and unauthorized saves',async()=>{
 const {data,add}=fixture();
 add('2026-12-19');
 add('2026-12-20',{ruleCategory:'Groceries',ruleSource:'learned'});
 add('2027-01-12',{pending:true,providerDetail:'GROCERIES'});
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
 assert.equal(first.requiredReviews,5);
 assert.equal(first.reviewItem.pending,true);
 assert.equal(first.reviewItem.today,true);
 const body={id:first.reviewItem.id,revision:0,review:true,category:'Shopping'};
 assert.equal(await request(body),400);
 assert.equal(first.reviewItem.suggestionKey,'Groceries');
 body.category=first.reviewItem.suggestionKey;
 assert.equal(await request(body,'viewer'),403);
 assert.equal((await request(body)).requiredReviews,4);
 assert.equal(await request(body),409);
 for(const [revision,id,category] of [[1,'5','Delivery income'],[2,'4','Fast Food'],[3,'3','Fast Food'],[4,'1','Groceries']]){
  assert.equal((await request({...body,revision,id,category})).requiredReviews,4-revision);
 }
 assert.equal(state.transactions[5].deliveryPlatform,'Spark');
});

test('pending review follows the posted ID even when the amount changes',()=>{
 const data=ledger.empty(),connection={id:'c',environment:'sandbox'};
 data.connections.push(connection);
 const account={account_id:'a',type:'depository',subtype:'checking',balances:{iso_currency_code:'USD'}};
 const row={transaction_id:'pending',account_id:'a',amount:10,date:'2027-01-12',pending:true,name:'Cafe'};
 const sync=(state,transaction)=>ledger.applySync(state,state.connections[0],{added:[transaction],modified:[],removed:[]},[account],now().toISOString());
 const count=state=>ledger.present(state,{environment:'sandbox'},{period:'cycle'},now()).requiredReviews;
 const pending=sync(data,row);
 const item=pending.transactions[0];
 item.userCategory='Fast Food';
 item.hiddenFromCategories=true;
 assert.equal(count(pending),1);
 item.spendingReview={category:item.userCategory,cents:1000,merchant:'Cafe'};
 const posted={...row,pending:false,transaction_id:'final',pending_transaction_id:'pending'};
 assert.equal(count(sync(pending,posted)),0);
 const tipped=sync(pending,{...posted,amount:12});
 assert.equal(count(tipped),0);
 const final=tipped.transactions.find(t=>t.providerId===posted.transaction_id);
 assert.equal(final.amountCents,1200);
 assert.equal(final.userCategory,'Fast Food');
 const formatted=sync(pending,{...posted,name:'POS PURCHASE CAFE #1234',amount:12});
 assert.equal(count(formatted),0);
 assert.equal(count(sync(formatted,{...posted,name:'CAFE.'})),0);
 assert.equal(count(sync(pending,{...row,name:'Pending - CAFE'})),0);
 assert.equal(count(sync(pending,{...posted,name:'Cafe Bakery'})),1);
 assert.equal(count(sync(pending,{...posted,name:'Other merchant'})),1);
 assert.equal(count(sync(pending,{...posted,pending_transaction_id:null})),1);
});
test('live cycle includes days before launch without pulling in the archive',()=>{
 const {data,add}=fixture();
 add('2026-12-19');
 add('2026-11-18');
 const view=ledger.present(data,{environment:'sandbox'},{period:'cycle'},new Date('2026-12-20T18:00Z'));
 assert.equal(view.requiredReviews,1);
 assert.equal(view.reviewItem.date,'2026-12-19');
});

test('review offers only valid children and uses stable keys for renamed suggestions',()=>{
 const {data,add}=fixture();
 add('2027-01-12');
 const review=()=>ledger.present(data,{environment:'sandbox'},{period:'cycle'},now()).reviewItem;
 assert.equal(review().suggestionKey,'');
 assert.equal(ledger.editCategory(data,'sandbox',{key:'Groceries',name:'Supermarket',parent:'Shopping'}),undefined);
 Object.assign(data.transactions[0],{ruleCategory:'Groceries',ruleSource:'learned'});
 assert.equal(review().suggestion,'Shopping › Supermarket');
 assert.equal(review().suggestionKey,'Groceries');
 data.transactions[0].userCategory='Fast Food';
 assert.equal(review().suggestionKey,'Fast Food');
});

test('Saturday shows Monday pending purchases in live activity and review only once',()=>{
 const {data,add}=fixture();
 data.accounts[0].mask='3829';
 const saturday=new Date('2026-12-27T02:28:34Z');
 const view=(query={period:'cycle'},date=saturday)=>ledger.present(data,{environment:'sandbox'},query,date);
 add('2026-12-28',{pending:true,amountCents:410,userKind:'expense'});
 add('2026-12-28',{pending:false,amountCents:999});
 add('2026-12-28',{pending:true,amountCents:-500,userKind:'income'});
 add('2026-12-28',{pending:true,amountCents:123,userKind:'transfer'});
 const live=view();
 assert.equal(live.today,'2026-12-26');
 assert.equal(live.transactions.length,1);
 assert.equal(live.transactions[0].date,'2026-12-28');
 assert.equal(live.requiredReviews,1);
 assert.equal(live.reviewItem.pending,true);
 assert.equal(live.totals.pendingSpendingCents,410);
 assert.equal(live.totals.postedSpendingCents,0);
 assert.equal(view({period:'custom',start:live.start,end:live.end,filter:'pending'}).transactions.length,1);
 assert.equal(view({period:'custom',start:'2026-12-01',end:'2026-12-25'}).transactions.length,0);
 data.accounts[0].mask='6189';
 assert.equal(view().transactions.length,0);
 data.accounts[0].mask='3829';
 data.transactions=data.transactions.slice(0,1);
 const purchase=data.transactions[0];
 purchase.userCategory='Fast Food';
 purchase.spendingReview={merchant:purchase.merchant,category:purchase.userCategory,cents:410};
 assert.equal(view().requiredReviews,0);
 purchase.pending=false;
 const monday=view(undefined,new Date('2026-12-28T18:00:00Z'));
 assert.equal(monday.requiredReviews,0);
 assert.equal(monday.totals.postedSpendingCents,410);
 assert.equal(monday.totals.pendingSpendingCents,0);
});
