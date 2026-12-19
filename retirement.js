'use strict';
const crypto = require('node:crypto');
const providers = ['Fidelity NetBenefits','TIAA','Other'];

function update(data, input, today) {
  const {id, date, action} = input;
  if (typeof date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(date) || date < '1900-01-01' ||
      date > today || !Number.isFinite(Date.parse(date)) || new Date(date).toISOString().slice(0,10) !== date)
    throw Error('Choose a valid statement date through today.');
  const next = structuredClone(data);
  let account = next.accounts.find(a => a.id === id);
  if (action === 'create') {
    const name = String(input.name || '').trim();
    if (!providers.includes(input.provider) || !name || name.length > 60) throw Error('Enter a plan name up to 60 characters.');
    if (next.accounts.some(a => a.provider === input.provider && a.name.toLowerCase() === name.toLowerCase()))
      throw Error('That plan already exists. Update its balance or choose another name.');
    account = {id:crypto.randomUUID(), provider:input.provider, name, points:[]};
    next.accounts.push(account);
  }
  if (!account || !['create','save','remove'].includes(action)) throw Error('Refresh and choose an account.');
  const index = account.points.findIndex(p => p.date === date);
  if (action === 'remove') {
    if (index < 0) throw Error('Refresh and choose a saved balance.');
    account.points.splice(index,1);
    if (!account.points.length) next.accounts = next.accounts.filter(a => a.id !== id);
  } else {
    if (typeof input.balance !== 'string' || !/^\d{1,10}(?:\.\d{1,2})?$/.test(input.balance))
      throw Error('Enter a nonnegative dollar balance with up to two decimals.');
    const point = {date, cents:Math.round(Number(input.balance)*100)};
    if (index < 0) account.points.push(point);
    else account.points[index] = point;
    account.points.sort((a,b) => a.date.localeCompare(b.date));
  }
  next.revision++;
  return next;
}

// Compare only snapshots covering every selected plan on the same day.
function periods(today) {
  const [year,month,day]=today.split('-').map(Number);
  function prior(months) {
    const last=new Date(Date.UTC(year,month-months,0));
    last.setUTCDate(Math.min(day,last.getUTCDate()));
    return last.toISOString().slice(0,10);
  }
  return {'1M':prior(1),'6M':prior(6),YTD:(year-1)+'-12-31'};
}
function report(data) {
  const totals = new Map();
  for (const account of data.accounts) for (const point of account.points) {
    const day = totals.get(point.date) || {date:point.date,cents:0,count:0};
    day.cents += point.cents;
    day.count++;
    totals.set(point.date,day);
  }
  return {revision:data.revision,accounts:data.accounts, providers, combined:[...totals.values()].filter(d=>d.count===data.accounts.length)
    .sort((a,b)=>a.date.localeCompare(b.date))};
}

const plaid = require('./bank-plaid');
const ledger = require('./bank-ledger');
const hash = s=>crypto.createHash('sha256').update(s).digest('hex');
function register(app,{directory,env=process.env,call=plaid.client(env),
  store=ledger.storage(directory,()=>env.BANK_DATA_ENCRYPTION_KEY),
  today=()=>new Date().toLocaleDateString('en-CA',{timeZone:'America/New_York'})}) {
  const {configured,environment}=plaid.configuration(env);
  let busy=false;
  // Collect a daily observation even if neither device opens the app.
  async function collectDaily(activeOwners){
    if(busy||!configured||environment!=='production')return;
    busy=true;
    try {
      const data=store.read();
      for(const c of data.connections){
        if(c.environment!==environment||!activeOwners().map(hash).includes(c.owner))continue;
        if(c.daily===today()||Date.now()-(c.attempt||0)<3600000)continue;
        await sync(data,c);
        save(data);
      }
    }finally{busy=false;}
  }
  function save(data){ data.revision++; store.write(data); }
  async function sync(data,c){
    c.attempt=Date.now();
    try {
      const result=await call('/accounts/get',{access_token:c.token});
      if(result.item?.item_id!==c.item)throw Error();
      const date=today();
      let count=0, duplicate=false;
      for(const a of result.accounts){
        if(a.type!=='investment'||!a.account_id||a.balances?.iso_currency_code!=='USD')continue;
        const balance=a.balances.current;
        if(!Number.isFinite(balance)||balance<0||balance>=1e10)continue;
        const identity=hash(c.environment+'|'+(a.persistent_account_id||a.account_id));
        let plan=data.accounts.find(p=>p.identity===identity);
        if(plan && (plan.owner!==c.owner || (plan.connection && plan.connection!==c.id))){
          duplicate=true;
          continue;
        }
        if(plan)plan.connection=c.id;
        if(!plan){
          const name=String(a.name||a.subtype||'Retirement plan').slice(0,80)+(a.mask?' • '+String(a.mask).slice(-4):'');
          plan={id:crypto.randomUUID(),identity,owner:c.owner,name,provider:c.provider,connection:c.id,points:[]};
          data.accounts.push(plan);
        }
        const point={date,cents:Math.round(balance*100)};
        plan.points=plan.points.filter(p=>p.date!==date).concat(point).sort((a,b)=>a.date.localeCompare(b.date));
        count++;
      }
      if(count)c.daily=date;
      c.warning=duplicate?'An account already linked to your household was skipped.':!count?'No USD investment balances available yet. Retry or enter a balance manually after disconnecting.':
        count<data.accounts.filter(a=>a.connection===c.id).length?'Some balances were unavailable. Check their dates.':'';
    } catch(e) {
      c.warning=e.code==='ITEM_LOGIN_REQUIRED'?'Reconnect this plan by disconnecting and linking again.':'Could not refresh. Previously saved balances are still shown.';
    }
  }
  async function handle(req,res){
    res.setHeader('Cache-Control','no-store');
    const user=req.billsosSession;
    if(user?.role!=='owner'||!user.username)return res.status(403).json({error:'Sign in to view household investments.'});
    const owner=hash(user.memberId?'member:'+user.memberId:'owner:'+user.username);
    const binding=hash(req.headers?.cookie||'');
    const post=req.method==="POST" && !(busy && req.body?.action==="refresh");
    const fail=(error,status=400)=>res.status(status).json({error});
    if(post && busy)return fail('Investments are updating. Try again shortly.',409);
    if(post)busy=true;
    try {
      const data=store.read(),input=req.body||{};
      const own=c=>c.owner===owner&&c.environment===environment;
      const pending=()=>data.sessions.find(s=>own(s)&&s.binding===binding&&s.expires>Date.now());
      function present(d){
        const result=report(d);
        result.periods=periods(today());
        result.accounts=d.accounts.map(({id,name,provider,points,connection})=>({id,name,provider,points,linked:!!connection}));
        result.connections=d.connections.map(c=>({id:c.id,provider:c.provider,mine:own(c),warning:c.warning||''}));
        result.pending=pending()?.provider||'';
        result.available=configured && environment==='production';
        res.json(result);
      }
      if(!post)return present(data);
      if(input.action==='refresh'){
        for(const c of data.connections.filter(own)){
          if(Date.now()-(c.attempt||0)<(input.force===true?60000:6*3600000))continue;
          await sync(data,c);
          save(data);
        }
        return present(data);
      }
      if(input.revision!==data.revision)return fail('Balances changed. Refresh and review the latest entries.',409);
      if(input.action==='start'){
        if(!configured||environment!=='production')return fail('Live linking is unavailable. Enter a balance manually.');
        if(!providers.slice(0,2).includes(input.provider)||data.connections.some(c=>own(c)&&c.provider===input.provider))
          return fail('Choose an unlinked provider.');
        const link=await call('/link/token/create',{client_name:'Spareday',language:'en',country_codes:['US'],
          user:{client_user_id:'retirement-'+owner},products:['investments'],
          hosted_link:{is_mobile_app:false,url_lifetime_seconds:1800}});
        const url=new URL(link.hosted_link_url);
        if(url.origin!=='https://secure.plaid.com'||url.username||url.password||url.hash||!link.link_token)throw Error();
        data.sessions=data.sessions.filter(s=>!own(s)&&s.expires>Date.now());
        data.sessions.push({owner,binding,environment,provider:input.provider,token:link.link_token,expires:Date.now()+1800000});
        save(data);
        return res.json({url:url.href});
      }
      if(input.action==='finish'||input.action==='cancel'){
        const session=pending();
        if(!session)return fail('This link expired. Start again.');
        if(input.action==='finish'){
          const details=await call('/link/token/get',{link_token:session.token});
          const tokens=[...new Set((details.link_sessions||[]).flatMap(s=>s.results?.item_add_results||[]).map(r=>r.public_token).filter(Boolean))];
          if(tokens.length!==1)return fail('Linking is incomplete. Finish in your browser and try again, or cancel.');
          const item=await call('/item/public_token/exchange',{public_token:tokens[0]});
          if(!item.access_token||!item.item_id)throw Error();
          const c={owner,environment,provider:session.provider,id:crypto.randomUUID(),item:item.item_id,token:item.access_token};
          data.connections.push(c);
          data.sessions=data.sessions.filter(s=>s!==session);
          save(data);
          await sync(data,c);
        }
        data.sessions=data.sessions.filter(s=>s!==session);
      }else if(input.action==='disconnect'){
        const c=data.connections.find(c=>own(c)&&c.id===input.id);
        if(!c)return fail('Only the person who linked this account can disconnect it.',403);
        await call('/item/remove',{access_token:c.token});
        data.connections=data.connections.filter(x=>x!==c);
        for(const a of data.accounts)if(a.connection===c.id)delete a.connection;
      }else{

        if(data.accounts.some(a=>a.id===input.id&&a.connection))return fail('Linked balances are read only.');
        let next;
        try { next=update(data,input,today()); }
        catch(e){return fail(e.message);}
        store.write(next);
        return present(next);
      }
      save(data);
      present(data);
    }catch(e){
      return fail(e instanceof plaid.BankError?'Plaid could not complete this request. Check provider access or use manual entry.':'Could not access investments. Refresh and try again.',502);
    }finally{if(post)busy=false;}
  }
  app.get('/api/retirement',handle);
  app.post('/api/retirement',handle);
  return collectDaily;
}
module.exports={register,update,report,periods};
