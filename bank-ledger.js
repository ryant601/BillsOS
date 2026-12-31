'use strict';
// Bank activity is deliberately independent of bills.json and calendar projections.
const crypto=require('node:crypto'),fs=require('node:fs'),path=require('node:path');
const empty=()=>({schema:1,revision:0,connections:[],accounts:[],transactions:[],sessions:[],selectedAccountId:null});
function money(value){if(value==null||value===''||!/^[-+]?\d+(\.\d{1,2})?$/.test(String(value)))throw Error('Bank returned an invalid amount.');const n=Math.round(Number(value)*100);if(!Number.isSafeInteger(n))throw Error('Bank amount exceeds supported limits.');return n;}
function keyFrom(value){const key=Buffer.from(String(value||''),'base64');if(key.length!==32||key.toString('base64')!==String(value||''))throw Error('Bank storage needs a valid encryption key.');return key;}
function storage(directory,keyValue){
 const file=path.join(directory,'bank-ledger.enc');
 return {read(){if(!fs.existsSync(file))return empty();const key=keyFrom(keyValue()),blob=JSON.parse(fs.readFileSync(file,'utf8'));if(blob.version!==1)throw Error('Unsupported bank storage format.');const decipher=crypto.createDecipheriv('aes-256-gcm',key,Buffer.from(blob.iv,'base64'));decipher.setAAD(Buffer.from('BillsOS.bank-ledger.v1'));decipher.setAuthTag(Buffer.from(blob.tag,'base64'));const data=JSON.parse(Buffer.concat([decipher.update(Buffer.from(blob.data,'base64')),decipher.final()]).toString('utf8'));if(data.schema!==1||!['connections','accounts','transactions','sessions'].every(k=>Array.isArray(data[k])))throw Error('Bank storage could not be read.');return data;},
 write(data){const key=keyFrom(keyValue()),iv=crypto.randomBytes(12),cipher=crypto.createCipheriv('aes-256-gcm',key,iv);cipher.setAAD(Buffer.from('BillsOS.bank-ledger.v1'));const encrypted=Buffer.concat([cipher.update(JSON.stringify(data),'utf8'),cipher.final()]);fs.mkdirSync(directory,{recursive:true});const temp=file+'.'+crypto.randomUUID()+'.tmp';try{fs.writeFileSync(temp,JSON.stringify({version:1,iv:iv.toString('base64'),tag:cipher.getAuthTag().toString('base64'),data:encrypted.toString('base64')}),{mode:0o600});fs.renameSync(temp,file);fs.chmodSync(file,0o600);}finally{if(fs.existsSync(temp))fs.unlinkSync(temp);}return data;}};
}
function accountKey(environment,id){return 'plaid:'+environment+':'+id;}
function normalizeTransaction(row,connection){
 if(!row||typeof row.transaction_id!=='string'||row.transaction_id.length>200||typeof row.account_id!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(row.date||'')||!Number.isFinite(Date.parse(row.date))||new Date(row.date).toISOString().slice(0,10)!==row.date||!['USD',null,undefined].includes(row.iso_currency_code))throw Error('Bank returned unsupported transaction data.');
 const amountCents=money(row.amount),id=accountKey(connection.environment,row.account_id)+':'+row.transaction_id;
 return {id,providerId:row.transaction_id,accountId:accountKey(connection.environment,row.account_id),connectionId:connection.id,date:row.date,amountCents,merchant:String(row.merchant_name||row.name||'Transaction').slice(0,250),description:String(row.name||'').slice(0,500),pending:row.pending===true,pendingProviderId:row.pending_transaction_id||null,providerCategory:row.personal_finance_category?.primary||'UNCATEGORIZED',providerDetail:row.personal_finance_category?.detailed||'',active:true};
}
function applySync(data,connection,update,accounts,now,subtype='checking'){
 const known=new Set(accounts.filter(a=>a.type==='depository'&&a.subtype===subtype&&a.balances?.iso_currency_code==='USD').map(a=>a.account_id));
 // Carry pending classifications only on first import. Later corrections
 // must retain edits made against the posted transaction itself.
 const existing=new Map(data.transactions.filter(t=>t.connectionId===connection.id).map(t=>[t.id,t]));
 const match=update.added.length||update.modified.length?ruleLookup(merchantRules(data,connection.environment)):null;
 const next=structuredClone(data),incoming=new Map([...update.added,...update.modified].filter(r=>known.has(r.account_id)).map(r=>{
  const t=normalizeTransaction(r,connection);
  const pending=t.pendingProviderId && !existing.has(t.id) && data.transactions.find(p=>
   p.connectionId===connection.id && p.accountId===t.accountId && p.providerId===t.pendingProviderId);
  if(pending){
   for(const key of ['userCategory','userKind','deliveryPlatform','deliveryIgnored','deliveryReview','beforeDelivery','hiddenFromCategories','spendingReview']){
    if(Object.hasOwn(pending,key))t[key]=structuredClone(pending[key]);
   }
  }
  const prior=existing.get(t.id);
  // Preserve authorization time across pending replacements and edits.
  const timestamp=value=>typeof value==='string'&&value.includes('T')&&Number.isFinite(Date.parse(value))?Date.parse(value):null;
  t.authorizedAt=timestamp(r.authorized_datetime)??prior?.authorizedAt??pending?.authorizedAt??null;
  t.activityAt=t.authorizedAt??timestamp(r.datetime)??prior?.activityAt??pending?.activityAt??null;
  t.firstSeenAt=prior?.firstSeenAt??pending?.firstSeenAt??Date.parse(now);

  // Some banks update a pending row in place instead of replacing its ID.
  if(!prior||prior.pending||(prior.ruleCategory&&
      (merchantKey(prior)!==merchantKey(t)||amountGroup(prior)!==amountGroup(t)||!purchase(t)))){
   if(prior){t.ruleCategory=null;t.ruleSource=null;}
   const rule=prior?.userCategory?null:match(t);
   if(rule&&rule.mode!=='suggest'){
    t.ruleCategory=rule.category;
    t.ruleSource=rule.mode;
   }
  }
  return [t.id,t];
 }));
 const removed=new Set(update.removed.map(r=>r.transaction_id));
 // A delayed update for the pending version must not resurrect it after posting.
 for(const t of data.transactions){
  if(t.connectionId===connection.id && !t.pending && t.pendingProviderId)removed.add(t.pendingProviderId);
 }
 for(const t of incoming.values())if(!t.pending&&t.pendingProviderId)removed.add(t.pendingProviderId);
 for(const t of incoming.values())if(removed.has(t.providerId))t.active=false;
 next.transactions=next.transactions.map(t=>{if(t.connectionId!==connection.id)return t;if(incoming.has(t.id)){const value={...t,...incoming.get(t.id)};incoming.delete(t.id);return value;}return removed.has(t.providerId)?{...t,active:false}:t;});next.transactions.push(...incoming.values());
 // Keep accounts and history when consent is narrowed, but exclude them from active totals.
 next.accounts=next.accounts.map(a=>a.connectionId===connection.id?{...a,authorized:false}:a);
 for(const a of accounts){if(!known.has(a.account_id))continue;const id=accountKey(connection.environment,a.account_id),old=next.accounts.find(x=>x.id===id),row={...old,id,providerId:a.account_id,connectionId:connection.id,name:String(a.name||'Checking').slice(0,150),mask:String(a.mask||'').slice(-4),institution:connection.institution||'Connected bank',currency:'USD',authorized:true,availableCents:a.balances.available==null?null:money(a.balances.available),currentCents:a.balances.current==null?null:money(a.balances.current),retrievedAt:now};
  // A transaction sync can return older cached balances than our last live check.
  if(old?.connectionId===connection.id && old.verifiedAt){
   row.availableCents=old.availableCents;
   row.currentCents=old.currentCents;
   row.retrievedAt=old.verifiedAt;
  }
  next.accounts=next.accounts.filter(x=>x.id!==id).concat(row);}
 const c=next.connections.find(x=>x.id===connection.id);c.cursor=update.cursor;c.lastSyncedAt=now;c.status='connected';c.lastError=null;c.updateStatus=update.updateStatus;
 if(!next.selectedAccountId&&next.accounts.filter(a=>a.authorized).length===1)next.selectedAccountId=next.accounts.find(a=>a.authorized).id;
 next.revision++;return next;
}
function transactionKind(t){
 if(t.userKind==='transfer')return 'transfer';
 if(t.amountCents<0&&['income','credit'].includes(t.userKind))return t.userKind;
 if(t.amountCents>=0&&t.userKind==='expense')return 'expense';
 if(t.amountCents<0&&t.providerCategory==='INCOME')return 'income';
 if(/^TRANSFER_(IN|OUT)$/.test(t.providerCategory))return 'transfer';
 return t.amountCents<0?'credit':'expense';
}
function isWholeDollarFuel(t){
 return t.amountCents>0&&t.amountCents%100===0&&transactionKind(t)==='expense'&&(/\b(?:quick\s*che(?:c?k)|wawa|7[\s-]*eleven|seven[\s-]*eleven)\b|^7\s*\/\s*11\b/i).test(String(t.merchant||''));
}
// Learn only from explicit, posted purchase labels. Never train on our own output.
// Compare labels only within a saved transaction or its bank-linked replacement.
// Never use this key to infer that separate purchases are the same transaction.
function sameReviewMerchant(saved,current){
 if(saved===current)return true;
 const clean=name=>categoryKey(name).normalize('NFKC')
  .replace(/^(?:(?:pending|pos purchase|debit card purchase|checkcard)[\s:*-]+)+/u,'')
  .replace(/\s*#\s*\d+\s*$/u,'')
  .replace(/[^\p{L}\p{N}]/gu,'');
 const key=clean(saved);
 return !!key&&key===clean(current);
}
function merchantKey(t){
 const key=categoryKey(t.merchant);
 return /^(transaction|purchase|unknown|debit card purchase|pos purchase|debit card|payment|other|n\/a)$/.test(key)?'':key;
}
function purchase(t){
 return t.active!==false&&t.amountCents>0&&transactionKind(t)==='expense'&&!!merchantKey(t);
}
function eligibleCategory(key){
 return !!key&&!['uncategorized','other','unknown','income','delivery income','transfer','transfer in','transfer out'].includes(categoryKey(key));
}
function amountGroup(t){
 if(!/\b(?:quick\s*che(?:c?k)|wawa|7[\s-]*eleven|seven[\s-]*eleven)\b|^7\s*\/\s*11\b/i.test(t.merchant))return '';
 return t.amountCents%100===0?'Whole dollars':'With cents';
}
function merchantRules(data,environment){
 const connections=new Set(data.connections.filter(c=>c.environment===environment&&!c.disconnected).map(c=>c.id));
 const redirects=categoryRedirects(data,environment);
 const settings=new Map((data.merchantSettings?.[environment]||[]).map(r=>[r.key,r]));
 const groups=new Map(),rules=[];
 for(const t of data.transactions){
  if(!t.userCategory||t.pending||t.hiddenFromCategories||!connections.has(t.connectionId)||!purchase(t))continue;
  const key=merchantKey(t),scope=amountGroup(t),category=redirects.get(categoryKey(t.userCategory))||t.userCategory;
  if(settings.has(key)||!eligibleCategory(category))continue;
  const id=JSON.stringify([key,scope]);
  if(!groups.has(id))groups.set(id,{key,scope,merchant:t.merchant,counts:new Map(),total:0});
  const group=groups.get(id),k=categoryKey(category);
  const vote=group.counts.get(k)||{category,count:0};
  vote.count++;group.total++;group.counts.set(k,vote);
 }
 for(const {key,scope,merchant,counts,total} of groups.values()){
  const {category,count}=[...counts.values()].sort((a,b)=>b.count-a.count)[0];
  if(count<2||count/total<2/3)continue;
  rules.push({key,scope,merchant,category,count,total,mode:count===total&&count>=3?'learned':'suggest'});
 }
 for(const r of settings.values()){
  const category=redirects.get(categoryKey(r.category))||r.category;
  rules.push({...r,category,scope:'',mode:eligibleCategory(category)?'always':'off'});
 }
 return rules.sort((a,b)=>a.merchant.localeCompare(b.merchant));
}
function ruleLookup(rules){
 const index=new Map(rules.map(r=>[JSON.stringify([r.key,r.scope]),r]));
 return t=>{
  if(!purchase(t)||t.userCategory)return;
  const key=merchantKey(t);
  const rule=index.get(JSON.stringify([key,'']))||index.get(JSON.stringify([key,amountGroup(t)]));
  if(rule&&rule.mode!=='off')return rule;
 };
}
function setMerchantRule(data,environment,merchant,category,mode){
 const key=merchantKey({merchant});
 if(!key||!['always','off','learn'].includes(mode))return 'Choose a merchant and rule.';
 if(mode==='always'&&(!eligibleCategory(category)||!categoryCatalog(data,environment).some(i=>i.key===category)))return 'Choose a spending category.';
 const settings=data.merchantSettings??={};
 settings[environment]=(settings[environment]||[]).filter(r=>r.key!==key);
 if(mode!=='learn')settings[environment].push({key,merchant,category:mode==='always'?category:''});
}
function categoryName(t){
 if(t.userCategory)return t.userCategory;
 if(transactionKind(t)==='income')return 'Income';
 if(isWholeDollarFuel(t))return 'Fuel';
 const detail=String(t.providerDetail||'');
 if(detail.includes('GROCERIES'))return 'Groceries';
 if(detail.includes('GAS_STATIONS'))return 'Fuel';
 if(detail.includes('COFFEE'))return 'Coffee';
 if(detail.includes('FAST_FOOD'))return 'Fast Food';
 if(detail.includes('RESTAURANTS'))return 'Dining';
 return ({FOOD_AND_DRINK:'Food & drink',GENERAL_MERCHANDISE:'Shopping',TRANSPORTATION:'Transportation',ENTERTAINMENT:'Entertainment',PERSONAL_CARE:'Personal care',HOME_IMPROVEMENT:'Home',GENERAL_SERVICES:'Services',RENT_AND_UTILITIES:'Bills & utilities',MEDICAL:'Health',TRAVEL:'Travel',UNCATEGORIZED:'Uncategorized'})[t.providerCategory]||String(t.providerCategory).replaceAll('_',' ').toLowerCase();
}
const dayShift=(date,n)=>new Date(Date.parse(date+'T12:00:00Z')+n*86400000).toISOString().slice(0,10);
function categoryKey(name){
 return String(name||'').trim().replace(/\s+/g,' ').toLowerCase();
}
// A transfer assigned to a spending category can repay an earlier charge.
// Keep the charge in the same 14-day window instead of starting a new cycle.
function fundingTransfers(all){
 const lastDebit=new Map(),funding=new Set();
 const ordered=all.filter(t=>!t.pending).sort((a,b)=>a.date.localeCompare(b.date)||b.amountCents-a.amountCents);
 for(const t of ordered){
  const key=categoryKey(t.category);
  if(t.amountCents>0)lastDebit.set(key,t.date);
  if(t.kind!=='transfer'||t.amountCents>=0)continue;
  const debit=lastDebit.get(key);
  if(t.userCategory && debit && debit>=dayShift(t.date,-13))continue;
  funding.add(t.id);
 }
 return funding;
}
function netByCategory(rows){
 const groups=new Map();
 for(const t of rows){
  if(t.pending || t.hiddenFromCategories || !t.amountCents)continue;
  const key=categoryKey(t.category);
  const group=groups.get(key)||{name:t.category.trim(),outflowCents:0,inflowCents:0,amountCents:0};
  if(t.amountCents>0)group.outflowCents+=t.amountCents;
  else group.inflowCents-=t.amountCents;
  group.amountCents+=t.amountCents;
  groups.set(key,group);
 }
 // Deposits alone belong in income and transfers. Keep fully offset and
 // over-reimbursed spending categories visible even without a chart slice.
 return [...groups.values()].filter(g=>g.outflowCents>0)
  .sort((a,b)=>b.amountCents-a.amountCents || a.name.localeCompare(b.name));
}
// Stable keys remain on transactions so renames never change funding or delivery rules.
function categoryRedirects(data,environment){
 return new Map((data.categoryMerges?.[environment]||[]).map(({from,to})=>[categoryKey(from),to]));
}
// Older apps render the category field verbatim. Keep generated identifiers
// separate from display strings and accept both when filtering or saving.
const generatedCategory=value=>/^custom-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(value);
function categoryReference(tree,value){
 const input=String(value||'').trim();
 if(!input)return '';
 const exact=tree.find(i=>categoryKey(i.key)===categoryKey(input));
 if(exact)return generatedCategory(exact.key)?exact.key:input;
 const matches=tree.filter(i=>generatedCategory(i.key)&&categoryKey(i.label)===categoryKey(input));
 return matches.length===1?matches[0].key:input;
}
function categoryCatalog(data,environment){
 const removed=categoryRedirects(data,environment);
 const defaults=['Fuel','Groceries','Dining','Fast Food','Coffee','Shopping','Misc','Household','Home','Personal care','Transportation','Entertainment','Travel','Health','Gifts','Kids & activities','Bills & utilities','Uncategorized','Income','Delivery income'];
 const parents=new Map([['Groceries','Shopping'],['Misc','Shopping'],['Fast Food','Dining']]);
 const nodes=new Map();
 function add(key){
  if(key && !removed.has(categoryKey(key)) && !nodes.has(categoryKey(key)))nodes.set(categoryKey(key),{key,name:generatedCategory(key)?'Uncategorized':key,parent:parents.get(key)||''});
 }
 defaults.forEach(add);
 for(const item of data.categorySettings?.[environment]||[])nodes.set(categoryKey(item.key),{...item});
 const connections=new Set(data.connections.filter(c=>c.environment===environment).map(c=>c.id));
 for(const t of data.transactions)if(connections.has(t.connectionId)&&t.active!==false){add(categoryName(t));if(t.ruleCategory)add(t.ruleCategory);}
 const delivery=nodes.get('delivery income'),income=nodes.get('income');
 if(delivery&&income&&!income.parent&&!delivery.parent&&![...nodes.values()].some(i=>i.parent===delivery.key))
  delivery.parent=income.key;
 // Keep transfer and refund choices available for non-purchase activity.
 for(const name of ['Transfers','Refunds'])add(name);
 // Offer a starting choice where the household has no children yet.
 for(const [parent,name] of Object.entries({Transfers:'Between accounts',Refunds:'Returned purchase',Fuel:'Gasoline',Dining:'Restaurants',Income:'Paycheck',Household:'Supplies',Home:'Repairs',Transportation:'Parking',Entertainment:'Streaming',Health:'Pharmacy',Travel:'Lodging','Bills & utilities':'Utilities','Personal care':'Haircuts',Gifts:'Presents','Kids & activities':'Activities',Coffee:'Coffee shops'})){
  const root=nodes.get(categoryKey(parent));
  if(root&&!root.parent&&!nodes.has(categoryKey(name))&&!removed.has(categoryKey(name))&&
     ![...nodes.values()].some(i=>i.parent===root.key&&(!['Dining','Income'].includes(parent)||categoryKey(i.name)===categoryKey(name))))
   nodes.set(categoryKey(name),{key:name,name,parent:root.key});
 }
 return [...nodes.values()].map(item=>({...item,label:item.parent?nodes.get(categoryKey(item.parent)).name+' › '+item.name:item.name}))
  .sort((a,b)=>a.label.localeCompare(b.label));
}
function editCategory(data,environment,{key='',name,parent=''}){
 const items=categoryCatalog(data,environment);
 name=typeof name==='string'?name.trim().replace(/\s+/g,' '):'';
 if(!name||name.length>80||name.includes('›'))return 'Enter a name of up to 80 characters without ›.';
 if(key&&!items.some(i=>i.key===key))return 'Choose an existing category.';
 if(parent&&(!items.some(i=>i.key===parent&&!i.parent)||parent===key||(key&&items.some(i=>i.parent===key))))return 'Choose a top-level parent. Move any children first.';
 if(items.some(i=>i.key!==key&&i.parent===parent&&categoryKey(i.name)===categoryKey(name)))return 'That name is already used at this level.';
 if(!key)key=categoryRedirects(data,environment).has(categoryKey(name))||items.some(i=>categoryKey(i.key)===categoryKey(name))?'custom-'+crypto.randomUUID():name;
 data.categorySettings??={};
 data.categorySettings[environment]=items.filter(i=>i.key!==key).map(({key,name,parent})=>({key,name,parent}));
 data.categorySettings[environment].push({key,name,parent});
}
function removeCategory(data,environment,{key,destination}){
 const items=categoryCatalog(data,environment);
 const protectedKeys=['Income','Delivery income','Uncategorized'];
 if(!items.some(i=>i.key===key)||protectedKeys.includes(key))return 'Choose a removable category.';
 if(items.some(i=>i.parent===key))return 'Move the subcategories first.';
 if(!items.some(i=>i.key===destination)||key===destination||['Income','Delivery income'].includes(destination))return 'Choose a different spending category.';
 // Keep a single hop even when the target is later merged again.
 const merges=data.categoryMerges??={};
 merges[environment]=(merges[environment]||[]).map(m=>m.to===key?{...m,to:destination}:m);
 merges[environment].push({from:key,to:destination});
 data.categorySettings??={};
 data.categorySettings[environment]=items.filter(i=>i.key!==key).map(({key,name,parent})=>({key,name,parent}));
}
// Use the same transfer boundary and 14-day cap as the archive. Include
// calendar days without purchases in the denominator, even across DST.
function comparePeriods(all,fundingIds,tree,start,end,connection){
 const duration=(a,b)=>1+(Date.parse(b)-Date.parse(a))/86400000;
 if(duration(start,end)>14||connection?.updateStatus!=='HISTORICAL_UPDATE_COMPLETE')return null;
 const priorEnd=dayShift(start,-1),limit=dayShift(start,-14);
 const transfer=all.find(t=>t.date<=priorEnd&&fundingIds.has(t.id));
 const priorStart=transfer&&transfer.date>limit?transfer.date:limit;
 if(!all.some(t=>t.date<=priorStart&&!t.pending))return null;
 const byKey=new Map(tree.map(i=>[categoryKey(i.key),i]));
 const purchases=all.filter(t=>t.date>=priorStart&&t.date<=end&&!t.pending&&t.kind==='expense'&&t.amountCents>0);
 function compare(selectedEnd,previousEnd){
  const groups=new Map();
  function summarize(from,through,side){
   let cents=0,count=0;
   for(const t of purchases){
    if(t.date<from||t.date>through)continue;
    cents+=t.amountCents;
    count++;
    const item=byKey.get(categoryKey(t.category));
    const parent=item?.parent?byKey.get(categoryKey(item.parent)):item;
    const key=t.hiddenFromCategories?null:categoryKey(parent?.key||t.category);
    const group=groups.get(key)||{name:key===null?'Hidden purchases':parent?.name||t.category,selected:0,previous:0};
    group[side]+=t.amountCents;
    groups.set(key,group);
   }
   return {start:from,end:through,days:duration(from,through),cents,count};
  }
  const selected=summarize(start,selectedEnd,'selected');
  const previous=summarize(priorStart,previousEnd,'previous');
  const categories=[...groups.values()].map(g=>({...g,delta:g.selected-g.previous}))
   .sort((a,b)=>Math.abs(b.delta)-Math.abs(a.delta)||a.name.localeCompare(b.name));
  return {selected,previous,categories};
 }
 const full=compare(end,priorEnd);
 const days=Math.min(full.selected.days,full.previous.days);
 const matched=full.selected.days===full.previous.days?null:compare(dayShift(start,days-1),dayShift(priorStart,days-1));
 return {full,matched};
}
// Review starts on the launch date in bank-local calendar days. Never age
// outstanding rows out of the queue when a new spending cycle starts.
const reviewStart='2026-12-20';
function spendingHistory(all,tree,today,match,complete){
 const since=new Date(today.slice(0,7)+'-01T12:00:00Z');
 since.setUTCMonth(since.getUTCMonth()-11);
 const earliest=since.toISOString().slice(0,10);
 const byKey=new Map(tree.map(item=>[categoryKey(item.key),item]));
 const months=new Map();
 for(const t of all){
  if(t.date<earliest||t.date>today||t.pending)continue;
  const month=t.date.slice(0,7);
  if(!months.has(month))months.set(month,{month,groups:new Map()});
  if(t.hiddenFromCategories||!t.amountCents)continue;
  const rule=t.date<reviewStart&&!t.userCategory?match(t):null;
  const key=rule&&['always','learned'].includes(rule.mode)?rule.category:t.category;
  const node=byKey.get(categoryKey(key));
  const parent=byKey.get(categoryKey(node?.parent));
  const name=parent?.name||node?.name||key;
  const groups=months.get(month).groups;
  const group=groups.get(name)||{name,cents:0,rows:[]};
  group.cents+=t.amountCents;
  group.rows.push({id:t.id,date:t.date,merchant:t.merchant,cents:t.amountCents,label:node?.label||key});
  groups.set(name,group);
 }
 const first=all.at(-1)?.date;
 return [...months.values()].map(({month,groups})=>{
  const categories=[...groups.values()].filter(g=>g.rows.some(r=>r.cents>0)).sort((a,b)=>b.cents-a.cents);
  return {month,partial:!complete||month===today.slice(0,7)||first>month+'-01',categories,cents:categories.reduce((n,g)=>n+g.cents,0)};
 });
}
function present(data,{environment,configured,missing=[]},query={},now=new Date()){
 const validDate=v=>/^20\d\d-\d\d-\d\d$/.test(v||'')&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString().slice(0,10)===v;
 const today=now.toLocaleDateString('en-CA',{timeZone:'America/New_York'});
 const selected=String(query.accountId||data.selectedAccountId||''),account=data.accounts.find(a=>a.id===selected&&data.connections.some(c=>c.id===a.connectionId&&c.environment===environment));
 if(query.accountId&&!account)throw Error('Choose a connected spending account.');
 const all=data.transactions.filter(t=>t.accountId===account?.id&&t.active!==false).map(t=>({...t,kind:transactionKind(t),category:categoryName(t),needsReview:!t.hiddenFromCategories&&!t.userCategory&&['uncategorized','unknown','other'].includes(categoryName(t).toLowerCase())})).sort((a,b)=>b.date.localeCompare(a.date)||
  (b.activityAt??b.firstSeenAt??0)-(a.activityAt??a.firstSeenAt??0)||a.id.localeCompare(b.id));
 const period=String(query.period||'custom');if(!['cycle','week','month','custom'].includes(period))throw Error('Choose a valid spending period.');
 let end=String(query.end||today),start=String(query.start||end.slice(0,7)+'-01');
 const fundingIds=fundingTransfers(all);
 const latestFunding=all.find(t=>fundingIds.has(t.id)&&t.date<=today);
 const latestTransferDay=latestFunding?all.filter(t=>fundingIds.has(t.id)&&t.date===latestFunding.date):[];
 const funding=all.find(t=>fundingIds.has(t.id)&&t.date<=(period==='custom'?end:today));
 const archive=[];
 if(period==='cycle'){
  end=today;
  const earliest=dayShift(today,-13);
  start=funding && funding.date>earliest ? funding.date : earliest;
  // Keep older activity in disjoint, transfer-aligned windows of at most 14 days.
  let windowEnd=dayShift(start,-1);
  const priorDays=new Map();
  for(const t of all){
   if(t.date>=start)continue;
   const transfer=fundingIds.has(t.id);
   priorDays.set(t.date,priorDays.get(t.date)||transfer);
  }
  let window;
  for(const [date,transfer] of priorDays){
   if(window && date<window.start){
    windowEnd=dayShift(window.start,-1);
    window=null;
   }
   if(!window){
    const gapDays=Math.round((Date.parse(windowEnd)-Date.parse(date))/86400000);
    windowEnd=dayShift(windowEnd,-14*Math.floor(gapDays/14));
    window={start:dayShift(windowEnd,-13),end:windowEnd};
    archive.push(window);
   }
   if(transfer){
    window.start=date;
    windowEnd=dayShift(date,-1);
    window=null;
   }
  }
 }else if(period!=='custom'){
  end=today;
  start=period==='week'?dayShift(today,-new Date(today+'T12:00:00Z').getUTCDay()):today.slice(0,7)+'-01';
 }
 if(!validDate(start)||!validDate(end)||start>end)throw Error('Choose a valid spending date range.');
 // Resolve only for reporting, after the funding windows have been determined.
 const redirects=categoryRedirects(data,environment);
 const rules=merchantRules(data,environment),match=ruleLookup(rules);
 for(const t of all){
  if(purchase(t)&&!t.userCategory&&t.ruleCategory){
   t.category=t.ruleCategory;
   t.categorySource=t.ruleSource;
   t.needsReview=false;
  }
  const target=redirects.get(categoryKey(t.category));
  if(target){
   t.category=target;
   t.needsReview=target==='Uncategorized'&&!t.hiddenFromCategories;
  }
 }
 for(const t of all){
  const rule=match(t);
  if(rule&&rule.category!==t.category&&!t.ruleCategory&&rule.mode!=='always'&&!t.hiddenFromCategories){
   t.suggestedCategory=rule.category;
   t.suggestionCount=rule.count;
  }
  t.canSetRule=purchase(t);
 }
 // A pending purchase may carry the next banking day's date. Show the
 // authorization in live activity without changing its date or posting it.
 const pendingAhead=t=>account?.mask!=='6189'&&t.pending===true&&t.date>today&&
  t.kind==='expense'&&t.amountCents>0;
 const rows=all.filter(t=>t.date>=start&&(t.date<=end||(end===today&&pendingAhead(t)))),sum=predicate=>rows.filter(predicate).reduce((n,t)=>n+Math.abs(t.amountCents),0),expenses=rows.filter(t=>t.kind==='expense'&&t.amountCents>0&&!t.pending),categories=new Map(),incomeCategories=new Map(),merchants=new Map(),daily=new Map();
 for(const t of expenses){categories.set(t.category,(categories.get(t.category)||0)+t.amountCents);const m=merchants.get(t.merchant)||{amountCents:0,count:0};m.amountCents+=t.amountCents;m.count++;merchants.set(t.merchant,m);daily.set(t.date,(daily.get(t.date)||0)+t.amountCents);}
 for(const t of rows.filter(t=>t.kind==='income'&&!t.pending))incomeCategories.set(t.category,(incomeCategories.get(t.category)||0)+Math.abs(t.amountCents));
 const group=m=>[...m].map(([name,amountCents])=>({name,amountCents})).sort((a,b)=>b.amountCents-a.amountCents);
 const postedSpendingCents=sum(t=>t.kind==='expense'&&t.amountCents>0&&!t.pending),days=Math.round((Date.parse(end)-Date.parse(start))/86400000)+1,previousEnd=dayShift(start,-1),previousStart=dayShift(start,-days),connection=data.connections.find(c=>c.id===account?.connectionId);
 const previous=all.filter(t=>t.date>=previousStart&&t.date<=previousEnd&&t.kind==='expense'&&t.amountCents>0&&!t.pending).reduce((n,t)=>n+t.amountCents,0);
 const comparisonAvailable=days<=366&&connection?.updateStatus==='HISTORICAL_UPDATE_COMPLETE'&&all.some(t=>t.date<=previousStart);
 const filter=String(query.filter||'all');if(!['all','posted','purchases','pending','income','credits','transfers','review','hidden'].includes(filter))throw Error('Choose a valid activity filter.');
 const search=String(query.search||'').trim().toLowerCase();if(search.length>200)throw Error('Search is too long.');
 const categoryTree=categoryCatalog(data,environment);
 const labels=new Map(categoryTree.map(i=>[categoryKey(i.key),i.label]));
 const display=name=>labels.get(categoryKey(name))||name;
 // Always use the live cycle even when the caller is looking at an archive.
 const floor=dayShift(today,-13);
 const liveStart=latestFunding&&latestFunding.date>floor?latestFunding.date:floor;
 const children=new Set(categoryTree.filter(i=>i.parent).map(i=>categoryKey(i.key)));
 const outstanding=all.filter(t=>{
  const stamp=t.spendingReview;
  const inScope=pendingAhead(t)||t.date<=today&&(t.date>=liveStart||t.date>=reviewStart||!!stamp);
  const confirmed=stamp&&stamp.category===t.userCategory&&
   sameReviewMerchant(stamp.merchant,t.merchant)&&children.has(categoryKey(t.userCategory));
  t.needsReview=inScope&&!confirmed;
  return t.needsReview;
 });
 const item=outstanding[0];
 const suggestion=item&&(item.userCategory?item.category:item.suggestedCategory||item.category);
 const suggestedChild=item&&categoryTree.find(i=>i.parent&&categoryKey(i.key)===categoryKey(suggestion)&&
  (i.key!=='Delivery income'||item.amountCents<0));
 const reviewItem=item&&{id:item.id,date:item.date,merchant:item.merchant,kind:item.kind,cents:item.amountCents,
  pending:!!item.pending,hidden:!!item.hiddenFromCategories,today:item.date===today,
  suggestion:display(suggestion),suggestionKey:suggestedChild?.key||''};
 const monthlyHistory=query.history==='monthly'?spendingHistory(all,categoryTree,today,match,connection?.updateStatus==='HISTORICAL_UPDATE_COMPLETE'):undefined;
 const readable=key=>generatedCategory(key)?display(key):key;
 const requested=categoryReference(categoryTree,query.category);
 const readableGroups=groups=>groups.map(g=>generatedCategory(g.name)?{...g,categoryKey:g.name,name:display(g.name)}:g);
 const matching=rows.filter(t=>(!requested||(filter==='posted'?categoryKey(t.category)===categoryKey(requested):t.category===requested))&&(!query.merchant||t.merchant===String(query.merchant))&&(!search||(t.merchant+' '+t.description+' '+display(t.category)).toLowerCase().includes(search))&&(filter==='all'||filter==='hidden'&&t.hiddenFromCategories||filter==='posted'&&!t.pending&&t.amountCents!==0&&(!query.category||!t.hiddenFromCategories)||filter==='purchases'&&t.kind==='expense'&&t.amountCents>0&&!t.pending||filter==='pending'&&t.pending&&t.kind==='expense'&&t.amountCents>0||filter==='income'&&t.kind==='income'&&!t.pending||filter==='credits'&&t.kind==='credit'&&!t.pending||filter==='transfers'&&t.kind==='transfer'&&!t.pending||filter==='review'&&t.needsReview));
 const periodComparison=query.compare==='cycles'?comparePeriods(all,fundingIds,categoryTree,start,end,connection):undefined;
 return {monthlyHistory,reviewItem,requiredReviews:outstanding.length,periodComparison,merchantRules:rules,retiredCategoryKeys:[...redirects.keys()],categoryTree,configured,environment,setupRequired:!configured,missing,revision:data.revision,today,start,end,period,archive,latestFunding:latestFunding?{id:latestFunding.id,date:latestFunding.date,amountCents:Math.abs(latestFunding.amountCents),merchant:latestFunding.merchant,count:latestTransferDay.length,totalCents:latestTransferDay.reduce((sum,t)=>sum+Math.abs(t.amountCents),0)}:null,periodLabel:period==='cycle'?(funding?.date===start?'Since transfer':'Last 14 days'):period==='week'?'This week':period==='month'?'This month':'Selected dates',funding:funding?{id:funding.id,date:funding.date,amountCents:Math.abs(funding.amountCents),merchant:funding.merchant}:null,selectedAccountId:account?.id||null,accounts:data.accounts.filter(a=>data.connections.some(c=>c.id===a.connectionId&&c.environment===environment)).map(a=>({...a,selected:a.id===account?.id})),connections:data.connections.filter(c=>c.environment===environment).map(({id,institution,status,lastSyncedAt,lastError,updateStatus})=>({id,institution,status,lastSyncedAt,lastError,updateStatus})),pendingLinks:data.sessions.filter(s=>s.environment===environment&&s.phase!=='done'&&s.expiresAt>now.getTime()).map(({id,expiresAt})=>({id,expiresAt})),transactionCount:rows.length,hiddenCategoryCount:rows.filter(t=>t.hiddenFromCategories).length,matchingTransactionCount:matching.length,transactions:matching.slice(0,500).map(({id,date,merchant,description,amountCents,pending,kind,category,userCategory,providerCategory,needsReview,hiddenFromCategories,categorySource,suggestedCategory,suggestionCount,canSetRule})=>({categorySource,suggestedCategory,suggestedLabel:suggestedCategory?display(suggestedCategory):undefined,suggestionCount,canSetRule,categoryLabel:display(category),hiddenFromCategories:!!hiddenFromCategories,id,date,merchant,description,amountCents,pending,kind,categoryKey:category,category:readable(category),categoryIsManual:!!userCategory,providerCategory,needsReview})),totals:{postedSpendingCents,pendingSpendingCents:sum(t=>t.kind==='expense'&&t.amountCents>0&&t.pending),incomeCents:sum(t=>t.kind==='income'&&!t.pending),creditsCents:sum(t=>t.kind==='credit'&&!t.pending),transfersInCents:sum(t=>t.kind==='transfer'&&t.amountCents<0&&!t.pending),transfersOutCents:sum(t=>t.kind==='transfer'&&t.amountCents>0&&!t.pending)},netCategories:readableGroups(netByCategory(rows)),categories:readableGroups(group(categories)),incomeCategories:readableGroups(group(incomeCategories)),categoryChoices:[...new Set(all.map(t=>readable(t.category)))].sort((a,b)=>a.localeCompare(b)),merchants:[...merchants].map(([name,v])=>({name,...v})).sort((a,b)=>b.amountCents-a.amountCents).slice(0,50),insights:{pendingCount:rows.filter(t=>t.pending).length,reviewCount:rows.filter(t=>t.needsReview).length,purchaseCount:expenses.length,daily:[...daily].sort(([a],[b])=>a.localeCompare(b)).map(([date,amountCents])=>({date,amountCents})),comparison:{available:comparisonAvailable,previousStart,previousEnd,previousCents:previous,differenceCents:postedSpendingCents-previous}}};
}

module.exports={categoryReference,merchantRules,setMerchantRule,purchase,removeCategory,categoryCatalog,editCategory,empty,keyFrom,storage,money,accountKey,normalizeTransaction,applySync,present,transactionKind};
