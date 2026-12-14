const $=id=>document.getElementById(id);
let accountKey='',current=null,busy=false;
const status=(msg,error=false)=>{$('status').textContent=msg;$('status').className=error?'error':'';};
async function api(path,method='GET',data){
  const response=await fetch(path,{method,headers:{'x-coahos-ui':'1',
    ...(accountKey?{'authorization':'Account '+accountKey}:{}),
    ...(data!==undefined?{'content-type':'application/json'}:{})},
    ...(data!==undefined?{body:JSON.stringify(data)}:{}),cache:'no-store'});
  if(!response.ok){let msg='Request failed ('+response.status+').';try{const e=await response.json();msg=e.error_description??msg;}catch{}throw Error(msg);}
  return response;
}
async function locked(fn){
  if(busy)return;busy=true;document.querySelectorAll('button').forEach(b=>b.disabled=true);
  try{await fn();}catch(e){status(e.message??'Unable to complete request.',true);}finally{busy=false;document.querySelectorAll('button').forEach(b=>b.disabled=false);}
}
async function refresh(){
  current=await (await api('/account/status')).json();
  $('displayName').textContent=current.label;$('routineCount').textContent=current.routines;
  $('programCount').textContent=current.programs;$('workoutCount').textContent=current.workouts;$('revision').textContent=current.revision;
  $('syncStatus').textContent=current.source==='empty'?'No native backup imported yet. You can create training data directly through MCP.':'Latest cloud update: '+current.source+' / '+(current.updated_at??'');
  $('connections').textContent=current.connected_grants+' active ChatGPT authorization(s).';
  $('auth').hidden=true;$('dashboard').hidden=false;
}
$('createForm').addEventListener('submit',e=>{e.preventDefault();locked(async()=>{
  const created=await (await api('/account/create','POST',{label:$('name').value.trim()})).json();
  accountKey=created.account_key;$('generatedKey').textContent=accountKey;$('newKey').hidden=false;
  await refresh();status('Your account was created. Save the secret key now.');
});});
$('signInForm').addEventListener('submit',e=>{e.preventDefault();locked(async()=>{
  accountKey=$('accountKey').value.trim();$('accountKey').value='';
  try{await refresh();status('Cloud account connected.');}catch(e){accountKey='';throw e;}
});});
$('copyKey').addEventListener('click',()=>locked(async()=>{await navigator.clipboard.writeText(accountKey);status('Account key copied. Store it privately.');}));
$('dismissKey').addEventListener('click',()=>{$('newKey').hidden=true;$('generatedKey').textContent='';});
$('copyEndpoint').addEventListener('click',()=>locked(async()=>{await navigator.clipboard.writeText('https://coahos-mcp.vercel.app/mcp');status('MCP URL copied.');}));
$('refresh').addEventListener('click',()=>locked(async()=>{await refresh();status('Cloud workspace refreshed.');}));
$('signOut').addEventListener('click',()=>{accountKey='';current=null;$('dashboard').hidden=true;$('newKey').hidden=true;$('generatedKey').textContent='';$('auth').hidden=false;status('Signed out.');});
$('uploadBackup').addEventListener('click',()=>locked(async()=>{
  const file=$('backup').files?.[0];if(!file)throw Error('Select your native JSON backup first.');
  if(file.size>3*1024*1024)throw Error('The JSON file is larger than 3 MB.');
  await refresh();
  const replace=current.source!=='empty';
  if(replace&&!confirm('This replaces your current cloud copy at revision '+current.revision+'. Export it first if you need to keep those changes. Continue?'))return;
  if(!confirm('Upload all fields from your selected native JSON backup to private cloud storage? Your phone will not change.'))return;
  let state;try{state=JSON.parse(await file.text());}catch{throw Error('This is not valid JSON. Export a full native JSON backup.');}
  await api('/account/import','POST',{state,expected_revision:current.revision,replace});$('backup').value='';
  await refresh();status('Native backup imported into your cloud account.');
}));
$('downloadBackup').addEventListener('click',()=>locked(async()=>{
  const r=await api('/account/export'),b=await r.blob(),url=URL.createObjectURL(b),a=document.createElement('a');
  a.href=url;a.download='coahOS-cloud-backup.json';a.click();setTimeout(()=>URL.revokeObjectURL(url),2000);
  status('Cloud backup downloaded. Preserve your original local backup before restoring.');
}));
$('revoke').addEventListener('click',()=>locked(async()=>{
  if(!confirm('Disconnect all ChatGPT authorizations for this coahOS account? Training data will remain.'))return;
  await api('/account/revoke','POST',{});await refresh();status('All ChatGPT authorizations were revoked.');
}));

$('deleteAccount').addEventListener('click',()=>locked(async()=>{
  if(prompt('This permanently removes the cloud copy and all connections. Your phone is not changed. Type DELETE to confirm.')!=='DELETE')return;
  await api('/account/delete','POST',{confirm:'DELETE'});
  accountKey='';current=null;$('dashboard').hidden=true;$('newKey').hidden=true;$('generatedKey').textContent='';$('auth').hidden=false;
  status('Cloud account deleted and connections revoked.');
}));
