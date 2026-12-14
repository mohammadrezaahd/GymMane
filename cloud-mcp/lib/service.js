import { Fault, conflict, MAX_STATE, plain, change } from './storage.js';
import { READ, WRITE, htmlEscape } from './auth.js';
// Android sync only transfers training data. Preserve unrelated cloud fields
// including media references, nutrition and other web-only state.
const TRAINING_KEYS=new Set(["routines","sessions","custom","savedPlans","customGear","bodyweight","weeklyPlan","planExtras","planId","multiPlan","rotation","rotationIds","rotationNext","rotationRest","planMoves","groupNames","collapsedGroups","units","lengthUnits","rest","miniRest","changeRest","sideRest","repsOnly","repsOnlyOff","eachSide","eachSideOff","keepCounting","pairOn","assisted","assistedOff","bodyOn","bodyOff","bodyShare","exRest","exUnits","exDist","barKg","stacks","plateBar","exMode","exSecondary","progress","holdStep","progressRules","warmup","rpe","effort","stepKg","stepLb","autoProgress","autoAdvance","autoHold","countdown","deload","deloadFrom","weekStart"]);
const TRAINING_LISTS=['routines','sessions','custom','savedPlans','customGear','bodyweight'];
const TRAINING_MAPS=['weeklyPlan','planExtras'];
const activeWorkout=s=>s.live!=null||s.activeRoutine!=null;
const PROTOCOLS=['2025-11-25','2025-06-18','2025-03-26'];
const EMPTY=()=>({onboarded:true,units:'kg',custom:[],routines:[],sessions:[],savedPlans:[],weeklyPlan:{},planExtras:{},multiPlan:false,bodyweight:[]});
const pathFor=id=>'users/'+id+'/state.json';
const EMPTY_STATE=()=>({revision:1,source:'empty',updatedAt:null,state:EMPTY()});
const bad=(message,status=400,code='invalid_request')=>{throw new Fault(status,message,code);};
function json(res,value,status=200){
  res.statusCode=status;res.setHeader('content-type','application/json; charset=utf-8');res.end(JSON.stringify(value));
}
function text(res,value,status=200){res.statusCode=status;res.setHeader('content-type','text/plain; charset=utf-8');res.end(value);}
function rpc(id,result){return {jsonrpc:'2.0',id,result};}
function rpcError(id,code,message){return {jsonrpc:'2.0',id,error:{code,message}};}
function toolError(message,challenge){
  return {isError:true,content:[{type:'text',text:message}],...(challenge?{_meta:{'mcp/www_authenticate':[challenge]}}:{})};
}
function urlQuery(req,origin){
  const url=new URL(req.url??'/',origin);
  const out=Object.create(null);
  for(const [k,v] of url.searchParams){if(Object.hasOwn(out,k))bad('Duplicate query parameter.');out[k]=v;}
  // Vercel rewrites may expose the destination query through req.query.
  if(req.query && plain(req.query))for(const [k,v] of Object.entries(req.query)){
    if(Array.isArray(v))bad('Duplicate query parameter.');
    if(typeof v==='string' && !Object.hasOwn(out,k))out[k]=v;
  }
  const exact={'/mcp':'mcp','/.well-known/oauth-protected-resource':'resource','/.well-known/oauth-protected-resource/mcp':'resource',
    '/.well-known/oauth-authorization-server':'metadata','/oauth/authorize':'authorize','/oauth/token':'token','/oauth/revoke':'revoke','/health':'health'};
  const webPaths={'/account':'web/account','/login':'web/login','/signup':'web/signup','/logout':'web/logout','/account/upgrade':'web/upgrade','/account/remove':'web/remove','/api/cloud/session':'web/session','/api/state':'web/state','/api/rev':'web/rev','/api/info':'web/info'};
  const route=exact[url.pathname]??webPaths[url.pathname]??(url.pathname.startsWith('/account/')?url.pathname.slice(1):out.route);
  return {route,query:out};
}
async function raw(req,max){
  if(Number(req.headers['content-length']??0)>max)bad('Request exceeds size limit.',413);
  if(req.body!==undefined){
    if(Buffer.isBuffer(req.body)){if(req.body.length>max)bad('Request exceeds size limit.',413);return req.body.toString('utf8');}
    if(typeof req.body==='string'){if(Buffer.byteLength(req.body)>max)bad('Request exceeds size limit.',413);return req.body;}
    if(plain(req.body)){if(Buffer.byteLength(JSON.stringify(req.body))>max)bad('Request exceeds size limit.',413);return req.body;}
    bad('Invalid request body.');
  }
  const parts=[];let size=0;
  for await(const part of req){const b=Buffer.from(part);size+=b.length;if(size>max)bad('Request exceeds size limit.',413);parts.push(b);}
  return Buffer.concat(parts).toString('utf8');
}
async function body(req,format='json',max=MAX_STATE+65536){
  const ct=(req.headers['content-type']??'').split(';')[0].trim();
  if(ct!==(format==='json'?'application/json':'application/x-www-form-urlencoded'))bad('Unsupported content type.',415);
  const b=await raw(req,max);let obj;
  if(format==='json'){
    if(plain(b))obj=b;else try{obj=JSON.parse(b);}catch{bad('Invalid JSON.');}
    if(!plain(obj))bad('Expected a JSON object.');
  }else{
    if(plain(b))obj=b;
    else{
      obj=Object.create(null);
      for(const [k,v] of new URLSearchParams(b)){if(Object.hasOwn(obj,k))bad('Duplicate form field.');obj[k]=v;}
    }
    if(Object.values(obj).some(v=>typeof v!=='string'))bad('Invalid form field.');
  }
  return obj;
}
function requireMethod(req,res,...allowed){
  if(!allowed.includes(req.method)){res.setHeader('allow',allowed.join(', '));bad('Method not allowed.',405);}
}
function consentPage(tx,web=false){
  return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Connect coahOS</title><link rel="stylesheet" href="'+(web?'/cloud-assets/style.css':'/style.css')+'"></head><body><main class="shell"><div class="brand">coahOS <span>Cloud</span></div><section class="panel"><div class="eyebrow">Secure account connection</div><h1>Connect to ChatGPT</h1><p class="muted">Authorize access to your own training account.</p><ul>'+tx.grants.map(g=>'<li>'+htmlEscape(g)+'</li>').join('')+'</ul><form method="post" action="/oauth/authorize"><input type="hidden" name="csrf" value="'+htmlEscape(tx.nonce)+'"><input type="hidden" name="transaction" value="'+htmlEscape(tx.transaction)+'">'+(tx.accountLabel?'<p>Signed in as <strong>'+htmlEscape(tx.accountLabel)+'</strong>. Authorize only if you want ChatGPT to access this account.</p>':'<label for="username">Username</label><input id="username" name="username" autocomplete="username" maxlength="32"><label for="password">Password</label><input id="password" name="password" type="password" autocomplete="current-password" maxlength="256"><details><summary>Older account (0.3.0)</summary><label for="key">Legacy account key</label><input id="key" name="account_key" type="password" autocomplete="off" maxlength="46"><p class="muted">Only use the old key if you have not upgraded your account.</p></details>')+'<div class="actions"><button name="decision" value="allow">Authorize connection</button><button name="decision" value="deny" class="secondary" formnovalidate>Cancel</button></div></form><p><a href="'+(web?'/account':'/')+'" target="_blank" rel="noopener noreferrer">Create or manage your cloud account</a></p></section></main></body></html>';
}
function accountPage(origin,account=null,summary=null,newKey=null,username=null){
  const label=htmlEscape(account?.label??'');
  return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="color-scheme" content="dark"><title>coahOS | Your account</title><link rel="stylesheet" href="/cloud-assets/style.css"></head><body><main class="shell"><div class="brand">coahOS <span>Cloud</span></div><section class="hero"><h1>Your training.<br>Connected.</h1><p>One private training workspace for the web app and ChatGPT.</p></section>'+
    (account?'<section class="panel"><div class="eyebrow">Signed in</div><h2>'+label+'</h2>'+
      (newKey?'<div class="notice"><strong>Save your recovery key now.</strong><p>It is shown once and is required to sign in on another device. Do not share it or paste it into ChatGPT.</p><code class="key">'+htmlEscape(newKey)+'</code></div>':'')+
      (username?'<p class="muted">Username: '+htmlEscape(username)+'</p>':'<details><summary>Upgrade to username and password</summary><form method="post" action="/account/upgrade"><label>Username<input name="username" required autocomplete="username" minlength="3" maxlength="32"></label><label>New password<input name="password" required type="password" autocomplete="new-password" minlength="12" maxlength="256"></label><label>Current legacy key<input name="account_key" required type="password" autocomplete="off" maxlength="46"></label><button>Upgrade existing account</button></form></details>')+
      '<div class="stats"><div><strong>'+summary.routines+'</strong><span>Routines</span></div><div><strong>'+summary.programs+'</strong><span>Programs</span></div><div><strong>'+summary.workouts+'</strong><span>Workouts</span></div><div><strong>'+summary.revision+'</strong><span>Revision</span></div></div><div class="actions"><a href="/" class="button">Open training app</a><a href="/cloud-tools.html" class="button secondary">Backup &amp; account tools</a><a href="/account/export" class="button secondary">Export JSON</a></div></section><section class="panel"><h2>Connect to ChatGPT</h2><p>Add a custom MCP app with OAuth / CIMD. Use this endpoint:</p><code>'+htmlEscape(origin+'/mcp')+'</code><p class="muted">Authorize your signed-in account. Both surfaces read and write the same private cloud data. Previous MCP connections remain valid until revoked.</p><form method="post" action="/logout"><button class="secondary">Sign out of web app</button></form></section>':
      '<section class="columns"><div class="panel"><h2>Create a cloud account</h2><p class="muted">Use the same username and password on your phone, web and ChatGPT. Keep your password in a password manager; email recovery is not available yet.</p><form method="post" action="/signup"><label>Display name<input name="label" maxlength="80" autocomplete="nickname"></label><label>Username<input name="username" required autocomplete="username" minlength="3" maxlength="32"></label><label>Password<input name="password" required type="password" autocomplete="new-password" minlength="12" maxlength="256"></label><button>Create account</button></form></div><div class="panel"><h2>Sign in</h2><form method="post" action="/login"><label>Username<input name="username" required autocomplete="username" maxlength="32"></label><label>Password<input name="password" required type="password" autocomplete="current-password" maxlength="256"></label><button>Sign in</button></form><details><summary>Existing 0.3.0 account</summary><p>Use your old key once to sign in and upgrade your existing account.</p><form method="post" action="/login"><label>Legacy account key<input name="account_key" type="password" required maxlength="46" autocomplete="off"></label><button>Sign in with old key</button></form></details></div></section>')+
    (account&&username?'<section class="panel"><details><summary>Delete cloud account</summary><p>Deletes this cloud account, training data and all sessions. Local phone backups remain. This is irreversible.</p><form method="post" action="/account/remove"><label>Current password<input name="password" required type="password" autocomplete="current-password" maxlength="256"></label><label>Type DELETE<input name="confirm" required autocomplete="off"></label><button>Delete account</button></form></details></section>':'')+
    '<p class="muted">Private beta. Cloud JSON storage limit: 3 MB. Android training sync is optional. Media files are not included in JSON backups; cloud media upload is not enabled yet.</p></main></body></html>';
}
export function createService({store,auth,engine,tools,origin,clock=Date.now,web=false}){
  const toolMap=new Map(tools.map(t=>[t.name,t]));
  async function load(id){
    const previous=await store.read(pathFor(id));
    const data=previous?.value??EMPTY_STATE();
    if(data?.deleted===true)bad('Cloud account deleted.',410,'account_deleted');
    if(!plain(data)||!Number.isSafeInteger(data.revision)||data.revision<1||!plain(data.state))throw Error('Invalid stored envelope');
    return {previous,data};
  }
  async function save(id,previous,revision,state,source){
    if(!plain(state)||Buffer.byteLength(JSON.stringify(state))>MAX_STATE)bad('Training state exceeds the current 3 MB limit.',413);
    const data={revision,state,updatedAt:new Date(clock()).toISOString(),source};
    await store.write(pathFor(id),data,previous);
    return data;
  }
  async function runMcp(req,res){
    requireMethod(req,res,'POST');
    const version=req.headers['mcp-protocol-version'];
    if(version && !PROTOCOLS.includes(version))return json(res,rpcError(null,-32600,'Unsupported protocol version.'),400);
    const msg=await body(req,'json',1024*1024);
    if(msg.jsonrpc!=='2.0'||typeof msg.method!=='string')return json(res,rpcError(null,-32600,'Invalid request.'),400);
    if(!Object.hasOwn(msg,'id')){res.statusCode=202;res.end();return;}
    const id=msg.id;
    if(typeof id!=='string'&&!Number.isSafeInteger(id))return json(res,rpcError(null,-32600,'Invalid request identifier.'),400);
    if(msg.params!==undefined&&!plain(msg.params))return json(res,rpcError(id,-32602,'Invalid params.'));
    const p=msg.params??{};
    if(msg.method==='initialize')return json(res,rpc(id,{protocolVersion:PROTOCOLS.includes(p.protocolVersion)?p.protocolVersion:PROTOCOLS[0],
      capabilities:{tools:{}},serverInfo:{name:'coahos-training-cloud',version:'0.3.0'},
      instructions:'Use only the authorized account. Search exercises before creating. Read the current revision before writes and re-read on conflicts. Loads are in kg. Record only actual completed sets, never invent historical dates, times or weights. A write updates the same private state used by the signed-in coahOS Web app; Android backup transfer remains manual until native sync is enabled.'}));
    if(msg.method==='ping')return json(res,rpc(id,{}));
    if(msg.method==='tools/list')return json(res,rpc(id,{tools}));
    if(msg.method!=='tools/call')return json(res,rpcError(id,-32601,'Method not found.'));
    const tool=toolMap.get(p.name);
    if(!tool)return json(res,rpcError(id,-32602,'Unknown tool.'));
    if(p.arguments!==undefined&&!plain(p.arguments))return json(res,rpcError(id,-32602,'Invalid tool arguments.'));
    const write=tool.annotations?.readOnlyHint===false,scope=write?WRITE:READ;
    const principal=await auth.principal(req);
    if(!principal||!principal.scopes.includes(scope))return json(res,rpc(id,toolError('Authorization required.',auth.authChallenge(scope,!principal))));
    const {previous,data}=await load(principal.id);
    const args=p.arguments??{};
    if(write && args.expected_revision!==data.revision)return json(res,rpc(id,toolError('Revision conflict. Re-read state before retrying. Current revision: '+data.revision)));
    try {
      const result=await engine({op:'call',state:data.state,revision:data.revision,name:p.name,arguments:args});
      if(!result.ok)return json(res,rpc(id,toolError(result.error??'Invalid operation.')));
      if(write){
        if(result.revision!==data.revision+1||!plain(result.state))throw Error('Invalid native write result');
        await save(principal.id,previous,result.revision,result.state,'mcp');
      }else if(result.revision!==data.revision)throw Error('Invalid native read result');
      if(!plain(result.result))throw Error('Invalid native result');
      return json(res,rpc(id,{structuredContent:result.result,content:[{type:'text',text:JSON.stringify(result.result)}]}));
    } catch(e) {
      if(e instanceof Fault)return json(res,rpc(id,toolError(e.message)));
      console.error('coahos_native_call_failed',{tool:p.name});
      return json(res,rpc(id,toolError('Unable to complete operation. Re-read state before retrying.')));
    }
  }
  return async function handle(req,res){
    res.setHeader('cache-control','private, no-store');res.setHeader('pragma','no-cache');
    res.setHeader('x-content-type-options','nosniff');res.setHeader('referrer-policy','no-referrer');
    res.setHeader('content-security-policy',"default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'");
    let route;
    const html=(page,status=200)=>{res.statusCode=status;res.setHeader('content-type','text/html; charset=utf-8');res.setHeader('referrer-policy','same-origin');return res.end(page);};
    const go=location=>{res.statusCode=303;res.setHeader('location',location);return res.end();};
    try{
      const parsed=urlQuery(req,origin);route=parsed.route;const q=parsed.query;
      const requestOrigin=req.headers.origin;
      const isAuthorizationPage=route==='authorize'&&req.method==='GET';
      const isPublicRead=req.method==='GET'&&(route==='resource'||route==='metadata'||route==='health');
      // no-referrer can serialize a same-origin HTML form POST's Origin as null.
      // Permit that case ONLY on consent, with same-origin Fetch Metadata and the
      // signed per-form transaction + matching nonce + explicit account key.
      // Never permit null origins for account, token or MCP calls.
      const browserConsent=route==='authorize'&&req.method==='POST';
      const fetchSite=req.headers['sec-fetch-site'];
      const webForm=web&&req.method==='POST'&&['web/login','web/signup','web/logout','web/upgrade','web/remove'].includes(route);
      const privateSameOriginForm=(browserConsent||webForm)&&requestOrigin==='null'&&fetchSite==='same-origin';
      const chatgptMcp=route==='mcp'&&requestOrigin==='https://chatgpt.com';
      if(browserConsent&&fetchSite&&fetchSite!=='same-origin')bad('Forbidden origin.',403);
      if(requestOrigin && requestOrigin!==origin && !privateSameOriginForm && !chatgptMcp && !isAuthorizationPage && !isPublicRead){
        bad('Forbidden origin.',403);
      }
      if(web&&typeof route==='string'&&route.startsWith('web/')){
        const readOnly=req.method==='GET'||req.method==='HEAD';
        if(!readOnly&&((requestOrigin!==origin&&!privateSameOriginForm)||(fetchSite&&fetchSite!=='same-origin')))bad('Forbidden web origin.',403);
        if(route==='web/login'||route==='web/signup'){
          requireMethod(req,res,'GET','POST');
          if(req.method==='GET')return go('/account');
          const input=await body(req,'form',4096);
          const ip=String(req.headers['x-vercel-forwarded-for']??req.socket?.remoteAddress??'unknown').slice(0,128);
          const account=route==='web/signup'?await auth.registerPassword({username:input.username,password:input.password,label:input.label},ip):input.account_key?await auth.accountFromKey(input.account_key):await auth.passwordAccount(input.username,input.password);
          await auth.endBrowserSession(req);
          res.setHeader('set-cookie',await auth.startBrowserSessionForAccount(account));
          return go(route==='web/signup'?'/account':'/');
        }
        if(route==='web/logout'){
          requireMethod(req,res,'GET','POST');
          if(req.method==='GET')return html('<!doctype html><html><head><title>Sign out</title><link rel="stylesheet" href="/cloud-assets/style.css"></head><body><main class="shell"><section class="panel"><h1>Sign out?</h1><p>Saved cloud data remains in your account.</p><form method="post" action="/logout"><button>Sign out</button> <a href="/">Cancel</a></form></section></main></body></html>');
          res.setHeader('set-cookie',await auth.endBrowserSession(req));return go('/account');
        }
        const account=await auth.browserAccount(req);
        if(route==='web/upgrade'||route==='web/remove'){
          requireMethod(req,res,'POST');
          if(!account)bad('Sign in first.',401,'unauthorized');
          const input=await body(req,'form',4096);
          if(route==='web/upgrade'){
            const legacy=await auth.accountFromKey(input.account_key);
            if(legacy.id!==account.id)bad('The legacy key belongs to a different account.',403);
            await auth.registerPassword({username:input.username,password:input.password,legacyKey:input.account_key},'web-upgrade');
            return go('/account');
          }
          const record=await auth.passwordRecord(account.id);
          if(!record||input.confirm!=='DELETE')bad('Type DELETE to confirm cloud account removal.');
          const verified=await auth.passwordAccount(record[0].slice(2),input.password);
          if(verified.id!==account.id)bad('Account identity changed.',403);
          // Tombstone state first so a transient storage failure can be retried
          // while the owner still has a valid authenticated session.
          const id=verified.id;
          await change(store,pathFor(id),old=>old?.deleted===true?undefined:{deleted:true,revision:(old?.revision??1)+1,deletedAt:new Date(clock()).toISOString()});
          await auth.deletePasswordAccount(verified);
          res.setHeader('set-cookie',await auth.endBrowserSession(req));return go('/account');
        }
        if(route==='web/account'){
          requireMethod(req,res,'GET');
          if(!account)return html(accountPage(origin));
          const {data}=await load(account.id);
          const record=await auth.passwordRecord(account.id);
          return html(accountPage(origin,account,{routines:data.state.routines?.length??0,programs:data.state.savedPlans?.length??0,workouts:data.state.sessions?.length??0,revision:data.revision},null,record?.[0].slice(2)));
        }
        if(!account)bad('Sign in to your web account.',401,'unauthorized');
        // A tab opened under one identity must never read or write a different
        // account after another tab changes the login cookie.
        const tab=req.headers['x-coahos-account'];
        if(tab!==undefined&&tab!==account.id)bad('The signed-in account changed. Reload this tab.',409,'account_changed');
        const {previous,data}=await load(account.id);
        if(route==='web/session'){
          requireMethod(req,res,'GET');return json(res,{account_id:account.id,label:account.label,revision:data.revision});
        }
        if(route==='web/rev'||route==='web/info'){
          requireMethod(req,res,'GET');
          return json(res,{rev:data.revision,savedAt:data.updatedAt,source:data.source,auth:true,person:account.label,sync:{enabled:false},cloud:true});
        }
        if(route==='web/state'){
          requireMethod(req,res,'GET','PUT');
          if(req.method==='GET'){
            res.setHeader('x-gymmane-rev',String(data.revision));res.setHeader('x-gymmane-source',data.source);return json(res,data.state);
          }
          if(tab!==account.id)bad('Reload your signed-in account before saving.',409,'account_changed');
          if(req.headers['x-gymmane-base-rev']!==String(data.revision))throw conflict();
          const state=await body(req);
          if(state.live!==undefined&&state.live!==null&&!plain(state.live)||state.activeRoutine!==undefined&&state.activeRoutine!==null&&!plain(state.activeRoutine))bad('Invalid active workout.');
          const validated=await engine({op:'validate-web',state});
          if(!validated.ok)bad(validated.error??'Invalid native state.');
          const next=await save(account.id,previous,data.revision+1,state,'web');
          return json(res,{ok:true,rev:next.revision});
        }
        bad('This cloud capability is not available in the beta.',501,'not_supported');
      }
      if(route==='health'){
        requireMethod(req,res,'GET');
        const native=await engine(null,['tools']);await store.read('limits/signup.json');
        if(!Array.isArray(native)||native.length!==tools.length)throw Error('Native health check failed');
        return json(res,{ok:true,service:'coahos-mcp',tools:native.length,storage:'private-consistent',version:'0.3.0'});
      }
      if(route==='resource'||route==='metadata'){
        requireMethod(req,res,'GET');return json(res,route==='resource'?auth.protectedMetadata():auth.authorizationMetadata());
      }
      if(route==='authorize'){
        requireMethod(req,res,'GET','POST');
        if(req.method==='GET'){
          const tx=await auth.begin(q,web?await auth.browserAccount(req):null);
          // Keep the authorization URL private on cross-origin navigation,
          // while preserving the Origin header for our own consent form.
          res.setHeader('referrer-policy','same-origin');
          // Chromium enforces form-action on the entire POST -> 303 chain.
          // Only the fixed, verified ChatGPT callback is permitted in addition
          // to our own origin. All other API responses retain form-action self.
          res.setHeader('content-security-policy',"default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self'; form-action 'self' https://chatgpt.com/connector_platform_oauth_redirect; frame-ancestors 'none'; base-uri 'none'");
          console.info('coahos_oauth',{stage:'authorize_page'});
          res.setHeader('content-type','text/html; charset=utf-8');return res.end(consentPage(tx,web));
        }
        const form=await body(req,'form',16384);
        const redirect=await auth.consent(req,form);
        console.info('coahos_oauth',{stage:'consent_redirect',decision:form.decision==='allow'?'allow':'deny'});
        res.setHeader('location',redirect);res.statusCode=303;return res.end();
      }
      if(route==='token'||route==='revoke'){
        requireMethod(req,res,'POST');
        const form=await body(req,'form',16384);
        if(route==='revoke'){await auth.revoke(form);return json(res,{});}
        const credentials=await auth.exchange(form);
        console.info('coahos_oauth',{stage:'token_issued',grant_type:form.grant_type==='authorization_code'?'authorization_code':'refresh_token'});
        return json(res,credentials);
      }
      if(route==='mcp')return await runMcp(req,res);
      if(web&&['account/register','account/login','account/device-logout'].includes(route)){
        requireMethod(req,res,'POST');
        if(req.headers['x-coahos-ui']!=='1')bad('Use the account dashboard.',403);
        if(route==='account/device-logout'){await auth.endDeviceSession(req);return json(res,{ok:true});}
        const input=await body(req,'json',4096);
        const ip=String(req.headers['x-vercel-forwarded-for']??req.socket?.remoteAddress??'unknown').slice(0,128);
        const h=req.headers.authorization;
        if(h!==undefined&&(route!=='account/register'||typeof h!=='string'||!h.startsWith('Account ')))bad('Unexpected authorization header.',400);
        const legacyKey=typeof h==='string'&&h.startsWith('Account ')?h.slice(8):undefined;
        const account=route==='account/register'?await auth.registerPassword({username:input.username,password:input.password,label:input.label,legacyKey},ip):await auth.passwordAccount(input.username,input.password);
        return json(res,await auth.startDeviceSession(account),route==='account/register'?201:200);
      }
      if(route==='account/create'){
        requireMethod(req,res,'POST');
        if(req.headers['x-coahos-ui']!=='1')bad('Use the account dashboard.',403);
        const input=await body(req,'json',4096);
        const ip=String(req.headers['x-vercel-forwarded-for']??req.socket?.remoteAddress??'unknown').slice(0,128);
        return json(res,await auth.createAccount(input.label,ip),201);
      }
      if(web&&typeof route==='string'&&route.startsWith('account/')&&req.method!=='GET'&&req.headers.authorization===undefined&&requestOrigin!==origin)bad('Forbidden web origin.',403);
      if(route==='account/delete'){
        requireMethod(req,res,'POST');
        const input=await body(req,'json',4096);
        if(input.confirm!=='DELETE')bad('Type DELETE to confirm cloud account removal.');
        // Disable authentication first. An account key can retry this endpoint
        // after a partial network failure, but cannot read or modify its data.
        const id=await auth.disableAccount(req);
        await change(store,pathFor(id),old=>old?.deleted===true?undefined:{
          deleted:true,revision:(old?.revision??1)+1,deletedAt:new Date(clock()).toISOString()
        });
        return json(res,{ok:true,deleted:true});
      }
      if(['account/status','account/import','account/export','account/revoke'].includes(route)){
        const account=await auth.accountFromRequest(req);
        if(web&&req.headers.authorization===undefined){
          const tab=req.headers['x-coahos-account'];
          if((tab!==undefined&&tab!==account.id)||(req.method!=='GET'&&tab!==account.id))bad('The signed-in account changed. Reload this tab.',409,'account_changed');
        }
        if(route==='account/revoke'){
          requireMethod(req,res,'POST');await auth.revokeAll(account.id);return json(res,{ok:true});
        }
        const {previous,data}=await load(account.id);
        if(route==='account/status'){
          requireMethod(req,res,'GET');
          const record=await auth.passwordRecord(account.id);
          return json(res,{label:account.label,account_id:account.id,username:record?.[0].slice(2)??null,revision:data.revision,source:data.source,updated_at:data.updatedAt,
            routines:data.state.routines?.length??0,workouts:data.state.sessions?.length??0,
            programs:data.state.savedPlans?.length??0,connected_grants:Object.values(account.grants).filter(g=>!g.revoked&&g.refreshExp>clock()).length});
        }
        if(route==='account/export'){
          requireMethod(req,res,'GET');res.setHeader('content-disposition','attachment; filename="coahOS-cloud-backup.json"');
          res.setHeader('x-coahos-revision',String(data.revision));return json(res,data.state);
        }
        requireMethod(req,res,'POST');
        const input=await body(req);
        if(input.expected_revision!==data.revision)throw conflict();
        if(input.mode==='training_sync'){
          // Native Android credentials only. Existing full-backup import stays
          // explicit and unchanged. Never overwrite an active web workout.
          if(typeof req.headers.authorization!=='string'||!(/^(Account|Device) /.test(req.headers.authorization)))bad('Device or legacy account authorization required for Android sync.',401,'unauthorized');
          if(activeWorkout(data.state))bad('Finish or discard the active cloud workout first.',409,'active_workout');
          const training=input.training;
          if(!plain(training)||Object.keys(training).some(k=>!TRAINING_KEYS.has(k))||
             TRAINING_LISTS.some(k=>!Array.isArray(training[k]))||
             TRAINING_MAPS.some(k=>!plain(training[k])))bad('Invalid training sync payload.');
          const nextState={...data.state};
          for(const k of TRAINING_KEYS)delete nextState[k];
          Object.assign(nextState,training);
          const validation=await engine({op:'validate-web',state:nextState});
          if(!validation.ok)bad(validation.error??'Invalid native training state.');
          const next=await save(account.id,previous,data.revision+1,nextState,'android');
          return json(res,{ok:true,revision:next.revision});
        }
        if(input.mode!==undefined)bad('Unknown import mode.');
        if(req.headers.authorization?.startsWith('Device '))bad('Use training sync on Android.',403);
        if(previous && input.replace!==true)bad('Export the current cloud backup and explicitly confirm replacement.',409,'conflict');
        if(!plain(input.state)||Buffer.byteLength(JSON.stringify(input.state))>MAX_STATE)bad('Select a native JSON backup under 3 MB.',413);
        const validation=await engine({op:'validate',state:input.state});
        if(!validation.ok)bad(validation.error??'Invalid native backup.');
        const next=await save(account.id,previous,data.revision+1,input.state,'import');
        return json(res,{ok:true,revision:next.revision});
      }
      return text(res,'Not found',404);
    }catch(e){
      if(e instanceof Fault){
        if(web&&['web/login','web/signup','web/upgrade','web/remove'].includes(route))return html('<!doctype html><html><head><title>Account</title><link rel="stylesheet" href="/cloud-assets/style.css"></head><body><main class="shell"><section class="panel"><h1>Could not complete the request</h1><p>'+htmlEscape(e.message)+'</p><a href="/account">Return to account</a></section></main></body></html>',e.status);
        if(route==='authorize'||route==='token')console.info('coahos_oauth',{stage:route,method:req.method==='GET'?'GET':'POST',status:e.status,error:e.code});
        return json(res,{error:e.code,error_description:e.message},e.status);
      }
      console.error('coahos_request_failed',{route:typeof route==='string'&&/^[a-z/]+$/.test(route)?route:'unknown'});
      return json(res,{error:'server_error',error_description:'The service could not complete this request. Re-read state before retrying.'},503);
    }
  };
}
