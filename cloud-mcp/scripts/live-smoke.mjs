import {randomBytes,createHash} from 'node:crypto';
import {chromium} from 'playwright';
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
// This intentionally uses a real Chromium form navigation, not a Node
// fetch redirect. Intercept the exact synthetic callback before it goes to
// ChatGPT; exchange the captured code only against our own OAuth server.
async function browserConnect(key){
  const cid='https://chatgpt.com/oauth/client.json';
  const state='browser-'+randomBytes(12).toString('hex');
  const v=randomBytes(32).toString('base64url');
  const q={response_type:'code',client_id:cid,redirect_uri:callback,resource,scope:'training:read',state,code_challenge:createHash('sha256').update(v).digest('base64url'),code_challenge_method:'S256'};
  const browser=await chromium.launch({headless:true});
  try{
    const context=await browser.newContext();
    const page=await context.newPage();
    let captured=null,blocked=false;
    page.on('console',m=>{if(m.text().includes('form-action'))blocked=true;});
    // Intercept the redirected GET via CDP, including redirects of a form POST.
    const cdp=await context.newCDPSession(page);
    await cdp.send('Fetch.enable',{patterns:[{urlPattern:callback+'*',requestStage:'Request'}]});
    cdp.on('Fetch.requestPaused',async event=>{
      const u=new URL(event.request.url);
      if(u.origin==='https://chatgpt.com'&&u.pathname==='/connector_platform_oauth_redirect'&&event.request.method==='GET'){
        captured=u;
        await cdp.send('Fetch.fulfillRequest',{requestId:event.requestId,responseCode:200,responseHeaders:[{name:'Content-Type',value:'text/plain'}],body:Buffer.from('Synthetic callback reached').toString('base64')});
      }else await cdp.send('Fetch.failRequest',{requestId:event.requestId,errorReason:'BlockedByClient'});
    });
    const res=await page.goto(origin+'/oauth/authorize?'+new URLSearchParams(q),{waitUntil:'domcontentloaded'});
    check(res?.status()===200,'Chromium consent page loaded');
    const policies=(await res.headersArray()).filter(h=>h.name.toLowerCase()==='content-security-policy').map(h=>h.value);
    check(policies.length>0&&policies.every(p=>!p.includes('form-action')||p.includes(callback)),'all browser CSP policies allow exact OAuth callback');
    try{await page.getByLabel('Your coahOS account key').fill(key);}catch{throw Error('Chromium could not fill synthetic account credential');}
    await page.getByRole('button',{name:'Authorize connection'}).click({noWaitAfter:true});
    try{await page.waitForURL(u=>u.origin==='https://chatgpt.com'&&u.pathname==='/connector_platform_oauth_redirect',{timeout:15000,waitUntil:'domcontentloaded'});}catch{throw Error(blocked?'Chromium CSP blocked OAuth form redirect':'Chromium did not reach callback');}
    check(!blocked&&!!captured&&captured.searchParams.get('state')===state&&captured.searchParams.get('iss')===origin,'real Chromium POST follows 303 to exact ChatGPT callback');
    const r=await form('/oauth/token',{client_id:cid,grant_type:'authorization_code',code:captured.searchParams.get('code'),code_verifier:v,redirect_uri:callback,resource});
    check(r.status===200,'browser-issued authorization code exchanged');
    return await r.json();
  }finally{await browser.close();}
}
try{
  step='version';let health;
  for(let i=0;i<30;i++){
    try{const r=await call('/health');if(r.ok){health=await r.json();if(health.version==='0.1.4')break;}}catch{}
    await new Promise(resolve=>setTimeout(resolve,3000));
  }
  check(health?.version==='0.1.4'&&health.tools===27,'public production 0.1.4 health and native engine');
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
  step='Chromium OAuth';const c=await browserConnect(keyA);
  check((await tool('get_overview',{},c.access_token)).structuredContent.revision===4,'browser-issued ChatGPT CIMD credential reads exact account');
  step='revocation';check((await api('/account/revoke','POST',{},keyA)).status===200,'revoke all authorizations');
  check((await tool('get_overview',{},c.access_token)).isError===true,'revoked access denied on live deployment');
  step='deletion';check((await api('/account/delete','POST',{confirm:'DELETE'},keyA)).status===200,'synthetic cloud account removed');
  check((await api('/account/status','GET',undefined,keyA)).status===401,'deleted account key denied');
  keyA=null;
  console.log('LIVE_SMOKE_RESULT=PASS');
}catch(e){console.error('LIVE_SMOKE_RESULT=FAIL step='+step+' reason='+e.message);process.exitCode=1;}
finally{for(const key of [keyA,keyB]){if(key){try{const r=await api('/account/delete','POST',{confirm:'DELETE'},key);console.log('Synthetic account cleanup: '+(r.ok?'PASS':'HTTP '+r.status));if(!r.ok)process.exitCode=1;}catch{console.log('Synthetic account cleanup failed');process.exitCode=1;}}}}
