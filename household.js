'use strict';
// This installation holds one shared ledger. Invitations add one co-manager to
// that ledger, never a new tenant or a second copy of the financial data.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const derive = require('node:util').promisify(crypto.scrypt);
const hash = input => crypto.createHash('sha256').update(input).digest('hex');
const validPassword = p => typeof p === 'string' && p.trim().length >= 12 && p.length <= 256;
const key = (p,salt) => derive(p,salt,64,{N:32768,r:8,p:3,maxmem:64*1024*1024});

function create(directory, now = Date.now) {
  const file = path.join(directory,'.household.json');
  let workers = 0;
  const attempts = new Map();
  function read() {
    try { return JSON.parse(fs.readFileSync(file,'utf8')); }
    catch (e) { if (e.code==='ENOENT') return {}; throw e; }
  }
  function save(state) {
    fs.mkdirSync(directory,{recursive:true});
    const tmp = file+'.'+crypto.randomUUID();
    fs.writeFileSync(tmp,JSON.stringify(state),{mode:0o600,flag:'wx',flush:true});
    fs.renameSync(tmp,file);
  }
  function active(id) {
    try { return !!id && read().member?.id===id; } catch { return false; }
  }
  function account(member) {
    return {username:member.username,role:'owner',memberId:member.id,enabled:true};
  }
  async function authenticate(username,password) {
    const member = read().member;
    if (!member || username!==member.username || !validPassword(password) || workers>=2) return null;
    const recent=(attempts.get(member.id)||[]).filter(t=>now()-t<60000);
    if (recent.length>=10) return null;
    attempts.set(member.id,[...recent,now()]);
    workers++;
    try {
      const bytes=await key(password,member.salt);
      if (!crypto.timingSafeEqual(bytes,Buffer.from(member.verifier,'hex')) || !active(member.id)) return null;
      attempts.delete(member.id);
      return account(member);
    } finally { workers--; }
  }
  function wrap(handler) {
    return async (req,res)=>{
      res.setHeader('Cache-Control','no-store');
      try { await handler(req,res); }
      catch { res.status(503).json({error:'Household access is temporarily unavailable.'}); }
    };
  }
  function registerJoin(app,access) {
    app.post('/api/household/join',wrap(async(req,res)=>{
      if (!access.ready || !req.is('application/json')) return res.status(400).json({error:'Invalid request.'});
      const {code,username,password}=req.body||{};
      const valid=()=>{
        const {invite,member}=read();
        return !member && invite && invite.expires>now() && typeof code==='string' &&
          /^[a-f0-9]{32}$/i.test(code) && invite.digest===hash(code.toLowerCase());
      };
      const expired=()=>res.status(409).json({error:'This invitation is invalid, used or expired. Request a new code.'});
      if (!valid()) return expired();
      if (typeof username!=='string'|| !/^[a-zA-Z0-9][a-zA-Z0-9._-]{2,31}$/.test(username) ||
          [access.owner,access.viewer].some(a=>a.username.toLowerCase()===username.toLowerCase()))
        return res.status(400).json({error:'Choose an unused username with 3–32 letters, numbers, dots, underscores or hyphens. Start with a letter or number.'});
      if (!validPassword(password)) return res.status(400).json({error:'Use a password of 12–256 characters.'});
      if (workers>=2) return res.status(429).json({error:'Please try again in a moment.'});
      workers++;
      try {
        const salt=crypto.randomBytes(24).toString('hex');
        const verifier=(await key(password,salt)).toString('hex');
        // Recheck after the async hash. No await between consumption and atomic replacement.
        if (!valid()) return expired();
        save({member:{username,salt,verifier,id:crypto.randomUUID()}});
        res.json({joined:true});
      } finally { workers--; }
    }));
  }
  function register(app,access) {
    function describe(req,res,code) {
      const {member,invite}=read();
      res.json({primary:access.owner.username,partner:member?.username,memberId:member?.id,
        joined:!!req.billsosSession.memberId,code,
        expires:invite?.expires>now()?new Date(invite.expires).toISOString():undefined});
    }
    const allowed=req=>req.billsosSession?.role==='owner';
    const denied=res=>res.status(403).json({error:'Household access required.'});
    app.get('/api/household',wrap((req,res)=>allowed(req)?describe(req,res):denied(res)));
    app.post('/api/household',wrap((req,res)=>{
      if (!allowed(req)||req.billsosSession.memberId||!req.is('application/json')) return denied(res);
      const {action,memberId}=req.body||{};
      const {member}=read();
      if (action==='invite'&&!member) {
        const code=crypto.randomBytes(16).toString('hex');
        save({invite:{digest:hash(code),expires:now()+86400000}});
        return describe(req,res,code);
      }
      if ((action==='cancel'&&!member) || (action==='remove'&&member&&member.id===memberId)) {
        save({});
        attempts.clear();
        return describe(req,res);
      }
      res.status(409).json({error:'Household changed. Reopen settings to refresh.'});
    }));
  }
  return {active,authenticate,registerJoin,register,currentMemberId:()=>read().member?.id};
}
module.exports={create};
