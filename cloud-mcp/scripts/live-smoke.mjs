import {randomBytes,createHash} from 'node:crypto';
const origin='https://coahos-mcp.vercel.app',resource=origin+'/mcp',callback='https://chatgpt.com/connector_platform_oauth_redirect';
const verifier=randomBytes(32).toString('base64url'),challenge=createHash('sha256').update(verifier).digest('base64url');
let keyA,keyB,at,bt,step='starting';
function check(ok,label){if(!ok)throw Error(label);console.log('PASS '+label);}
const call=(path,options={})=>fetch(origin+path,{redirect:'manual',signal:AbortSignal.timeout(25000),...options});
const api=(path,method='GET',data,key)=>call(path,{method,headers:{'x-coahos-ui':'1',...(key?{authorization:'Account '+key}:{}),...(data!==undefined?{'content-type':'application/json'}:{})},...(data!==undefined?{body:JSON.stringify(data)}:{})});
const form=(path,values,cookie,headers={})=>call(path,{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded',...(cookie?{cookie}:{}),...headers},body:new URLSearchParams(values)});
const rpc=(method,params={},token)=>call('/mcp',{method:'POST',headers:{'content-type':'application/json',accept:'application/json, text/event-stream',...(token?{authorization:'Bearer '+token}:{})},body:JSON.stringify({jsonrpc:'2.0',id:1,method,params})});
async function tool(name,args={},token){let r=await rpc('tools/call',{name,arguments:args},token);if(r.status!==200)throw Error('tool '+name+' HTTP '+r.status);return (await r.json()).result;}
async function account(label){const r=await api('/account/create','POST',{label});if(r.status!==201)throw Error('Account creation HTTP '+r.status);return (await r.json()).account_key;}
async function connect(key,scope,client='coahos-chatgpt'){
  const q={response_type:'code',client_id:client,redirect_uri:callback,resource,scope,state:'synthetic-'+randomBytes(8).toString('hex'),code_challenge:challenge,code_challenge_method:'S256'};
  const a=await call('/oauth/authorize?'+new URLSearchParams(q));if(a.status!==200)throw Error('Authorize HTTP '+a.status+' client '+client);
  const html=await a.text(),csrf=html.match(/name="csrf" value="([^"]+)"/)?.[1],transaction=html.match(/name="transaction" value="([^"]+)"/)?.[1];
  check(!!csrf&&!!transaction&&!a.headers.has('set-cookie'),'OAuth page contains independent signed transaction and requires no cookie');
  const values={account_key:key,csrf,transaction,decision:'allow'};
  check((await form('/oauth/authorize',values,undefined,{origin:'null','sec-fetch-site':'cross-site'})).status===403,'cross-site null origin rejected');
  check((await form('/oauth/authorize',{account_key:key,csrf,decision:'allow'},undefined,{origin:'null','sec-fetch-site':'same-origin'})).status===400,'missing signed transaction rejected');
  check((await form('/oauth/authorize',{...values,transaction:'x'+transaction},undefined,{origin,'sec-fetch-site':'same-origin'})).status===400,'tampered signed transaction rejected');
  const second=await call('/oauth/authorize?'+new URLSearchParams({...q,state:'second-tab'}));
  check(second.status===200&&(await second.text()).includes('name="transaction"'),'parallel authorization page opened');
  const c=await form('/oauth/authorize',values,undefined,{origin:'null','sec-fetch-site':'same-origin'});
  check((await form('/oauth/authorize',values,undefined,{origin:'null','sec-fetch-site':'same-origin'})).status===400,'consent replay rejected');
  if(c.status!==303)throw Error('Consent HTTP '+c.status);
  const target=new URL(c.headers.get('location'));
  check(target.origin==='https://chatgpt.com'&&target.searchParams.get('iss')===origin&&target.searchParams.get('state')===q.state,'OAuth exact redirect and issuer');
  const exchange={client_id:client,grant_type:'authorization_code',code:target.searchParams.get('code'),code_verifier:verifier,redirect_uri:callback,resource};
  const wrong=await form('/oauth/token',{...exchange,code_verifier:'x'.repeat(43)});
  check(wrong.status===400,'wrong PKCE rejected');
  const tok=await form('/oauth/token',exchange);
  if(tok.status!==200)throw Error('Token exchange HTTP '+tok.status);
  const credentials=await tok.json();
  check((await form('/oauth/token',exchange)).status===400,'code replay rejected');
  return credentials;
}
try{
  step='version';let health;
  for(let i=0;i<30;i++){
    try{const r=await call('/health');if(r.ok){health=await r.json();if(health.version==='0.1.3')break;}}catch{}
    await new Promise(resolve=>setTimeout(resolve,3000));
  }
  check(health?.version==='0.1.3'&&health.tools===27,'public production 0.1.3 health and native engine');
  const p=await call('/');check(p.status===200&&(await p.text()).includes('Create a cloud account'),'public dashboard');
  const md=await (await call('/.well-known/oauth-protected-resource/mcp')).json();check(md.resource===resource&&md.authorization_servers.includes(origin),'resource metadata');
  const om=await (await call('/.well-known/oauth-authorization-server')).json();check(om.issuer===origin&&om.code_challenge_methods_supported.includes('S256'),'authorization metadata');
  const l=await (await rpc('tools/list')).json();check(l.result.tools.length===27,'27 tools discovered');
  check((await tool('get_overview')).isError===true,'unauthenticated training data denied');
  step='accounts';keyA=await account('Synthetic deployment QA A');keyB=await account('Synthetic deployment QA B');check(/^ck_[A-Za-z0-9_-]{43}$/.test(keyA)&&keyA!==keyB,'two isolated synthetic accounts created');
  const state={onboarded:true,custom:[],routines:[{id:'r-live-smoke',n:'Synthetic Strength',ex:['EIeI8Vf'],p:{EIeI8Vf:[{r:8,w:40,eq:'bar'}]}}],sessions:[],weeklyPlan:{'1':'r-live-smoke'},bodyweight:[],notes:[{id:'private',n:'Synthetic preservation check'}]};
  let r=await api('/account/import','POST',{state,expected_revision:1},keyA);check(r.status===200&&(await r.json()).revision===2,'native backup saved in private Blob');
  step='OAuth';const a=await connect(keyA,'training:read training:write');at=a.access_token;const b=await connect(keyB,'training:read');bt=b.access_token;
  check((await tool('list_routines',{},at)).structuredContent.routines[0].name==='Synthetic Strength','authenticated cloud routine read');
  check((await tool('list_routines',{},bt)).structuredContent.total===0&&(await tool('get_routine',{id:'r-live-smoke'},bt)).isError===true,'cross-account read denied');
  check((await tool('create_equipment',{name:'Not permitted',expected_revision:1},bt)).isError===true,'read-only grant cannot write');
  step='concurrency';const pair=await Promise.all([tool('create_equipment',{name:'Synthetic QA gear A',expected_revision:2},at),tool('create_equipment',{name:'Synthetic QA gear B',expected_revision:2},at)]);
  check(pair.filter(x=>x.isError).length===1&&pair.filter(x=>x.structuredContent?.revision===3).length===1,'real Blob CAS concurrency: one write, one conflict');
  step='historical';const log=await tool('log_routine_workout',{id:'r-live-smoke',day:'2025-11-11',actuals:[{i:0,r:8,w:40}],minutes:45,expected_revision:3},at);
  check(log.structuredContent?.revision===4&&log.structuredContent.timestamp_is_sort_anchor===true,'historical routine log persisted without invented time');
  const report=await tool('training_summary',{from:'2025-11-11',to:'2025-11-11'},at);
  check(report.structuredContent?.external_volume_kg===320,'native analytics verified from persisted log');
  const exported=await api('/account/export','GET',undefined,keyA),backup=await exported.json();
  check(exported.headers.get('x-coahos-revision')==='4'&&backup.sessions.length===1&&backup.notes[0].n==='Synthetic preservation check','export preserves unrelated backup fields');
  step='refresh';const refresh={client_id:'coahos-chatgpt',resource,grant_type:'refresh_token',refresh_token:a.refresh_token};
  r=await form('/oauth/token',refresh);check(r.status===200,'persistent OAuth refresh');
  const fresh=await r.json();check((await tool('get_overview',{},at)).isError===true,'rotated access credential invalidated');at=fresh.access_token;
  check((await tool('get_overview',{},at)).structuredContent.revision===4,'new access credential works');
  check((await form('/oauth/token',refresh)).status===400&&(await tool('get_overview',{},at)).isError===true,'refresh replay revokes grant');
  step='CIMD';const c=await connect(keyA,'training:read','https://chatgpt.com/oauth/client.json');
  check((await tool('get_overview',{},c.access_token)).structuredContent.revision===4,'ChatGPT CIMD client metadata and token exchange');
  step='revocation';check((await api('/account/revoke','POST',{},keyA)).status===200,'revoke all authorizations');
  check((await tool('get_overview',{},c.access_token)).isError===true,'revoked access denied on live deployment');
  step='deletion';check((await api('/account/delete','POST',{confirm:'DELETE'},keyA)).status===200,'synthetic cloud account removed');
  check((await api('/account/status','GET',undefined,keyA)).status===401,'deleted account key denied');
  keyA=null;
  console.log('LIVE_SMOKE_RESULT=PASS');
}catch(e){console.error('LIVE_SMOKE_RESULT=FAIL step='+step+' reason='+e.message);process.exitCode=1;}
finally{for(const key of [keyA,keyB]){if(key){try{const r=await api('/account/delete','POST',{confirm:'DELETE'},key);console.log('Synthetic account cleanup: '+(r.ok?'PASS':'HTTP '+r.status));if(!r.ok)process.exitCode=1;}catch{console.log('Synthetic account cleanup failed');process.exitCode=1;}}}}
