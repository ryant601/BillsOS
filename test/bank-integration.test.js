'use strict';
const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const ledger=require('../bank-ledger'),{register,configuration,client,collectSync,BankError}=require('../bank-plaid');
const env={PLAID_CLIENT_ID:'synthetic-client',PLAID_SECRET:'synthetic-secret',PLAID_ENV:'sandbox',BANK_DATA_ENCRYPTION_KEY:Buffer.alloc(32,7).toString('base64')};
const account={account_id:'checking',name:'Everyday checking',mask:'0000',type:'depository',subtype:'checking',balances:{iso_currency_code:'USD',available:900.25,current:1000.25}};
const connection={id:'plaid:sandbox:item',environment:'sandbox',itemId:'item',accessToken:'synthetic-access-token',cursor:'original',institution:'Sample Bank'};
const tx=(id,amount=10,extra={})=>({transaction_id:id,account_id:'checking',amount,date:'2026-12-04',name:'Sample merchant',merchant_name:'Sample merchant',iso_currency_code:'USD',pending:false,personal_finance_category:{primary:'FOOD_AND_DRINK'},...extra});
const update=(added=[],modified=[],removed=[])=>({added,modified,removed,cursor:'next',updateStatus:'HISTORICAL_UPDATE_COMPLETE'});
function fixture(){return {...ledger.empty(),connections:[structuredClone(connection)]};}
function harness(apiCall,initial=ledger.empty(),options={}){let data=structuredClone(initial);const routes=new Map(),calls=[];const store={read:()=>structuredClone(data),write(next){data=structuredClone(next);return next;}};register({get(p,f){routes.set('GET '+p,f);},post(p,f){routes.set('POST '+p,f);}},{env,directory:'unused',store,call:async(p,b)=>{calls.push({p,b});return apiCall(p,b);},now:()=>new Date('2026-12-04T15:00:00Z'),...options});return {calls,read:store.read,async request(endpoint,body=null,{role='owner',memberId=null,cookie='test-cookie'}={}){const res={code:200,setHeader(){},status(n){this.code=n;return this;},json(v){this.value=v;}};await routes.get((body?'POST':'GET')+' /api/bank/'+endpoint)({body:body||{},query:{},headers:{cookie},billsosSession:{role,memberId,username:'test-owner'}},res);return res;}};}
const link=(p,b)=>{
 if(p==='/transactions/refresh')return {request_id:'refresh'};
 if(p==='/link/token/create')return {link_token:'synthetic-link-token',hosted_link_url:'https://secure.plaid.com/hl/test',expiration:'2026-12-04T15:30:00Z'};
 if(p==='/link/token/get')return {link_sessions:[{finished_at:'2026-12-04T15:01:00Z',results:{item_add_results:[{public_token:'synthetic-public-token',institution:{name:'Sample Bank'}}]}}]};
 if(p==='/item/public_token/exchange')return {access_token:connection.accessToken,item_id:'item'};
 if(p==='/accounts/get')return {accounts:[account],item:{item_id:'item'}};
 if(p==='/item/remove')return {};
 throw Error('Unexpected test call '+p);
};
test('bank storage encrypts access tokens and activity, detects tampering and never resets data with a wrong key',()=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'billsos-bank-test-'));try{const store=ledger.storage(dir,()=>env.BANK_DATA_ENCRYPTION_KEY),data=fixture();data.transactions=[{merchant:'PRIVATE MERCHANT',amountCents:1234}];store.write(data);assert.deepEqual(store.read(),data);const file=path.join(dir,'bank-ledger.enc'),raw=fs.readFileSync(file,'utf8');assert.ok(!raw.includes(connection.accessToken));assert.ok(!raw.includes('PRIVATE MERCHANT'));assert.equal(fs.statSync(file).mode&0o777,0o600);assert.throws(()=>ledger.storage(dir,()=>Buffer.alloc(32,8).toString('base64')).read());const modified=JSON.parse(raw);modified.tag=Buffer.alloc(16).toString('base64');fs.writeFileSync(file,JSON.stringify(modified));assert.throws(()=>store.read());assert.throws(()=>ledger.keyFrom('bad-key'));}finally{fs.rmSync(dir,{recursive:true,force:true});}
});
test('transactions keep exact cents, distinguish credits/transfers/pending, and never count funding as purchases',()=>{
 const data=ledger.applySync(fixture(),connection,update([tx('shop',10),tx('fund',-2000,{personal_finance_category:{primary:'TRANSFER_IN'}}),tx('pending',5.55,{pending:true}),tx('refund',-3)]),[account],'2026-12-04T15:00:00Z');
 const value=ledger.present(data,{configured:true,environment:'sandbox'},{start:'2026-12-01',end:'2026-12-04'});assert.equal(value.totals.postedSpendingCents,1000);assert.equal(value.totals.pendingSpendingCents,555);assert.equal(value.totals.creditsCents,300);assert.equal(value.totals.transfersInCents,200000);assert.equal(value.transactions.length,4);assert.equal(value.accounts[0].availableCents,90025);assert.equal(value.categories[0].amountCents,1000);assert.equal(JSON.stringify(value).includes(connection.accessToken),false);assert.equal(JSON.stringify(value).includes('original'),false);
 assert.throws(()=>ledger.money(1.001));assert.throws(()=>ledger.normalizeTransaction(tx('bad',1,{date:'2026-02-30'}),connection));
});
test('sync is idempotent, removes superseded pending rows across pages, and preserves classifications',()=>{
 let data=ledger.applySync(fixture(),connection,update([tx('pending',10,{pending:true})]),[account],'2026-12-04T15:00:00Z');data.transactions[0].userCategory='Family meal';data.transactions[0].userKind='expense';
 const changes=update([tx('pending',10,{pending:true}),tx('posted',12,{pending_transaction_id:'pending'})],[],[{transaction_id:'pending'}]);
 const after=ledger.applySync(data,data.connections[0],changes,[account],'2026-12-04T15:01:00Z');assert.equal(after.transactions.find(t=>t.providerId==='pending').active,false);assert.equal(after.transactions.find(t=>t.providerId==='posted').userCategory,'Family meal');
 const repeated=ledger.applySync(after,after.connections[0],changes,[account],'2026-12-04T15:02:00Z');assert.equal(repeated.transactions.length,2);assert.equal(ledger.present(repeated,{configured:true,environment:'sandbox'},{start:'2026-12-01',end:'2026-12-04'}).totals.postedSpendingCents,1200);
});
test('pagination restarts from the original cursor on mutation and publishes only complete updates',async()=>{
 const calls=[];let attempt=0;const result=await collectSync(async(p,b)=>{calls.push(b.cursor);if(b.cursor==='original'){attempt++;return {added:[tx(attempt===1?'discarded':'good')],modified:[],removed:[],has_more:true,next_cursor:'page2'};}if(attempt===1)throw new BankError('TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION','retry');return {added:[],modified:[],removed:[],has_more:false,next_cursor:'final',transactions_update_status:'HISTORICAL_UPDATE_COMPLETE'};},connection);
 assert.deepEqual(calls,['original','page2','original','page2']);assert.deepEqual(result.added.map(t=>t.transaction_id),['good']);assert.equal(result.cursor,'final');
});
test('hosted connection is server-verified, owner/session-bound, persistent and retry-safe',async()=>{
 const h=harness(link);const start=await h.request('link/start',{launchMode:'external_browser'});assert.equal(start.code,200);assert.ok(start.value.state);assert.equal(start.value.link_token,undefined);assert.equal(h.calls[0].b.products[0],'transactions');assert.equal(h.calls[0].b.hosted_link.is_mobile_app,false);assert.equal(start.value.launchMode,'external_browser');assert.equal(h.calls[0].b.redirect_uri,undefined);assert.equal(h.calls[0].b.hosted_link.completion_redirect_uri,'https://billsos-production.up.railway.app/bank-link/complete');assert.ok(!h.calls[0].b.hosted_link.delivery_method);
 const id=start.value.sessionId;const foreign=await h.request('link/finish',{sessionId:id},{cookie:'different-session'});assert.equal(foreign.code,400);
 const finished=await h.request('link/finish',{sessionId:id});assert.equal(finished.value.state,'connected');assert.equal(finished.value.overview.accounts[0].name,account.name);assert.equal(finished.value.overview.connections[0].institution,'Sample Bank');assert.equal(JSON.stringify(finished.value).includes(connection.accessToken),false);
 await h.request('link/finish',{sessionId:id});assert.equal(h.calls.filter(c=>c.p==='/item/public_token/exchange').length,1);assert.equal(h.read().connections[0].accessToken,connection.accessToken);
 const request=await h.request('select',{accountId:'guessed',revision:h.read().revision});assert.equal(request.code,400);
 assert.equal((await h.request('select',{accountId:finished.value.overview.accounts[0].id,revision:0})).code,409);
});
test('a callback without a successful Plaid result cannot create a bank connection',async()=>{
 const h=harness((p,b)=>p==='/link/token/get'?{link_sessions:[{finished_at:'2026-12-04T15:00:00Z',on_exit:{}}]}:link(p,b));const start=await h.request('link/start',{launchMode:'external_browser'}),finished=await h.request('link/finish',{sessionId:start.value.sessionId});assert.equal(finished.value.state,'exited');assert.equal(h.read().connections.length,0);assert.equal(h.calls.filter(c=>c.p==='/item/public_token/exchange').length,0);
});
test('owner-only bank boundaries apply to reads, setup, synchronization and classification',async()=>{
 const h=harness(link);for(const [endpoint,body]of [['overview',null],['link/start',{}],['sync',{}],['transaction',{}],['disconnect',{}]])assert.equal((await h.request(endpoint,body,{role:'viewer'})).code,403);
 const unconfigured=harness(()=>{throw Error('No network allowed');},ledger.empty(),{env:{}});const state=await unconfigured.request('overview');assert.equal(state.value.setupRequired,true);assert.equal(state.value.transactions.length,0);assert.equal((await unconfigured.request('link/start',{})).code,503);
});
test('failed sync retains prior transactions, balances and cursor; reconnect errors remain actionable',async()=>{
 const data=ledger.applySync(fixture(),connection,update([tx('existing')]),[account],'2026-12-04T14:00:00Z');const h=harness((p,b)=>{if(p==='/transactions/sync')throw new BankError('ITEM_LOGIN_REQUIRED','Reconnect your bank.');return link(p,b);},data);const result=await h.request('sync',{connectionId:connection.id});assert.equal(result.code,400);assert.deepEqual(h.read().transactions,data.transactions);assert.deepEqual(h.read().accounts,data.accounts);assert.equal(h.read().connections[0].cursor,data.connections[0].cursor);assert.equal(h.read().connections[0].status,'reconnect_required');
});
test('disconnect revokes at Plaid, erases the token and preserves clearly disconnected history',async()=>{
 const data=ledger.applySync(fixture(),connection,update([tx('existing')]),[account],'2026-12-04T14:00:00Z'),h=harness(link,data),result=await h.request('disconnect',{connectionId:connection.id,revision:data.revision});assert.equal(result.code,200);assert.equal(h.read().connections[0].accessToken,undefined);assert.equal(h.read().connections[0].disconnected,true);assert.equal(h.read().transactions.length,1);assert.equal(h.calls[0].p,'/item/remove');
});
test('Plaid client pins the API host and permitted operations and sanitizes provider failures',async()=>{
 const seen=[];const call=client(env,async(url,opts)=>{seen.push({url,opts});return {ok:false,json:async()=>({error_code:'INVALID_ACCESS_TOKEN',error_message:'Never expose '+env.PLAID_SECRET})};});await assert.rejects(call('/accounts/get',{access_token:'test'}),e=>!e.message.includes(env.PLAID_SECRET));assert.equal(seen[0].url,'https://sandbox.plaid.com/accounts/get');assert.equal(seen[0].opts.redirect,'error');assert.equal(JSON.parse(seen[0].opts.body).client_id,env.PLAID_CLIENT_ID);await assert.rejects(call('https://evil.test',{}));assert.equal(seen.length,1);assert.equal(configuration({}).configured,false);
});

test('provider failures expose only safe codes and request references with actionable setup guidance',async()=>{
 for(const row of [
  {error_code:'MISSING_FIELDS',error_message:'missing redirect_uri; private-token-value',request_id:'safeRequest123'},
  {error_code:'INVALID_API_KEYS',error_message:'private-token-value'},
  {error_code:'<unsafe-code>',error_message:'private-token-value',request_id:'private request text'}
 ]){
  const call=client(env,async()=>({ok:false,json:async()=>row}));
  await assert.rejects(call('/link/token/create',{}),e=>{
   assert.ok(!e.message.includes('private-token-value'));assert.ok(!e.message.includes('<unsafe-code>'));assert.ok(!e.message.includes('private request text'));
   if(row.error_code==='MISSING_FIELDS'){assert.match(e.message,/registered return URL/);assert.match(e.message,/MISSING_FIELDS; reference safeRequest123/);}
   if(row.error_code==='INVALID_API_KEYS')assert.match(e.message,/matching Production secret/);
   return true;
  });
 }
});

test('old mobile clients must update before a browser link is issued',async()=>{
 const h=harness(link);const result=await h.request('link/start',{});assert.equal(result.value.code,'APP_UPDATE_REQUIRED');assert.equal(h.calls.length,0);assert.equal(h.read().sessions.length,0);
});
test('spending periods use observed transfers and New York weeks without treating deposits as purchases',()=>{
 const changes=[tx('fund',-2000,{date:'2026-12-01',personal_finance_category:{primary:'TRANSFER_IN'}}),tx('prior',20,{date:'2026-11-29'}),tx('old',1,{date:'2026-11-26'}),tx('grocery',50,{date:'2026-12-02',personal_finance_category:{primary:'FOOD_AND_DRINK',detailed:'FOOD_AND_DRINK_GROCERIES'}}),tx('pending',10,{pending:true}),tx('refund',-5),tx('out',100,{personal_finance_category:{primary:'TRANSFER_OUT'}})];
 const data=ledger.applySync(fixture(),connection,update(changes),[account],'2026-12-04T15:00:00Z');
 const config={configured:true,environment:'sandbox'},cycle=ledger.present(data,config,{period:'cycle'},new Date('2026-12-04T15:00:00Z'));
 assert.equal(cycle.start,'2026-12-01');assert.equal(cycle.funding.amountCents,200000);assert.equal(cycle.totals.postedSpendingCents,5000);assert.equal(cycle.totals.pendingSpendingCents,1000);assert.equal(cycle.categories[0].name,'Groceries');assert.deepEqual(cycle.insights.daily,[{date:'2026-12-02',amountCents:5000}]);assert.equal(cycle.insights.comparison.available,true);assert.equal(cycle.insights.comparison.previousCents,2000);assert.equal(cycle.insights.comparison.differenceCents,3000);
 const week=ledger.present(data,config,{period:'week'},new Date('2026-12-06T02:00:00Z'));assert.equal(week.today,'2026-12-05');assert.equal(week.start,'2026-11-29');
 const noTransfer=ledger.present(fixture(),config,{period:'cycle'},new Date('2026-12-04T15:00:00Z'));assert.equal(noTransfer.funding,null);assert.equal(noTransfer.periodLabel,'Last 14 days');assert.equal(noTransfer.start,'2026-11-21');assert.equal(noTransfer.insights.comparison.available,false);
});
test('drilldowns filter the entire ledger before the 500-row limit and match summary semantics',()=>{
 const transactions=Array.from({length:505},(_,i)=>tx('shop-'+i,1,{merchant_name:'Busy store'}));transactions.push(tx('older',9,{date:'2026-12-01',merchant_name:'Quiet store'}),tx('pending',8,{pending:true}),tx('pending-in',-2,{pending:true}),tx('refund',-3),tx('transfer',-2000,{personal_finance_category:{primary:'TRANSFER_IN'}}),tx('unknown',4,{personal_finance_category:{primary:'UNCATEGORIZED'}}));
 const data=ledger.applySync(fixture(),connection,update(transactions),[account],'2026-12-04T15:00:00Z'),config={configured:true,environment:'sandbox'},now=new Date('2026-12-04T15:00:00Z');
 const present=q=>ledger.present(data,config,{period:'month',...q},now),all=present({});assert.equal(all.transactions.length,500);assert.equal(all.totals.postedSpendingCents,51800);assert.equal(all.insights.purchaseCount,507);assert.equal(all.merchants.find(m=>m.name==='Busy store').count,505);
 const quiet=present({merchant:'Quiet store'});assert.equal(quiet.matchingTransactionCount,1);assert.equal(quiet.transactions[0].merchant,'Quiet store');assert.equal(quiet.totals.postedSpendingCents,all.totals.postedSpendingCents);
 assert.equal(present({filter:'pending'}).matchingTransactionCount,1);assert.equal(present({filter:'credits'}).matchingTransactionCount,1);assert.equal(present({filter:'transfers'}).matchingTransactionCount,1);assert.equal(present({filter:'review'}).matchingTransactionCount,1);assert.equal(present({search:'quiet'}).matchingTransactionCount,1);assert.equal(present({category:'Uncategorized'}).transactions[0].providerCategory,'UNCATEGORIZED');assert.equal(present({filter:'purchases'}).matchingTransactionCount,507);
 assert.throws(()=>present({period:'invalid'}));assert.throws(()=>present({filter:'invalid'}));
});

test('latest transfer stays current outside the selected period and excludes pending, removed and outgoing rows',()=>{
 const changes=[tx('old-fund',-2000,{date:'2026-11-20',personal_finance_category:{primary:'TRANSFER_IN'}}),tx('latest-fund',-1800,{date:'2026-12-03',personal_finance_category:{primary:'TRANSFER_IN'}}),tx('pending-fund',-500,{pending:true,personal_finance_category:{primary:'TRANSFER_IN'}}),tx('removed-fund',-1000,{personal_finance_category:{primary:'TRANSFER_IN'}}),tx('outgoing',2000,{personal_finance_category:{primary:'TRANSFER_OUT'}})];
 const data=ledger.applySync(fixture(),connection,update(changes,[],[{transaction_id:'removed-fund'}]),[account],'2026-12-04T15:00:00Z'),config={configured:true,environment:'sandbox'},now=new Date('2026-12-04T15:00:00Z');
 const oldRange=ledger.present(data,config,{start:'2026-11-01',end:'2026-11-30'},now);assert.equal(oldRange.funding.date,'2026-11-20');assert.equal(oldRange.latestFunding.date,'2026-12-03');assert.equal(oldRange.latestFunding.amountCents,180000);assert.equal(oldRange.latestFunding.id,ledger.accountKey('sandbox','checking')+':latest-fund');
 const sameDay=ledger.applySync(data,data.connections[0],update([tx('same-day',-1000,{date:'2026-12-03',personal_finance_category:{primary:'TRANSFER_IN'}})]),[account],'2026-12-04T15:01:00Z');const grouped=ledger.present(sameDay,config,{},now).latestFunding;assert.equal(grouped.count,2);assert.equal(grouped.totalCents,280000);
 assert.equal(ledger.present(fixture(),config,{},now).latestFunding,null);
});

test('whole-dollar QuickChek, Wawa and 7-Eleven purchases count as Fuel with manual overrides preserved',()=>{
 const names=['QUICKCHEK #123','QuickCheck','Quick Chek','WAWA 0034','7-ELEVEN','7 Eleven','7ELEVEN #20','7/11','SEVEN ELEVEN'];
 const rows=names.map((name,i)=>tx('gas-'+i,35,{merchant_name:name,personal_finance_category:{primary:'UNCATEGORIZED'}}));
 rows.push(tx('cents',35.25,{merchant_name:'Wawa'}),tx('other',35,{merchant_name:'Other shop'}),tx('refund',-35,{merchant_name:'Wawa'}),tx('pending',20,{merchant_name:'Wawa',pending:true}),tx('manual',20,{merchant_name:'Wawa'}),tx('bank-transfer',20,{merchant_name:'Wawa',personal_finance_category:{primary:'TRANSFER_OUT'}}));
 const data=ledger.applySync(fixture(),connection,update(rows),[account],'2026-12-04T15:00:00Z');data.transactions.find(t=>t.providerId==='manual').userCategory='Christmas gifts';
 const result=ledger.present(data,{configured:true,environment:'sandbox'},{},new Date('2026-12-04T15:00:00Z'));for(let i=0;i<names.length;i++){const row=result.transactions.find(t=>t.id.endsWith(':gas-'+i));assert.equal(row.category,'Fuel',names[i]);assert.equal(row.needsReview,false);}
 for(const id of ['cents','other','refund','bank-transfer'])assert.notEqual(result.transactions.find(t=>t.id.endsWith(':'+id)).category,'Fuel',id);
 assert.equal(result.transactions.find(t=>t.id.endsWith(':pending')).category,'Fuel');assert.equal(result.transactions.find(t=>t.id.endsWith(':manual')).category,'Christmas gifts');assert.equal(result.transactions.find(t=>t.id.endsWith(':manual')).categoryIsManual,true);assert.equal(result.transactions.find(t=>t.id.endsWith(':pending')).categoryIsManual,false);assert.equal(result.categories.find(c=>c.name==='Fuel').amountCents,9*3500);
 assert.equal(data.transactions.find(t=>t.providerId==='gas-0').providerCategory,'UNCATEGORIZED','Provider data must remain intact');
});

test('Mac browser connection uses a fixed Mac handoff without changing the bank authorization flow',async()=>{
 const h=harness(link),start=await h.request('link/start',{launchMode:'external_browser',returnPlatform:'mac'});assert.equal(start.code,200);assert.equal(h.calls[0].b.hosted_link.completion_redirect_uri,'https://billsos-production.up.railway.app/bank-link/complete?platform=mac');assert.equal(h.calls[0].b.hosted_link.is_mobile_app,false);assert.equal(h.calls[0].b.redirect_uri,undefined);
 const finished=await h.request('link/finish',{sessionId:start.value.sessionId});assert.equal(finished.value.state,'connected');
});

test('unfinished bank links are visible only to the initiating device session',async()=>{
 const h=harness(link);const start=await h.request('link/start',{launchMode:'external_browser',returnPlatform:'mac'},{cookie:'Mac session'});assert.equal(start.code,200);
 const other=await h.request('overview',null,{cookie:'iPhone session'});assert.deepEqual(other.value.pendingLinks,[]);
 const same=await h.request('overview',null,{cookie:'Mac session'});assert.equal(same.value.pendingLinks[0].id,start.value.sessionId);
 assert.equal((await h.request('link/finish',{sessionId:start.value.sessionId},{cookie:'iPhone session'})).code,400);
 const finished=await h.request('link/finish',{sessionId:start.value.sessionId},{cookie:'Mac session'});assert.equal(finished.value.state,'connected');
 const shared=await h.request('overview',null,{cookie:'iPhone session'});assert.equal(shared.value.connections.length,1);assert.equal(shared.value.accounts.length,1);
});

test('login refresh shares its cooldown across devices and leaves manual refresh available', async () => {
 const data = ledger.applySync(fixture(), connection, update([tx('existing')]), [account], '2026-12-04T14:55:00Z');
 let clock = Date.parse('2026-12-04T14:59:59Z');
 let releaseSync;
 const providerWait = new Promise(resolve => { releaseSync = resolve; });
 let syncStarted;
 const started = new Promise(resolve => { syncStarted = resolve; });
 const h = harness(async (path, body) => {
  if (path !== '/transactions/sync') return link(path, body);
  syncStarted();
  await providerWait;
  return { added: [tx('new')], modified: [], removed: [], next_cursor: 'updated', has_more: false, transactions_update_status: 'HISTORICAL_UPDATE_COMPLETE' };
 }, data, { now: () => new Date(clock) });

 assert.equal((await h.request('sync-on-login', {}, { role: 'viewer' })).code, 403);
 assert.equal((await h.request('sync-on-login', {})).value.changed, false);
 assert.equal(h.calls.length, 0);
 clock += 1000;
 const first = h.request('sync-on-login', {}, { cookie: 'Mac session' });
 await started;
 assert.equal((await h.request('sync-on-login', {}, { cookie: 'iPhone session' })).code, 409);
 releaseSync();
 assert.deepEqual((await first).value, { changed: true });
 assert.equal(h.read().transactions.length, 2);
 assert.equal((await h.request('sync-on-login', {}, { cookie: 'iPhone session' })).value.changed, false);
 assert.equal(h.calls.length, 3);
 clock += 60000;
 assert.equal((await h.request('sync', { connectionId: connection.id })).code, 200);
 assert.equal(h.calls.length, 6);
});

test('login refresh preserves stored activity and backs off after a bank error', async () => {
 const data = ledger.applySync(fixture(), connection, update([tx('existing')]), [account], '2026-12-04T12:00:00Z');
 let clock = Date.parse('2026-12-04T15:00:00Z');
 const h = harness((path, body) => {
  if (path === '/transactions/sync') throw new BankError('ITEM_LOGIN_REQUIRED', 'Reconnect your bank.');
  return link(path, body);
 }, data, { now: () => new Date(clock) });
 assert.equal((await h.request('sync-on-login', {})).code, 400);
 assert.deepEqual(h.read().transactions, data.transactions);
 assert.equal(h.read().connections[0].status, 'reconnect_required');
 clock += 3 * 60 * 60 * 1000;
 assert.equal((await h.request('sync-on-login', {})).value.changed, false);
 assert.equal(h.calls.length, 4); // Includes refresh and an Item status check.

 const transient = structuredClone(data);
 transient.connections[0].status = 'refresh_failed';
 transient.connections[0].lastAttemptAt = new Date(clock - 60000).toISOString();
 const recentFailure = harness(() => { throw Error('Unexpected provider call'); }, transient, { now: () => new Date(clock) });
 assert.equal((await recentFailure.request('sync-on-login', {})).value.changed, false);
 assert.equal(recentFailure.calls.length, 0);

 const noSelection = harness(() => { throw Error('Unexpected provider call'); }, { ...data, selectedAccountId: null });
 assert.equal((await noSelection.request('sync-on-login', {})).value.changed, false);
});

test('income deposits have their own totals and filters while refunds, transfers and purchases retain their meaning', () => {
 const data = ledger.applySync(fixture(), connection, update([
  tx('payout', -125, {personal_finance_category:{primary:'INCOME'}}),
  tx('pending-income', -50, {pending:true, personal_finance_category:{primary:'INCOME'}}),
  tx('refund', -12),
  tx('funding', -2000, {personal_finance_category:{primary:'TRANSFER_IN'}}),
  tx('purchase', 30),
 ]), [account], '2026-12-04T15:00:00Z');
 const config = {configured:true,environment:'sandbox'}, query = {start:'2026-12-01',end:'2026-12-04'};
 const overview = ledger.present(data, config, query);
 assert.equal(overview.totals.incomeCents, 12500);
 assert.equal(overview.totals.creditsCents, 1200);
 assert.equal(overview.totals.transfersInCents, 200000);
 assert.equal(overview.totals.postedSpendingCents, 3000);
 assert.equal(overview.latestFunding.amountCents, 200000);
 assert.deepEqual(overview.incomeCategories, [{name:'Income',amountCents:12500}]);
 assert.deepEqual(ledger.present(data, config, {...query,filter:'income'}).transactions.map(t => t.merchant), ['Sample merchant']);
 assert.equal(ledger.present(data, config, {...query,filter:'income'}).transactions[0].id.endsWith(':payout'), true);
 assert.equal(ledger.present(data, config, {...query,filter:'credits'}).transactions[0].id.endsWith(':refund'), true);
});

test('owners can reclassify a refund or transfer as delivery income and retain custom income categories through bank sync', async () => {
 const initial = ledger.applySync(fixture(), connection, update([
  tx('payout', -90, {personal_finance_category:{primary:'TRANSFER_IN'}}),
  tx('purchase', 10),
 ]), [account], '2026-12-04T15:00:00Z');
 const h = harness(link, initial), payout = initial.transactions[0];
 let result = await h.request('transaction', {
  id:payout.id, revision:initial.revision, category:'Delivery income', kind:'income',
  start:'2026-12-01', end:'2026-12-04',
 });
 assert.equal(result.code, 200);
 assert.equal(result.value.transactions.find(t => t.id === payout.id).kind, 'income');
 assert.equal(result.value.totals.incomeCents, 9000);
 assert.equal(result.value.totals.transfersInCents, 0);
 assert.equal(result.value.latestFunding, null);
 assert.ok(result.value.categoryChoices.includes('Delivery income'));
 const refreshed = ledger.applySync(h.read(), connection, update([], [
  tx('payout', -90, {personal_finance_category:{primary:'TRANSFER_IN'}}),
 ]), [account], '2026-12-04T16:00:00Z');
 assert.equal(ledger.transactionKind(refreshed.transactions[0]), 'income');
 assert.equal(refreshed.transactions[0].userCategory, 'Delivery income');
 const custom = await h.request('transaction', {
  id:payout.id, revision:h.read().revision, category:'Shipt tips', kind:'income',
  start:'2026-12-01', end:'2026-12-04',
 });
 assert.equal(custom.code, 200);
 assert.deepEqual(custom.value.incomeCategories, [{name:'Shipt tips',amountCents:9000}]);
 const rejected = await h.request('transaction', {
  id:initial.transactions[1].id, revision:h.read().revision, category:'Delivery income', kind:'income',
 });
 assert.equal(rejected.code, 400);
 assert.equal(ledger.transactionKind(h.read().transactions[1]), 'expense');
 // Explicit refunds override the provider's income inference.
 assert.equal(ledger.transactionKind({amountCents:-10,providerCategory:'INCOME',userKind:'credit'}), 'credit');
});

test('income classification follows a pending deposit into its posted replacement', () => {
 let data = ledger.applySync(fixture(), connection, update([tx('pending', -80, {pending:true})]), [account], '2026-12-04T15:00:00Z');
 data.transactions[0].userCategory = 'Delivery income';
 data.transactions[0].userKind = 'income';
 data = ledger.applySync(data, connection, update([tx('posted', -80, {pending_transaction_id:'pending'})]), [account], '2026-12-04T16:00:00Z');
 const overview = ledger.present(data, {configured:true,environment:'sandbox'}, {start:'2026-12-01',end:'2026-12-04',filter:'income'});
 assert.equal(overview.transactions.length, 1);
 assert.equal(overview.transactions[0].category, 'Delivery income');
 assert.equal(overview.totals.incomeCents, 8000);
 assert.equal(overview.totals.creditsCents, 0);
});

test('Spending resets on the posted transfer day and archives older purchases in bounded ranges',()=>{
 const deposit={personal_finance_category:{primary:'TRANSFER_IN'}};
 const rows=[
  tx('old',10,{date:'2026-10-01'}),
  tx('previous',-2000,{...deposit,date:'2026-11-27'}),
  tx('before',40,{date:'2026-12-10'}),
  tx('new',-2000,{...deposit,date:'2026-12-11'}),
  tx('second',-25,{...deposit,date:'2026-12-11'}),
  tx('same-day',15,{date:'2026-12-11'}),
  tx('pending',-50,{...deposit,date:'2026-12-12',pending:true})
 ];
 const data=ledger.applySync(fixture(),connection,update(rows),[account],'2026-12-12T15:00:00Z');
 const config={configured:true,environment:'sandbox'};
 const cycle=date=>ledger.present(data,config,{period:'cycle'},new Date(date+'T15:00:00Z'));
 const result=cycle('2026-12-12');
 assert.equal(result.start,'2026-12-11');
 assert.equal(result.latestFunding.count,2);
 assert.equal(result.totals.postedSpendingCents,1500);
 assert.equal(result.categories[0].amountCents,1500);
 assert.equal(result.merchants[0].amountCents,1500);
 assert.deepEqual(result.insights.daily,[{date:'2026-12-11',amountCents:1500}]);
 assert.deepEqual(result.archive[0],{start:'2026-11-27',end:'2026-12-10'});
 const older=result.archive.flatMap(range=>ledger.present(data,config,{period:'custom',...range},new Date('2026-12-12T15:00:00Z')).transactions);
 assert.equal(older.length,3);
 assert.equal(cycle('2026-12-25').start,'2026-12-12');
 assert.equal(cycle('2026-12-25').totals.postedSpendingCents,0);
});

const liveData=()=>ledger.applySync(fixture(),connection,update([tx('kept')]),[account],'2026-12-04T13:00:00Z');
const balanceRequest={connectionId:connection.id};
const liveResponse=()=>({item:{item_id:'item'},accounts:[{...account,balances:{...account.balances,available:0,current:123.45}}]});
test('live checks preserve activity and survive a subsequent cached transaction update',async()=>{
 const data=liveData(), h=harness(p=>{assert.equal(p,'/accounts/balance/get');return liveResponse();},data);
 assert.equal((await h.request('balance',balanceRequest,{role:'viewer'})).code,403);
 assert.equal((await h.request('balance',balanceRequest)).code,200);
 const saved=h.read();
 assert.deepEqual(saved.transactions,data.transactions);
 assert.equal(saved.connections[0].cursor,data.connections[0].cursor);
 assert.equal(saved.connections[0].lastSyncedAt,data.connections[0].lastSyncedAt);
 assert.equal(saved.accounts[0].availableCents,0);
 const next=ledger.applySync(saved,connection,update(),[account],'2026-12-04T15:30:00Z');
 assert.equal(next.accounts[0].currentCents,12345);
 assert.equal(next.accounts[0].retrievedAt,'2026-12-04T15:00:00.000Z');
 assert.equal((await h.request('balance',{...balanceRequest,automatic:true},{cookie:'other'})).value.changed,false);
 assert.equal((await h.request('balance',balanceRequest)).value.code,'WAIT');
 assert.equal(h.calls.length,1);
});
test('login failure preserves saved totals and update mode restores live checks without replacing the Item',async()=>{
 let first=true;
 const h=harness((p,b)=>{
  if(p==='/accounts/balance/get'){
   if(first){first=false;throw new BankError('ITEM_LOGIN_REQUIRED','Expired');}
   return liveResponse();
  }
  if(p==='/link/token/get')return {link_sessions:[{finished_at:'2026-12-04T15:00:00Z',on_success:{}}]};
  return link(p,b);
 },liveData());
 assert.equal((await h.request('balance',balanceRequest)).value.code,'ITEM_LOGIN_REQUIRED');
 assert.equal(h.read().connections[0].status,'reconnect_required');
 assert.equal(h.read().accounts[0].currentCents,100025);
 const start=await h.request('link/start',{...balanceRequest,launchMode:'external_browser'});
 assert.equal(h.calls.at(-1).b.access_token,connection.accessToken);
 assert.equal((await h.request('link/finish',{sessionId:start.value.sessionId})).value.state,'connected');
 assert.equal((await h.request('balance',{...balanceRequest,automatic:true})).value.changed,true);
 assert.equal(h.read().connections.length,1);
 assert.equal(h.read().accounts[0].balanceError,null);
});
test('manual balance is owner-only, revision checked, and cleared by a successful live check',async()=>{
 const data=liveData(),h=harness(liveResponse,data);
 const body={revision:data.revision,accountId:data.accounts[0].id,cents:-234};
 assert.equal((await h.request('manual-balance',body,{role:'viewer'})).code,403);
 assert.equal((await h.request('manual-balance',{...body,cents:1.2})).code,400);
 assert.equal((await h.request('manual-balance',body)).code,200);
 assert.equal((await h.request('manual-balance',body)).code,409);
 assert.equal(h.read().accounts[0].manualCents,-234);
 assert.equal(h.read().accounts[0].currentCents,100025);
 await h.request('balance',balanceRequest);
 assert.equal(h.read().accounts[0].manualCents,null);
});
test('unavailable product, wrong item or missing balance never promotes a cache to live',async()=>{
 for(const reply of [()=>{throw new BankError('PRODUCT_NOT_ENABLED','no');},()=>({...liveResponse(),item:{item_id:'wrong'}}),()=>({...liveResponse(),accounts:[]})]){
  const h=harness(reply,liveData());
  assert.equal((await h.request('balance',balanceRequest)).code,400);
  const row=h.read().accounts[0];
  assert.equal(row.currentCents,100025);
  assert.equal(row.verifiedAt,undefined);
  assert.ok(row.balanceError);
 }
});

function needsLogin(){
 const d=liveData();
 Object.assign(d.connections[0],{status:'reconnect_required',lastError:'Login',balanceAttemptAt:'2026-12-04T14:59:55Z'});
 d.accounts[0].balanceError='Login';
 return d;
}
test('returning to Calendar recovers an already repaired Item without another browser flow',async()=>{
 const data=needsLogin(),h=harness((p,b)=>{
  if(p==='/item/get')return {item:{item_id:'item',error:null}};
  if(p==='/accounts/balance/get')return liveResponse();
  return link(p,b);
 },data);
 const session=await h.request('link/start',{...balanceRequest,launchMode:'external_browser'});
 assert.equal((await h.request('balance',{...balanceRequest,automatic:true})).value.changed,true);
 assert.equal(h.read().accounts[0].currentCents,12345);
 assert.deepEqual(h.read().transactions,data.transactions);
 assert.equal(h.read().connections[0].cursor,data.connections[0].cursor);
 assert.equal((await h.request('link/finish',{sessionId:session.value.sessionId})).value.state,'connected');
 assert.equal((await h.request('overview')).value.pendingLinks.length,0);
});
test('failed or mismatched Item verification keeps the saved login warning',async()=>{
 for(const item of [{item_id:'item',error:{error_code:'ITEM_LOGIN_REQUIRED'}},{item_id:'other',error:null},{item_id:'item'}]){
  const data=needsLogin(),h=harness(()=>({item}),data);
  await h.request('balance',{...balanceRequest,automatic:true});
  assert.deepEqual(h.read(),data);
  assert.deepEqual(h.calls.map(x=>x.p),['/item/get']);
 }
});
test('current Hosted Link results and verified tokenless updates both repair the original connection',async()=>{
 for(const results of [{item_add_results:[{public_token:'unused'}]},{}]){
  const h=harness((p,b)=>{
   if(p==='/link/token/get')return {link_sessions:[{finished_at:'2026-12-04T15:00:00Z',results}]};
   if(p==='/item/get')return {item:{item_id:'item',error:null}};
   return link(p,b);
  },needsLogin());
  for(let i=0;i<6;i++)assert.equal((await h.request('link/start',{...balanceRequest,launchMode:'external_browser'})).code,200);
  const pending=(await h.request('overview')).value.pendingLinks;
  assert.equal(pending.length,1);
  assert.equal((await h.request('link/finish',{sessionId:pending[0].id})).value.state,'connected');
  assert.equal(h.read().connections.length,1);
  assert.equal(h.read().accounts[0].balanceError,null);
  assert.ok(!h.calls.some(x=>x.p==='/item/public_token/exchange'));
 }
});
test('a live-only login challenge with a healthy Item keeps activity available',async()=>{
 const h=harness(p=>{
  if(p==='/item/get')return {item:{item_id:'item',error:null}};
  throw new BankError('ITEM_LOGIN_REQUIRED','Challenge');
 },liveData());
 assert.equal((await h.request('balance',balanceRequest)).value.code,'LIVE_UNAVAILABLE');
 assert.equal(h.read().connections[0].status,'connected');
 assert.equal(h.read().accounts[0].currentCents,100025);
 assert.ok(h.read().accounts[0].balanceError);
});

const billsChecking={...account,account_id:'bills',mask:'6189',name:'Bills checking'};
test('reconnect requests checking account selection on the existing Item and refreshes both balances',async()=>{
 const data=needsLogin();
 const h=harness((p,b)=>{
  if(p==='/accounts/get')return {item:{item_id:'item'},accounts:[account,billsChecking]};
  if(p==='/accounts/balance/get')return {...liveResponse(),accounts:[...liveResponse().accounts,billsChecking]};
  return link(p,b);
 },data);
 const start=await h.request('link/start',{...balanceRequest,launchMode:'external_browser'});
 assert.equal(h.calls[0].b.update.account_selection_enabled,true);
 assert.equal(h.calls[0].b.access_token,connection.accessToken);
 assert.equal((await h.request('link/finish',{sessionId:start.value.sessionId})).value.state,'connected');
 assert.equal((await h.request('balance',balanceRequest)).code,200);
 assert.deepEqual(h.calls.at(-1).b.options.account_ids,['checking','bills']);
 assert.equal(h.read().selectedAccountId,data.selectedAccountId);
 assert.equal(h.read().accounts.length,2);
 assert.ok(h.read().accounts.every(a=>a.authorized && a.verifiedAt));
});
test('transaction-only challenge does not undo verified balances on a healthy shared connection',async()=>{
 const d=liveData();
 const h=harness((p,b)=>{
  if(p==='/item/get')return {item:{item_id:'item',error:null}};
  if(p==='/transactions/sync')throw new BankError('ITEM_LOGIN_REQUIRED','Challenge');
  if(p==='/accounts/balance/get')return liveResponse();
  return link(p,b);
 },d);
 await h.request('balance',balanceRequest);
 assert.equal((await h.request('sync',balanceRequest)).value.code,'ACTIVITY_UNAVAILABLE');
 assert.equal(h.read().connections[0].status,'refresh_failed');
 assert.equal(h.read().accounts[0].currentCents,12345);
});
test('one verified shared bills account wins over a stale duplicate without merging history or hiding other banks',async()=>{
 let d=ledger.applySync(liveData(),connection,update(),[account,billsChecking],'2026-12-04T13:00:00Z');
 const other={...connection,id:'other',itemId:'second'};
 d.connections.push(other);
 d=ledger.applySync(d,other,update(),[{...billsChecking,account_id:'old'}],'2026-12-04T12:00:00Z');
 d.connections[1].status='reconnect_required';
 d.accounts.find(a=>a.providerId==='bills').verifiedAt='2026-12-04T14:00:00Z';
 const h=harness(link,d);
 const matches=async h=>(await h.request('overview')).value.accounts.filter(a=>a.mask==='6189'&&a.authorized).map(a=>a.providerId);
 assert.deepEqual(await matches(h),['bills']);
 assert.deepEqual(h.read(),d);
 d.accounts.find(a=>a.providerId==='old').institution='Unrelated bank';
 assert.equal((await matches(harness(link,d))).length,2);
});

function splitTD(){
 const old={...connection,institution:'TD Bank'};
 const second={...old,id:'second',itemId:'new-item',accessToken:'second-token',cursor:'second-cursor'};
 const spending={...account,mask:'3829'};
 const d=ledger.applySync({...ledger.empty(),connections:[old,second]},old,update([tx('original')]),[spending],'2026-12-04T12:00:00Z');
 d.connections[0].status='reconnect_required';
 const data=ledger.applySync(d,second,update(),[billsChecking],'2026-12-04T12:00:00Z');
 return {data,shared:[{...spending,account_id:'new-spending'},billsChecking]};
}
test('bills-side live response repairs both views and login sync while preserving old history',async()=>{
 const {data,shared}=splitTD();
 const h=harness((p,b)=>{
  assert.equal(b.access_token,'second-token');
  if(p==='/accounts/balance/get')assert.equal(b.options,undefined);
  if(p==='/transactions/sync')return {added:[tx('fresh',8,{account_id:'new-spending'})],modified:[],removed:[],has_more:false,next_cursor:'updated'};
  return {item:{item_id:'new-item'},accounts:shared};
 },data);
 assert.equal((await h.request('balance',{connectionId:'second'})).code,200);
 const overview=(await h.request('overview')).value;
 assert.equal(overview.sharedChecking,true);
 assert.equal(overview.selectedAccountId,ledger.accountKey('sandbox','new-spending'));
 assert.deepEqual(overview.accounts.filter(a=>a.authorized).map(a=>a.mask).sort(),['3829','6189']);
 assert.deepEqual(h.read().transactions,data.transactions);
 assert.equal(h.read().connections[1].cursor,data.connections[1].cursor);
 assert.equal((await h.request('sync-on-login',{})).value.changed,true);
 assert.equal((await h.request('overview')).value.transactions.length,1);
 assert.equal(h.read().transactions.length,2);
 assert.equal(h.read().connections[0].cursor,data.connections[0].cursor);
});
test('one-account and ambiguous responses do not prove shared access',async()=>{
 for(const count of [0,2]){
  const {data,shared}=splitTD();
  const h=harness(()=>({item:{item_id:'new-item'},accounts:[billsChecking,...Array(count).fill(shared[0])]}),data);
  await h.request('balance',{connectionId:'second'});
  const o=(await h.request('overview')).value;
  assert.equal(o.selectedAccountId,data.selectedAccountId);
  assert.equal(o.sharedChecking,undefined);
  assert.match(o.connections[1].lastError,/not confirmed together/);
  assert.equal(o.connections[0].status,'reconnect_required');
 }
});
test('a different institution or an active spending selection is not replaced',async()=>{
 for(const mode of ['other','healthy']){
  const {data,shared}=splitTD();
  if(mode==='other')data.connections[0].institution='Different bank';
  else data.connections[0].status='connected';
  const h=harness(()=>({item:{item_id:'new-item'},accounts:shared}),data);
  await h.request('balance',{connectionId:'second'});
  assert.equal((await h.request('overview')).value.selectedAccountId,data.selectedAccountId);
 }
});

test('Today shows only posted activity for both accounts, sorted by absolute amount, with no bank requests',async()=>{
 const rows=[tx('small',49.99),tx('exact',50),tx('pending',500,{pending:true}),tx('older',400,{date:'2026-12-03'}),
  tx('income',-2000,{account_id:'bills'}),tx('funding',-1400,{personal_finance_category:{primary:'TRANSFER_IN'}}),
  tx('charge',100,{account_id:'bills'}),tx('unrelated',750,{account_id:'extra'})];
 const d=ledger.applySync(fixture(),connection,update(rows),[account,billsChecking,{...account,account_id:'extra'}],'2026-12-04T14:00:00Z');
 d.selectedAccountId=d.accounts[0].id;
 d.accounts[0].verifiedAt='2026-12-04T14:50:00Z';
 const h=harness(link,d);
 assert.equal((await h.request('today',null,{role:'viewer'})).code,403);
 const result=(await h.request('today')).value;
 assert.deepEqual(result.posted.map(t=>[t.role,t.amountCents]),[['Bills',-200000],['Spending',-140000],['Bills',10000],['Spending',5000]]);
 assert.equal(result.spending.fundedCents,140000);
 assert.equal(result.spending.eligible,true);
 assert.equal(JSON.stringify(result).includes(connection.accessToken),false);
 assert.equal(h.calls.length,0);
 assert.deepEqual(h.read(),d);
});
test('Today withholds pace on stale balances, stale sync or bank errors and uses Eastern posting date',async()=>{
 const d=liveData();
 const fetch=async()=> (await harness(link,d).request('today')).value;
 d.accounts[0].verifiedAt='2026-12-04T14:50:00Z';
 assert.equal((await fetch()).spending.eligible,false);
 d.connections[0].lastSyncedAt='2026-12-04T14:58:00Z';
 assert.equal((await fetch()).spending.eligible,true);
 d.accounts[0].verifiedAt='2026-12-04T12:00:00Z';
 assert.equal((await fetch()).spending.eligible,false);
 d.accounts[0].verifiedAt='2026-12-04T14:50:00Z';
 d.connections[0].status='reconnect_required';
 assert.equal((await fetch()).spending.eligible,false);
 const late=harness(link,d,{now:()=>new Date('2026-12-05T04:59:00Z')});
 assert.equal((await late.request('today')).value.today,'2026-12-04');
});
test('Today omits ambiguous bills matches and never counts the bills account twice',async()=>{
 const d=ledger.applySync(fixture(),connection,update([tx('bill',300,{account_id:'bills'})]),[billsChecking],'2026-12-04T14:00:00Z');
 const v=(await harness(link,d).request('today')).value;
 assert.equal(v.spending,null);
 assert.equal(v.posted.length,1);
 d.accounts.push({...d.accounts[0],id:'ambiguous'});
 assert.deepEqual((await harness(link,d).request('today')).value.posted,[]);
});
test('Today syncs a separate bills connection but respects a shared connection cooldown',async()=>{
 const {data}=splitTD();
 const h=harness((p,b)=>{
  assert.equal(b.access_token,'second-token');
  if(p==='/transactions/refresh')return {request_id:'refresh'};
  if(p==='/accounts/get')return {item:{item_id:'new-item'},accounts:[billsChecking]};
  if(p==='/transactions/sync')return {added:[tx('paid',50,{account_id:'bills'})],modified:[],removed:[],has_more:false,next_cursor:'updated'};
  throw Error('Unexpected endpoint');
 },data);
 assert.equal((await h.request('sync-on-login',{role:'bills'})).value.changed,true);
 assert.equal((await h.request('today')).value.posted[0].amountCents,5000);
 const shared=ledger.applySync(liveData(),connection,update(),[account,billsChecking],'2026-12-04T14:59:59Z');
 const s=harness(link,shared);
 assert.equal((await s.request('sync-on-login',{role:'bills',manual:true})).value.changed,false);
 assert.equal(s.calls.length,0);
});

test('Loan Payments offsets a later transfer without changing funding day, gross purchases or transfer history',async()=>{
 const transfer={personal_finance_category:{primary:'TRANSFER_IN'}};
 const d=ledger.applySync(fixture(),connection,update([
  tx('fund',-2000,{...transfer,date:'2026-12-01'}),
  tx('loan',502.37,{date:'2026-12-02',personal_finance_category:{primary:'LOAN_PAYMENTS'}}),
  tx('repay',-500,transfer),tx('pending',-1.25,{pending:true,personal_finance_category:{primary:'LOAN_PAYMENTS'}})
 ]),[account],'2026-12-04T15:00:00Z');
 const h=harness(link,d),r=d.transactions.find(t=>t.providerId==='repay');
 const result=await h.request('transaction',{revision:d.revision,id:r.id,kind:'transfer',category:'Loan Payments',period:'cycle'});
 assert.equal(result.code,200);
 const v=result.value;
 assert.equal(v.start,'2026-12-01');
 assert.equal(v.latestFunding.totalCents,200000);
 assert.equal(v.totals.transfersInCents,250000);
 assert.equal(v.totals.postedSpendingCents,50237);
 assert.equal(v.netCategories.length,1);
 assert.deepEqual(v.netCategories[0],{name:'Loan Payments',outflowCents:50237,inflowCents:50000,amountCents:237});
 const drill=ledger.present(h.read(),{environment:'sandbox'},{filter:'posted',category:'loan  PAYMENTS',start:v.start,end:v.end});
 assert.equal(drill.matchingTransactionCount,2);
 assert.deepEqual(drill.transactions.map(t=>t.kind),['transfer','expense']);
 assert.equal(drill.transactions.reduce((n,t)=>n+t.amountCents,0),237);
 assert.equal((await h.request('today')).value.spending.fundedCents,200000);
});
test('category totals include posted purchases, transfer debits, refunds and income, including full and excess offsets',()=>{
 const d=ledger.applySync(fixture(),connection,update([
  tx('buy',20),tx('out',10,{personal_finance_category:{primary:'TRANSFER_OUT'}}),
  tx('refund',-20),tx('income',-10,{personal_finance_category:{primary:'INCOME'}}),
  tx('excluded',-9,{date:'2026-11-29'}),tx('inactive',100),tx('other',123,{account_id:'bills'})
 ]),[account,billsChecking],'2026-12-04T15:00:00Z');
 d.selectedAccountId=d.accounts[0].id;
 for(const t of d.transactions){t.userCategory='Shared';if(t.providerId==='inactive')t.active=false;}
 const view=()=>ledger.present(d,{environment:'sandbox'},{start:'2026-12-01',end:'2026-12-04'});
 assert.deepEqual(view().netCategories,[{name:'Shared',amountCents:0,outflowCents:3000,inflowCents:3000}]);
 d.transactions.find(t=>t.providerId==='refund').amountCents=-2201;
 assert.equal(view().netCategories[0].amountCents,-201);
 assert.equal(view().totals.incomeCents,1000);
});
test('same-day reimbursement stays outside funding and offsets even beyond the activity page limit',()=>{
 const transfer={personal_finance_category:{primary:'TRANSFER_IN'}};
 const d=ledger.applySync(fixture(),connection,update([
  ...Array.from({length:501},(_,i)=>tx('loan'+i,1)),tx('payback',-500,transfer),tx('fund',-2000,transfer)
 ]),[account],'2026-12-04T15:00:00Z');
 for(const t of d.transactions)if(t.providerId!=='fund')t.userCategory='Loan payments';
 const v=ledger.present(d,{environment:'sandbox'},{period:'cycle',filter:'posted',category:'Loan Payments'},new Date('2026-12-04T15:00:00Z'));
 assert.equal(v.latestFunding.totalCents,200000);
 assert.equal(v.netCategories[0].amountCents,100);
 assert.equal(v.matchingTransactionCount,502);
 assert.equal(v.transactions.length,500);
});

function deliveryFixture(){
 const spending={...account,mask:'3829'};
 const rows=[
  tx('uber',-12.34,{merchant_name:'Uber payout',date:'2026-11-28'}),
  tx('large',-173.45,{account_id:'bills',merchant_name:'Roadie deposit',date:'2026-11-29'}),
  tx('tiny',-0.01),tx('credit',-50),tx('debit',20),tx('pending',-24,{pending:true}),
  tx('excludedAccount',-20,{account_id:'unrelated'}),tx('void',-140)
 ];
 const data=ledger.applySync(fixture(),connection,update(rows),[spending,billsChecking,{...account,account_id:'unrelated',mask:'1111'}],'2026-12-04T12:00:00Z');
 data.transactions.find(t=>t.providerId==='void').active=false;
 return data;
}
test('delivery report backfills both accounts without a dollar cutoff or automatic income guesses',async()=>{
 const d=deliveryFixture(), h=harness(link,d);
 assert.equal((await h.request('delivery',null,{role:'viewer'})).code,403);
 assert.equal((await h.request('delivery',{},{role:'viewer'})).code,403);
 const r=(await h.request('delivery')).value;
 assert.deepEqual(r.deposits.map(t=>t.cents).sort((a,b)=>a-b),[1,1234,2400,5000,17345]);
 assert.equal(r.deposits.find(t=>t.hint==='Roadie').mask,'6189');
 assert.equal(r.deposits.find(t=>t.hint==='Uber').mask,'3829');
 assert.ok(r.deposits.filter(t=>t.hint).every(t=>t.state==='review'));
 assert.ok(r.deposits.filter(t=>!t.hint).every(t=>t.skipReason==='Before delivery work began'));
 assert.deepEqual(r.totals,[]);
 assert.equal(JSON.stringify(r).includes(connection.accessToken),false);
 assert.equal(h.calls.length,0);
 assert.deepEqual(h.read(),d);
});
test('delivery classification is editable, checks revision, and totals by Sunday week, month and platform',async()=>{
 const h=harness(link,deliveryFixture());
 let report=(await h.request('delivery')).value;
 const id=hint=>report.deposits.find(t=>t.hint===hint).id;
 const post=async(hint,choice)=>{const r=await h.request('delivery',{id:id(hint),choice,revision:report.revision});assert.equal(r.code,200);report=r.value;};
 const group=key=>report.totals.find(t=>t.key===key);
 const old=report.revision;
 await post('Uber','Uber');
 assert.equal((await h.request('delivery',{id:id('Uber'),choice:'Spark',revision:old})).code,409);
 await post('Roadie','Roadie');
 assert.equal(group('2026-11-22').cents,1234);
 assert.equal(group('2026-11-29').cents,17345);
 assert.equal(group('2026-11').cents,18579);
 assert.deepEqual(group('all').byPlatform,{Uber:1234,Roadie:17345});
 await post('Uber','Spark');
 assert.equal(group('all').count,2);
 assert.equal(group('all').byPlatform.Spark,1234);
 await post('Uber','excluded');
 assert.equal(group('all').cents,17345);
 assert.equal(h.read().transactions.find(t=>t.providerId==='uber').userCategory,null);
 await post('Uber','review');
 assert.equal(report.deposits.find(t=>t.hint==='Uber').state,'review');
 for(const [key,choice] of [['debit','Uber'],['excludedAccount','Shipt'],['tiny','Unknown']]){
  const row=h.read().transactions.find(t=>t.providerId===key);
  assert.equal((await h.request('delivery',{id:row.id,choice,revision:report.revision})).code,400);
 }
});
test('delivery follows Plaid edits, repeated imports, and removals and preserves existing manual categories',async()=>{
 const d=deliveryFixture();
 const t=d.transactions.find(t=>t.providerId==='uber');
 t.userKind='income';t.userCategory='Delivery income';
 const h=harness(link,d);
 assert.equal((await h.request('delivery')).value.totals.find(g=>g.key==='all').byPlatform.Unassigned,1234);
 await h.request('delivery',{id:t.id,choice:'Uber',revision:d.revision});
 const accounts=[{...account,mask:'3829'},billsChecking];
 let next=h.read();
 for(let i=0;i<2;i++)next=ledger.applySync(next,connection,update([],[tx('uber',-16)]),accounts,'2026-12-04T13:00:00Z');
 const result=(await harness(link,next).request('delivery')).value;
 assert.deepEqual(result.totals.find(g=>g.key==='all').byPlatform,{Uber:1600});
 next=ledger.applySync(next,connection,update([],[],[{transaction_id:'uber'}]),accounts,'2026-12-04T13:01:00Z');
 assert.deepEqual((await harness(link,next).request('delivery')).value.totals,[]);
});
test('delivery review handles a pending replacement, restores a transfer on undo and stays excluded after sync',async()=>{
 const accounts=[{...account,mask:'3829'},billsChecking];
 const posted=tx('paid',-24,{pending_transaction_id:'pending',personal_finance_category:{primary:'TRANSFER_IN'}});
 const d=ledger.applySync(deliveryFixture(),connection,update([posted],[],[{transaction_id:'pending'}]),accounts,'2026-12-04T13:00:00Z');
 const t=d.transactions.find(t=>t.providerId==='paid');
 t.userKind='transfer';t.userCategory='Loan Payments';
 const h=harness(link,d);
 const set=choice=>h.request('delivery',{id:t.id,choice,revision:h.read().revision});
 assert.equal((await set('Shipt')).value.totals.find(x=>x.key==='all').cents,2400);
 assert.equal((await set('excluded')).value.totals.length,0);
 const next=ledger.applySync(h.read(),connection,update([],[posted]),accounts,'2026-12-04T14:00:00Z');
 const previous=next.transactions.find(row=>row.id===t.id);
 assert.equal(previous.userCategory,'Loan Payments');
 assert.equal(previous.userKind,'transfer');
 const report=(await harness(link,next).request('delivery')).value;
 assert.equal(report.deposits.filter(row=>row.cents===2400).length,1);
 assert.equal(report.deposits.find(row=>row.id===t.id).state,'excluded');
});
test('monthly delivery goals track confirmed deposits from both accounts without forecasting or moving money',async()=>{
 const d=deliveryFixture(),h=harness(link,d);
 const set=(month,targetCents,previousCents=null)=>h.request('delivery-goal',{month,targetCents,previousCents});
 const nov='2026-11',dec='2026-12';
 const before=await set(nov,18000);
 assert.deepEqual(before.value.goals,[{month:nov,targetCents:18000,earnedCents:0,remainingCents:18000,surplusCents:0}]);
 assert.deepEqual(h.read().transactions,d.transactions);
 await set(dec,40000);
 const classify=async(hint,choice)=>{
  const id=before.value.deposits.find(t=>t.hint===hint).id;
  return (await h.request('delivery',{id,choice,revision:h.read().revision})).value.goals;
 };
 const progress=await classify('Uber','Uber');
 assert.equal(progress.find(g=>g.month===nov).remainingCents,16766);
 const met=await classify('Roadie','Roadie');
 assert.deepEqual(met.find(g=>g.month===nov),{month:nov,targetCents:18000,earnedCents:18579,remainingCents:0,surplusCents:579});
 assert.equal(met.find(g=>g.month===dec).earnedCents,0);
 const edited=await set(nov,18579,18000);
 assert.equal(edited.value.goals[0].remainingCents,0);
 assert.equal(edited.value.goals[0].surplusCents,0);
 const reduced=await classify('Roadie','excluded');
 assert.equal(reduced[0].remainingCents,17345);
 const removed=await set(nov,null,18579);
 assert.deepEqual(removed.value.goals.map(g=>g.month),[dec]);
 assert.equal(removed.value.totals.find(t=>t.key===nov).cents,1234);
 assert.equal(h.calls.length,0);
});
test('goal changes reject invalid values, unauthorized writes and outdated edits from another device',async()=>{
 const h=harness(link,deliveryFixture());
 const body={month:'2026-12',targetCents:50000,previousCents:null};
 assert.equal((await h.request('delivery-goal',body,{role:'viewer'})).code,403);
 for(const targetCents of [0,-100,2.1,'5000',10000000000,undefined]){
  assert.equal((await h.request('delivery-goal',{...body,targetCents})).code,400);
 }
 for(const month of ['2026-00','2026-13','2026-12-04','__proto__']){
  assert.equal((await h.request('delivery-goal',{...body,month})).code,400);
 }
 assert.equal((await h.request('delivery-goal',body)).code,200);
 assert.equal((await h.request('delivery-goal',{...body,targetCents:70000})).code,409);
 const next=ledger.applySync(h.read(),connection,update(),[{...account,mask:'3829'},billsChecking],'2026-12-04T14:00:00Z');
 assert.equal((await harness(link,next).request('delivery')).value.goals[0].targetCents,50000);
});

function deliveryReviewFixture(){
 const rows=[
  tx('pay',-4419.43,{merchant_name:'UNILEVER UNITED PAYROLL'}),
  tx('salary',-738.65,{account_id:'bills',personal_finance_category:{primary:'INCOME',detailed:'INCOME_WAGES'}}),
  tx('big',-2000,{merchant_name:'ACH DIRECT DEPOSIT'}),
  tx('small',-25,{merchant_name:'TD Online Transfer From Checking 6189'}),
  tx('move',-90,{personal_finance_category:{primary:'TRANSFER_IN'}}),
  tx('refund',-15,{merchant_name:'Uber refund'}),
  tx('payout',-88.52,{account_id:'bills',merchant_name:'Roadie instant payout',personal_finance_category:{primary:'TRANSFER_IN'}}),
  tx('bonus',-2600,{merchant_name:'SHIPT DIRECT DEPOSIT'}),
  tx('manual',-4500,{merchant_name:'Payroll'}),
  tx('dismissed',-30,{merchant_name:'Uber'}),
  tx('other',-19,{merchant_name:'Card payment received'})
 ];
 const d=ledger.applySync(fixture(),connection,update(rows),[{...account,mask:'3829'},billsChecking],'2026-12-04T12:00:00Z');
 Object.assign(d.transactions.find(t=>t.providerId==='manual'),{userKind:'income',userCategory:'Delivery income',deliveryPlatform:'Spark'});
 d.transactions.find(t=>t.providerId==='dismissed').deliveryIgnored=true;
 return d;
}
test('delivery skips payroll, large unidentified credits, transfers and refunds without changing manual work',async()=>{
 const d=deliveryReviewFixture(),h=harness(link,d,{env:{...env,DELIVERY_REVIEW_START:''}});
 const r=(await h.request('delivery')).value;
 const row=id=>r.deposits.find(t=>t.id.endsWith(':'+id));
 for(const id of ['pay','salary','big','small','move','refund']){
  assert.equal(row(id).state,'excluded',id);
  assert.ok(row(id).skipReason);
 }
 assert.equal(row('dismissed').state,'excluded');
 assert.equal(row('dismissed').skipReason,null);
 assert.equal(row('manual').state,'confirmed');
 assert.equal(row('payout').state,'review');
 assert.equal(row('bonus').state,'review');
 assert.equal(row('other').state,'review');
 assert.equal(r.totals.find(t=>t.key==='all').cents,450000);
 assert.equal(r.totals.find(t=>t.key==='2026-12').cents,450000);
 assert.deepEqual(h.read(),d);
});
test('filtered deposits can be restored or tagged and re-filtered without losing the original bank classification',async()=>{
 const d=deliveryReviewFixture(),h=harness(link,d);
 const id=d.transactions.find(t=>t.providerId==='move').id;
 const update=async choice=>(await h.request('delivery',{id,choice,revision:h.read().revision})).value.deposits.find(t=>t.id===id);
 assert.equal((await update('review')).state,'review');
 assert.equal((await update('Uber')).state,'confirmed');
 assert.equal((await update('excluded')).state,'excluded');
 assert.equal(ledger.transactionKind(h.read().transactions.find(t=>t.id===id)),'transfer');
});
test('delivery review keeps small unknowns from the first delivery date and earlier named payouts',async()=>{
 const d=deliveryReviewFixture();
 d.transactions.find(t=>t.providerId==='other').date='2026-12-05';
 const h=harness(link,d,{now:()=>new Date('2026-12-16T17:00:00Z')});
 const report=(await h.request('delivery')).value;
 const row=id=>report.deposits.find(t=>t.id.endsWith(':'+id));
 assert.equal(row('other').state,'review');
 assert.equal(row('bonus').state,'review');
 assert.equal(row('manual').state,'confirmed');
 assert.equal(row('big').state,'excluded');
});

test('pending delivery payouts on both accounts count once, then follow the final amount and date',async()=>{
 const accounts=[{...account,mask:'3829'},billsChecking];
 const sync=(data,changes)=>ledger.applySync(data,connection,changes,accounts,'2026-12-04T14:00:00Z');
 const first=tx('temp',-22.88,{pending:true,merchant_name:'Spark',date:'2026-11-30'});
 const second=tx('other',-89,{pending:true,merchant_name:'Roadie',account_id:'bills'});
 const d=sync(fixture(),update([first,second,tx('pay',-4000,{pending:true,merchant_name:'Payroll'})]));
 d.deliveryGoals={'2026-12':10000};
 const h=harness(link,d);
 const deposits=(await h.request('delivery')).value.deposits;
 assert.equal(deposits.filter(row=>row.pending && row.state==='review').length,2);
 assert.equal(deposits.find(row=>row.cents===400000).state,'excluded');
 const set=async hint=>(await h.request('delivery',{id:deposits.find(t=>t.hint===hint).id,choice:hint,revision:h.read().revision})).value;
 await set('Spark');
 const report=await set('Roadie');
 const total=r=>r.totals.find(t=>t.key==='all');
 assert.equal(total(report).pendingCents,11188);
 assert.equal(report.goals[0].earnedCents,8900);
 const posted=tx('final',-23.01,{pending_transaction_id:'temp'});
 let next=sync(h.read(),update([posted],[],[{transaction_id:'temp'},{transaction_id:'other'}]));
 next=sync(next,update([], [posted]));
 next=sync(next,update([], [first]));
 const after=(await harness(link,next).request('delivery')).value;
 assert.equal(total(after).count,1);
 assert.equal(total(after).pendingCents,0);
 assert.equal(total(after).byPlatform.Spark,2301);
 assert.equal(after.goals[0].earnedCents,2301);
 assert.equal(after.deposits.find(t=>t.platform==='Spark').pending,false);
 assert.equal(after.deposits.some(t=>t.id.endsWith(':temp')),false);
 assert.equal(after.totals.some(t=>t.key==='2026-11'),false);
});
test('a pending delivery choice survives posting and later edits take priority',async()=>{
 const accounts=[{...account,mask:'3829'},billsChecking];
 const initial=deliveryFixture();
 const pending=initial.transactions.find(t=>t.pending);
 pending.userKind='transfer';pending.userCategory='Loan payments';
 const h=harness(link,initial);
 await h.request('delivery',{id:pending.id,choice:'Uber',revision:initial.revision});
 const posted=tx('settled',-24,{pending_transaction_id:'pending'});
 const sync=data=>ledger.applySync(data,connection,update([posted]),accounts,'2026-12-04T14:00:00Z');
 const saved=sync(h.read());
 const id=saved.transactions.find(t=>t.providerId==='settled').id;
 const next=harness(link,saved);
 await next.request('delivery',{id,choice:'excluded',revision:saved.revision});
 const result=sync(next.read()).transactions.find(t=>t.id===id);
 assert.equal(result.deliveryIgnored,true);
 assert.equal(result.userCategory,'Loan payments');
 assert.equal(result.deliveryPlatform,undefined);
});

test('hide a single Upstart payment from Where it went without reclassifying a bundled transfer',async()=>{
 const fund=tx('fund',-2500,{date:'2026-12-01',personal_finance_category:{primary:'TRANSFER_IN'}});
 const loan=tx('upstart',502.37,{merchant_name:'Upstart',personal_finance_category:{primary:'LOAN_PAYMENTS'}});
 const d=ledger.applySync(fixture(),connection,update([fund,loan]),[account],'2026-12-04T15:00:00Z');
 const id=d.transactions.find(t=>t.providerId==='upstart').id;
 const h=harness(link,d);
 const fields={id,revision:d.revision,period:'cycle',hiddenFromCategories:true};
 assert.equal((await h.request('transaction',fields,{role:'viewer'})).code,403);
 assert.equal((await h.request('transaction',{...fields,hiddenFromCategories:'yes'})).code,400);
 const result=await h.request('transaction',fields);
 assert.equal(result.code,200);
 const v=result.value;
 assert.equal(v.hiddenCategoryCount,1);
 assert.deepEqual(v.netCategories,[]);
 assert.equal(v.totals.postedSpendingCents,50237);
 assert.equal(v.latestFunding.totalCents,250000);
 assert.equal(v.transactions.length,2);
 assert.equal(v.transactions.find(t=>t.id===id).categoryIsManual,false);
 assert.equal(h.read().transactions.find(t=>t.id===id).userKind,undefined);
 assert.equal((await h.request('transaction',fields)).code,409);
 const next=ledger.applySync(h.read(),connection,update([tx('another',40,{personal_finance_category:loan.personal_finance_category})],[loan]),[account],'2026-12-04T16:00:00Z');
 const view=query=>ledger.present(next,{environment:'sandbox'},{period:'custom',start:v.start,end:v.end,...query});
 assert.deepEqual(view({filter:'hidden'}).transactions.map(t=>t.id),[id]);
 assert.equal(view({filter:'posted',category:'Loan Payments'}).matchingTransactionCount,1);
 assert.equal(view({}).netCategories[0].amountCents,4000);
 const restored=await harness(link,next).request('transaction',{...fields,hiddenFromCategories:false,revision:next.revision});
 assert.equal(restored.value.netCategories[0].amountCents,54237);
 assert.equal(restored.value.hiddenCategoryCount,0);
});

test('category paths follow renames and moves while transaction keys and totals stay stable',async()=>{
 const d=ledger.applySync(fixture(),connection,update([
  tx('meal',12,{personal_finance_category:{primary:'FOOD_AND_DRINK',detailed:'FOOD_AND_DRINK_FAST_FOOD'}}),
  tx('market',40)
 ]),[account],'2026-12-04T15:00:00Z');
 const h=harness(link,d);
 await h.request('transaction',{id:d.transactions.find(t=>t.providerId==='market').id,revision:d.revision,kind:'expense',category:'Groceries'});
 const prior=(await h.request('overview')).value;
 const edit=body=>h.request('category',{revision:h.read().revision,...body});
 assert.equal(prior.transactions.find(t=>t.category==='Groceries').categoryLabel,'Shopping › Groceries');
 assert.equal(prior.transactions.find(t=>t.category==='Fast Food').categoryLabel,'Dining › Fast Food');
 assert.equal((await edit({key:'Shopping',name:'Stores'})).code,200);
 assert.equal((await edit({key:'Groceries',name:'Market',parent:'Shopping'})).code,200);
 const after=(await h.request('overview')).value;
 assert.equal(after.transactions.find(t=>t.category==='Groceries').categoryLabel,'Stores › Market');
 assert.deepEqual(after.totals,prior.totals);
 assert.deepEqual(after.netCategories,prior.netCategories);
 assert.equal((await edit({name:'Food'})).code,200);
 assert.equal((await edit({key:'Groceries',name:'Market',parent:'Food'})).code,200);
 assert.equal((await edit({name:'Misc',parent:'Food'})).code,200);
 assert.equal((await edit({name:' misc ',parent:'Food'})).code,400);
 assert.equal((await edit({key:'Food',name:'Food',parent:'Dining'})).code,400);
 assert.equal((await edit({name:'Third level',parent:'Groceries'})).code,400);
 assert.equal((await edit({name:'  '})).code,400);
 assert.equal((await edit({name:'Stale',revision:d.revision})).code,409);
 assert.equal((await h.request('category',{name:'No',revision:h.read().revision},{role:'viewer'})).code,403);
 assert.equal((await h.request('overview')).value.transactions.find(t=>t.category==='Groceries').categoryLabel,'Food › Market');
});

test('remove Coffee into Dining › Coffee, including future imports and subsequent merges',async()=>{
 const coffee=id=>tx(id,4,{personal_finance_category:{primary:'FOOD_AND_DRINK',detailed:'FOOD_AND_DRINK_COFFEE'}});
 const d=ledger.applySync(fixture(),connection,update([coffee('auto'),tx('manual',6),tx('child',2)]),[account],'2026-12-04T15:00:00Z');
 const h=harness(link,d);
 const post=(route,body)=>h.request(route,{revision:h.read().revision,...body});
 const created=await post('category',{name:'Coffee',parent:'Dining'});
 const destination=created.value.categoryTree.find(i=>i.label==='Dining › Coffee').key;
 for(const [id,category] of [['manual','Coffee'],['child',destination]]){
  await post('transaction',{id:d.transactions.find(t=>t.providerId===id).id,category,kind:'expense'});
 }
 const before=h.read();
 for(const [key,target] of [['Coffee','Coffee'],['Dining','Shopping'],['Coffee','Missing'],['Income','Coffee'],['Coffee','Delivery income'],['Uncategorized','Coffee']]){
  assert.equal((await post('category/remove',{key,destination:target})).code,400);
 }
 assert.equal((await post('category/remove',{key:'Coffee',destination,revision:0})).code,409);
 assert.deepEqual(h.read(),before);
 const result=await post('category/remove',{key:'Coffee',destination});
 assert.equal(result.code,200);
 assert.deepEqual(h.read().transactions,before.transactions);
 const overview=(await h.request('overview')).value;
 assert.deepEqual(overview.categoryTree.filter(i=>i.name==='Coffee').map(i=>i.label),['Dining › Coffee']);
 assert.equal(overview.netCategories.length,1);
 assert.equal(overview.netCategories[0].amountCents,1200);
 assert.ok(overview.transactions.every(t=>t.categoryKey===destination&&t.category==='Dining › Coffee'&&t.categoryLabel===t.category));
 const synced=ledger.applySync(h.read(),connection,update([coffee('new')]),[account],'2026-12-04T16:00:00Z');
 const v=ledger.present(synced,configuration(env),{category:destination},new Date('2026-12-04T16:00:00Z'));
 assert.equal(v.transactions.length,4);
 assert.equal(v.netCategories[0].amountCents,1600);
 assert.equal((await post('category/remove',{key:destination,destination:'Uncategorized'})).code,200);
 const removed=(await h.request('overview')).value;
 assert.ok(removed.transactions.every(t=>t.category==='Uncategorized'&&t.needsReview));
 const again=await post('category',{name:'Coffee'});
 assert.notEqual(again.value.categoryTree.find(i=>i.name==='Coffee').key,'Coffee');
});

function merchantHistory(labels,merchant='Corner Cafe'){
 const data=ledger.applySync(fixture(),connection,update(labels.map((label,i)=>tx('past'+i,5.25,{merchant_name:merchant}))),[account],'2026-12-04T12:00:00Z');
 data.transactions.forEach((t,i)=>{t.userCategory=labels[i];});
 return data;
}
function newPurchases(data,...rows){
 return ledger.applySync(data,connection,update(rows),[account],'2026-12-04T13:00:00Z');
}
function merchantView(data){
 return ledger.present(data,configuration(env),{},new Date('2026-12-04T15:00:00Z'));
}
test('learned purchases use posted corrections only and never reinforce themselves',()=>{
 const data=merchantHistory(['Coffee','Coffee','Coffee',null,'Gifts','Dining','Kids','Travel']);
 data.transactions[4].pending=true;
 data.transactions[5].hiddenFromCategories=true;
 data.transactions[6].userKind='transfer';
 data.transactions[7].active=false;
 const next=newPurchases(data,tx('fresh',7,{merchant_name:' CORNER   cafe '}),tx('refund',-4,{merchant_name:'Corner Cafe'}),tx('other',7,{merchant_name:'Corner Cafe Express'}));
 const v=merchantView(next);
 assert.equal(v.merchantRules[0].count,3);
 const get=id=>v.transactions.find(t=>t.id.endsWith(':'+id));
 assert.equal(get('fresh').category,'Coffee');
 assert.equal(get('fresh').categorySource,'learned');
 assert.equal(get('fresh').categoryIsManual,false);
 for(const id of ['past3','refund','other'])assert.equal(get(id).category,'Food & drink');
 assert.equal(get('past3').suggestedCategory,'Coffee');
 assert.equal(ledger.merchantRules(next,'production').length,0);
 const edited=structuredClone(next);
 edited.transactions.find(t=>t.providerId==='fresh').userCategory='Gifts';
 assert.equal(merchantView(edited).merchantRules[0].mode,'suggest');
 assert.equal(merchantView(edited).transactions.find(t=>t.id.endsWith(':fresh')).category,'Gifts');
});
test('mixed purchases suggest only a clear majority and amount groups stay independent',()=>{
 for(const [labels,expected] of [[['Coffee'],undefined],[['Coffee','Coffee'],'Coffee'],[['Groceries','Groceries','Groceries','Groceries','Groceries','Gifts','Gifts'],'Groceries'],[['Gifts','Gifts','Coffee','Coffee'],undefined]]){
  const data=newPurchases(merchantHistory(labels),tx('fresh',9,{merchant_name:'Corner Cafe'}));
  const t=merchantView(data).transactions.find(t=>t.id.endsWith(':fresh'));
  assert.equal(t.category,'Food & drink');assert.equal(t.suggestedCategory,expected);
 }
 const data=merchantHistory(['Fuel','Fuel','Fuel','Coffee','Coffee','Coffee'],'QuickChek');
 data.transactions.slice(0,3).forEach(t=>t.amountCents=3000);
 const v=merchantView(newPurchases(data,tx('gas',40,{merchant_name:'QuickChek'}),tx('drink',3.27,{merchant_name:'QuickChek'})));
 assert.equal(v.merchantRules.length,2);
 assert.equal(v.transactions.find(t=>t.id.endsWith(':gas')).category,'Fuel');
 assert.equal(v.transactions.find(t=>t.id.endsWith(':drink')).category,'Coffee');
});
test('household merchant rules override learning, respect revisions, follow merges and can be disabled or resumed',async()=>{
 const data=merchantHistory(['Coffee','Coffee','Coffee',null]);
 const h=harness(link,data),id=data.transactions[3].id;
 const post=(mode,category)=>h.request('merchant-rule',{key:'corner cafe',mode,category,revision:h.read().revision});
 const changed=await h.request('transaction',{id,category:'Dining',kind:'expense',alwaysCategorize:true,revision:data.revision});
 assert.equal(changed.code,200);
 const next=()=>merchantView(newPurchases(h.read(),tx('next',8,{merchant_name:'Corner Cafe'}))).transactions.find(t=>t.id.endsWith(':next'));
 assert.equal(next().category,'Dining');
 assert.equal(next().categorySource,'always');
 assert.equal((await h.request('merchant-rule',{revision:data.revision,key:'corner cafe',mode:'off'})).code,409);
 assert.equal((await h.request('merchant-rule',{revision:h.read().revision,key:'corner cafe',mode:'off'},{role:'viewer'})).code,403);
 assert.equal((await post('always','Income')).code,400);
 assert.equal((await post('always','Coffee')).code,200);
 assert.equal(next().category,'Coffee');
 assert.equal((await h.request('category/remove',{key:'Coffee',destination:'Fast Food',revision:h.read().revision})).code,200);
 assert.equal(next().category,'Fast Food');
 assert.equal((await post('off')).code,200);
 assert.equal(next().category,'Food & drink');
 assert.equal(next().suggestedCategory,undefined);
 assert.equal((await post('learn')).code,200);
 assert.equal(next().suggestedCategory,'Fast Food');
});
test('pending merchant changes drop stale automation while manual edits survive posting',()=>{
 const data=merchantHistory(['Coffee','Coffee','Coffee']);
 const pending=newPurchases(data,tx('hold',6,{merchant_name:'Corner Cafe',pending:true}),tx('manual',6,{merchant_name:'Corner Cafe',pending:true}));
 assert.equal(pending.transactions.find(t=>t.providerId==='hold').ruleCategory,'Coffee');
 pending.transactions.find(t=>t.providerId==='manual').userCategory='Gifts';
 const final=ledger.applySync(pending,connection,update([],[
  tx('hold',6,{merchant_name:'Another Store'}),tx('manual',6,{merchant_name:'Another Store'})
 ]),[account],'2026-12-04T14:00:00Z');
 const rows=merchantView(final).transactions;
 assert.equal(rows.find(t=>t.id.endsWith(':hold')).category,'Food & drink');
 assert.equal(rows.find(t=>t.id.endsWith(':manual')).category,'Gifts');
});

test('biweekly comparison matches elapsed days, includes zero days and groups children without counting transfers',()=>{
 const funding=date=>tx('fund'+date,-2000,{date,personal_finance_category:{primary:'TRANSFER_IN'}});
 const data=ledger.applySync(fixture(),connection,update([
  funding('2026-11-27'),funding('2026-12-11'),
  tx('old',55,{date:'2026-11-27'}),tx('later',90,{date:'2026-12-05'}),
  tx('one',20,{date:'2026-12-11'}),tx('two',5,{date:'2026-12-12'}),
  tx('hold',30,{date:'2026-12-12',pending:true}),tx('credit',-20,{date:'2026-12-12'})
 ]),[account],'2026-12-12T15:00:00Z');
 for(const t of data.transactions){
  if(['one','old'].includes(t.providerId))t.userCategory='Fast Food';
  if(t.providerId==='two')t.userCategory='Dining';
 }
 const view=()=>ledger.present(data,configuration(env),{period:'cycle',compare:'cycles'},new Date('2026-12-12T15:00:00Z'));
 const {full,matched}=view().periodComparison;
 assert.deepEqual(matched.previous,{start:'2026-11-27',end:'2026-11-28',days:2,count:1,cents:5500});
 assert.equal(full.previous.cents,14500);
 assert.equal(full.previous.days,14);
 assert.equal(full.selected.cents,view().totals.postedSpendingCents);
 assert.deepEqual(matched.categories,[{name:'Dining',selected:2500,previous:5500,delta:-3000}]);
 data.transactions.find(t=>t.providerId==='one').hiddenFromCategories=true;
 assert.equal(view().periodComparison.matched.categories.find(g=>g.name==='Hidden purchases').selected,2000);
 data.connections[0].updateStatus='INITIAL_UPDATE_COMPLETE';
 assert.equal(view().periodComparison,null);
});
test('archived comparisons respect shorter transfer periods, zero spend and insufficient coverage',()=>{
 const rows=['2026-12-30','2027-01-02','2027-01-16'].map(date=>tx(date,-2000,{date,personal_finance_category:{primary:'TRANSFER_IN'}}));
 rows.push(tx('later',18,{date:'2027-01-06'}));
 const data=ledger.applySync(fixture(),connection,update(rows),[account],'2027-01-16T15:00:00Z');
 const view=(start,end)=>ledger.present(data,configuration(env),{period:'custom',start,end,compare:'cycles'},new Date('2027-01-17T15:00:00Z')).periodComparison;
 const {full,matched}=view('2027-01-02','2027-01-15');
 assert.equal(full.previous.days,3);
 assert.equal(full.previous.cents,0);
 assert.equal(full.selected.cents,1800);
 assert.equal(matched.selected.end,'2027-01-04');
 assert.equal(matched.selected.cents,0);
 assert.equal(view('2026-12-30','2027-01-01'),null);
 assert.equal(view('2027-01-02','2027-01-04').matched,null);
});

test('shared older phones see readable custom categories and preserve their keys when editing pending activity',async()=>{
 const data=ledger.applySync(fixture(),connection,update([
  tx('pending',1,{merchant_name:'QuickChek',pending:true}),tx('posted',16.81,{merchant_name:'Acme Markets'})
 ]),[account],'2026-12-04T15:00:00Z');
 const h=harness(link,data),member={memberId:'partner'};
 const created=await h.request('category',{revision:data.revision,name:'Groceries',parent:'Dining'});
 const label='Dining › Groceries',key=created.value.categoryTree.find(i=>i.label===label).key;
 assert.match(key,/^custom-/);
 for(const t of data.transactions){
  const result=await h.request('transaction',{id:t.id,kind:'expense',category:key,revision:h.read().revision});
  assert.equal(result.code,200);
 }
 const shared=(await h.request('overview',null,member)).value;
 assert.deepEqual(shared.transactions,(await h.request('overview')).value.transactions);
 assert.ok(shared.transactions.every(t=>t.category===label&&t.categoryLabel===label&&t.categoryKey===key));
 assert.equal(shared.netCategories[0].name,label);
 assert.deepEqual(shared.categoryChoices,[label]);
 const changed=await h.request('transaction',{id:data.transactions[0].id,revision:h.read().revision,kind:'expense',category:label},member);
 assert.equal(changed.code,200);
 assert.equal(changed.value.transactions.length,2);
 assert.ok(h.read().transactions.every(t=>t.userCategory===key));
 const renamed=await h.request('category',{revision:h.read().revision,key,name:'Snacks',parent:'Dining'});
 assert.equal(renamed.code,200);
 assert.equal((await h.request('overview',null,member)).value.transactions[0].category,'Dining › Snacks');
});

test('bill matching reserves occurrences, keeps ambiguous entries open and leaves projections alone',async()=>{
 const data=ledger.applySync(fixture(),connection,update([tx('auto'),tx('one',12),tx('two',12),tx('hold',8,{pending:true}),tx('credit',-10)]),[{...account,mask:'6189'}],'2026-12-04T15:00:00Z');
 data.accounts[0].authorized=true;
 const calendar={revision:5,days:[{date:'2026-12-04',items:[-10,-12,10].map((amount,n)=>({id:'bill'+n,name:'Sample merchant',amount,canComplete:true,completed:false}))}]};
 const before=structuredClone(calendar),h=harness(link,data,{calendarSnapshot:()=>calendar});
 const body={accountId:data.accounts[0].id};
 const run=async extra=>h.request('bill-matches',{...body,...extra});
 const first=await run();
 assert.equal(first.code,200,JSON.stringify(first.value));
 const {rows,revision}=first.value;
 assert.equal(rows.length,4);
 assert.equal(rows.filter(r=>r.match).length,2);
 const open=rows.filter(r=>!r.match);
 const choice={revision,calendarRevision:5,transactionID:open[0].id,itemID:'bill1'};
 assert.equal((await run({...choice,calendarRevision:4})).code,409);
 const saved=await run(choice);
 assert.equal(saved.value.rows.find(r=>r.id===open[1].id).choices.length,0);
 assert.equal((await run(choice)).code,409);
 assert.equal((await run({...choice,revision:saved.value.revision,transactionID:open[1].id})).code,409);
 assert.equal((await run()).value.rows.filter(r=>r.match).length,3);
 assert.deepEqual(calendar,before);
});

test('skip, restore and unmatch persist across bank sync without silently relinking',async()=>{
 const data=ledger.applySync(fixture(),connection,update([tx('auto')]),[{...account,mask:'6189'}],'2026-12-04T15:00:00Z');
 data.accounts[0].authorized=true;
 const calendar={revision:3,days:[{date:'2026-12-04',items:[{id:'scheduled',name:'Sample merchant',amount:-10,canComplete:true}]}]};
 const body={accountId:data.accounts[0].id};
 const h=harness(link,data,{calendarSnapshot:()=>calendar});
 assert.equal((await h.request('bill-matches',body,{role:'viewer'})).code,403);
 const run=itemID=>h.request('bill-matches',{...body,transactionID:data.transactions[0].id,revision:h.read().revision,calendarRevision:3,itemID});
 assert.equal((await h.request('bill-matches',body)).value.rows[0].match.id,'scheduled');
 assert.equal((await run('')).value.rows[0].choices.length,1);
 assert.equal((await run(null)).value.rows[0].skipped,true);
 const synced=ledger.applySync(h.read(),connection,update([], [tx('auto')]),[{...account,mask:'6189'}],'2026-12-04T16:00:00Z');
 const next=harness(link,synced,{calendarSnapshot:()=>calendar});
 assert.equal((await next.request('bill-matches',body)).value.rows[0].skipped,true);
 assert.equal((await run('')).value.rows[0].skipped,false);
 assert.equal((await h.request('bill-matches',body)).value.rows[0].match,undefined);
});

test('posted delivery changes the forecast once, carries forward and can be undone',()=>{
 const {adjustCalendar}=require('../bank-plaid'),{snapshot}=require('../mobile-api');
 const data={income:[],bills:[],oneTimeEvents:[{id:'open',name:'Opening',date:'2026-06-01',type:'balance-opening-adjustment',amount:500,requestedBalance:500}]};
 const t={id:'test',date:'2026-12-26',amountCents:-6842};
 const ending=(data,date='2026-12-26')=>snapshot(data).days.find(d=>d.date===date).ending;
 const next=adjustCalendar(data,{},t,'Delivery income · Shipt');
 assert.equal(ending(next),ending(data)+68.42);
 assert.equal(ending(next,'2026-12-27'),ending(data,'2026-12-27')+68.42);
 assert.throws(()=>adjustCalendar(next,{},t,'duplicate'));
 assert.throws(()=>adjustCalendar(data,{},{...t,pending:true},'pending'));
 assert.equal(ending(adjustCalendar(next,{},t,'',true)),ending(data));
 assert.equal(ending(adjustCalendar(data,{},{...t,amountCents:8499},'Expense')),ending(data)-84.99);
});

test('bills sync adds only new posted delivery, supports undo and manual expense without replay',async()=>{
 const bills={...account,mask:'6189'},deposit=(id,extra={})=>tx(id,-42,{merchant_name:'Shipt',...extra});
 const data=ledger.applySync(fixture(),connection,update([deposit('old',{merchant_name:'Paycheck'})]),[bills],'2026-12-04T10:00:00Z');
 const {snapshot}=require('../mobile-api'),{adjustCalendar}=require('../bank-plaid');
 let cal={bills:[],income:[],oneTimeEvents:[]};
 const h=harness(p=>p==='/accounts/get'?{accounts:[bills],item:{item_id:'item'}}:{
  added:[deposit('new'),deposit('hold',{pending:true}),deposit('refund',{name:'refund'}),tx('debit',12)],modified:[],removed:[],next_cursor:'next2',has_more:false,transactions_update_status:'HISTORICAL_UPDATE_COMPLETE'
 },data,{calendarSnapshot:()=>snapshot(cal),writeAdjustment:(...args)=>{cal=adjustCalendar(cal,{},...args);}});
 const run=async()=>h.request('sync-on-login',{role:'bills',manual:true});
 assert.equal((await run()).code,200);
 const body={accountId:data.accounts[0].id};
 const review=async extra=>(await h.request('bill-matches',{...body,...extra})).value;
 let q=await review();
 assert.equal(q.added.length,1);
 assert.equal(q.pending.length,1);
 const change=(action,id)=>review({action,transactionID:id,revision:q.revision,calendarRevision:q.calendarRevision});
 q=await change('undo',q.added[0].id);
 assert.equal(q.added.length,0);
 q=await change('add',q.rows.find(t=>t.cents===-1200).id);
 assert.equal(q.added[0].cents,-1200);
 assert.equal((await review()).added.length,1);
});

test('older daily charges can be rematched or removed individually without changing siblings',async()=>{
 const {snapshot}=require('../mobile-api'),{adjustCalendar}=require('../bank-plaid');
 const date='2026-11-21';
 const data=ledger.applySync(fixture(),connection,update([tx('first',10,{date}),tx('second',15,{date})]),[{...account,mask:'6189'}],'2026-12-04T10:00:00Z');
 let cal={bills:[],income:[],oneTimeEvents:[{id:'scheduled',type:'expense',name:'Internet',date,amount:10}]};
 const writeAdjustment=(...args)=>{cal=adjustCalendar(cal,{},...args);};
 const day=()=>snapshot(cal).days.find(d=>d.date===date);
 const original=day().ending;
 for(const t of data.transactions)writeAdjustment(t,'Bank activity · '+t.providerId);
 const h=harness(link,data,{calendarSnapshot:()=>snapshot(cal),writeAdjustment});
 const request=(name,extra={})=>h.request('adjustment-detail',{date,calendarRevision:snapshot(cal).revision,
   sourceId:day().items.find(i=>i.name.endsWith(name)).sourceId,revision:h.read().revision,...extra});
 const first=await request('first');
 assert.equal(first.value.choices.length,1);
 assert.equal((await request('first',{decision:'match',itemID:'fake'})).code,409);
 assert.equal(day().ending,original-25);
 assert.equal((await request('first',{decision:'match',itemID:first.value.choices[0].id})).code,200);
 assert.equal(day().ending,original-15);
 assert.equal(h.read().billLinks[0].itemID,first.value.choices[0].id);
 assert.equal((await request('second',{decision:'remove',calendarRevision:-1})).code,409);
 assert.equal((await request('second',{decision:'remove'})).code,200);
 assert.equal(day().ending,original);
});

test('same-day activity sorts by authorization time and preserves it through posting',()=>{
 const sync=(data,rows,now)=>ledger.applySync(data,connection,update(rows),[account],now);
 const view=data=>ledger.present(data,{environment:'sandbox'},{period:'cycle'},new Date('2026-12-04T22:00:00Z'));
 let data=sync(fixture(),[tx('a',10,{datetime:'2026-12-04T10:30:00-05:00'}),tx('z',12,{pending:true,authorized_datetime:'2026-12-04T12:00:00-05:00'})],'2026-12-04T18:00:00Z');
 assert.equal(view(data).transactions[0].amountCents,1200);
 data=sync(data,[tx('posted',12,{pending_transaction_id:'z',datetime:'2026-12-04T19:00:00Z'}),tx('recent',22,{authorized_datetime:'2026-12-04T18:30:00Z'})],'2026-12-04T20:00:00Z');
 assert.deepEqual(view(data).transactions.map(t=>t.amountCents),[2200,1200,1000]);
 assert.equal(view(data).requiredReviews,3);
 assert.equal(view(data).reviewItem.cents,2200);
});
test('reopening after five minutes retrieves new pending activity and updates reviews',async()=>{
 const data=ledger.applySync(fixture(),connection,update([]),[account],'2026-12-04T14:55:00Z');
 let clock=Date.parse('2026-12-04T14:59:59Z');
 const h=harness((p,b)=>p==='/transactions/sync'?{added:[tx('fresh',11,{pending:true})],modified:[],removed:[],next_cursor:'fresh',has_more:false,transactions_update_status:'HISTORICAL_UPDATE_COMPLETE'}:link(p,b),data,{now:()=>new Date(clock)});
 assert.equal((await h.request('sync-on-login',{})).value.changed,false);
 clock+=1000;
 assert.equal((await h.request('sync-on-login',{})).value.changed,true);
 const overview=(await h.request('overview')).value;
 assert.equal(overview.requiredReviews,1);
 assert.equal(overview.reviewItem.pending,true);
 assert.equal(overview.connections[0].lastSyncedAt,new Date(clock).toISOString());
 assert.equal((await h.request('sync-on-login',{})).value.changed,false);
});

test('on-demand refresh precedes sync, shares a 15 minute clock and permits manual override',async()=>{
 const data=ledger.applySync(fixture(),connection,update([]),[account,billsChecking],'2026-12-04T12:00:00Z');
 data.selectedAccountId=data.accounts[0].id;
 let clock=Date.parse('2026-12-04T15:00:00Z'),refreshes=0;
 const h=harness((path,body)=>{
  if(path==='/accounts/get')return {accounts:[account,billsChecking],item:{item_id:connection.itemId}};
  if(path==='/transactions/refresh'){
   assert.deepEqual(body,{access_token:connection.accessToken});
   refreshes++;
   return {request_id:'ok'};
  }
  assert.equal(path,'/transactions/sync');
  return {added:refreshes===1?[tx('new-pending',15,{pending:true})]:[],modified:[],removed:[],has_more:false,next_cursor:'next'};
 },data,{now:()=>new Date(clock)});
 const run=async(minutes,body={})=>{
  clock+=minutes*60000;
  const res=await h.request('sync-on-login',body);
  assert.equal(res.code,200);
 };
 await run(0);
 assert.deepEqual(h.calls.map(x=>x.p),['/accounts/get','/transactions/refresh','/transactions/sync']);
 assert.equal((await h.request('overview')).value.requiredReviews,1);
 await run(5,{role:'bills'});
 await run(5);
 assert.equal(refreshes,1);
 await run(5);
 assert.equal(refreshes,2);
 await run(1,{manual:true});
 await run(0,{manual:true,role:'bills'});
 assert.equal(refreshes,3);
});
test('refresh denial still syncs cached changes and preserves the active connection',async()=>{
 const data=ledger.applySync(fixture(),connection,update([tx('prior')]),[account],'2026-12-04T12:00:00Z');
 const h=harness((p,b)=>{
  if(p==='/transactions/refresh')throw new BankError('PRODUCTS_NOT_SUPPORTED','unavailable');
  if(p==='/transactions/sync')return {added:[tx('new')],modified:[],removed:[],has_more:false,next_cursor:'newcursor'};
  return link(p,b);
 },data);
 assert.equal((await h.request('sync',{connectionId:connection.id})).code,200);
 const after=h.read();
 assert.equal(after.connections[0].status,'connected');
 assert.equal(after.connections[0].cursor,'newcursor');
 assert.equal(after.connections[0].refreshUnavailable,true);
 assert.equal(after.transactions.length,2);
});

test('temporary sync trace logs only numeric counts and expires',async t=>{
 const checking={...account,mask:'3829'};
 const data=ledger.applySync(fixture(),connection,update([]),[checking],'2026-12-26T14:00:00Z');
 let clock=new Date('2026-12-27T02:40:00Z');
 const logs=[];
 t.mock.method(console,'info',message=>{if(message.startsWith('SpendCounts'))logs.push(message);});
 const h=harness(p=>{
  if(p==='/accounts/get')return {accounts:[checking],item:{item_id:connection.itemId}};
  if(p==='/transactions/refresh')return {};
  return {added:[tx('private-id',123.45,{merchant_name:'private-merchant',pending:true,date:'2026-12-28'})],modified:[],removed:[],next_cursor:'private-cursor',has_more:false};
 },data,{now:()=>clock});
 assert.equal((await h.request('sync',{connectionId:connection.id})).code,200);
 assert.deepEqual(logs,['SpendCounts sync '+JSON.stringify({selectedSpending:1,activePending:1,futurePending:1,futureExpenses:1,excludedPending:0,returnedPending:1,latestFivePending:1,pendingFlagged:1,reviewQueue:1,spendingConnection:1,pendingChanges:1,pendingForSelected:1,removedChanges:0})]);
 clock=new Date('2026-12-28T03:00:00Z');
 assert.equal((await h.request('sync',{connectionId:connection.id})).code,200);
 assert.equal(logs.length,1);
});

test('manual snapshot comparison counts missing future activity without modifying the ledger',async t=>{
 const checking={...account,mask:'3829'};
 const data=ledger.applySync(fixture(),connection,update([]),[checking],'2026-12-26T14:00:00Z');
 const logs=[];
 t.mock.method(console,'info',line=>{if(line.startsWith('SpendCompare'))logs.push(line);});
 const first=tx('private',8,{pending:true,date:'2026-12-26'});
 const h=harness((p,b)=>{
  if(p==='/accounts/get')return {accounts:[checking],item:{item_id:connection.itemId}};
  if(p==='/transactions/refresh')return {};
  if(p==='/transactions/get'){
   assert.deepEqual(b.options.account_ids,['checking']);
   return {total_transactions:2,transactions:[b.options.offset?tx('secret',45,{date:'2026-12-28',pending:true}):first]};
  }
  return {added:[first],modified:[],removed:[],next_cursor:'untouched',has_more:false};
 },data,{now:()=>new Date('2026-12-27T02:45:00Z')});
 assert.equal((await h.request('sync',{connectionId:connection.id})).code,200);
 await new Promise(resolve=>setImmediate(resolve));
 assert.deepEqual(logs,['SpendCompare '+JSON.stringify({futureCovered:1,full:2,ledger:1,fullOnly:1,ledgerOnly:0,fullPending:2,ledgerPending:1,pendingOnlyFull:1,pendingOnlyLedger:0,pendingFuture:1,pendingSaturday:1,pendingMonday:1,pendingOutsideResponse:1})]);
 assert.equal(h.read().connections[0].cursor,'untouched');
 assert.equal(h.read().transactions.length,1);
});

test('only newly posted direct deposits trigger alerts after sync',async()=>{
 const sent=[],pay=id=>tx(id,-1234.56,{name:'ACME DIR DEP',merchant_name:'Acme'});
 const initial=ledger.applySync(fixture(),connection,update([pay('prior'),{...pay('pending'),pending:true}]),[account],'2026-12-01T15:00:00Z');
 const h=harness((p,b)=>p==='/transactions/sync'?{
  added:[pay('prior'),{...pay('posted'),pending_transaction_id:'pending'},{...pay('wait'),pending:true},
   {...pay('old'),date:'2026-10-01'},tx('refund',-20),{...pay('transfer'),name:'Internal transfer'}],
  modified:[],removed:[{transaction_id:'pending'}],next_cursor:'done',has_more:false,transactions_update_status:'HISTORICAL_UPDATE_COMPLETE'
 }:link(p,b),initial,{onDeposit:event=>sent.push(event)});
 assert.equal((await h.request('sync',{connectionId:connection.id})).code,200);
 assert.deepEqual(sent,[{cents:123456,source:'Acme',mask:'0000',date:'2026-12-04'}]);
});

for(const actual of [14.23,6.75])test('confirmed bill match updates just one occurrence to '+actual,async()=>{
 const data=ledger.applySync(fixture(),connection,update([tx('card',actual),tx('refund',-4)]),[{...account,mask:'6189'}],'2026-12-04T15:00:00Z');
 data.accounts[0].authorized=true;
 const {snapshot}=require('../mobile-api'),{updateMatchedAmount}=require('../bank-plaid');
 let cal={income:[],oneTimeEvents:[],bills:[{id:'card',name:'Macys',active:true,frequency:'monthly',dueDay:4,startMonth:'2026-11',amount:10}]};
 const h=harness(link,data,{calendarSnapshot:()=>snapshot(cal),writeMatchedAmount:(...args)=>{cal=updateMatchedAmount(cal,{},...args);}});
 const run=extra=>h.request('bill-matches',{accountId:data.accounts[0].id,...extra});
 const {rows,revision,calendarRevision}= (await run()).value;
 const row=rows.find(r=>r.cents<0);
 assert.equal(rows.find(r=>r.cents>0).alternatives.length,0);
 assert.equal(row.match,undefined);
 const item=row.alternatives[0];
 const body={transactionID:row.id,itemID:item.id,revision,calendarRevision,actualCents:row.cents,plannedCents:item.cents};
 assert.notEqual((await run(body)).code,200);
 body.action='resize';
 assert.notEqual((await run({...body,plannedCents:-999})).code,200);
 const before=snapshot(cal),result=await run(body);
 assert.equal(result.code,200,JSON.stringify(result.value));
 assert.equal(result.value.rows.find(r=>r.id===row.id).match.cents,row.cents);
 const after=snapshot(cal);
 const day=s=>s.days.find(d=>d.date===item.date);
 assert.equal(Math.round((day(after).ending-day(before).ending)*100),row.cents-item.cents);
 assert.equal(cal.bills[0].amount,10);
 const others=s=>s.days.flatMap(d=>d.items.filter(i=>i.name==='Macys'&&i.id!==item.id));
 assert.ok(others(before).length);
 assert.deepEqual(others(after),others(before));
 assert.notEqual((await run(body)).code,200);
});

for(const actual of [4260,3500.75])test('early posted deposit updates only the selected paycheck to '+actual,async()=>{
 const data=ledger.applySync(fixture(),connection,update([tx('pay',-actual),tx('hold',-100,{pending:true})]),[{...account,mask:'6189'}],'2026-12-04T15:00:00Z');
 data.accounts[0].authorized=true;
 const {snapshot}=require('../mobile-api'),{updateMatchedAmount}=require('../bank-plaid');
 let cal={bills:[],income:[{id:'pay',name:'Payroll',schedule:'biweekly',startDate:'2026-12-06',amount:3761}],
  oneTimeEvents:[{id:'expense',date:'2026-12-04',name:'Card',amount:-90,type:'expense'}]};
 const h=harness(link,data,{calendarSnapshot:()=>snapshot(cal),writeMatchedAmount:(...args)=>{cal=updateMatchedAmount(cal,{},...args);}});
 const run=extra=>h.request('bill-matches',{accountId:data.accounts[0].id,...extra});
 const before=snapshot(cal),{rows,revision,calendarRevision}=(await run()).value;
 assert.equal(rows.length,1);
 const [row]=rows;
 assert.equal(row.match,undefined);
 assert.deepEqual(row.alternatives.map(i=>i.date),['2026-12-06']);
 const [item]=row.alternatives;
 const body={action:'resize',transactionID:row.id,itemID:item.id,revision,calendarRevision,actualCents:row.cents,plannedCents:item.cents};
 const day=(s,date)=>s.days.find(d=>d.date===date);
 const expense=day(before,'2026-12-04').items[0];
 assert.notEqual((await run({...body,itemID:expense.id,plannedCents:-9000})).code,200);
 const result=await run(body);
 assert.equal(result.code,200);
 assert.equal(result.value.rows[0].match.cents,actual*100);
 assert.equal((await run()).value.rows[0].match.id,item.id);
 const after=snapshot(cal);
 assert.deepEqual(day(after,'2026-12-04'),day(before,'2026-12-04'));
 assert.equal(day(after,'2026-12-06').items[0].amount,actual);
 assert.equal(day(after,'2026-12-20').items[0].amount,3761);
 assert.equal(day(after,'2026-12-20').ending-day(before,'2026-12-20').ending,actual-3761);
 assert.equal(cal.income[0].amount,3761);
});
