import { createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { Fault, change, plain } from './storage.js';
import { createPasswordAuth } from './password-auth.js';
export const READ='training:read', WRITE='training:write';
const ALL=[READ,WRITE];
const CHATGPT_CLIENT='https://chatgpt.com/oauth/client.json';
const PUBLIC_CLIENT='coahos-chatgpt';
const CALLBACK='https://chatgpt.com/connector_platform_oauth_redirect';
const KEY=/^ck_[A-Za-z0-9_-]{43}$/;
const HEX=/^[a-f0-9]{64}$/;
const TOKEN=/^(at|rt)_([a-f0-9]{64})\.([a-f0-9]{32})\.([A-Za-z0-9_-]{43})$/;
const PKCE=/^[A-Za-z0-9._~-]{43,128}$/;
const random=()=>randomBytes(32).toString('base64url');
export const hash=v=>createHash('sha256').update(v).digest('hex');
const digest=v=>createHash('sha256').update(v).digest('base64url');
const same=(a,b)=>{if(typeof a!=='string'||typeof b!=='string')return false;const x=Buffer.from(a),y=Buffer.from(b);return x.length===y.length&&timingSafeEqual(x,y);};
const accountId=key=>KEY.test(key??'')?hash('coahos-account-v1:'+key):null;
const accountPath=id=>'auth/accounts/'+id+'.json';
const codePath=code=>'auth/codes/'+hash(code)+'.json';
const day=now=>new Date(now).toISOString().slice(0,10);
const bad=(message='Invalid authorization request.',code='invalid_request',status=400)=>{throw new Fault(status,message,code);};
function scopes(raw, fallback=READ) {
  if(typeof (raw??fallback)!=='string')bad('Invalid scope.','invalid_scope');
  const list=[...new Set((raw??fallback).split(/\s+/).filter(Boolean))];
  if(!list.length||list.some(s=>!ALL.includes(s)))bad('Invalid scope.','invalid_scope');
  return list;
}
function client(id){if(id!==CHATGPT_CLIENT&&id!==PUBLIC_CLIENT)bad('Unknown OAuth client.','invalid_client',401);return id;}
function parseToken(token,kind) {
  if(typeof token!=='string'||token.length>160)return null;
  const m=TOKEN.exec(token);return m&&(!kind||m[1]===kind)?{kind:m[1],account:m[2],grant:m[3]}:null;
}
function tokenValue(kind,id,grant){return kind+'_'+id+'.'+grant+'.'+random();}
export const htmlEscape = value=>String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[c]);
export function createAuth(store,{origin,secret,clock=Date.now,maxAccounts=100,web=false}){
  if(typeof secret!=='string'||secret.length<32)throw Error('Missing private storage key');
  const resource=origin+'/mcp', metadata=origin+'/.well-known/oauth-protected-resource/mcp';
  // Domain-separated MAC key derived from the runtime storage credential.
  // Never send the storage credential to a browser or to the native subprocess.
  const key=createHmac('sha256',secret).update('coahos-oauth-form-v2').digest();
  const sign=value=>createHmac('sha256',key).update(value).digest('base64url');
  function seal(data){const raw=Buffer.from(JSON.stringify(data)).toString('base64url');return raw+'.'+sign(raw);}
  function open(raw){
    if(typeof raw!=='string'||raw.length>3500)bad();
    const [payload,mac,...rest]=raw.split('.');
    if(rest.length||!same(sign(payload??''),mac))bad('Expired or invalid authorization transaction.');
    let data;try{data=JSON.parse(Buffer.from(payload,'base64url').toString('utf8'));}catch{bad();}
    if(!plain(data)||!Number.isSafeInteger(data.exp)||data.exp<=clock())bad('Authorization expired. Start the connection again.');
    if(data.resource!==resource||data.redirect!==CALLBACK||typeof data.nonce!=='string')bad('Invalid authorization transaction.');
    return data;
  }
  async function getAccount(id){
    if(!HEX.test(id??''))return null;
    const record=await store.read(accountPath(id));
    const a=record?.value;
    if(!plain(a)||a.id!==id||a.disabled===true||!plain(a.grants))return null;
    return a;
  }
  async function accountFromKey(raw){
    const id=accountId(raw);
    const a=id?await getAccount(id):null;
    if(!a)bad('Invalid account key.','unauthorized',401);
    return a;
  }
  async function accountFromRequest(req){
    const h=req.headers.authorization;
    if(typeof h==='string'&&h.startsWith('Account '))return accountFromKey(h.slice(8));
    if(web&&typeof h==='string'&&h.startsWith('Device ')){
      const a=await passwords.deviceAccount(h.slice(7));if(a)return a;
      bad('Your device session expired. Sign in again.','unauthorized',401);
    }
    if(web&&h===undefined){const a=await browserAccount(req);if(a)return a;}
    bad('Sign in to your account.','unauthorized',401);
  }
  const webCookie='__Host-coahos-web';
  const webFormat=/^ws_([a-f0-9]{64})\.([a-f0-9]{32})\.([A-Za-z0-9_-]{43})$/;
  function webCredential(req){
    if(!web)return null;
    const entries=String(req.headers.cookie??'').split(';').map(x=>x.trim()).filter(x=>x.startsWith(webCookie+'='));
    if(entries.length!==1)return null;
    const raw=entries[0].slice(webCookie.length+1),m=webFormat.exec(raw);
    return m?{raw,account:m[1],session:m[2]}:null;
  }
  async function browserAccount(req){
    const p=webCredential(req);if(!p)return null;
    const a=await getAccount(p.account),s=a?.webSessions?.[p.session];
    return s&&s.origin===origin&&s.exp>clock()&&same(s.digest,hash(p.raw))?a:null;
  }
  async function startBrowserSession(accountKey){
    return startBrowserSessionForAccount(await accountFromKey(accountKey));
  }
  async function startBrowserSessionForAccount(a){
    if(!web)bad('Web login unavailable.', 'invalid_request',404);
    const session=randomBytes(16).toString('hex');
    const raw='ws_'+a.id+'.'+session+'.'+random(),exp=clock()+30*86400000;
    await change(store,accountPath(a.id),old=>{
      if(!old||old.disabled)bad('Account unavailable.','unauthorized',401);
      const sessions=Object.fromEntries(Object.entries(old.webSessions??{}).filter(([,v])=>v.exp>clock()));
      if(Object.keys(sessions).length>=16)bad('Too many active web sessions. Sign out from another browser first.','temporarily_unavailable',429);
      sessions[session]={digest:hash(raw),origin,exp};
      return {...old,webSessions:sessions};
    });
    return webCookie+'='+raw+'; Secure; HttpOnly; SameSite=Lax; Path=/; Max-Age=2592000';
  }
  async function endBrowserSession(req){
    const p=webCredential(req);
    if(p)await change(store,accountPath(p.account),old=>{
      const s=old?.webSessions?.[p.session];
      if(!s||s.origin!==origin||!same(s.digest,hash(p.raw)))return undefined;
      const sessions={...old.webSessions};delete sessions[p.session];return {...old,webSessions:sessions};
    });
    return webCookie+'=; Secure; HttpOnly; SameSite=Lax; Path=/; Max-Age=0';
  }
  function authChallenge(scope,invalid=true){
    return 'Bearer resource_metadata="'+metadata+'", scope="'+scope+'", error="'+
      (invalid?'invalid_token':'insufficient_scope')+'", error_description="Connect your coahOS account and grant the required training scope."';
  }
  async function createAccount(label,ip='unknown'){
    if(typeof label!=='string'||label.trim().length<1||label.length>80)bad('Choose a display name of 1–80 characters.');
    const now=clock(),today=day(now);
    // A small bounded beta: global cap, daily cap and per-source cap, all CAS guarded.
    const bucket=hash('signup:'+ip).slice(0,32);
    await change(store,'limits/signup.json',old=>{
      const c=old??{total:0,day:today,count:0,ips:{}};
      if(c.total>=maxAccounts)bad('Private beta account capacity reached.','temporarily_unavailable',503);
      const n=c.day===today?c.count:0;
      const ips=c.day===today?{...c.ips}:{};
      if(n>=25||(ips[bucket]??0)>=5)bad('Account creation limit reached. Try another day.','temporarily_unavailable',429);
      ips[bucket]=(ips[bucket]??0)+1;
      return {total:c.total+1,day:today,count:n+1,ips};
    });
    const raw='ck_'+random(),id=accountId(raw);
    await store.write(accountPath(id),{id,label:label.trim(),createdAt:now,grants:{},issuedDay:today,issuedCount:0},null);
    return {account_key:raw,account_id:id,label:label.trim()};
  }
  const passwords=createPasswordAuth({store,origin,clock,maxAccounts,getAccount,accountFromKey,createAccount,web});
  function protectedMetadata(){return {resource,authorization_servers:[origin],scopes_supported:ALL,bearer_methods_supported:['header']};}
  function authorizationMetadata(){return {issuer:origin,authorization_endpoint:origin+'/oauth/authorize',token_endpoint:origin+'/oauth/token',revocation_endpoint:origin+'/oauth/revoke',response_types_supported:['code'],grant_types_supported:['authorization_code','refresh_token'],code_challenge_methods_supported:['S256'],scopes_supported:ALL,token_endpoint_auth_methods_supported:['none'],revocation_endpoint_auth_methods_supported:['none'],authorization_response_iss_parameter_supported:true,client_id_metadata_document_supported:true};}
  let clientVerifiedUntil=0;
  async function verifyClient(cid){
    if(cid!==CHATGPT_CLIENT||clientVerifiedUntil>clock())return;
    try{
      const response=await fetch(CHATGPT_CLIENT,{redirect:'error',signal:AbortSignal.timeout(6000),headers:{accept:'application/json'}});
      if(!response.ok)throw Error('Client metadata unavailable');
      const raw=await response.text();if(raw.length>32768)throw Error('Client metadata too large');
      const doc=JSON.parse(raw);
      const methods=doc.token_endpoint_auth_methods_supported??[doc.token_endpoint_auth_method??'none'];
      if(doc.client_id!==CHATGPT_CLIENT||!Array.isArray(doc.redirect_uris)||!doc.redirect_uris.includes(CALLBACK)||!Array.isArray(methods)||!methods.includes('none'))throw Error('Client metadata mismatch');
      clientVerifiedUntil=clock()+5*60000;
    }catch{bad('ChatGPT client metadata could not be verified.','temporarily_unavailable',503);}
  }
  async function begin(query,browser=null){
    const cid=client(query.client_id);
    const state=query.state;
    if(query.response_type!=='code'||query.redirect_uri!==CALLBACK||query.resource!==resource||
      query.code_challenge_method!=='S256'||typeof query.code_challenge!=='string'||!/^[A-Za-z0-9_-]{43}$/.test(query.code_challenge)||
      typeof state!=='string'||state.length<1||state.length>512)bad();
    await verifyClient(cid);
    const tx={client:cid,redirect:CALLBACK,resource,challenge:query.code_challenge,state,scopes:scopes(query.scope),nonce:random(),exp:clock()+15*60000,...(web&&browser?{browserAccount:browser.id}:{})};
    // This is a credential-entry form, not a cookie-authenticated session.
    // Bind each tab to its own MAC-protected transaction rather than a shared
    // browser cookie that may be blocked or overwritten by another OAuth tab.
    const transaction=seal(tx);
    const grants=tx.scopes.map(s=>s===READ?'Read your exercise, routine and workout data':'Create and edit your training data');
    return {transaction,nonce:tx.nonce,grants,accountLabel:tx.browserAccount?browser.label:null};
  }
  function redirect(tx,params){
    const url=new URL(tx.redirect);
    for(const [k,v] of Object.entries({...params,state:tx.state,iss:origin}))url.searchParams.set(k,v);
    return url.toString();
  }
  async function consent(req,form){
    // Require a same-origin browser submission. No ambient session credential
    // is accepted: the account key must be explicitly supplied on each allow.
    const o=req.headers.origin,site=req.headers['sec-fetch-site'];
    if((site&&site!=='same-origin')||(o!==origin&&!((o==='null'||!o)&&site==='same-origin')))bad('Forbidden origin.','invalid_request',403);
    const tx=open(form.transaction);
    if(!same(form.csrf,tx.nonce))bad('Authorization verification failed.');
    const code='ac_'+sign('code:'+tx.nonce);
    if(form.decision==='deny'){
      try{await store.write(codePath(code),{used:true,exp:clock()+120000},null);}
      catch(e){if(e.status===409)bad('Authorization already used.','invalid_grant');throw e;}
      return redirect(tx,{error:'access_denied'});
    }
    if(form.decision!=='allow')bad();
    const a=tx.browserAccount?await browserAccount(req):form.account_key?await accountFromKey(form.account_key):await passwords.passwordAccount(form.username,form.password);
    if(!a||(tx.browserAccount&&a.id!==tx.browserAccount))bad('The signed-in account changed. Start the connection again.','access_denied',401);
    const today=day(clock());
    await change(store,accountPath(a.id),old=>{
      if(!old||old.disabled)bad('Account unavailable.','access_denied',401);
      const n=old.issuedDay===today?old.issuedCount:0;
      if(n>=30)bad('Authorization limit reached.','temporarily_unavailable',429);
      return {...old,issuedDay:today,issuedCount:n+1};
    });
    // The same signed transaction has the same code. Create-only storage means
    // consent cannot be replayed to mint another code.
    try{await store.write(codePath(code),{...tx,account:a.id,used:false,exp:clock()+120000},null);}
    catch(e){if(e.status===409)bad('Authorization already used.','invalid_grant');throw e;}
    return redirect(tx,{code});
  }
  function makeGrant(account,cid,granted,id=randomBytes(16).toString('hex'),expires=clock()+30*86400000,spent=[]){
    const access=tokenValue('at',account,id),refresh=tokenValue('rt',account,id);
    const now=clock();
    const grant={client:cid,audience:resource,scopes:granted,access:hash(access),refresh:hash(refresh),
      accessExp:Math.min(now+3600000,expires),refreshExp:expires,spent,revoked:false};
    return {id,grant,response:{access_token:access,token_type:'Bearer',expires_in:Math.floor((grant.accessExp-now)/1000),refresh_token:refresh,scope:granted.join(' ')}};
  }
  async function exchange(form){
    const cid=client(form.client_id);
    if(form.client_secret!==undefined||form.resource!==resource)bad('Wrong resource or client authentication.','invalid_target');
    await verifyClient(cid);
    if(form.grant_type==='authorization_code'){
      if(typeof form.code!=='string'||!/^ac_[A-Za-z0-9_-]{43}$/.test(form.code)||!PKCE.test(form.code_verifier??'')||form.redirect_uri!==CALLBACK)bad('Invalid authorization grant.','invalid_grant');
      const path=codePath(form.code),record=await store.read(path),c=record?.value;
      if(!c||c.used||c.exp<=clock()||c.client!==cid||c.redirect!==form.redirect_uri||c.resource!==resource||!same(digest(form.code_verifier),c.challenge))bad('Invalid or expired authorization grant.','invalid_grant');
      try{await store.write(path,{used:true,exp:c.exp},record);}catch(e){if(e.status===409)bad('Authorization code already used.','invalid_grant');throw e;}
      const next=makeGrant(c.account,cid,c.scopes);
      await change(store,accountPath(c.account),old=>{
        if(!old||old.disabled)bad('Account unavailable.','invalid_grant');
        const grants=Object.fromEntries(Object.entries(old.grants).filter(([,g])=>!g.revoked&&g.refreshExp>clock()));
        if(Object.keys(grants).length>=16)bad('Revoke unused connections in your account dashboard.','temporarily_unavailable',429);
        grants[next.id]=next.grant;return {...old,grants};
      });
      return next.response;
    }
    if(form.grant_type==='refresh_token'){
      const raw=form.refresh_token,p=parseToken(raw,'rt');
      if(!p)bad('Invalid refresh grant.','invalid_grant');
      const h=hash(raw);
      let result=null, replay=false;
      await change(store,accountPath(p.account),old=>{
        result=null;replay=false;
        const g=old?.grants?.[p.grant];
        if(!g||old.disabled||g.revoked||g.client!==cid||g.audience!==resource||g.refreshExp<=clock())bad('Invalid refresh grant.','invalid_grant');
        if(g.spent.includes(h)){replay=true;return {...old,grants:{...old.grants,[p.grant]:{...g,revoked:true}}};}
        if(!same(h,g.refresh))bad('Invalid refresh grant.','invalid_grant');
        const requested=form.scope===undefined?g.scopes:scopes(form.scope);
        if(!requested.every(s=>g.scopes.includes(s)))bad('Scope cannot be expanded.','invalid_scope');
        // Keep all replay fingerprints for the life of a grant; reconnect after
        // the bounded rotation count rather than silently dropping protection.
        if(g.spent.length>=256){replay=true;return {...old,grants:{...old.grants,[p.grant]:{...g,revoked:true}}};}
        const next=makeGrant(p.account,cid,requested,p.grant,g.refreshExp,[...g.spent,h]);
        result=next.response;
        return {...old,grants:{...old.grants,[p.grant]:next.grant}};
      });
      if(replay||!result)bad('Refresh token replay or rotation limit. Reconnect.','invalid_grant');
      return result;
    }
    bad('Unsupported grant type.','unsupported_grant_type');
  }
  async function principal(req){
    const header=req.headers.authorization;
    if(typeof header!=='string'||!header.startsWith('Bearer '))return null;
    const raw=header.slice(7),p=parseToken(raw,'at');
    if(!p)return null;
    const a=await getAccount(p.account),g=a?.grants?.[p.grant];
    if(!g||g.revoked||g.audience!==resource||g.accessExp<=clock()||!same(hash(raw),g.access))return null;
    return {id:a.id,label:a.label,scopes:g.scopes,grant:p.grant};
  }
  async function revoke(form){
    const cid=client(form.client_id);
    const raw=form.token,p=parseToken(raw);
    if(!p)return;
    const h=hash(raw);
    await change(store,accountPath(p.account),old=>{
      const g=old?.grants?.[p.grant];
      if(!g||g.client!==cid||g.revoked||(!same(h,g.access)&&!same(h,g.refresh)&&!g.spent.includes(h)))return undefined;
      return {...old,grants:{...old.grants,[p.grant]:{...g,revoked:true}}};
    });
  }
  async function revokeAll(id){
    await change(store,accountPath(id),old=>{if(!old||old.disabled)bad('Account unavailable.','unauthorized',401);return {...old,grants:{}};});
  }
  async function disableAccount(req){
    const header=req.headers.authorization;
    const id=typeof header==='string'&&header.startsWith('Account ')?accountId(header.slice(8)):null;
    if(!id)bad('Account key required.','unauthorized',401);
    await change(store,accountPath(id),old=>{
      if(!old||old.id!==id)bad('Invalid account key.','unauthorized',401);
      if(old.disabled)return undefined;
      // Preserve only a tombstone; remove display name and all grants.
      return {id,disabled:true,grants:{},deletedAt:clock()};
    });
    await passwords.forgetPassword(id);
    return id;
  }
  return {...passwords,createAccount,disableAccount,accountFromKey,accountFromRequest,browserAccount,startBrowserSession,startBrowserSessionForAccount,endBrowserSession,protectedMetadata,authorizationMetadata,begin,consent,exchange,principal,revoke,revokeAll,authChallenge};
}
