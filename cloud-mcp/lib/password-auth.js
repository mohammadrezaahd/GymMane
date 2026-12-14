import { randomBytes, scrypt, timingSafeEqual, createHash } from 'node:crypto';
import { Fault, change } from './storage.js';

const registryPath='auth/password-users.json';
const usernamePattern=/^[a-z0-9][a-z0-9_.-]{2,31}$/;
const deviceFormat=/^ds_([a-f0-9]{64})\.([a-f0-9]{32})\.([A-Za-z0-9_-]{43})$/;
const normalizeUsername=value=>typeof value==='string'?value.trim().toLowerCase():'';
const passwordOK=value=>typeof value==='string'&&Array.from(value).length>=12&&Buffer.byteLength(value)<=256;
const hash=value=>createHash('sha256').update(value).digest('hex');
const accountPath=id=>'auth/accounts/'+id+'.json';
const same=(a,b)=>typeof a==='string'&&typeof b==='string'&&a.length===b.length&&timingSafeEqual(Buffer.from(a),Buffer.from(b));
const fail=(message,code='invalid_request',status=400)=>{throw new Fault(status,message,code);};
const verifier=(password,salt)=>new Promise((resolve,reject)=>{
  // RFC 7914 scrypt: per-password random salt, memory-hard parameters.
  scrypt(password,Buffer.from(salt,'hex'),32,{N:131072,r:8,p:1,maxmem:160*1024*1024},(err,key)=>err?reject(err):resolve(key.toString('hex')));
});
export function createPasswordAuth({store,origin,clock,maxAccounts,getAccount,accountFromKey,createAccount,web}){
  async function throttle(name,kind){
    const window=Math.floor(clock()/900000),bucket=hash(kind+':'+name).slice(0,32);
    await change(store,'limits/password-attempts.json',old=>{
      const c=old?.window===window?old:{window,count:0,users:{}};
      if(c.count>=180||(c.users[bucket]??0)>=8)fail('Too many attempts. Try again later.','temporarily_unavailable',429);
      return {window,count:c.count+1,users:{...c.users,[bucket]:(c.users[bucket]??0)+1}};
    });
  }
  async function passwordRecord(id){
    const registry=(await store.read(registryPath))?.value??{};
    return Object.entries(registry).find(([,v])=>v.id===id&&!v.disabled)??null;
  }
  async function registerPassword({username,password,label,legacyKey},ip){
    const name=normalizeUsername(username);
    if(!usernamePattern.test(name)||!passwordOK(password))fail('Use a username of 3–32 letters, numbers, dots, underscores or hyphens, and a password of at least 12 characters (maximum 256 bytes).');
    const existing=legacyKey?await accountFromKey(legacyKey):null;
    const slot='u:'+name;
    const check=users=>{
      if(Object.hasOwn(users,slot)||existing&&Object.values(users).some(v=>v.id===existing.id))fail('Username unavailable or account already upgraded.','username_unavailable',409);
      if(Object.keys(users).length>=maxAccounts)fail('Private beta account capacity reached.','temporarily_unavailable',503);
    };
    check((await store.read(registryPath))?.value??{});
    await throttle(name,'register');
    const salt=randomBytes(16).toString('hex'),digest=await verifier(password,salt);
    const a=existing??await accountFromKey((await createAccount(typeof label==='string'&&label.trim()?label.trim():name,ip)).account_key);
    // CAS makes usernames unique even during concurrent signups. A failed
    // racing signup can leave an empty legacy account, but never access to
    // another account or an overwrite of an existing username.
    await change(store,registryPath,old=>{
      const users=old??{};check(users);
      if(Object.values(users).some(v=>v.id===a.id))fail('Account already upgraded.','username_unavailable',409);
      return {...users,[slot]:{id:a.id,salt,verifier:digest,version:1}};
    });
    if(!await getAccount(a.id))fail('Account unavailable.','unauthorized',401);
    return a;
  }
  async function passwordAccount(username,password){
    const name=normalizeUsername(username),invalid=()=>fail('Username or password is incorrect.','unauthorized',401);
    if(!usernamePattern.test(name)||!passwordOK(password))return invalid();
    await throttle(name,'login');
    const registry=(await store.read(registryPath))?.value??{};
    const entry=registry['u:'+name];
    // Unknown or deleted usernames execute the same expensive verifier.
    const computed=await verifier(password,entry?.salt??'00000000000000000000000000000000');
    if(!entry||entry.disabled||!same(computed,entry.verifier))return invalid();
    const a=await getAccount(entry.id);if(!a)return invalid();return a;
  }
  function deviceCredential(raw){
    const m=typeof raw==='string'&&deviceFormat.exec(raw);
    return m?{raw,account:m[1],session:m[2]}:null;
  }
  async function deviceAccount(raw){
    const p=deviceCredential(raw);if(!p)return null;
    const a=await getAccount(p.account),s=a?.deviceSessions?.[p.session];
    return s&&s.origin===origin&&s.exp>clock()&&same(s.digest,hash(p.raw))?a:null;
  }
  async function startDeviceSession(a){
    if(!web)fail('Device login unavailable.','invalid_request',404);
    const session=randomBytes(16).toString('hex'),raw='ds_'+a.id+'.'+session+'.'+randomBytes(32).toString('base64url'),exp=clock()+30*86400000;
    await change(store,accountPath(a.id),old=>{
      if(!old||old.disabled)fail('Account unavailable.','unauthorized',401);
      const sessions=Object.fromEntries(Object.entries(old.deviceSessions??{}).filter(([,v])=>v.exp>clock()));
      if(Object.keys(sessions).length>=16)fail('Too many active devices. Sign out from another device first.','temporarily_unavailable',429);
      return {...old,deviceSessions:{...sessions,[session]:{digest:hash(raw),origin,exp}}};
    });
    return {device_token:raw,account_id:a.id,label:a.label,expires_in:2592000};
  }
  async function endDeviceSession(req){
    const h=req.headers.authorization,p=typeof h==='string'&&h.startsWith('Device ')?deviceCredential(h.slice(7)):null;
    if(!p)fail('Device session required.','unauthorized',401);
    await change(store,accountPath(p.account),old=>{
      const s=old?.deviceSessions?.[p.session];
      if(!s||s.origin!==origin||!same(s.digest,hash(p.raw)))return undefined;
      const sessions={...old.deviceSessions};delete sessions[p.session];return {...old,deviceSessions:sessions};
    });
  }
  async function forgetPassword(id){
    await change(store,registryPath,old=>{
      if(!old)return undefined;
      let modified=false;const next={...old};
      for(const [k,v] of Object.entries(next))if(v.id===id&&!v.disabled){next[k]={id,disabled:true};modified=true;}
      return modified?next:undefined;
    });
  }
  async function deletePasswordAccount(a){
    await change(store,accountPath(a.id),old=>old?.disabled?undefined:{id:a.id,disabled:true,grants:{},deletedAt:clock()});
    await forgetPassword(a.id);return a.id;
  }
  return {registerPassword,passwordAccount,passwordRecord,deviceAccount,startDeviceSession,endDeviceSession,deletePasswordAccount,forgetPassword};
}
