import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createHash, randomBytes } from 'node:crypto';
import { createAuth } from '../lib/auth.js';
import { createService } from '../lib/service.js';
import { nativeEngine,toolList } from '../lib/engine.js';
import { conflict } from '../lib/storage.js';

class MemoryStore {
  data=new Map();rev=0;
  async read(k){const p=this.data.get(k);return p?structuredClone(p):null;}
  async write(k,value,previous){
    if((this.data.get(k)?.etag??null)!==(previous?.etag??null))throw conflict();
    this.data.set(k,{value:structuredClone(value),etag:String(++this.rev)});
  }
}
const origin='https://coahos-mcp.vercel.app',resource=origin+'/mcp';
const client='coahos-chatgpt',callback='https://chatgpt.com/connector_platform_oauth_redirect';
const synthetic=()=>({onboarded:true,custom:[],routines:[{id:'r-fixture',n:'Test Strength',ex:['EIeI8Vf'],p:{EIeI8Vf:[{r:8,w:40,eq:'bar'}]}}],sessions:[],weeklyPlan:{'1':'r-fixture'},bodyweight:[],notes:[{id:'unrelated',n:'Private synthetic note'}]});
async function fixture(t,web=false){
  const store=new MemoryStore(),auth=createAuth(store,{origin,secret:randomBytes(32).toString('hex'),web});
  const handle=createService({store,auth,engine:nativeEngine,tools:toolList,origin,web});
  const server=createServer(handle);
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  t.after(()=>new Promise(resolve=>server.close(resolve)));
  const url='http://127.0.0.1:'+server.address().port;
  const request=(path,options={})=>fetch(url+path,{redirect:'manual',...options});
  const api=(path,method='GET',data,key)=>request(path,{method,headers:{'x-coahos-ui':'1',
    ...(key?{authorization:'Account '+key}:{}),...(data!==undefined?{'content-type':'application/json'}:{})},
    ...(data!==undefined?{body:JSON.stringify(data)}:{})});
  const rpc=(method,params={},token)=>request('/mcp',{method:'POST',headers:{'content-type':'application/json',accept:'application/json, text/event-stream',...(token?{authorization:'Bearer '+token}:{})},body:JSON.stringify({jsonrpc:'2.0',id:1,method,params})});
  const tool=async(name,args={},token)=>{
    const r=await rpc('tools/call',{name,arguments:args},token);assert.equal(r.status,200);return (await r.json()).result;
  };
  const create=async label=>{const r=await api('/account/create','POST',{label});assert.equal(r.status,201);return (await r.json()).account_key;};
  const form=(path,values,cookie,headers={})=>request(path,{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded',...(cookie?{cookie}:{}),...headers},body:new URLSearchParams(values)});
  async function code(key,scope='training:read training:write',browserOrigin=origin){
    const verifier=randomBytes(32).toString('base64url'),challenge=createHash('sha256').update(verifier).digest('base64url');
    const q={response_type:'code',client_id:client,redirect_uri:callback,resource,scope,state:'synthetic-state',code_challenge:challenge,code_challenge_method:'S256'};
    const a=await request('/oauth/authorize?'+new URLSearchParams(q),{headers:{origin:'https://chatgpt.com'}});assert.equal(a.status,200);
    assert.equal(a.headers.get('referrer-policy'),'same-origin');
    assert.match(a.headers.get('content-security-policy'),/form-action 'self' https:\/\/chatgpt\.com\/connector_platform_oauth_redirect;/);
    assert.equal(a.headers.get('set-cookie'),null);
    const html=await a.text(),csrf=html.match(/name="csrf" value="([^"]+)"/)[1];
    const transaction=html.match(/name="transaction" value="([^"]+)"/)[1];
    const values={account_key:key,csrf,transaction,decision:'allow'};
    const forbidden=await form('/oauth/authorize',values,undefined,{origin:'https://evil.invalid','sec-fetch-site':'cross-site'});
    assert.equal(forbidden.status,403);
    const nullCross=await form('/oauth/authorize',values,undefined,{origin:'null','sec-fetch-site':'cross-site'});
    assert.equal(nullCross.status,403);
    const nullUnverified=await form('/oauth/authorize',values,undefined,{origin:'null'});
    assert.equal(nullUnverified.status,403);
    const noProof=await form('/oauth/authorize',{account_key:key,csrf,decision:'allow'},undefined,{origin:'null','sec-fetch-site':'same-origin'});
    assert.equal(noProof.status,400);
    const tampered=await form('/oauth/authorize',{...values,transaction:'x'+transaction},undefined,{origin:browserOrigin,'sec-fetch-site':'same-origin'});
    assert.equal(tampered.status,400);
    const wrongCsrf=await form('/oauth/authorize',{...values,csrf:'incorrect'},undefined,{origin:'null','sec-fetch-site':'same-origin'});
    assert.equal(wrongCsrf.status,400);
    // Simulate a second authorization popup, followed by submission of the
    // FIRST page. Neither page has nor needs an OAuth cookie.
    const second=await request('/oauth/authorize?'+new URLSearchParams({...q,state:'second-tab'}));
    assert.equal(second.status,200);assert.equal(second.headers.get('set-cookie'),null);
    const secondHtml=await second.text();
    assert.notEqual(secondHtml.match(/name="transaction" value="([^"]+)"/)[1],transaction);
    const c=await form('/oauth/authorize',values,undefined,{origin:browserOrigin,'sec-fetch-site':'same-origin'});
    assert.equal((await form('/oauth/authorize',values,undefined,{origin:browserOrigin,'sec-fetch-site':'same-origin'})).status,400);
    assert.equal(c.status,303);const target=new URL(c.headers.get('location'));assert.equal(target.origin,'https://chatgpt.com');assert.equal(target.searchParams.get('iss'),origin);assert.equal(target.searchParams.get('state'),'synthetic-state');
    return {client_id:client,grant_type:'authorization_code',code:target.searchParams.get('code'),code_verifier:verifier,redirect_uri:callback,resource};
  }
  const connect=async(key,scope,browserOrigin)=>{const f=await code(key,scope,browserOrigin);const r=await form('/oauth/token',f);assert.equal(r.status,200);return r.json();};
  return {store,request,api,rpc,tool,create,form,code,connect};
}

test('native engine compiles and exposes all 27 original tools',async()=>{
  assert.equal(toolList.length,27);
  assert.deepEqual(await nativeEngine(null,['tools']),toolList);
  assert.equal((await nativeEngine({op:'validate',state:synthetic()})).ok,true);
  assert.equal((await nativeEngine({op:'validate',state:{coahos:'routine-bundle',routines:[]}})).ok,false);
});

test('HTTP discovery, account key, import, isolation, native write, concurrent CAS, export, and revocation',async t=>{
  const f=await fixture(t);
  const health=await f.request('/health');assert.equal(health.status,200);assert.equal((await health.json()).tools,27);
  assert.match(health.headers.get('content-security-policy'),/form-action 'self';/);
  const md=await (await f.request('/.well-known/oauth-protected-resource/mcp')).json();assert.equal(md.resource,resource);
  const authmd=await (await f.request('/.well-known/oauth-authorization-server')).json();assert.equal(authmd.issuer,origin);assert.deepEqual(authmd.code_challenge_methods_supported,['S256']);
  const list=await (await f.rpc('tools/list')).json();assert.equal(list.result.tools.length,27);
  assert.equal((await f.tool('get_overview')).isError,true);
  const a=await f.create('Synthetic Alice'),b=await f.create('Synthetic Bob');
  assert.match(a,/^ck_[A-Za-z0-9_-]{43}$/);
  assert.equal((await f.api('/account/status')).status,401);
  assert.equal((await f.api('/account/import','POST',{state:synthetic(),expected_revision:1},a)).status,200);
  const status=await (await f.api('/account/status','GET',undefined,a)).json();assert.equal(status.revision,2);assert.equal(status.routines,1);
  assert.equal((await f.api('/account/import','POST',{state:synthetic(),expected_revision:2},a)).status,409);
  const at=(await f.connect(a,'training:read training:write','null')).access_token;
  const bt=(await f.connect(b,'training:read')).access_token;
  assert.equal((await f.tool('list_routines',{},at)).structuredContent.routines[0].name,'Test Strength');
  assert.equal((await f.tool('list_routines',{},bt)).structuredContent.total,0);
  assert.equal((await f.tool('get_routine',{id:'r-fixture'},bt)).isError,true);
  assert.equal((await f.tool('create_equipment',{name:'Test denied',expected_revision:1},bt)).isError,true);
  const two=await Promise.all([f.tool('create_equipment',{name:'Test A',expected_revision:2},at),f.tool('create_equipment',{name:'Test B',expected_revision:2},at)]);
  assert.equal(two.filter(v=>v.isError).length,1);assert.equal(two.filter(v=>v.structuredContent?.revision===3).length,1);
  const before=await f.tool('get_overview',{},at);assert.equal(before.structuredContent.revision,3);
  const targets=await f.tool('get_routine_targets',{id:'r-fixture'},at);assert.equal(targets.structuredContent.targets.length,1);
  const log=await f.tool('log_routine_workout',{id:'r-fixture',day:'2025-11-11',actuals:[{i:0,r:8,w:40}],minutes:45,expected_revision:3},at);
  assert.equal(log.structuredContent.revision,4);assert.equal(log.structuredContent.timestamp_is_sort_anchor,true);
  const report=await f.tool('training_summary',{from:'2025-11-11',to:'2025-11-11'},at);
  assert.equal(report.structuredContent.external_volume_kg,320);
  const exported=await f.api('/account/export','GET',undefined,a);assert.equal(exported.headers.get('x-coahos-revision'),'4');
  const data=await exported.json();assert.equal(data.sessions.length,1);assert.deepEqual(data.notes,synthetic().notes);
  assert.equal((await f.api('/account/revoke','POST',{},a)).status,200);
  assert.equal((await f.tool('get_overview',{},at)).isError,true);
  assert.equal((await f.tool('get_overview',{},bt)).structuredContent.workout_count,0);
});

test('OAuth wrong PKCE, wrong resource, code replay, refresh rotation and replay',async t=>{
  const f=await fixture(t);const key=await f.create('Synthetic OAuth');
  const grant=await f.code(key,'training:read');
  assert.equal((await f.form('/oauth/token',{...grant,code_verifier:'x'.repeat(43)})).status,400);
  assert.equal((await f.form('/oauth/token',{...grant,resource:'https://other.invalid/mcp'})).status,400);
  const first=await (await f.form('/oauth/token',grant)).json();
  assert.ok(first.access_token);assert.equal((await f.form('/oauth/token',grant)).status,400);
  const refresh={client_id:client,resource,grant_type:'refresh_token',refresh_token:first.refresh_token};
  assert.equal((await f.form('/oauth/token',{...refresh,scope:'training:write'})).status,400);
  const second=await (await f.form('/oauth/token',refresh)).json();
  assert.ok(second.refresh_token);assert.notEqual(first.refresh_token,second.refresh_token);
  assert.equal((await f.tool('get_overview',{},first.access_token)).isError,true);
  assert.ok((await f.tool('get_overview',{},second.access_token)).structuredContent);
  assert.equal((await f.form('/oauth/token',refresh)).status,400);
  assert.equal((await f.tool('get_overview',{},second.access_token)).isError,true);
  assert.equal((await f.request('/oauth/authorize?'+new URLSearchParams({client_id:client,redirect_uri:'https://evil.invalid',resource,response_type:'code',state:'test',code_challenge_method:'S256',code_challenge:'x'.repeat(43)}))).status,400);
  assert.equal((await f.request('/mcp',{method:'POST',headers:{origin:'https://evil.invalid','content-type':'application/json'},body:'{}'})).status,403);
});

test('cloud account removal revokes access and leaves only a retryable tombstone',async t=>{
  const f=await fixture(t);const key=await f.create('Synthetic removal');
  const token=(await f.connect(key,'training:read training:write')).access_token;
  assert.equal((await f.api('/account/import','POST',{state:synthetic(),expected_revision:1},key)).status,200);
  assert.equal((await f.api('/account/delete','POST',{confirm:'cancel'},key)).status,400);
  assert.ok((await f.tool('get_overview',{},token)).structuredContent);
  assert.equal((await f.api('/account/delete','POST',{confirm:'DELETE'},key)).status,200);
  assert.equal((await f.api('/account/status','GET',undefined,key)).status,401);
  assert.equal((await f.tool('get_overview',{},token)).isError,true);
  assert.equal((await f.api('/account/delete','POST',{confirm:'DELETE'},key)).status,200);
  const state=[...f.store.data.entries()].find(([k])=>k.startsWith('users/'))[1].value;
  assert.equal(state.deleted,true);assert.equal(state.state,undefined);
  const account=[...f.store.data.entries()].find(([k])=>k.startsWith('auth/accounts/'))[1].value;
  assert.equal(account.disabled,true);assert.equal(account.label,undefined);
  assert.deepEqual(account.grants,{});
});

test('null and foreign origins never gain account or MCP access',async t=>{
  const f=await fixture(t);const key=await f.create('Origin regression');
  for(const origin of ['null','https://evil.invalid']){
    const h={origin,'sec-fetch-site':'same-origin',authorization:'Account '+key};
    assert.equal((await f.request('/account/status',{headers:h})).status,403);
    assert.equal((await f.request('/mcp',{method:'POST',headers:{...h,'content-type':'application/json'},body:JSON.stringify({jsonrpc:'2.0',id:1,method:'tools/list'})})).status,403);
    assert.equal((await f.form('/oauth/token',{grant_type:'authorization_code'},undefined,{origin,'sec-fetch-site':'same-origin'})).status,403);
  }
  assert.equal((await f.request('/.well-known/oauth-authorization-server',{headers:{origin:'https://chatgpt.com'}})).status,200);
});

test('authorization forms survive missing cookies and reject expired, cancelled or mixed-tab transactions',async()=>{
  let now=Date.now();const store=new MemoryStore(),auth=createAuth(store,{origin,secret:randomBytes(32).toString('hex'),clock:()=>now});
  const key=(await auth.createAccount('Synthetic browser')).account_key;
  const verifier=randomBytes(32).toString('base64url');
  const q={response_type:'code',client_id:client,redirect_uri:callback,resource,scope:'training:read',state:'first',code_challenge:createHash('sha256').update(verifier).digest('base64url'),code_challenge_method:'S256'};
  const a=await auth.begin(q),b=await auth.begin({...q,state:'second'});
  const req={headers:{origin,'sec-fetch-site':'same-origin'}};
  const form=(tx,decision='allow')=>({transaction:tx.transaction,csrf:tx.nonce,account_key:key,decision});
  await assert.rejects(auth.consent(req,{...form(a),csrf:b.nonce}),/verification failed/);
  const cancel=new URL(await auth.consent(req,form(b,'deny')));assert.equal(cancel.searchParams.get('error'),'access_denied');
  await assert.rejects(auth.consent(req,form(b)),/already used/);
  const allowed=new URL(await auth.consent(req,form(a)));assert.equal(allowed.searchParams.get('state'),'first');
  const tokens=await auth.exchange({client_id:client,resource,grant_type:'authorization_code',code:allowed.searchParams.get('code'),code_verifier:verifier,redirect_uri:callback});assert.ok(tokens.access_token);
  const expired=await auth.begin(q);now+=16*60000;
  await assert.rejects(auth.consent(req,form(expired)),/expired/i);
});

test('unified web sessions use existing accounts and revision-CAS; stale tabs and cross-site writes fail',async t=>{
  const f=await fixture(t,true),a=await f.create('Web QA A'),b=await f.create('Web QA B');
  const login=async key=>{
    const r=await f.form('/api/handler?route=web/login',{account_key:key},undefined,{origin,'sec-fetch-site':'same-origin'});
    assert.equal(r.status,303);assert.equal(r.headers.get('location'),'/');
    const cookie=r.headers.get('set-cookie');
    assert.match(cookie,/Secure; HttpOnly; SameSite=Lax; Path=\//);return cookie.split(';')[0];
  };
  const cookieA=await login(a),cookieB=await login(b);
  const read=(route,cookie)=>f.request('/api/handler?route=web/'+route,{headers:cookie?{cookie}:{}});
  assert.equal((await read('state')).status,401);
  const sa=await (await read('session',cookieA)).json(),sb=await (await read('session',cookieB)).json();
  assert.notEqual(sa.account_id,sb.account_id);
  const put=(cookie,account,rev,state,o=origin)=>f.request('/api/handler?route=web/state',{method:'PUT',headers:{cookie,origin:o,'sec-fetch-site':o===origin?'same-origin':'cross-site','content-type':'application/json','x-coahos-account':account,'x-gymmane-base-rev':String(rev)},body:JSON.stringify(state)});
  assert.equal((await put(cookieA,sa.account_id,1,synthetic(),'https://evil.invalid')).status,403);
  assert.equal((await put(cookieB,sa.account_id,1,synthetic())).status,409);
  assert.equal((await put(cookieA,sa.account_id,1,synthetic())).status,200);
  assert.equal((await put(cookieA,sa.account_id,1,synthetic())).status,409);
  const mcpToken=(await f.connect(a)).access_token;
  assert.equal((await f.tool('list_routines',{},mcpToken)).structuredContent.routines[0].name,'Test Strength');
  assert.equal((await (await read('state',cookieB)).json()).routines.length,0);
  assert.equal((await f.request('/account/status',{headers:{cookie:cookieA}})).status,200);
  assert.equal((await f.request('/account/status',{headers:{cookie:cookieB,'x-coahos-account':sa.account_id}})).status,409);
  assert.equal((await f.api('/account/revoke','POST',{},undefined)).status,403);
  const stale=await f.request('/account/revoke',{method:'POST',headers:{cookie:cookieB,origin,'x-coahos-account':sa.account_id,'content-type':'application/json'},body:'{}'});
  assert.equal(stale.status,409);
  const fresh=await f.request('/account/revoke',{method:'POST',headers:{cookie:cookieB,origin,'x-coahos-account':sb.account_id,'content-type':'application/json'},body:'{}'});
  assert.equal(fresh.status,200);
  const revoke=await f.form('/api/handler?route=web/logout',{},cookieA,{origin,'sec-fetch-site':'same-origin'});
  assert.equal(revoke.status,303);assert.equal((await read('state',cookieA)).status,401);
});
test('signed-in web OAuth consent is bound to the displayed account',async()=>{
  const store=new MemoryStore(),auth=createAuth(store,{origin,secret:randomBytes(32).toString('hex'),web:true});
  const a=await auth.createAccount('A'),b=await auth.createAccount('B');
  const ca=(await auth.startBrowserSession(a.account_key)).split(';')[0],cb=(await auth.startBrowserSession(b.account_key)).split(';')[0];
  const req=cookie=>({headers:{cookie,origin,'sec-fetch-site':'same-origin'}});
  const verifier=randomBytes(32).toString('base64url');
  const q={response_type:'code',client_id:client,redirect_uri:callback,resource,scope:'training:read',state:'browser-bound',code_challenge:createHash('sha256').update(verifier).digest('base64url'),code_challenge_method:'S256'};
  const tx=await auth.begin(q,await auth.browserAccount(req(ca)));
  const form={transaction:tx.transaction,csrf:tx.nonce,decision:'allow'};
  await assert.rejects(auth.consent(req(cb),form),/account changed/);
  const redirect=new URL(await auth.consent(req(ca),form));
  const result=await auth.exchange({client_id:client,resource,grant_type:'authorization_code',code:redirect.searchParams.get('code'),code_verifier:verifier,redirect_uri:callback});
  assert.equal((await auth.principal({headers:{authorization:'Bearer '+result.access_token}})).id,a.account_id);
});

test('native training sync is revision checked, leaves unrelated cloud data intact, accepts empty routines, and blocks active workouts',async t=>{
  const f=await fixture(t,true),key=await f.create('Android synthetic QA');
  const initial={...synthetic(),nutrition:{private:'keep'},notes:[{n:'keep'}]};
  assert.equal((await f.api('/account/import','POST',{state:initial,expected_revision:1},key)).status,200);
  const training={routines:[{id:'empty',n:'Empty routine',ex:[]}],sessions:[],custom:[],savedPlans:[],customGear:[],bodyweight:[],weeklyPlan:{},planExtras:{},units:'kg'};
  const write=(rev,data)=>f.api('/account/import','POST',{mode:'training_sync',expected_revision:rev,training:data},key);
  assert.equal((await write(1,training)).status,409);
  assert.equal((await write(2,{...training,notes:[]})).status,400);
  assert.equal((await write(2,training)).status,200);
  const out=await (await f.api('/account/export','GET',undefined,key)).json();
  assert.deepEqual(out.notes,initial.notes);assert.deepEqual(out.nutrition,initial.nutrition);
  assert.equal(out.routines[0].n,'Empty routine');
  const account=(await (await f.api('/account/status','GET',undefined,key)).json()).account_id;
  const prev=await f.store.read('users/'+account+'/state.json');
  await f.store.write('users/'+account+'/state.json',{...prev.value,revision:4,state:{...out,live:{id:'active'}}},prev);
  const active=await write(4,training);assert.equal(active.status,409);assert.equal((await active.json()).error,'active_workout');
});

test('password accounts share phone, browser and OAuth identity without exposing legacy keys',async t=>{
  const f=await fixture(t,true);
  const credentials={username:'SyntheticAlice',password:'synthetic-passphrase-qa',label:'Synthetic Alice'};
  const device=(path,method='GET',data,token)=>f.request(path,{method,headers:{'x-coahos-ui':'1',
    ...(token?{authorization:'Device '+token}:{}),...(data!==undefined?{'content-type':'application/json'}:{})},
    ...(data!==undefined?{body:JSON.stringify(data)}:{})});
  const registered=await f.api('/account/register','POST',credentials);assert.equal(registered.status,201);
  const a=await registered.json();assert.match(a.device_token,/^ds_/);assert.equal(a.account_key,undefined);
  assert.equal((await f.api('/account/register','POST',{...credentials,username:'syntheticalice'})).status,409);
  assert.equal((await f.api('/account/login','POST',{username:credentials.username,password:'synthetic-wrong-password'})).status,401);
  const b=await (await f.api('/account/register','POST',{username:'SyntheticBob',password:'synthetic-bob-password'})).json();
  assert.notEqual(a.account_id,b.account_id);
  const training={routines:[{id:'empty',n:'Password account routine',ex:[]}],sessions:[],custom:[],savedPlans:[],customGear:[],bodyweight:[],weeklyPlan:{},planExtras:{},units:'kg'};
  const saved=await device('/account/import','POST',{mode:'training_sync',expected_revision:1,training},a.device_token);assert.equal(saved.status,200);
  assert.equal((await device('/account/import','POST',{mode:'training_sync',expected_revision:1,training},a.device_token)).status,409);
  assert.equal((await device('/account/import','POST',{state:synthetic(),expected_revision:2,replace:true},a.device_token)).status,403);
  const sa=await (await device('/account/status','GET',undefined,a.device_token)).json();
  assert.equal(sa.account_id,a.account_id);assert.equal(sa.username,'syntheticalice');assert.equal(sa.routines,1);
  assert.equal((await (await device('/account/status','GET',undefined,b.device_token)).json()).routines,0);
  assert.equal((await f.tool('get_overview',{},a.device_token)).isError,true);
  const registry=await f.store.read('auth/password-users.json');
  assert.match(registry.value['u:syntheticalice'].salt,/^[a-f0-9]{32}$/);
  assert.match(registry.value['u:syntheticalice'].verifier,/^[a-f0-9]{64}$/);
  assert.ok(!JSON.stringify([...f.store.data.values()]).includes(credentials.password));
  assert.ok(!JSON.stringify([...f.store.data.values()]).includes(a.device_token));
  const login=await f.form('/login',{username:credentials.username,password:credentials.password},undefined,{origin,'sec-fetch-site':'same-origin'});
  assert.equal(login.status,303);const cookie=login.headers.get('set-cookie').split(';')[0];
  const webStatus=await (await f.request('/api/cloud/session',{headers:{cookie}})).json();assert.equal(webStatus.account_id,a.account_id);assert.equal(webStatus.revision,2);
  const verifier=randomBytes(32).toString('base64url');
  const q={response_type:'code',client_id:client,redirect_uri:callback,resource,scope:'training:read',state:'password-qa',code_challenge:createHash('sha256').update(verifier).digest('base64url'),code_challenge_method:'S256'};
  const consent=await f.request('/oauth/authorize?'+new URLSearchParams(q));assert.equal(consent.status,200);
  const page=await consent.text();assert.match(page,/name="username"/);assert.match(page,/name="password"/);
  const form={username:credentials.username,password:credentials.password,csrf:page.match(/name="csrf" value="([^"]+)"/)[1],transaction:page.match(/name="transaction" value="([^"]+)"/)[1],decision:'allow'};
  const allowed=await f.form('/oauth/authorize',form,undefined,{origin,'sec-fetch-site':'same-origin'});
  assert.equal(allowed.status,303);
  const code=new URL(allowed.headers.get('location')).searchParams.get('code');
  const exchanged=await f.form('/oauth/token',{client_id:client,resource,grant_type:'authorization_code',code,code_verifier:verifier,redirect_uri:callback});
  assert.equal(exchanged.status,200);
  const token=(await exchanged.json()).access_token;
  assert.equal((await f.tool('list_routines',{},token)).structuredContent.routines[0].name,'Password account routine');
  const renewed=await f.api('/account/login','POST',{username:credentials.username,password:credentials.password});
  assert.equal(renewed.status,200);const second=(await renewed.json()).device_token;
  assert.notEqual(second,a.device_token);
  assert.equal((await device('/account/device-logout','POST',{},a.device_token)).status,200);
  assert.equal((await device('/account/status','GET',undefined,a.device_token)).status,401);
  assert.equal((await device('/account/status','GET',undefined,second)).status,200);
  assert.notEqual((await f.tool('get_overview',{},token)).isError,true);
  const removed=await f.form('/account/remove',{password:credentials.password,confirm:'DELETE'},cookie,{origin,'sec-fetch-site':'same-origin'});
  assert.equal(removed.status,303);assert.equal((await device('/account/status','GET',undefined,second)).status,401);
  assert.equal((await f.api('/account/login','POST',{username:credentials.username,password:credentials.password})).status,401);
  assert.equal((await f.tool('get_overview',{},token)).isError,true);
  assert.equal((await f.store.read('users/'+a.account_id+'/state.json')).value.deleted,true);
  assert.equal((await f.store.read('auth/password-users.json')).value['u:syntheticalice'].verifier,undefined);
});

test('legacy account upgrade preserves original account, state, MCP grant and old client compatibility',async t=>{
  const f=await fixture(t,true),legacy=await f.create('Legacy upgrade QA');
  assert.equal((await f.api('/account/import','POST',{state:synthetic(),expected_revision:1},legacy)).status,200);
  const before=await (await f.api('/account/status','GET',undefined,legacy)).json();
  const oldToken=(await f.connect(legacy)).access_token;
  const credentials={username:'legacy-upgrade',password:'synthetic-legacy-password'};
  const upgraded=await f.api('/account/register','POST',credentials,legacy);
  assert.equal(upgraded.status,201);const a=await upgraded.json();assert.equal(a.account_id,before.account_id);
  assert.equal((await f.api('/account/register','POST',{username:'another-name',password:credentials.password},legacy)).status,409);
  const read=await f.request('/account/export',{headers:{authorization:'Device '+a.device_token}});assert.equal(read.status,200);assert.equal(read.headers.get('x-coahos-revision'),'2');assert.deepEqual(await read.json(),synthetic());
  assert.equal((await f.tool('list_routines',{},oldToken)).structuredContent.routines[0].name,'Test Strength');
  assert.equal((await f.api('/account/status','GET',undefined,legacy)).status,200);
  const again=await f.api('/account/login','POST',credentials);assert.equal(again.status,200);assert.equal((await again.json()).account_id,before.account_id);
});

test('password attempt throttling, session expiry, and invalid device tokens fail closed',async()=>{
  let now=Date.now();const store=new MemoryStore(),auth=createAuth(store,{origin,secret:randomBytes(32).toString('hex'),web:true,clock:()=>now});
  const a=await auth.registerPassword({username:'throttle-test',password:'synthetic-throttle-password'},'test');
  const session=await auth.startDeviceSession(a);
  for(let n=0;n<8;n++)await assert.rejects(auth.passwordAccount('throttle-test','synthetic-wrong-password'),e=>e.status===401);
  await assert.rejects(auth.passwordAccount('throttle-test','synthetic-throttle-password'),e=>e.status===429);
  now+=16*60000;assert.equal((await auth.passwordAccount('THROTTLE-TEST','synthetic-throttle-password')).id,a.id);
  assert.equal((await auth.accountFromRequest({headers:{authorization:'Device '+session.device_token}})).id,a.id);
  await assert.rejects(auth.accountFromRequest({headers:{authorization:'Device '+session.device_token.slice(0,-1)+'!'}}),e=>e.status===401);
  now+=31*86400000;
  await assert.rejects(auth.accountFromRequest({headers:{authorization:'Device '+session.device_token}}),e=>e.status===401);
});
