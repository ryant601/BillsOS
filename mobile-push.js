'use strict';
const alerts = require('./calendar-alerts');
const crypto = require('node:crypto');
const http2 = require('node:http2');
const fs = require('node:fs');
const path = require('node:path');
const { AsyncLocalStorage } = require('node:async_hooks');
const { COOKIE_NAME, parseCookies } = require('./access-control');
const topics = { ios: 'com.billsos.personal', mac: 'com.billsos.personal.mac' };
const encode = obj => Buffer.from(JSON.stringify(obj)).toString('base64url');
function provider(env) {
  const key = env.APNS_PRIVATE_KEY?.replace(/\\n/g, '\n').trim();
  if (!key || !env.APNS_TEAM_ID || !env.APNS_KEY_ID) return null;
  const privateKey = crypto.createPrivateKey(key);
  if (privateKey.asymmetricKeyDetails?.namedCurve !== 'prime256v1') throw Error('Invalid APNs key');
  let issued = 0, jwt;
  return function send(device, test, event) {
    const now = Math.floor(Date.now()/1000);
    if (!jwt || now-issued >= 2400) {
      const data = encode({alg:'ES256',kid:env.APNS_KEY_ID})+'.'+encode({iss:env.APNS_TEAM_ID,iat:now});
      jwt = data+'.'+crypto.sign('sha256',Buffer.from(data),{key:privateKey,dsaEncoding:'ieee-p1363'}).toString('base64url');
      issued = now;
    }
    return new Promise((resolve,reject) => {
      const client = http2.connect('https://api.push.apple.com');
      const fail = () => { client.destroy(); reject(Error('Push unavailable')); };
      client.on('error',fail);
      client.setTimeout(10000,fail);
      const req = client.request({':method':'POST',':path':'/3/device/'+device.token,
        authorization:'bearer '+jwt,'apns-topic':topics[device.platform],
        'apns-push-type':'alert','apns-expiration':String(now+300),
        'apns-collapse-id':['paid','deposit'].includes(event?.kind)?crypto.randomUUID():event?.kind||(test?'test':'calendar')});
      req.on('error',fail);
      req.on('response', headers => { resolve(headers[':status']); client.close(); });
      req.resume();
      const alert = event?.alert || (test ? {title:'Spareday push test',body:'Push alerts are working on this device.'}
        : {title:'Calendar updated',body:'Your plan changed on another device. Open Spareday to review.'});
      req.end(JSON.stringify({aps:{alert,sound:'default'},destination:event?.destination||'calendar',date:event?.date,kind:event?.kind}));
    });
  };
}
function create(directory, env=process.env, transport, active=()=>false) {
  const context = new AsyncLocalStorage();
  const file = path.join(directory,'.spareday-push.enc');
  let send, key, devices = [], timer;
  const tests = new Map();
  try {
    send = transport || provider(env);
    if (send) {
      key = crypto.createHash('sha256').update(env.APNS_PRIVATE_KEY).digest();
      if (fs.existsSync(file)) {
        const bytes = fs.readFileSync(file);
        const cipher = crypto.createDecipheriv('aes-256-gcm',key,bytes.subarray(0,12));
        cipher.setAuthTag(bytes.subarray(12,28));
        devices = JSON.parse(Buffer.concat([cipher.update(bytes.subarray(28)),cipher.final()]).toString());
      }
    }
  } catch { console.warn('Check APNs configuration or re-register push devices.'); }
  const session = req => crypto.createHash('sha256').update(parseCookies(req.headers.cookie)[COOKIE_NAME] || '').digest('hex');
  function save(rows) {
    const iv = crypto.randomBytes(12), cipher = crypto.createCipheriv('aes-256-gcm',key,iv);
    const encrypted = Buffer.concat([cipher.update(JSON.stringify(rows)),cipher.final()]);
    fs.mkdirSync(directory,{recursive:true});
    fs.writeFileSync(file+'.tmp',Buffer.concat([iv,cipher.getAuthTag(),encrypted]),{mode:0o600});
    fs.renameSync(file+'.tmp',file);
    devices = rows;
  }
  function remove(id) {
    if (devices.some(d => d.id===id)) save(devices.filter(d => d.id!==id));
  }
  function logout(req) {
    try { remove(session(req)); } catch { console.warn('Could not clear push registration.'); }
  }
  async function deliver(d,test,event) {
    try {
      if (d.memberId && !active(d.memberId)) return false;
      const status = await send(d,test,event);
      if (status===410 && devices.includes(d)) remove(d.id);
      return status===200;
    } catch { return false; }
  }
  let checking = false;
  async function tick(read, now=new Date()) {
    const slot=alerts.slot(now);
    if (!slot.kind || checking) return;
    checking=true;
    try {
      const eligible=d=>d.expires>now.getTime() && d[slot.kind]!==false && d.sent?.[slot.kind]!==slot.date;
      if (!devices.some(eligible)) return;
      const {data,legacy}=read();
      const event=alerts.prepare(data,legacy,slot);
      if (!event) return;
      const signature=event.signature && crypto.createHash('sha256').update(event.signature).digest('hex');
      await Promise.all(devices.filter(eligible).map(async d=>{
        if (signature && d.lastIdea===signature) return;
        if (!await deliver(d,false,alerts.payload(event,d.names))) return;
        const current=devices.find(x=>x.token===d.token);
        if (!current) return;
        current.sent={...current.sent,[slot.kind]:slot.date};
        if (signature) current.lastIdea=signature;
        save(devices);
      }));
    } finally { checking=false; }
  }
  function start(read) {
    const run=()=>tick(read).catch(()=>console.warn('Calendar alert check failed.'));
    setInterval(run,60000).unref();
    run();
  }
  function changed(before,after,legacy) {
    const source = context.getStore();
    if (!source || !devices.length) return;
    if (before && after) {
      const event=alerts.completion(before,after,legacy);
      if (event) {
        for (const d of devices) if (d.expires>Date.now() && d.paid!==false)
          void deliver(d,false,alerts.payload(event,d.names,d.paidAmounts));
        return;
      }
    }
    clearTimeout(timer);
    timer = setTimeout(() => {
      for (const d of devices) if (d.id!==source && d.expires>Date.now()) void deliver(d,false);
    }, 5000);
    timer.unref();
  }
  function register(app) {
    app.use((req,res,next) => context.run(session(req),next));
    app.post('/api/mobile/push', async (req,res) => {
      res.setHeader('Cache-Control','no-store');
      if (req.billsosSession?.role!=='owner') return res.status(403).json({error:'Owner access required.'});
      const id = session(req);
      const {action,platform,token} = req.body || {};
      const prefs={};
      for (const k of ['weekly','daily','paid','relief','names','paidAmounts']) {
        if (typeof req.body?.[k]==='boolean') prefs[k]=req.body[k];
      }
      try {
        if (action==='disable') { remove(id); return res.json({ok:true}); }
        if (!send) return res.status(503).json({error:'Push needs an Apple key on the server. Local reminders still work.'});
        if (action==='enable' && Object.hasOwn(topics,platform) && typeof token==='string' && /^(?:[a-f0-9]{2}){16,128}$/.test(token)) {
          const rows = devices.filter(d=>d.id!==id && d.token!==token && d.expires>Date.now());
          const previous=devices.find(d=>d.token===token);
          save([...rows.slice(-19),{sent:previous?.sent,lastIdea:previous?.lastIdea,
            ...prefs,id,memberId:req.billsosSession.memberId,platform,token,expires:req.billsosSession.expiresAt}]);
          return res.json({ok:true});
        }
        const device = devices.find(d=>d.id===id && d.expires>Date.now());
        if (action==='preferences' && device) {
          save(devices.map(d=>d===device?{...d,...prefs}:d));
          return res.json({ok:true});
        }
        if (action!=='test' || !device) return res.status(400).json({error:'Enable push on this device first.'});
        const now=Date.now();
        for (const [k,v] of tests) if (v<=now) tests.delete(k);
        if (tests.has(id)) return res.status(429).json({error:'Wait 30 seconds before testing again.'});
        tests.set(id,now+30000);
        if (await deliver(device,true)) return res.json({ok:true});
        return res.status(502).json({error:'Push failed. Check the Apple key and use the TestFlight build.'});
      } catch { return res.status(503).json({error:'Could not update this device. Try again.'}); }
    });
  }
  function deposit({cents,source,mask,date,delivery=false,savings=false}) {
    const amount=new Intl.NumberFormat('en-US',{style:'currency',currency:'USD'}).format(cents/100);
    const account=savings?'Savings •'+mask:/^\d{4}$/.test(mask) ? 'Checking •'+mask : 'Checking';
    const payer=source.replace(/\d{5,}/g,'…').replace(/\s+/g,' ').trim().slice(0,60);
    const alert={title:delivery?'Delivery income posted':'Direct deposit posted',body:[amount,payer,account].filter(Boolean).join(' · ')};
    for (const d of devices) if (d.expires>Date.now())
      void deliver(d,false,{kind:'deposit',alert,date,destination:'calendar'});
  }
  return {register,logout,changed,start,tick,deposit};
}
module.exports = {create,provider};
