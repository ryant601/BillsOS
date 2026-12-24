'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const {comparePaidBills}=require('../bank-plaid');
const date='2026-12-24',account={id:'bills',connectionId:'td'};
const bill=(name,amount)=>({id:name,name,amount,completed:true,canComplete:true});
const debit=(merchant,amountCents)=>({id:merchant,merchant,amountCents,date,accountId:'bills',connectionId:'td'});
const run=(items,tx)=>comparePaidBills({days:[{date,items}],revision:3},tx,account,date);
test('deck posted, gas marked paid but missing, pending then posted',()=>{
 const items=[bill('Deck installment',-125),bill('Gas bill',-79.32)];
 const gas=debit('Gas Utility',7932);
 const tx=[debit('Deck Finance',12500),{...gas,accountId:'other'},{...gas,active:false},{...gas,date:'2026-12-16'}];
 const result=run(items,tx);
 assert.deepEqual(result.rows.map(x=>x.status),['posted','missing']);
 assert.equal(result.unseenToday,7932);
 assert.equal(run(items,[...tx,{...gas,pending:true}]).rows[1].status,'pending');
 assert.equal(run(items,[...tx,gas]).unseenToday,0);
 assert.ok(items.every(b=>b.completed));
});
test('equal amounts alone cannot verify a bill or reuse a debit',()=>{
 const items=[bill('Electric',-80),bill('Water',-80)];
 const tx=[debit('Other',8000)];
 assert.equal(run(items.slice(0,1),tx).rows[0].status,'possible');
 assert.deepEqual(run(items,tx).rows.map(x=>x.status),['ambiguous','ambiguous']);
 assert.equal(run(items,[debit('Water',8000)]).rows[0].status,'ambiguous');
});
