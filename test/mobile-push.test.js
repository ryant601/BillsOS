const test=require('node:test'), assert=require('node:assert/strict');
const fs=require('node:fs'), os=require('node:os'), path=require('node:path');
const {create,provider}=require('../mobile-push');
function setup(t,env={APNS_PRIVATE_KEY:'fixture'},mock=true) {
  const dir=fs.mkdtempSync(path.join(os.tmpdir(),'sp-push-'));
  t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
  const sent=[];
  function start() {
    const service=create(dir,env,mock ? async (device,test)=>{sent.push([device.platform,test]);return 200;} : undefined);
    let middleware,handle;
    service.register({use(fn){middleware=fn;},post(path,fn){handle=fn;}});
    function req(id) {return {headers:{cookie:'billsos_session='+id},billsosSession:{role:'owner',expiresAt:Date.now()+600000}};}
    async function call(id,action,token,role='owner') {
      const r=req(id);r.billsosSession.role=role;
      r.body={action,token,platform:id};
      let code=200;
      await handle(r,{setHeader(){},status(n){code=n;return this;},json(){}});
      return code;
    }
    return {call,logout:id=>service.logout(req(id)),change:id=>middleware(req(id),{},service.changed)};
  }
  return {start,sent,dir};
}
test('owner only, fixed topic and token format, no key required for server startup',async t=>{
  const {call}=setup(t).start();
  assert.equal(await call('ios','enable','a'.repeat(64),'viewer'),403);
  assert.equal(await call('ios','enable','oops'),400);
  assert.equal(await call('other','enable','a'.repeat(64)),400);
  assert.equal(await setup(t,{},false).start().call('ios','enable','a'.repeat(64)),503);
  assert.throws(()=>provider({APNS_PRIVATE_KEY:'broken',APNS_TEAM_ID:'x',APNS_KEY_ID:'y'}));
});
test('session-scoped test, encrypted persistence, throttling and logout',async t=>{
  const {start,dir,sent}=setup(t);
  const token='a'.repeat(64);
  assert.equal(await start().call('ios','enable',token),200);
  assert.ok(!fs.readFileSync(path.join(dir,'.spareday-push.enc')).includes(token));
  const {call,logout}=start();
  assert.equal(await call('mac','test'),400);
  assert.equal(await call('ios','test'),200);
  assert.equal(await call('ios','test'),429);
  assert.deepEqual(sent,[['ios',true]]);
  logout('ios');
  assert.equal(await start().call('ios','test'),400);
});
test('batched changes reach the other device only',async t=>{
  const {start,sent}=setup(t);
  const {call,change}=start();
  await call('ios','enable','1'.repeat(64));
  await call('mac','enable','2'.repeat(64));
  change('ios');change('ios');
  await new Promise(resolve=>setTimeout(resolve,5300));
  assert.deepEqual(sent,[['mac',false]]);
  assert.equal(await call('mac','disable'),200);
  assert.equal(await call('mac','test'),400);
});
test('APNs production request signs correctly and keeps plan data out of payloads',async t=>{
  const http2=require('node:http2'),crypto=require('node:crypto'),{EventEmitter}=require('node:events');
  const {privateKey,publicKey}=crypto.generateKeyPairSync('ec',{namedCurve:'prime256v1'});
  const send=provider({APNS_PRIVATE_KEY:privateKey.export({type:'pkcs8',format:'pem'}),APNS_KEY_ID:'example',APNS_TEAM_ID:'team'});
  const requests=[];
  t.mock.method(http2,'connect',url=>{
    assert.equal(url,'https://api.push.apple.com');
    return Object.assign(new EventEmitter(),{setTimeout(){},close(){},request(headers){
      return Object.assign(new EventEmitter(),{resume(){},end(body){requests.push({headers,body});this.emit('response',{':status':200});}});
    }});
  });
  for (const platform of ['ios','mac']) {
    assert.equal(await send({platform,token:'synthetic',amount:1222},false),200);
    const {headers,body}=requests.pop();
    assert.equal(headers['apns-topic'],'com.billsos.personal'+(platform==='mac'?'.mac':''));
    assert.equal(JSON.parse(body).destination,'calendar');
    assert.doesNotMatch(body,/1222|synthetic/);
    const [header,claims,signature]=headers.authorization.slice(7).split('.');
    assert.ok(crypto.verify('sha256',Buffer.from(header+'.'+claims),{key:publicKey,dsaEncoding:'ieee-p1363'},Buffer.from(signature,'base64url')));
  }
});

test('posted deposit includes source, exact amount and masked checking account',async t=>{
  const {dir}=setup(t),sent=[];
  const service=create(dir,{APNS_PRIVATE_KEY:'fixture'},async(d,test,event)=>{sent.push(event);return 200;});
  let handle;
  service.register({use(){},post(path,fn){handle=fn;}});
  await handle({headers:{cookie:'billsos_session=test'},billsosSession:{role:'owner',expiresAt:Date.now()+60000},
    body:{action:'enable',platform:'ios',token:'a'.repeat(64)}},{setHeader(){},json(){}});
  service.deposit({source:'Acme',cents:123456,mask:'1234',date:'2026-12-04'});
  assert.deepEqual(sent[0].alert,{title:'Direct deposit posted',body:'$1,234.56 · Acme · Checking •1234'});
});
