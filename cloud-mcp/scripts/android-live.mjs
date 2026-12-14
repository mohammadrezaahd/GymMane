import {randomBytes,createHash} from 'node:crypto';
const origin='https://gymmane-preview.vercel.app',resource=origin+'/mcp',callback='https://chatgpt.com/connector_platform_oauth_redirect';
let key,step='starting';
function check(ok,label){if(!ok)throw Error(label);console.log('PASS '+label);}
const request=(path,options={})=>fetch(origin+path,{redirect:'manual',signal:AbortSignal.timeout(30000),...options});
const api=(path,method='GET',body)=>request(path,{method,headers:{'x-coahos-ui':'1',...(key?{authorization:'Account '+key}:{}),...(body===undefined?{}:{'content-type':'application/json'})},...(body===undefined?{}:{body:JSON.stringify(body)})});
const form=(path,values,headers={})=>request(path,{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded',...headers},body:new URLSearchParams(values)});
async function tool(name,args,token){const r=await request('/mcp',{method:'POST',headers:{authorization:'Bearer '+token,'content-type':'application/json',accept:'application/json, text/event-stream'},body:JSON.stringify({jsonrpc:'2.0',id:1,method:'tools/call',params:{name,arguments:args}})});check(r.status===200,'MCP '+name+' HTTP');return (await r.json()).result;}
try{
 step='health';const health=await (await request('/health')).json();check(health.version==='0.2.2'&&health.tools===27,'new live Android contract');
 step='account';const created=await api('/account/create','POST',{label:'Android synthetic live QA'});check(created.status===201,'create isolated synthetic account');key=(await created.json()).account_key;check(/^ck_[A-Za-z0-9_-]{43}$/.test(key),'account creation returned credential');
 const initial={onboarded:true,units:'kg',routines:[],sessions:[],custom:[],nutrition:{qa:'keep'},notes:[{n:'Synthetic preservation marker'}]};
 const imported=await api('/account/import','POST',{state:initial,expected_revision:1});check(imported.status===200&&(await imported.json()).revision===2,'initialize independent cloud fixture');
 const training={routines:[{id:'r-android-live',n:'Android QA routine',ex:['EIeI8Vf'],p:{EIeI8Vf:[{r:8,w:40,eq:'bar'}]}}],sessions:[],custom:[],savedPlans:[],customGear:[],bodyweight:[],weeklyPlan:{'1':'r-android-live'},planExtras:{},units:'kg'};
 step='phone write';const sync=await api('/account/import','POST',{mode:'training_sync',training,expected_revision:2});check(sync.status===200&&(await sync.json()).revision===3,'Android training writes via canonical URL');
 let exp=await api('/account/export'),stored=await exp.json();check(exp.headers.get('x-coahos-revision')==='3'&&stored.routines[0].n==='Android QA routine'&&stored.notes[0].n===initial.notes[0].n&&stored.nutrition.qa==='keep','shared storage preserves unrelated fields');
 check((await api('/account/import','POST',{mode:'training_sync',training,expected_revision:2})).status===409,'stale native writes rejected');
 step='OAuth';const verifier=randomBytes(32).toString('base64url'),state=randomBytes(12).toString('hex'),cid='https://chatgpt.com/oauth/client.json';
 const q={response_type:'code',client_id:cid,redirect_uri:callback,resource,scope:'training:read training:write',state,code_challenge:createHash('sha256').update(verifier).digest('base64url'),code_challenge_method:'S256'};
 const consent=await request('/oauth/authorize?'+new URLSearchParams(q));check(consent.status===200,'canonical consent page');
 const html=await consent.text();const csrf=html.match(/name="csrf" value="([^"]+)"/)?.[1],transaction=html.match(/name="transaction" value="([^"]+)"/)?.[1];
 check(!!csrf&&!!transaction,'signed consent form');const submitted=await form('/oauth/authorize',{csrf,transaction,account_key:key,decision:'allow'},{origin,'sec-fetch-site':'same-origin'});check(submitted.status===303,'consent redirect');
 const redirect=new URL(submitted.headers.get('location'));check(redirect.origin==='https://chatgpt.com'&&redirect.pathname==='/connector_platform_oauth_redirect'&&redirect.searchParams.get('state')===state&&redirect.searchParams.get('iss')===origin,'exact callback and issuer');
 const token=await form('/oauth/token',{client_id:cid,grant_type:'authorization_code',code:redirect.searchParams.get('code'),code_verifier:verifier,redirect_uri:callback,resource});check(token.status===200,'canonical ChatGPT CIMD token exchange');const access=(await token.json()).access_token;
 step='MCP write';const routines=await tool('list_routines',{},access);check(routines.structuredContent?.routines?.[0]?.name==='Android QA routine','MCP reads the phone routine');
 const log=await tool('log_routine_workout',{id:'r-android-live',day:'2025-11-11',actuals:[{i:0,r:8,w:40}],minutes:45,expected_revision:3},access);check(log.structuredContent?.revision===4,'MCP logs actual workout');
 step='phone read';exp=await api('/account/export');stored=await exp.json();check(exp.headers.get('x-coahos-revision')==='4'&&stored.sessions.length===1&&stored.routines[0].id==='r-android-live','phone reads MCP workout from same private state');
 check((await api('/account/import','POST',{mode:'training_sync',training,expected_revision:3})).status===409,'phone cannot overwrite new MCP workout');
 training.sessions=stored.sessions;training.routines[0].n='Android QA revised';const updated=await api('/account/import','POST',{mode:'training_sync',training,expected_revision:4});check(updated.status===200&&(await updated.json()).revision===5,'fresh phone edit retains MCP workout');
 const overview=await tool('get_overview',{},access);check(overview.structuredContent?.workout_count===1&&overview.structuredContent?.revision===5,'MCP reads latest phone revision');
 console.log('ANDROID_LIVE_RESULT=PASS');
}catch(e){console.error('ANDROID_LIVE_RESULT=FAIL step='+step+' type='+e.name+(e.message&&/^[A-Za-z0-9 ._-]{1,120}$/.test(e.message)?' check='+e.message:''));process.exitCode=1;}
finally{if(key){try{const r=await api('/account/delete','POST',{confirm:'DELETE'});console.log('Synthetic account cleanup '+(r.ok?'PASS':'FAIL HTTP '+r.status));if(!r.ok)process.exitCode=1;}catch{console.log('Synthetic cleanup failed');process.exitCode=1;}}}
