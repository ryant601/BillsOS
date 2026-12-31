'use strict';
const crypto=require('node:crypto');
const ledger=require('./bank-ledger');
const hosts={sandbox:'https://sandbox.plaid.com',development:'https://development.plaid.com',production:'https://production.plaid.com'};
const allowed=new Set(['/link/token/create','/link/token/get','/item/public_token/exchange','/accounts/get','/accounts/balance/get','/transactions/get','/transactions/sync','/transactions/refresh','/item/get','/item/remove']);
class BankError extends Error{constructor(code,message){super(message);this.code=code;}}
function configuration(env){const environment=env.PLAID_ENV||'sandbox',missing=[];if(!hosts[environment])missing.push('PLAID_ENV');for(const k of ['PLAID_CLIENT_ID','PLAID_SECRET'])if(!env[k])missing.push(k);try{ledger.keyFrom(env.BANK_DATA_ENCRYPTION_KEY);}catch(_){missing.push('BANK_DATA_ENCRYPTION_KEY');}return {environment,configured:!missing.length,missing};}
function client(env,fetcher=fetch){return async function call(endpoint,input){if(!allowed.has(endpoint))throw Error('Unsupported bank operation.');const c=configuration(env);if(!c.configured)throw new BankError('SETUP_REQUIRED','Bank linking needs a one-time server setup.');let response,body;try{response=await fetcher(hosts[c.environment]+endpoint,{method:'POST',redirect:'error',signal:AbortSignal.timeout(endpoint==='/transactions/refresh'?15000:endpoint==='/accounts/balance/get'?21000:25000),headers:{'Content-Type':'application/json','Plaid-Version':'2020-09-14'},body:JSON.stringify({...input,client_id:env.PLAID_CLIENT_ID,secret:env.PLAID_SECRET})});body=await response.json();}catch(_){throw new BankError('CONNECTION_FAILED','The bank service could not be reached. Your saved activity is unchanged.');}if(!response.ok){const rawCode=String(body.error_code||''),code=/^[A-Z][A-Z0-9_]{0,79}$/.test(rawCode)?rawCode:'BANK_ERROR';
const messages={ITEM_LOGIN_REQUIRED:'Your bank needs you to reconnect.',TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION:'Bank activity changed during the refresh.',RATE_LIMIT_EXCEEDED:'Please wait before refreshing this bank again.',INVALID_API_KEYS:'Plaid rejected the server credentials. Check the client ID and matching Production secret in Railway.',INVALID_CLIENT_ID:'Plaid rejected the client ID configured in Railway.',INVALID_SECRET:'Plaid rejected the secret configured in Railway. Check that it matches the Production environment.',INVALID_PRODUCT:'Plaid has not approved a requested product for this account.',PRODUCT_NOT_ENABLED:'Transactions access needs to be enabled for this Plaid account.',PRODUCTION_ACCESS_NOT_GRANTED:'Plaid Production access is not active for this account.',MISSING_FIELDS:'Plaid needs additional connection configuration.',INVALID_FIELD:'Plaid rejected part of the connection configuration.'};
let message=messages[code]||'The bank service could not complete this request. Try again later.';
// Only recognize a known configuration field; never reflect provider error text or tokens.
if(['MISSING_FIELDS','INVALID_FIELD','INVALID_CONFIGURATION'].includes(code)&&/\bredirect_uri\b/.test(String(body.error_message||'')))message='The mobile bank connection needs a registered return URL. The BillsOS Plaid redirect setup must be completed.';
const requestId=/^[A-Za-z0-9_-]{1,100}$/.test(String(body.request_id||''))?String(body.request_id):null;
throw new BankError(code,message+' ('+code+(requestId?'; reference '+requestId:'')+')');}return body;};}
async function collectSync(call,connection){
 const original=connection.cursor||'';
 for(let attempt=0;attempt<2;attempt++){
  let cursor=original,added=[],modified=[],removed=[],updateStatus='NOT_READY';const seen=new Set();
  try{for(let page=0;page<100;page++){
   const response=await call('/transactions/sync',{access_token:connection.accessToken,cursor,count:500});
   if(!Array.isArray(response.added)||!Array.isArray(response.modified)||!Array.isArray(response.removed)||typeof response.next_cursor!=='string'||typeof response.has_more!=='boolean')throw new BankError('INVALID_RESPONSE','The bank returned incomplete activity. Saved activity is unchanged.');
   added.push(...response.added);modified.push(...response.modified);removed.push(...response.removed);updateStatus=response.transactions_update_status||updateStatus;
   cursor=response.next_cursor;if(!response.has_more)return {added,modified,removed,cursor,updateStatus};
   if(seen.has(cursor))throw new BankError('INVALID_RESPONSE','Bank pagination did not advance. Saved activity is unchanged.');seen.add(cursor);
  }throw new BankError('IMPORT_LIMIT','This bank returned too much activity for one refresh. Saved activity is unchanged.');}
  catch(e){if(e.code!=='TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION'||attempt===1)throw e;}
 }
}
const digest=v=>crypto.createHash('sha256').update(v).digest('hex');
// A payment instruction and a bank debit are separate events. Never change
// completion flags or post corrections while comparing the two.
function comparePaidBills(calendar,transactions,account,today,spending){
 const day=86400000,stamp=Date.parse(today);
 const bills=calendar.days.flatMap(d=>Math.abs(stamp-Date.parse(d.date))<=21*day?
  d.items.filter(i=>i.amount<0 && i.canComplete && !String(i.sourceId).startsWith('balance-'))
   .map(i=>({...i,date:d.date,cents:Math.round(-100*i.amount)})):[]);
 const debits=transactions.filter(t=>t.accountId===account.id && t.connectionId===account.connectionId &&
  t.active!==false && t.amountCents>0 && t.date<=today && stamp-Date.parse(t.date)<=21*day);
 const fits=(b,t)=>b.cents===t.amountCents && Math.abs(Date.parse(b.date)-Date.parse(t.date))<=7*day;
 const words=s=>String(s).toLowerCase().match(/[a-z0-9]{3,}/g)||[];
 const generic=new Set(['transfer','xfer','funding','account','bill','payment','installment','monthly','online','auto','pay','the','bank','ach']);
 const isFunding=b=>/\b(?:spending|3829)\b/i.test(b.name+' '+String(b.sourceId||'').replace(/[-_]/g,' '));
 const memo=t=>[t.merchant,t.description].join(' ');
 const transfer=t=>ledger.transactionKind(t)==='transfer'||/\b(?:transfer|xfer|tfr|trf|xfr)\b/i.test(memo(t));
 const receipts=spending?transactions.filter(t=>t.active!==false && t.accountId===spending.id &&
  t.connectionId===spending.connectionId && t.amountCents<0 && t.date<=today && transfer(t)):[];
 const mirrors=(out,incoming)=>out.amountCents===-incoming.amountCents &&
  Math.abs(Date.parse(out.date)-Date.parse(incoming.date))<=3*day;
 function fundingEvidence(t){
  if(!transfer(t))return '';
  const destination=memo(t).match(/\bto\s+(?:(?:td|checking|chk|acct|account|ck|ending|in)\s+)*[x*•#\s-]*\d*(\d{4})\b/i);
  if(destination)return destination[1]==='3829'?'To ••••3829':'';
  if(/\b(?:checking|chk|acct|account|ck)\s+[x*•#\s-]*3829\b/i.test(memo(t))&&!/\bfrom\b/i.test(memo(t)))return 'To ••••3829';
  const credits=receipts.filter(r=>mirrors(t,r));
  if(credits.length!==1)return '';
  const credit=credits[0];
  const origin=memo(credit).match(/\bfrom\s+(?:(?:td|checking|chk|acct|account|ck)\s+)*[x*•#\s-]*\d*(\d{4})\b/i);
  if(origin&&origin[1]!=='6189')return '';
  if(debits.filter(d=>transfer(d)&&mirrors(d,credit)).length!==1)return '';
  return '••••3829 '+(credit.pending?'pending':'received')+' '+credit.date;
 }
 const named=(b,t)=>isFunding(b)?!!fundingEvidence(t):words(b.name).some(w=>!generic.has(w)&&words(t.merchant+' '+t.description).includes(w));
 const rows=bills.filter(b=>b.completed && b.date<=today && stamp-Date.parse(b.date)<14*day).map(b=>{
  const hits=debits.filter(t=>fits(b,t));
  const strong=hits.filter(t=>named(b,t));
  const pool=strong.length?strong:hits;
  const t=pool.length===1?pool[0]:null;
  const unique=t && bills.filter(x=>fits(x,t)&&(!strong.length||named(x,t))).length===1;
  const status=!hits.length?'missing':!unique?'ambiguous':!strong.length?'possible':t.pending?'pending':'posted';
  return {id:b.id,name:b.name,date:b.date,cents:b.cents,status,
   ...(unique?{merchant:status!=='possible'&&isFunding(b)?t.merchant+' · '+fundingEvidence(t):t.merchant,bankDate:t.date,pending:t.pending,transactionID:t.id}:{})};
 }).sort((a,b)=>b.date.localeCompare(a.date));
 return {rows,revision:calendar.revision,unseenToday:rows.filter(r=>r.date===today&&r.status==='missing').reduce((n,r)=>n+r.cents,0)};
}
function adjustCalendar(data,legacy,t,name,undo=false){
 const api=require('./mobile-api'),before=api.snapshot(data,legacy);
 const day=before.days.find(d=>d.date===t.date);
 const id='balance-intraday-bank-'+digest(t.id);
 const events=data.oneTimeEvents||[],existing=events.find(e=>e.id===id);
 const cents=-t.amountCents;
 if(!day||t.pending||!Number.isSafeInteger(cents)||!cents||Math.abs(cents)>100000000||
    (undo?(!existing||existing.reconciledIDs?.[0]!==t.id):before.days.some(d=>d.reconciledIDs.includes(t.id))||existing))
  throw new BankError('STALE','Review the latest calendar first.');
 const row={id,date:t.date,type:'adjustment',name,amount:cents/100,correctionDirection:cents>0?'add':'subtract',
  reconciledIDs:[t.id],updatedAt:new Date().toISOString()};
 const next=require('./bills-data-integrity').applyCalendarStatePatch({...data,
  oneTimeEvents:undo?events.filter(e=>e.id!==id):events.concat(row)},
  {baseRevision:before.revision,calendarState:api.calendarState(data,legacy)});
 const after=api.snapshot(next,legacy).days.find(d=>d.date===t.date);
 if(Math.round((after.ending-day.ending)*100)!==(undo?-cents:cents)||after.beginning!==day.beginning)
  throw new BankError('STALE','Check the calendar adjustment.');
 return next;
}
function updateMatchedAmount(data,legacy,item,cents){
 const api=require('./mobile-api'),state=api.calendarState(data,legacy);
 state.amountAdjustments[item.id]={amount:Math.abs(cents)/100,updatedAt:new Date().toISOString()};
 const next=require('./bills-data-integrity').applyCalendarStatePatch(data,{baseRevision:state.revision,calendarState:state});
 const rows=api.snapshot(next,legacy).days.flatMap(d=>d.items.filter(i=>i.id===item.id));
 if(rows.length!==1||rows[0].date!==item.date||Math.round(rows[0].amount*100)!==cents)
  throw new BankError('STALE','Refresh and check this calendar payment.');
 return next;
}
function register(app,{directory,calendarSnapshot,writeMatchedAmount,writeAdjustment,onDeposit,env=process.env,store=ledger.storage(directory,()=>env.BANK_DATA_ENCRYPTION_KEY),call=client(env),now=()=>new Date()}){
 // One-shot verification only. Never merge the snapshot or persist its contents.
 let auditAttempts=0,auditComplete=false,auditRunning=false;
 async function compareSpending(data,connection){
  if(auditComplete||auditRunning||auditAttempts>=2||now().getTime()>=Date.parse('2026-12-28T03:00:00Z'))return;
  auditRunning=true;
  try{
   const view=present(data,{period:'cycle'});
   const a=view.accounts.find(a=>a.id===view.selectedAccountId&&a.mask==='3829'&&a.authorized&&a.connectionId===connection.id);
   if(!a?.providerId)return;
   auditAttempts++;
   const today=view.today,shift=n=>new Date(Date.parse(today)+n*86400000).toISOString().slice(0,10);
   const start=shift(-13);
   let end=shift(7);
   const remote=new Map();
   let total;
   do{
    const request={access_token:connection.accessToken,start_date:start,end_date:end,
     options:{account_ids:[a.providerId],count:500,offset:remote.size}};
    let page;
    try{page=await call('/transactions/get',request);}
    catch(e){
     if(remote.size||!['INVALID_FIELD','INVALID_REQUEST','INVALID_DATE_RANGE'].includes(e.code))throw e;
     end=today;
     page=await call('/transactions/get',{...request,end_date:end});
    }
    total??=page.total_transactions;
    if(!Number.isSafeInteger(total)||total<0||total>5000||page.total_transactions!==total||
       !Array.isArray(page.transactions)||(!page.transactions.length&&remote.size<total))throw Error();
    for(const t of page.transactions){
     if(t.account_id!==a.providerId||!t.transaction_id||remote.has(t.transaction_id))throw Error();
     remote.set(t.transaction_id,t);
    }
   }while(remote.size<total);
   if(remote.size!==total)throw Error();
   const local=new Map(data.transactions.filter(t=>t.accountId===a.id&&t.active!==false&&t.date>=start&&t.date<=end).map(t=>[t.providerId,t]));
   const pending=[...remote.values()].filter(t=>t.pending);
   const saved=[...local.values()].filter(t=>t.pending);
   const visible=new Set(view.transactions.map(t=>t.id));
   const counts={futureCovered:Number(end>today),full:total,ledger:local.size,
    fullOnly:[...remote.keys()].filter(id=>!local.has(id)).length,
    ledgerOnly:[...local.keys()].filter(id=>!remote.has(id)).length,
    fullPending:pending.length,ledgerPending:saved.length,
    pendingOnlyFull:pending.filter(t=>!local.get(t.transaction_id)?.pending).length,
    pendingOnlyLedger:saved.filter(t=>!remote.get(t.providerId)?.pending).length,
    pendingFuture:pending.filter(t=>t.date>today).length,
    pendingSaturday:pending.filter(t=>t.date==='2026-12-26'||t.authorized_date==='2026-12-26').length,
    pendingMonday:pending.filter(t=>t.date==='2026-12-28').length,
    pendingOutsideResponse:pending.filter(t=>!visible.has(local.get(t.transaction_id)?.id)).length};
   console.info('SpendCompare '+JSON.stringify(counts));
   auditComplete=true;
  }catch{console.info('SpendCompare {"failed":1}');}
  finally{auditRunning=false;}
 }
 let busy=false;
 const owner=req=>digest(String(req.billsosSession.username)),binding=req=>digest(String(req.headers?.cookie||''));
 const config=()=>configuration(env),read=()=>store.read();
 function save(data){data.revision++;store.write(data);return data;}
 function route(method,endpoint,fn){app[method]('/api/bank/'+endpoint,async(req,res)=>{res.setHeader('Cache-Control','no-store');if(req.billsosSession?.role!=='owner')return res.status(403).json({error:'Use the owner account to manage bank connections.'});if(req.billsosSession.memberId && (endpoint.startsWith('link/')||endpoint==='disconnect'))return res.status(403).json({error:'Only the person who authorized this bank can change its connection. Shared balances and activity remain available.'});if(method!=='get'&&busy)return res.status(409).json({error:'A bank update is already running. Please wait.'});if(method!=='get')busy=true;try{if(['select','transaction','sync','disconnect'].includes(endpoint))present(read(),req.body||{});const answer=await fn(req);const scopeLinks=value=>{if(Array.isArray(value?.pendingLinks)){const ownedIds=new Set(read().sessions.filter(s=>s.owner===owner(req)&&s.binding===binding(req)).map(s=>s.id));value.pendingLinks=value.pendingLinks.filter(s=>ownedIds.has(s.id)).reverse();}};scopeLinks(answer);scopeLinks(answer?.overview);res.json(answer);}catch(e){const known=e instanceof BankError;res.status(e.code==='STALE'?409:e.code==='SETUP_REQUIRED'?503:400).json({error:known?e.message:'Bank data could not be updated. Refresh and try again.',code:known?e.code:'BANK_ERROR'});}finally{if(method!=='get')busy=false;}});}
 function requireConfig(){if(!config().configured)throw new BankError('SETUP_REQUIRED','Bank linking needs a one-time server setup.');}
 function current(input){const data=read();if(!Number.isInteger(input.revision)||input.revision!==data.revision)throw new BankError('STALE','Bank settings changed. Refresh and review before saving.');return data;}
 // Resolve both roles from one verified response. Do not merge account IDs,
 // transaction cursors or categories across separately authorized Items.
 function sharedChecking(data){
  const env=config().environment;
  const prior=data.accounts.find(a=>a.id===data.selectedAccountId);
  if(prior?.mask!=='3829')return null;
  const original=data.connections.find(c=>c.id===prior.connectionId && c.environment===env);
  if(!original || original.disconnected || !/^TD\b/i.test(original.institution))return null;
  const candidates=[];
  for(const c of data.connections){
   if(c.environment!==env || c.disconnected || c.institution!==original.institution ||
      !['connected','awaiting_sync','refresh_failed'].includes(c.status))continue;
   const rows=data.accounts.filter(a=>a.connectionId===c.id && a.authorized);
   const pair=['3829','6189'].map(mask=>rows.filter(a=>a.mask===mask));
   if(pair.some(group=>group.length!==1))continue;
   const spending=pair[0][0], bills=pair[1][0];
   if(!spending.verifiedAt || spending.verifiedAt!==bills.verifiedAt ||
      spending.balanceError || bills.balanceError)continue;
   if(spending.id!==prior.id && (prior.name!==spending.name ||
      (prior.authorized && original.status!=='reconnect_required')))continue;
   candidates.push({spending,bills});
  }
  return candidates.length===1?candidates[0]:null;
 }
 const present=(data,query={})=>{
  const pair=sharedChecking(data);
  const view=ledger.present(pair?{...data,selectedAccountId:pair.spending.id}:data,config(),query,now());
  if(pair){
   const sharedId=pair.spending.connectionId;
   view.sharedChecking=true;
   for(const a of view.accounts){
    const current=a.mask==='3829'?pair.spending:a.mask==='6189'?pair.bills:null;
    if(!current || a.connectionId===sharedId || a.id===query.accountId || a.manualCents!=null)continue;
    if(a.institution===current.institution && a.name===current.name){
     a.authorized=false;
     a.previousConnection=true;
    }
   }
   for(const c of view.connections){
    const rows=view.accounts.filter(a=>a.connectionId===c.id);
    if(rows.some(a=>a.previousConnection) && !rows.some(a=>a.authorized)){
     c.status='previous_connection';
     c.lastError='Both checking balances are on the shared connection. Leave this earlier connection in place.';
    }
   }
   return view;
  }
  for(const bank of view.connections){
   const source=data.connections.find(c=>c.id===bank.id);
   if(source?.singleChecking && !bank.lastError){
    const masks=view.accounts.filter(a=>a.authorized && a.connectionId===bank.id).map(a=>'••••'+a.mask);
    bank.lastError='Plaid returned '+masks.join(', ')+' on this connection. Both checking accounts were not confirmed together.';
   }
  }
  // The existing calendar requires a unique active match. Prefer a verified
  // shared connection over a stale duplicate only for the bills card.
  // Never change saved permissions, move history, or change Spending selection.
  const spending=view.accounts.find(a=>a.id===data.selectedAccountId && a.authorized);
  const bills=view.accounts.filter(a=>a.authorized && a.mask==='6189');
  if(spending && spending.mask!=='6189' && bills.length>1){
   const status=a=>view.connections.find(c=>c.id===a.connectionId)?.status;
   const shared=bills.filter(a=>a.connectionId===spending.connectionId &&
    a.verifiedAt && !a.balanceError && ['connected','awaiting_sync'].includes(status(a)));
   const active=shared[0];
   if(shared.length===1 && active.institution && active.institution!=='Connected bank' &&
      bills.every(a=>a===active || (status(a)==='reconnect_required' &&
       a.institution===active.institution && a.name===active.name && a.manualCents==null))){
    for(const a of bills)if(a!==active && a.id!==query.accountId)a.authorized=false;
   }
  }
  return view;
 };
 function ownedConnection(data,id){const c=data.connections.find(c=>c.id===id&&c.environment===config().environment&&!c.disconnected);if(!c)throw new BankError('NOT_FOUND','Choose an active bank connection.');return c;}
 async function accountsFor(connection){const a=await call('/accounts/get',{access_token:connection.accessToken});if(!Array.isArray(a.accounts)||a.item?.item_id!==connection.itemId)throw new BankError('INVALID_RESPONSE','Bank account details could not be verified.');return a;}
 function sessionFor(data,req){const s=data.sessions.find(s=>s.id===req.body.sessionId&&s.owner===owner(req)&&s.binding===binding(req)&&s.environment===config().environment);if(!s||s.expiresAt<now().getTime())throw new BankError('LINK_EXPIRED','This connection session expired. Add the account again.');return s;}
 // Keep links in the encrypted bank ledger. A link never edits a scheduled payment.
 function platformFor(t){
  if(t.amountCents>=0||t.deliveryIgnored||t.deliveryReview)return '';
  const memo=t.merchant+' '+(t.description||'');
  if(skipDeliveryReview(t,memo,true))return '';
  if(/^delivery income$/i.test(t.userCategory||''))return t.deliveryPlatform||t.merchant;
  if(t.userCategory&&!/^(income|uncategorized)$/i.test(t.userCategory))return '';
  return memo.match(/\b(walmart spark|spark driver|roadie|shipt|instacart|uber eats|doordash|grubhub|amazon flex)\b/i)?.[0]||'';
 }
 // Reuse the Item cursor and pending replacement logic, keeping savings
 // outside all spending, merchant learning and calendar projections.
 function applyBankSync(data,c,update,accounts,stamp){
  const next=ledger.applySync(data,c,update,accounts,stamp);
  if(!/^TD\b/i.test(c.institution))return next;
  const previous=data.deliverySavings||{accounts:[],transactions:[]};
  const saved=ledger.applySync({...ledger.empty(),...previous,connections:[c]},c,update,accounts,stamp,'savings');
  next.deliverySavings={accounts:saved.accounts,transactions:saved.transactions.filter(t=>t.amountCents<0)};
  return next;
 }
 function savingsSources(data){
  return (data.deliverySavings?.accounts||[]).filter(a=>a.authorized && /^\d{4}$/.test(a.mask) &&
   data.connections.some(c=>c.id===a.connectionId && !c.disconnected && c.environment===config().environment));
 }
 function automaticPlatform(t,institution){
  // Keep historical checking reviews intact and use existing review rules
  // outside TD or for unusually large credits.
  if(!/^TD\b/i.test(institution)||t.date<'2026-12-31'||-t.amountCents>=200000)return null;
  if(t.deliveryIgnored||t.deliveryReview||t.userCategory||t.userKind==='transfer'||t.amountCents>=0)return null;
  if(t.date<(env.DELIVERY_REVIEW_START??'2026-12-05'))return null;
  if(/INTEREST|DIVIDEND|ACCOUNT_TRANSFER/.test(t.providerDetail||''))return null;
  const memo=(t.merchant+' '+t.description).replace(/[_*.-]+/g,' ');
  if(skipDeliveryReview(t,memo,true)||/\b(?:refund|return|reversal|transfer from|zelle|venmo|cash app)\b/i.test(memo))return null;
  if(/\b(?:walmart spark|spark driver|spark delivery)\b/i.test(memo))return 'Spark';
  if(/\buber eats\b/i.test(memo))return 'Uber';
  return platforms.slice(1,-1).find(name=>name!=='Spark' && new RegExp('\\b'+name+'\\b','i').test(memo))||null;
 }
 function notifyDeposits(previous,next,connection){
  if(!onDeposit||!connection.cursor||['INITIAL_UPDATE_COMPLETE','NOT_READY'].includes(connection.updateStatus))return;
  const savings=savingsSources(next);
  const posted=new Set(previous.transactions.concat(previous.deliverySavings?.transactions||[]).filter(t=>!t.pending).map(t=>t.id));
  const today=Date.parse(now().toLocaleDateString('en-CA',{timeZone:'America/New_York'}));
  for(const t of next.transactions.concat(next.deliverySavings?.transactions||[])){
   if(t.connectionId!==connection.id||!t.active||t.pending||t.amountCents>=0||posted.has(t.id))continue;
   const age=today-Date.parse(t.date);
   if(age<0||age>=7*86400000)continue;
   const account=next.accounts.find(a=>a.authorized&&a.id===t.accountId&&a.connectionId===connection.id);
   const targets=savings.filter(a=>a.id===t.accountId && a.connectionId===connection.id);
   const target=account||targets[0];
   if(!target)continue;
   const platform=automaticPlatform(t,connection.institution)||(t.userCategory==='Delivery income' && t.deliveryPlatform);
   if(platform){
    const rows=account?present(next).accounts:savings;
    if(!account && ['3829','6189'].includes(target.mask))continue;
    if(rows.filter(a=>a.authorized&&a.mask===target.mask).length===1 &&
       (!account||['3829','6189'].includes(target.mask)))
     onDeposit({cents:-t.amountCents,source:platform,mask:target.mask,date:t.date,delivery:true,savings:!account});
    continue;
   }
   if(!account||platformFor(t)||t.deliveryPlatform||t.userKind==='transfer'||t.providerDetail==='TRANSFER_IN_ACCOUNT_TRANSFER')continue;
   const memo=(t.merchant+' '+t.description).replace(/[_*.-]+/g,' ');
   if(/\b(refund|reversal|return|chargeback|zelle|internal transfer|transfer from|cash back)\b/i.test(memo))continue;
   if(!/^INCOME_(WAGES|RETIREMENT_PENSION|UNEMPLOYMENT)$/.test(t.providerDetail)&&
      !/\b(pay\s*roll|paycheck|salary|wages|dir(?:ect)?\s*dep(?:osit)?)\b/i.test(memo))continue;
   onDeposit({cents:-t.amountCents,source:t.merchant,mask:account.mask,date:t.date});
  }
 }
 function importDeposits(previous,next,connection){
  if(!writeAdjustment||!connection.cursor)return;
  const {view,bills}=todayAccounts(next);
  if(!bills||bills.connectionId!==connection.id||bills.manualCents!=null)return;
  const posted=new Set(previous.transactions.filter(t=>!t.pending).map(t=>t.id));
  for(const t of next.transactions){
   if(t.accountId!==bills.id||t.connectionId!==connection.id||t.pending||!t.active||posted.has(t.id)||
     t.date>view.today||Date.parse(view.today)-Date.parse(t.date)>=7*86400000||
     next.billLinks?.some(l=>l.transactionID===t.id))continue;
   const platform=platformFor(t);
   if(!platform)continue;
   const days=calendarSnapshot().days;
   if(!days.some(d=>d.date===t.date)||days.some(d=>d.reconciledIDs.includes(t.id)||
    (t.pendingProviderId&&d.reconciledIDs.includes(t.accountId+':'+t.pendingProviderId))||
    (d.date>=t.date&&d.openingReviewed&&d.date>t.date)||
    (Math.abs(Date.parse(d.date)-Date.parse(t.date))<=604800000&&
      d.items.some(i=>Math.round(i.amount*100)===-t.amountCents))))continue;
   writeAdjustment(t,'Delivery income · '+platform,false);
  }
 }
 // Resolve by calendar source so older adjustments remain reviewable after the seven-day queue expires.
 route('post','adjustment-detail',req=>{
  const input=req.body,data=input.decision?current(input):read();
  const {bills}=todayAccounts(data),calendar=calendarSnapshot();
  const stale=()=>new BankError('STALE','Refresh the calendar and review this transaction again.');
  if(!bills||!writeAdjustment||calendar.revision!==input.calendarRevision)throw stale();
  const day=calendar.days.find(d=>d.date===input.date);
  const item=day?.items.find(i=>i.sourceId===input.sourceId);
  if(!item||!input.sourceId?.startsWith('balance-intraday-bank-'))throw stale();
  const t=data.transactions.find(t=>t.accountId===bills.id&&t.connectionId===bills.connectionId&&
   t.active!==false&&!t.pending&&t.date===day.date&&day.reconciledIDs.includes(t.id)&&
   'balance-intraday-bank-'+digest(t.id)===item.sourceId);
  if(!t||Math.round(item.amount*100)!==-t.amountCents)throw stale();
  const links=data.billLinks??=[];
  const reserved=new Set(links.filter(l=>l.transactionID!==t.id).map(l=>l.itemID));
  const choices=calendar.days.filter(d=>Math.abs(Date.parse(d.date)-Date.parse(t.date))<=7*86400000)
   .flatMap(d=>d.items.filter(i=>i.canComplete&&!String(i.sourceId).startsWith('balance-')&&
    Math.round(i.amount*100)===-t.amountCents&&!reserved.has(i.id)).map(i=>({id:i.id,name:i.name,date:d.date})));
  if(!input.decision)return {choices,revision:data.revision};
  const match=input.decision==='match';
  if(match?!choices.some(i=>i.id===input.itemID):input.decision!=='remove')throw stale();
  const value={transactionID:t.id,cents:-t.amountCents,itemID:match?input.itemID:''};
  const old=links.find(l=>l.transactionID===t.id);
  if(old)Object.assign(old,value);else links.push(value);
  writeAdjustment(t,item.name,true);
  save(data);
  return {saved:true};
 });
 route('post','bill-matches',req=>{
  const input=req.body,data=input.transactionID?current(input):read();
  const view=present(data,{});let calendar=calendarSnapshot();
  const accounts=view.accounts.filter(a=>a.authorized&&a.mask==='6189');
  if(accounts.length!==1||accounts[0].id!==input.accountId)throw new BankError('STALE','Refresh your bills account.');
  const account=accounts[0],day=86400000,age=date=>(Date.parse(view.today)-Date.parse(date))/day;
  const connection=ownedConnection(data,account.connectionId);
  if(!["connected","awaiting_sync"].includes(connection.status))throw new BankError("STALE","Refresh the bills account in Spending before matching.");
  const bankRows=data.transactions.filter(t=>t.accountId===account.id&&t.connectionId===account.connectionId&&
   t.active!==false&&age(t.date)>=0&&age(t.date)<7);
  const adjusted=t=>calendar.days.find(d=>d.date===t.date)?.items.find(i=>i.sourceId==='balance-intraday-bank-'+digest(t.id));
  const handled=new Set(calendar.days.flatMap(d=>d.reconciledIDs||[]));
  if(input.action && input.action!=='resize'){
   const t=bankRows.find(t=>t.id===input.transactionID&&!t.pending);
   const undo=input.action==='undo';
   if(!writeAdjustment||!t||calendar.revision!==input.calendarRevision||!['add','undo'].includes(input.action)||
     (undo?!adjusted(t):handled.has(t.id)||data.billLinks?.some(l=>l.transactionID===t.id&&l.itemID!=='')))
    throw new BankError('STALE','Refresh before changing the forecast.');
   const platform=platformFor(t);
   writeAdjustment(t,platform?'Delivery income · '+platform:'Bank activity · '+t.merchant,undo);
   calendar=calendarSnapshot();
   if(undo)handled.delete(t.id);else handled.add(t.id);
  }
  const items=calendar.days.filter(d=>Math.abs(age(d.date))<=21).flatMap(d=>d.items
   .filter(i=>i.canComplete&&!String(i.sourceId).startsWith('balance-'))
   .map(i=>({id:i.id,name:i.name,date:d.date,cents:Math.round(i.amount*100)})));
  const tx=data.transactions.filter(t=>t.accountId===account.id&&t.connectionId===account.connectionId&&
   t.active!==false&&!t.pending&&age(t.date)>=0&&age(t.date)<=28&&!handled.has(t.id));
  const links=data.billLinks??=[];
  const link=t=>links.find(l=>l.transactionID===t.id&&l.cents===-t.amountCents);
  const used=new Set(tx.map(t=>link(t)?.itemID).filter(Boolean));
  const fits=(t,i)=>Math.abs(age(i.date)-age(t.date))<=7&&i.cents===-t.amountCents;
  const available=new Set(items.map(i=>i.id));
  const seen=new Set();
  for(const i of items){
   if(seen.has(i.id))available.delete(i.id);
   seen.add(i.id);
  }
  const editable=(t,i)=>writeMatchedAmount&&available.has(i.id)&&!used.has(i.id)&&
   Number.isSafeInteger(t.amountCents)&&t.amountCents!==0&&Math.abs(t.amountCents)<=100000000&&
   Math.sign(i.cents)===Math.sign(-t.amountCents)&&i.cents!==-t.amountCents&&Math.abs(age(i.date)-age(t.date))<=7;
  const spending=view.accounts.filter(a=>a.authorized&&a.mask==='3829');
  const paid=comparePaidBills(calendar,data.transactions,account,view.today,spending.length===1?spending[0]:null);
  const strong=paid.rows.filter(r=>r.status==='posted');
  const recent=tx.filter(t=>age(t.date)<7).sort((a,b)=>b.date.localeCompare(a.date));
  let changed=false;
  function record(t,itemID){
   const old=link(t);
   if(old)used.delete(old.itemID);
   if(itemID)used.add(itemID);
   const value={transactionID:t.id,cents:-t.amountCents,itemID};
   if(old)Object.assign(old,value);else links.push(value);
   changed=true;
  }
  if(input.action==='resize'){
   const t=recent.find(t=>t.id===input.transactionID),i=items.find(i=>i.id===input.itemID);
   if(!t||!i||calendar.revision!==input.calendarRevision||link(t)?.itemID!==undefined&&link(t).itemID!==''||
      !editable(t,i)||input.plannedCents!==i.cents||input.actualCents!==-t.amountCents)
    throw new BankError('STALE','Refresh and review the payment amounts again.');
   writeMatchedAmount(i,-t.amountCents);
   calendar=calendarSnapshot();
   i.cents=-t.amountCents;
   record(t,i.id);
  }
  if(input.action==='undo')record(bankRows.find(t=>t.id===input.transactionID),'');
  if(input.transactionID&&!input.action){
   const t=recent.find(t=>t.id===input.transactionID);
   if(!t||calendar.revision!==input.calendarRevision||
     (input.itemID!==null&&input.itemID!==''&&!items.some(i=>i.id===input.itemID&&fits(t,i)&&!used.has(i.id))))
    throw new BankError('STALE','Refresh and choose a match again.');
   record(t,input.itemID); // null skips, empty string reopens for manual selection
  }
  for(const t of recent){
   if(link(t))continue;
   const options=items.filter(i=>fits(t,i));
   if(options.length!==1)continue;
   const i=options[0];
   if(used.has(i.id)||tx.filter(x=>fits(x,i)).length!==1)continue;
   const normalize=s=>String(s).toLowerCase().replace(/[^a-z0-9]/g,'');
   const name=normalize(i.name);
   if(strong.some(r=>r.id===i.id&&r.transactionID===t.id)||
      (name.length>=4&&name===normalize(t.merchant)&&!['payment','transfer','deposit','withdrawal','payroll'].includes(name)))
    record(t,i.id);
  }
  if(changed)save(data);
  const rows=recent.map(t=>{
   const id=link(t)?.itemID,match=items.find(i=>i.id===id&&fits(t,i));
   const choices=items.filter(i=>fits(t,i)&&!used.has(i.id)).sort((a,b)=>
    Math.abs(age(a.date)-age(t.date))-Math.abs(age(b.date)-age(t.date)));
   const alternatives=match||id===null?[]:items.filter(i=>editable(t,i)).sort((a,b)=>
    Math.abs(age(a.date)-age(t.date))-Math.abs(age(b.date)-age(t.date)));
   return {id:t.id,name:t.merchant,platform:platformFor(t),date:t.date,cents:-t.amountCents,match,skipped:id===null,choices,alternatives};
  });
  const entry=t=>({id:t.id,name:t.merchant,date:t.date,cents:-t.amountCents});
  const added=bankRows.filter(t=>!t.pending&&adjusted(t)).map(t=>({...entry(t),name:adjusted(t).name}));
  const pending=bankRows.filter(t=>t.pending&&platformFor(t)).map(entry);
  const baseline=added.length?calendarSnapshot(added.map(t=>'balance-intraday-bank-'+digest(t.id))):calendar;
  const forecast=calendar.days.filter(d=>d.date>=view.today&&age(d.date)>-4).map(d=>({date:d.date,before:Math.round(baseline.days.find(b=>b.date===d.date).ending*100),ending:Math.round(d.ending*100)}));
  return {rows,added,pending,forecast,revision:data.revision,calendarRevision:calendar.revision};
 });
 // Temporary, count-only investigation. Never log provider objects, query parameters or errors.
 function traceActivity(data,overview,delta,connection){
  try{
   if(now().getTime()>=Date.parse('2026-12-28T03:00:00Z'))return;
   const view=overview||present(data,{period:'cycle'});
   const selected=view.accounts.find(a=>a.id===view.selectedAccountId);
   if(!selected||selected.mask==='6189')return;
   const pending=data.transactions.filter(t=>t.pending&&t.active!==false&&t.accountId===selected.id);
   const visible=view.transactions.filter(t=>t.pending);
   const counts={
    selectedSpending:Number(selected.mask==='3829'),
    activePending:pending.length,
    futurePending:pending.filter(t=>t.date>view.today).length,
    futureExpenses:pending.filter(t=>t.date>view.today&&t.amountCents>0&&ledger.transactionKind(t)==='expense').length,
    excludedPending:pending.length-view.insights.pendingCount,
    returnedPending:visible.length,
    latestFivePending:view.transactions.slice(0,5).filter(t=>t.pending).length,
    pendingFlagged:visible.filter(t=>t.needsReview).length,
    reviewQueue:view.requiredReviews
   };
   if(delta){
    const changes=[...delta.added,...delta.modified].filter(t=>t.pending===true);
    counts.spendingConnection=Number(selected.connectionId===connection.id);
    counts.pendingChanges=changes.length;
    counts.pendingForSelected=changes.filter(t=>ledger.accountKey(connection.environment,t.account_id)===selected.id).length;
    counts.removedChanges=delta.removed.length;
   }
   console.info('SpendCounts '+(delta?'sync ':'cycle ')+JSON.stringify(counts));
  }catch{ /* Diagnostics must never affect sync or expose exception details. */ }
 }
 route('get','overview',req=>{
  const data=read(),view=present(data,req.query);
  if(req.query?.period==='cycle'&&!req.query.search&&!req.query.merchant&&!req.query.category&&(!req.query.filter||req.query.filter==='all'))traceActivity(data,view);
  if(calendarSnapshot && req.query?.checkPaid==='1'){
   const matches=view.accounts.filter(a=>a.authorized&&a.mask==='6189');
   if(matches.length===1 && matches[0].id===view.selectedAccountId){
    const spending=view.accounts.filter(a=>a.authorized&&a.mask==='3829');
    view.paidCheck=comparePaidBills(calendarSnapshot(),data.transactions,matches[0],view.today,spending.length===1?spending[0]:null);
   }
  }
  return view;
 });
 route('post','link/start',async req=>{
  requireConfig();if(req.body.launchMode!=='external_browser')throw new BankError('APP_UPDATE_REQUIRED','Update BillsOS from Xcode to connect your bank in the browser, then return to Everyday spending.');const data=read();
  // A retry on this device supersedes its unfinished update for the same Item.
  if(req.body.connectionId)data.sessions=data.sessions.filter(s=>!(s.update && s.phase==='pending' &&
   s.connectionId===req.body.connectionId && s.owner===owner(req) && s.binding===binding(req)));
  const active=data.sessions.filter(s=>s.expiresAt>now().getTime()&&s.phase!=='done');if(active.length>=5)throw new BankError('LINK_LIMIT','Finish or cancel your existing connection first.');
  const id=crypto.randomUUID(),state=crypto.randomBytes(24).toString('hex'),connection=req.body.connectionId?ownedConnection(data,req.body.connectionId):null;
  const input={client_name:'BillsOS',language:'en',country_codes:['US'],user:{client_user_id:'billsos-'+owner(req)},hosted_link:{is_mobile_app:false,url_lifetime_seconds:1800,completion_redirect_uri:'https://billsos-production.up.railway.app/bank-link/complete'+(req.body.returnPlatform==='mac'?'?platform=mac':'')},...(connection?{access_token:connection.accessToken,update:{account_selection_enabled:true},account_filters:{depository:{account_subtypes:['checking','savings']}}}:{products:['transactions'],transactions:{days_requested:365},account_filters:{depository:{account_subtypes:['checking','savings']}}})};
  // External browser flow: Plaid handles browser OAuth; no mobile Universal Link is requested.
  const result=await call('/link/token/create',input),url=new URL(result.hosted_link_url);
  if(typeof result.link_token!=='string'||!Number.isFinite(Date.parse(result.expiration)))throw new BankError('INVALID_RESPONSE','The bank link could not be verified.');
  if(url.protocol!=='https:'||url.hostname!=='secure.plaid.com'||url.username||url.password||url.port)throw new BankError('INVALID_RESPONSE','The bank link could not be verified.');
  data.sessions=data.sessions.filter(s=>s.expiresAt>now().getTime()||s.phase==='exchanged').slice(-20);data.sessions.push({id,state,owner:owner(req),binding:binding(req),environment:config().environment,linkToken:result.link_token,expiresAt:Math.min(Date.parse(result.expiration)||Infinity,now().getTime()+1800000),phase:'pending',connectionId:connection?.id||null,update:!!connection});save(data);
  return {launchMode:'external_browser',sessionId:id,state,url:url.href,expiresAt:data.sessions.at(-1).expiresAt,environment:config().environment};
 });
 route('post','link/cancel',req=>{const data=read(),s=sessionFor(data,req);if(s.phase!=='done'){data.sessions=data.sessions.filter(x=>x.id!==s.id);save(data);}return {cancelled:true};});
 async function itemHealthy(connection){
  const {item}=await call('/item/get',{access_token:connection.accessToken});
  if(!item || item.item_id!==connection.itemId || item.error===undefined)
   throw new BankError('INVALID_RESPONSE','Could not verify this bank connection.');
  return item.error===null;
 }
 function restored(data,c){
  c.status='awaiting_sync';
  c.lastError=null;
  c.lastAttemptAt=null;
  c.lastSyncedAt=null;
  c.balanceAttemptAt=null;
  for(const row of data.accounts)if(row.connectionId===c.id)row.balanceError=null;
  for(const session of data.sessions)if(session.update && session.connectionId===c.id)session.phase='done';
 }
 route('post','link/finish',async req=>{
  requireConfig();let data=read(),s=sessionFor(data,req);if(s.phase==='done')return {state:'connected',overview:present(data)};
  if(s.phase==='pending'){
   const details=await call('/link/token/get',{link_token:s.linkToken}),sessions=details.link_sessions||[];
   const tokens=[...new Set(sessions.flatMap(x=>x.results?.item_add_results||[]).map(x=>x.public_token).filter(Boolean))];
   if(s.update){
    const finished=sessions.filter(x=>x.finished_at);
    const success=finished.some(x=>x.on_success || x.results?.item_add_results?.length);
    if(!success){
     if(!finished.length)return {state:'pending'};
     if(finished.every(x=>x.on_exit || x.exit))return {state:'exited'};
     // Update mode can finish without a public token. Verify the original Item.
     const original=ownedConnection(data,s.connectionId);
     if(!await itemHealthy(original))return {state:'pending'};
    }
    s.phase='exchanged';save(data);
   }
   else{
    if(!tokens.length)return {state:sessions.some(x=>x.finished_at)?'exited':'pending'};
    if(tokens.length!==1)throw new BankError('INVALID_RESPONSE','Connect one bank at a time.');
    const result=await call('/item/public_token/exchange',{public_token:tokens[0]});if(!result.access_token||!result.item_id)throw new BankError('INVALID_RESPONSE','Bank authorization could not be verified.');
    const id='plaid:'+config().environment+':'+result.item_id;if(data.connections.some(c=>c.id===id&&!c.disconnected))throw new BankError('DUPLICATE','This bank is already connected.');
    s.connectionId=id;s.phase='exchanged';data.connections=data.connections.filter(c=>c.id!==id).concat({id,itemId:result.item_id,environment:config().environment,accessToken:result.access_token,cursor:'',institution:String(sessions.flatMap(x=>x.results?.item_add_results||[]).find(x=>x.public_token===tokens[0])?.institution?.name||'Connected bank').slice(0,100),status:'connected',createdAt:now().toISOString()});
    try{save(data);}catch(e){try{await call('/item/remove',{access_token:result.access_token});}catch(_){}throw e;}
   }
  }
  const connection=ownedConnection(data,s.connectionId),result=await accountsFor(connection);
  // Only consented USD checking accounts are exposed to the spending ledger.
  const update={added:[],modified:[],removed:[],cursor:connection.cursor||'',updateStatus:'NOT_READY'};
  data=applyBankSync(data,connection,update,result.accounts,now().toISOString());const c=data.connections.find(c=>c.id===connection.id);restored(data,c);
  data.sessions.find(x=>x.id===s.id).phase='done';const supported=result.accounts.some(a=>a.type==='depository'&&a.subtype==='checking'&&a.balances?.iso_currency_code==='USD');if(!supported){c.status='unsupported_accounts';c.lastError='No USD checking accounts were shared. Reconnect and select your everyday checking account.';}store.write(data);return {state:supported?'connected':'no_supported_accounts',overview:present(data)};
 });
 route('post','select',req=>{const data=current(req.body),account=data.accounts.find(a=>a.id===req.body.accountId&&a.authorized);if(!account)throw new BankError('NOT_FOUND','Choose an authorized checking account.');ownedConnection(data,account.connectionId);data.selectedAccountId=account.id;save(data);return present(data);});
 async function syncConnection(data, connection, manual=false) {
  // Each Plaid Item can back both checking accounts. Persist the attempt before
  // contacting Plaid so failures and server restarts also respect the cooldown.
  const at=now();
  const elapsed=at.getTime()-(Date.parse(connection.lastRefreshAttemptAt)||0);
  const refresh=env.PLAID_TRANSACTIONS_REFRESH!=='false' &&
   elapsed >= (manual ? 60000 : 15*60000);
  connection.lastAttemptAt = at.toISOString();
  if(refresh)connection.lastRefreshAttemptAt=connection.lastAttemptAt;
  save(data);
  try {
   const accounts = await accountsFor(connection);
   if(refresh){
    try{
     await call('/transactions/refresh',{access_token:connection.accessToken});
     connection.lastRefreshSuccessAt=now().toISOString();
     connection.refreshUnavailable=false;
    }catch(error){
     // Refresh is optional. Keep the existing cursor and retrieve any already
     // available changes even when the bank declines or takes too long.
     if(!(error instanceof BankError))throw error;
     connection.refreshUnavailable=true;
     console.warn('On-demand transaction refresh unavailable; using regular sync.');
    }
   }
   const update = await collectSync(call, connection);
   const next = applyBankSync(data, connection, update, accounts.accounts, now().toISOString());
   store.write(next);
   try{notifyDeposits(data,next,connection);}catch{console.warn('Direct deposit notification unavailable.');}
   traceActivity(next,null,update,connection);
   if(manual)void compareSpending(next,connection);
   try{importDeposits(data,next,connection);}catch{console.warn('Review new delivery deposits in Match transactions.');}
   return next;
  } catch (error) {
   const latest = read();
   const failed = latest.connections.find(row => row.id === connection.id);
   if(error.code==='ITEM_LOGIN_REQUIRED' && await itemHealthy(failed).catch(()=>false)){
    error=new BankError('ACTIVITY_UNAVAILABLE','Bank connected. Activity could not refresh. Try syncing again later.');
   }
   failed.status = error.code === 'ITEM_LOGIN_REQUIRED' ? 'reconnect_required' : 'refresh_failed';
   failed.lastError = error instanceof BankError ? error.message : 'Refresh failed. Previous activity is still available.';
   save(latest);
   throw error;
  }
 }
 // Balance checks never move a transaction cursor or change the forecast.
 route('post','balance',async req=>{
  requireConfig();
  let data=read(), c=ownedConnection(data,req.body.connectionId);
  const automatic=req.body.automatic===true;
  // The browser can complete while the app stays on Calendar. Reconcile
  // directly with Plaid before relying on a previously stored login error.
  if(c.status==='reconnect_required'){
   if(!await itemHealthy(c)){
    if(automatic)return {changed:false};
    throw new BankError('ITEM_LOGIN_REQUIRED','Reconnect your bank to check the balance.');
   }
   const result=await accountsFor(c);
   data=applyBankSync(data,c,{added:[],modified:[],removed:[],cursor:c.cursor,updateStatus:c.updateStatus},
    result.accounts,now().toISOString());
   c=ownedConnection(data,c.id);
   restored(data,c);
   if(!data.accounts.some(a=>a.connectionId===c.id && a.authorized)){
    c.status='unsupported_accounts';
    c.lastError='No USD checking accounts were shared. Check your account selection.';
   }
   store.write(data);
  }
  const elapsed=now().getTime()-Date.parse(c.balanceAttemptAt);
  if(elapsed < (automatic ? 15 * 60 * 1000 : 60000)){
   if(automatic)return {changed:false};
   throw new BankError('WAIT','Please wait a minute between live balance checks.');
  }
  let rows=data.accounts.filter(a=>a.connectionId===c.id && a.authorized);
  if(!rows.length || !c.accessToken)throw new BankError('NOT_FOUND','No authorized checking account.');
  c.balanceAttemptAt=now().toISOString();
  save(data);
  try{
   // An old per-account filter can exclude a newly shared checking account.
   // Rediscover the pair on the same Item when a live request is due.
   const discover=/^TD\b/i.test(c.institution) && rows.some(a=>['3829','6189'].includes(a.mask)) &&
    !['3829','6189'].every(mask=>rows.some(a=>a.mask===mask));
   const input={access_token:c.accessToken};
   if(!discover)input.options={account_ids:rows.map(a=>a.providerId)};
   const result=await call('/accounts/balance/get',input);
   if(result.item?.item_id!==c.itemId || !Array.isArray(result.accounts))throw new BankError('INVALID_RESPONSE','Could not verify the bank response.');
   if(discover){
    const checking=result.accounts.filter(a=>(['3829','6189'].includes(a.mask)||rows.some(r=>r.providerId===a.account_id)) && a.type==='depository' && a.subtype==='checking' && a.balances?.iso_currency_code==='USD');
    const complete=['3829','6189'].every(mask=>checking.filter(a=>a.mask===mask).length===1);
    if(complete && rows.every(r=>checking.some(a=>a.account_id===r.providerId)) &&
       checking.every(a=>a.account_id && !data.accounts.some(r=>r.connectionId!==c.id && r.providerId===a.account_id)) &&
       new Set(checking.map(a=>a.account_id)).size===checking.length){
     const snapshot=ledger.applySync(data,c,{added:[],modified:[],removed:[],cursor:c.cursor,updateStatus:c.updateStatus},checking,now().toISOString());
     // Only import the account inventory. Activity belongs to the separate sync.
     data.accounts=snapshot.accounts;
     rows=data.accounts.filter(a=>a.connectionId===c.id && a.authorized);
    }
    c.singleChecking=!complete;
   }else c.singleChecking=false;
   const checked=now().toISOString();
   const changes=rows.map(row=>{
    const matches=result.accounts.filter(a=>a.account_id===row.providerId && a.type==='depository' && a.subtype==='checking' && a.balances?.iso_currency_code==='USD');
    const b=matches.length===1 && matches[0].balances;
    if(!b || (b.available==null && b.current==null))return null;
    const cents=value=>value==null?null:ledger.money(value);
    return {availableCents:cents(b.available),currentCents:cents(b.current),verifiedAt:checked,retrievedAt:checked};
   });
   if(!changes.some(Boolean))throw new BankError('NO_BALANCE','The bank did not return a live balance.');
   rows.forEach((row,i)=>{
    if(!changes[i]){row.balanceError='Live balance unavailable. Showing saved data.';return;}
    Object.assign(row,changes[i],{balanceError:null,manualCents:null,manualAt:null});
    // Keep only the first verified morning observation. A later live balance
    // can already include today's bills and must not move the opening target.
    if(row.mask==='6189' && row.availableCents!=null){
     const at=new Date(checked), timeZone='America/New_York';
     const day=at.toLocaleDateString('en-CA',{timeZone});
     const hour=Number(at.toLocaleTimeString('en-US',{timeZone,hour:'2-digit',hourCycle:'h23'}));
     if(hour<12 && (row.openingCheck?.day!==day || row.openingCheck.connectionId!==c.id)){
      row.openingCheck={day,checked,connectionId:c.id,cents:row.availableCents};
     }
    }
   });
  }catch(error){
   // A live-only challenge can occur even when the underlying Item is healthy.
   const liveOnly=error.code==='ITEM_LOGIN_REQUIRED' && await itemHealthy(c).catch(()=>false);
   if(error.code==='ITEM_LOGIN_REQUIRED' && !liveOnly){
    c.status='reconnect_required';
    c.lastError='Reconnect your bank to refresh.';
   }
   const unavailable=['PRODUCT_NOT_ENABLED','INVALID_PRODUCT','ACCESS_NOT_GRANTED','PRODUCT_NOT_SUPPORTED','ADDITIONAL_CONSENT_REQUIRED'].includes(error.code);
   const message=liveOnly?'Bank connected. Live balance unavailable. Showing saved data.':unavailable?'Live balances are unavailable for this Plaid connection.':c.status==='reconnect_required'?c.lastError:'Live check failed. Showing saved data.';
   for(const row of rows)row.balanceError=message;
   save(data);
   throw new BankError(liveOnly?'LIVE_UNAVAILABLE':error instanceof BankError?error.code:'BALANCE_FAILED',message);
  }
  save(data);
  return {changed:true};
 });
 route('post','keep-opening',req=>{
  const data=read();
  const row=data.accounts.find(a=>a.id===req.body.accountId && a.authorized && a.mask==='6189');
  const check=row?.openingCheck;
  if(!check || check.connectionId!==row.connectionId || check.checked!==req.body.checked ||
     check.day!==now().toLocaleDateString('en-CA',{timeZone:'America/New_York'}))
   throw new BankError('STALE','Refresh the calendar to check today’s balance.');
  ownedConnection(data,row.connectionId);
  if(!check.rejected){check.rejected=true;save(data);}
  return {changed:true};
 });
 route('post','manual-balance',req=>{
  const data=current(req.body);
  const row=data.accounts.find(a=>a.id===req.body.accountId && a.authorized);
  if(!row)throw new BankError('NOT_FOUND','Choose an authorized account.');
  ownedConnection(data,row.connectionId);
  const cents=req.body.cents;
  if(cents!==null && (!Number.isSafeInteger(cents)||Math.abs(cents)>99999999999))throw new BankError('INVALID_AMOUNT','Enter a valid balance.');
  row.manualCents=cents;
  row.manualAt=cents===null?null:now().toISOString();
  save(data);
  return {changed:true};
 });
 route('post','sync',async req=>{
  requireConfig();
  const data = read();
  const connection = ownedConnection(data, req.body.connectionId);
  if (now().getTime() - Date.parse(connection.lastAttemptAt) < 60000) {
   throw new BankError('WAIT','Please wait a minute before refreshing this bank again.');
  }
  return present(await syncConnection(data, connection, true), req.body);
 });
 function todayAccounts(data){
  const view=present(data,{period:'cycle'});
  const bills=view.accounts.filter(a=>a.authorized && a.mask==='6189');
  const spending=view.accounts.find(a=>a.authorized && a.id===view.selectedAccountId && a.mask!=='6189');
  return {view,spending,bills:bills.length===1?bills[0]:null};
 }
 // A projection of the encrypted ledger: sync retries, corrections and removals
 // follow the same transaction IDs as Spending. No second copy of deposits.
 const platforms=['Uber','Roadie','Shipt','Spark','Instacart','DoorDash','Grubhub','Amazon Flex','Other'];
 // Apply review rules at read time. Never alter Plaid rows, the spending
 // category, or previously confirmed/ignored deposits to reduce the queue.
 function skipDeliveryReview(t,memo,hint){
  if(t.deliveryReview===true)return null;
  const text=memo.replace(/[_*]+/g,' ');
  const category=String(t.userCategory||'').trim().toLowerCase();
  if(t.userKind==='transfer' || t.providerDetail==='TRANSFER_IN_ACCOUNT_TRANSFER' || /\b(?:internal transfer|transfer between|account to account|(?:transfer|xfer|tfr|trnsfr) (?:from|frm|fr|to) (?:account|acct|checking|savings|chk|sav|td bank|[x#\d]{4,}))\b/i.test(text))
   return 'Account transfer';
  if(/\b(?:refund|reversal|chargeback|cash back|cashback|interest paid|interest credit|rewards redemption)\b/i.test(text))
   return 'Refund, interest or reward';
  // Instant payouts can arrive with Plaid's transfer or wages code.
  if(hint)return null;
  // Household's first delivery day. Set an empty start to review earlier deposits.
  const start=env.DELIVERY_REVIEW_START ?? '2026-12-05';
  if(/^20[0-9]{2}-[0-9]{2}-[0-9]{2}$/.test(start) && t.date<start)return 'Before delivery work began';
  if(category && !['income','delivery income','uncategorized','other','unknown','transfer','transfer in','transfers','internal transfer'].includes(category))
   return 'Already categorized';
  if(ledger.transactionKind(t)==='transfer' || /^(?:transfer|transfer in|transfers|internal transfer)$/.test(category) ||
     /\b(?:zelle|(?:online|mobile|bank|internet|web|external) (?:transfer|xfer|tfr)|(?:transfer|xfer|tfr) (?:from|frm|fr|to))\b/i.test(text))
   return 'Account transfer';
  if(/\b(?:payroll|paycheck|salary|wages|pay roll)\b/i.test(text) ||
     /^(?:payroll|paycheck|salary|wages)$/.test(category) ||
     /^(?:INCOME_WAGES|INCOME_RETIREMENT_PENSION|INCOME_UNEMPLOYMENT)$/.test(t.providerDetail))
   return 'Payroll or benefits';
  if(/^(?:INCOME_INTEREST_EARNED|INCOME_DIVIDENDS)$/.test(t.providerDetail))
   return 'Interest, dividend or transfer';
  if(-t.amountCents>=200000)return 'Deposit of $2,000 or more';
  return null;
 }
 function deliveryReport(data){
  const view=present(data,{period:'cycle'});
  const sources=[], deposits=[], totals=new Map();
  const savings=savingsSources(data);
  for(const mask of new Set(['3829','6189',...savings.map(a=>a.mask)])){
   const checking=['3829','6189'].includes(mask);
   const name=mask==='3829'?'Everyday spending':mask==='6189'?'Bills':'Savings';
   const matches=(checking?view.accounts.concat(savings):savings).filter(a=>a.authorized && a.mask===mask);
   const account=matches.length===1?matches[0]:null;
   const c=account && view.connections.find(c=>c.id===account.connectionId);
   sources.push({mask,name,status:c?.status||(matches.length?'ambiguous':'unavailable'),syncedAt:c?.lastSyncedAt||null});
   if(!account || !c || c.status==='disconnected')continue;
   for(const t of (checking?data.transactions:data.deliverySavings.transactions)){
    if(t.accountId!==account.id || t.connectionId!==c.id || t.active===false || t.amountCents>=0 || t.date>view.today)continue;
    const label=String(t.userCategory||'').trim().toLowerCase();
    const automatic=automaticPlatform(t,account.institution);
    const existing=!!automatic || label==='delivery income' && ledger.transactionKind(t)==='income';
    const platform=automatic || (existing && platforms.includes(t.deliveryPlatform)?t.deliveryPlatform:null);
    const merchant=t.merchant||t.description||'Deposit';
    const memo=merchant+' '+(t.description||'');
    const hint=platforms.slice(0,-1).find(p=>new RegExp('\\b'+p.replace(' ','\\s*')+'\\b','i').test(memo))||null;
    const skipReason=existing || t.deliveryIgnored ? null : skipDeliveryReview(t,memo,hint);
    const state=existing?'confirmed':t.deliveryIgnored || skipReason?'excluded':'review';
    const cents=-t.amountCents;
    const day=new Date(t.date+'T12:00:00Z');
    day.setUTCDate(day.getUTCDate()-day.getUTCDay());
    const week=day.toISOString().slice(0,10),month=t.date.slice(0,7);
    deposits.push({id:t.id,mask,accountName:name,pending:t.pending===true,date:t.date,month,week,merchant,description:t.description,cents,state,platform,hint,skipReason});
    if(!existing)continue;
    for(const key of ['all',month,week]){
     const group=totals.get(key)||{key,cents:0,pendingCents:0,count:0,byPlatform:{},byAccount:{}};
     const name=platform||'Unassigned';
     group.byAccount[mask]=(group.byAccount[mask]||0)+cents;
     group.cents+=cents;
     if(t.pending)group.pendingCents+=cents;
     group.count++;
     group.byPlatform[name]=(group.byPlatform[name]||0)+cents;
     totals.set(key,group);
    }
   }
  }
  deposits.sort((a,b)=>b.date.localeCompare(a.date)||a.id.localeCompare(b.id));
  const goals=Object.entries(data.deliveryGoals||{}).map(([month,targetCents])=>{
   const earnedCents=totals.get(month)?.cents||0;
   return {month,targetCents,earnedCents,remainingCents:Math.max(0,targetCents-earnedCents),
    surplusCents:Math.max(0,earnedCents-targetCents)};
  });
  return {revision:data.revision,today:view.today,platforms,sources,deposits,totals:[...totals.values()],goals};
 }
 // Compare only the edited month's goal so an unrelated bank refresh does
 // not invalidate a draft. No forecast or transaction is written by this route.
 route('post','delivery-goal',req=>{
  const {month,targetCents,previousCents}=req.body||{};
  if(typeof month!=='string' || !/^20[0-9]{2}-(0[1-9]|1[0-2])$/.test(month) ||
     (targetCents!==null && (!Number.isSafeInteger(targetCents)||targetCents<1||targetCents>9999999999))){
   throw new BankError('INVALID_GOAL','Choose a month and enter a positive amount in dollars and cents.');
  }
  const data=read();
  data.deliveryGoals??={};
  if((data.deliveryGoals[month]??null)!==previousCents)
   throw new BankError('STALE','This goal changed on another device. Review the updated amount before saving.');
  if(targetCents===null)delete data.deliveryGoals[month];
  else data.deliveryGoals[month]=targetCents;
  save(data);
  return deliveryReport(data);
 });
 route('get','delivery',()=>deliveryReport(read()));
 route('post','delivery',req=>{
  const data=current(req.body);
  const {id,choice}=req.body;
  if(![...platforms,'review','excluded'].includes(choice))throw new BankError('INVALID_INPUT','Choose a delivery platform.');
  const deposit=deliveryReport(data).deposits.find(row=>row.id===id);
  if(!deposit)throw new BankError('NOT_FOUND','This deposit changed. Check the refreshed list.');
  const t=data.transactions.find(row=>row.id===id) || data.deliverySavings?.transactions.find(row=>row.id===id);
  delete t.deliveryReview;
  if(platforms.includes(choice)){
   if(!t.deliveryPlatform && deposit.state!=='confirmed'){
    t.beforeDelivery={kind:t.userKind||null,category:t.userCategory||null};
   }
   t.deliveryReviewed=false;
   t.deliveryPlatform=choice;
   t.userKind='income';
   t.userCategory='Delivery income';
   delete t.deliveryIgnored;
  }else{
   if(deposit.state==='confirmed'){
    t.userKind=t.beforeDelivery?.kind||null;
    t.userCategory=t.beforeDelivery?.category||null;
   }
   delete t.deliveryPlatform;
   delete t.beforeDelivery;
   t.deliveryIgnored=choice==='excluded';
   if(choice==='review')t.deliveryReview=true;
  }
  save(data);
  return deliveryReport(data);
 });
 route('get','today',()=>{
  const data=read(), {view,spending,bills}=todayAccounts(data);
  const accounts=[], posted=[];
  for(const [role,a] of [['Spending',spending],['Bills',bills]]){
   if(!a)continue;
   const c=view.connections.find(x=>x.id===a.connectionId);
   if(!c || c.status==='disconnected')continue;
   const activityOK=c.status==='connected' && !!c.lastSyncedAt && c.updateStatus!=='NOT_READY';
   accounts.push({role,mask:a.mask,activityOK,syncedAt:c.lastSyncedAt||null});
   for(const t of data.transactions){
    if(t.accountId!==a.id || t.connectionId!==a.connectionId || t.active===false ||
       t.pending || t.date!==view.today || Math.abs(t.amountCents)<5000)continue;
    posted.push({role,mask:a.mask,merchant:t.merchant||t.description||'Transaction',amountCents:t.amountCents});
   }
  }
  posted.sort((a,b)=>Math.abs(b.amountCents)-Math.abs(a.amountCents));
  const funding=view.latestFunding;
  const recent=value=>{
   const age=now().getTime()-Date.parse(value);
   return age>=0 && age<7200000;
  };
  const eligible=spending && spending.availableCents!=null && !spending.balanceError && recent(spending.verifiedAt) &&
   accounts.some(a=>a.role==='Spending' && a.activityOK && recent(a.syncedAt));
  return {today:view.today,accounts,posted,spending:spending?{
   connectionId:spending.connectionId,availableCents:spending.availableCents,checkedAt:spending.verifiedAt||null,
   eligible:!!eligible,fundedOn:funding?.date||null,fundedCents:funding?.totalCents||0
  }:null};
 });
 route('post','sync-on-login',async req=>{
  if (!config().configured) return { changed: false };
  const data = read();
  const selected = req.body.role==='bills' ? todayAccounts(data).bills : sharedChecking(data)?.spending ?? data.accounts.find(account => account.id === data.selectedAccountId && account.authorized);
  const connection = selected && data.connections.find(row => row.id === selected.connectionId &&
   row.environment === config().environment && !row.disconnected);
  if (!connection?.accessToken || !['connected','awaiting_sync','refresh_failed'].includes(connection.status)) {
   return { changed: false };
  }
  const cooldown = req.body.manual===true ? 60000 : 5 * 60 * 1000;
  const lastActivity = Math.max(Date.parse(connection.lastSyncedAt) || 0, Date.parse(connection.lastAttemptAt) || 0);
  if (now().getTime() - lastActivity < cooldown) return { changed: false };

  // The sync records provider errors for Spending to display, while login remains independent.
  await syncConnection(data, connection, req.body.manual===true);
  return { changed: true };
 });
 route('post','merchant-rule',req=>{
  const data=current(req.body),environment=config().environment;
  const rule=ledger.merchantRules(data,environment).find(r=>r.key===req.body.key);
  if(!rule)throw new BankError('INVALID_INPUT','Choose an existing merchant rule.');
  const error=ledger.setMerchantRule(data,environment,rule.merchant,req.body.category,req.body.mode);
  if(error)throw new BankError('INVALID_INPUT',error);
  save(data);
  return {revision:data.revision,categoryTree:ledger.categoryCatalog(data,environment),merchantRules:ledger.merchantRules(data,environment)};
 });
 route('post','category/remove',req=>{
  const data=current(req.body),environment=config().environment;
  const error=ledger.removeCategory(data,environment,req.body);
  if(error)throw new BankError('INVALID_INPUT',error);
  save(data);
  return {revision:data.revision,categoryTree:ledger.categoryCatalog(data,environment),merchantRules:ledger.merchantRules(data,environment)};
 });
 route('post','category',req=>{
  const data=current(req.body),environment=config().environment;
  const error=ledger.editCategory(data,environment,req.body);
  if(error)throw new BankError('INVALID_INPUT',error);
  save(data);
  return {revision:data.revision,categoryTree:ledger.categoryCatalog(data,environment),merchantRules:ledger.merchantRules(data,environment)};
 });
 route('post','transaction',req=>{const data=current(req.body),t=data.transactions.find(t=>t.id===req.body.id);if(!t)throw new BankError('NOT_FOUND','Choose a spending transaction.');
  const category=ledger.categoryReference(ledger.categoryCatalog(data,config().environment),req.body.category);
  if(req.body.review===true){
   const view=present(data,{period:'cycle'});
   if(!view.reviewItem||t.id!==view.reviewItem.id||t.accountId!==view.selectedAccountId||
      !view.categoryTree.some(i=>i.key===category&&i.parent))
    throw new BankError('INVALID_INPUT','Refresh and choose a current subcategory.');
   // Preserve delivery metadata, bank kind and visibility.
   if(category==='Delivery income'){
    if(t.amountCents>=0)throw new BankError('INVALID_INPUT','Delivery income requires a deposit.');
    t.userKind='income';
    t.deliveryReviewed=true;
   }else if(t.deliveryPlatform){
    delete t.deliveryPlatform;
    delete t.beforeDelivery;
   }
   t.userCategory=category;
   t.spendingReview={category,cents:t.amountCents,merchant:t.merchant};
   save(data);
   return present(data,{period:'cycle'});
  }
  if(req.body.alwaysCategorize===true){
   const env=config().environment;
   if(!ledger.purchase(t)||req.body.kind!=='expense'||!data.connections.some(c=>c.id===t.connectionId&&c.environment===env&&!c.disconnected))throw new BankError('INVALID_INPUT','Choose an active purchase.');
   const error=ledger.setMerchantRule(data,env,t.merchant,category,'always');
   if(error)throw new BankError('INVALID_INPUT',error);
  }
  if(Object.hasOwn(req.body,'hiddenFromCategories')){
   const hidden=req.body.hiddenFromCategories;
   if(typeof hidden!=='boolean'||t.active===false)throw new BankError('INVALID_INPUT','Choose an active transaction and visibility.');
   t.hiddenFromCategories=hidden;
   // A visibility-only edit must not pin a bank-assigned category or kind.
   if(!Object.hasOwn(req.body,'category')&&!Object.hasOwn(req.body,'kind')){
    save(data);
    return present(data,req.body);
   }
  }
  const kind=req.body.kind;if(category.length>80||!['expense','transfer','income','credit'].includes(kind)||(kind==='expense'&&t.amountCents<0)||(kind==='credit'&&t.amountCents>0)||(kind==='income'&&t.amountCents>=0))throw new BankError('INVALID_INPUT','Choose a valid category and transaction kind.');if(kind!=='income' || category.toLowerCase()!=='delivery income'){
   delete t.deliveryPlatform;
   delete t.beforeDelivery;
  }else delete t.deliveryIgnored;
  t.userCategory=category||null;t.userKind=kind;save(data);return present(data,req.body);});
 route('post','disconnect',async req=>{requireConfig();const data=current(req.body),c=ownedConnection(data,req.body.connectionId);await call('/item/remove',{access_token:c.accessToken});delete c.accessToken;c.disconnected=true;for(const a of data.deliverySavings?.accounts||[])if(a.connectionId===c.id)a.authorized=false;c.status='disconnected';data.accounts=data.accounts.map(a=>a.connectionId===c.id?{...a,authorized:false}:a);data.sessions=data.sessions.filter(s=>s.connectionId!==c.id);save(data);return present(data);});
}
module.exports={updateMatchedAmount,adjustCalendar,comparePaidBills,register,configuration,client,collectSync,BankError};
