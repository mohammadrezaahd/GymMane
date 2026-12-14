(() => {
  const $ = id => document.getElementById(id);
  let identity, status, busy = false;
  function message(text) { $('status').textContent = text; }
  async function api(path, method = 'GET', data, key) {
    const headers = {};
    if (identity) headers['x-coahos-account'] = identity;
    if (data !== undefined) headers['content-type'] = 'application/json';
    if (key) headers.authorization = 'Account ' + key;
    const r = await fetch(path, {method, credentials: 'same-origin', cache: 'no-store', headers,
      ...(data !== undefined ? {body:JSON.stringify(data)} : {})});
    if (r.status === 401) { location.replace('/account'); throw Error('Sign in again.'); }
    if (!r.ok) {
      let description = 'Request failed (' + r.status + ').';
      try { description = (await r.json()).error_description ?? description; } catch {}
      throw Error(description);
    }
    return r;
  }
  async function refresh() {
    status = await (await api('/account/status')).json();
    if (status.account_id !== identity) throw Error('The signed-in account changed. Reload the page.');
    $('name').textContent = status.label;
    $('counts').textContent = status.routines + ' routines · ' + status.programs + ' programs · ' + status.workouts + ' workouts';
    $('revision').textContent = 'Cloud revision ' + status.revision;
    $('connections').textContent = status.connected_grants + ' active ChatGPT authorization(s).';
  }
  function download(text, name) {
    const url = URL.createObjectURL(new Blob([text],{type:'application/json'}));
    const a = document.createElement('a');a.href=url;a.download=name;a.click();
    setTimeout(()=>URL.revokeObjectURL(url),2000);
  }
  function drafts() {
    const host = $('drafts'); host.replaceChildren();
    let entries = [];
    try {
      const prefix = 'coahos.cloud.draft.' + identity + '.';
      for (let i=0;i<localStorage.length;i++) {
        const k = localStorage.key(i);
        if (k?.startsWith(prefix)) entries.push([k,localStorage.getItem(k)]);
      }
    } catch { host.textContent='Browser recovery storage is unavailable.'; return; }
    if (!entries.length) { host.textContent='No unsent drafts found in this browser.'; return; }
    for (const [k,v] of entries) {
      let d;try {d=JSON.parse(v);} catch {d={state:v};}
      const row=document.createElement('div');row.className='actions';
      const label=document.createElement('span');label.textContent='Recovery draft' + (d.rev ? ' (base revision '+d.rev+')' : '');
      const save=document.createElement('button');save.type='button';save.textContent='Download JSON';
      save.onclick=()=>download(typeof d.state==='string'?d.state:JSON.stringify(d.state),'coahOS-unsynced-backup.json');
      const remove=document.createElement('button');remove.type='button';remove.className='secondary';remove.textContent='Remove local draft';
      remove.onclick=()=>{if(confirm('Remove this local recovery draft? Download it first if you need the unsaved changes.')){localStorage.removeItem(k);drafts();}};
      row.append(label,save,remove);host.append(row);
    }
  }
  async function action(fn) {
    if (busy) return; busy=true;
    document.querySelectorAll('button').forEach(b=>b.disabled=true);
    try { await fn(); } catch(e) { message(e.message || 'Request failed.'); }
    finally {busy=false;document.querySelectorAll('button').forEach(b=>b.disabled=false);}
  }
  $('import').onclick=()=>action(async()=>{
    const file=$('backup').files?.[0];if(!file)throw Error('Choose a native JSON backup.');
    if(file.size>3*1024*1024)throw Error('The backup exceeds 3 MB.');
    await refresh();
    if(!confirm('Replace your cloud state at revision '+status.revision+' with this backup? Export the existing copy first.'))return;
    const state=JSON.parse(await file.text());
    await api('/account/import','POST',{state,expected_revision:status.revision,replace:status.source!=='empty'});
    $('backup').value='';await refresh();message('Backup saved to your cloud account.');
  });
  $('revoke').onclick=()=>action(async()=>{if(!confirm('Disconnect all ChatGPT authorizations for this account?'))return;await api('/account/revoke','POST',{});await refresh();message('ChatGPT authorizations revoked.');});
  $('delete').onsubmit=e=>{e.preventDefault();action(async()=>{
    if(prompt('Remove the cloud account and connections? Type DELETE to confirm.')!=='DELETE')return;
    const key=$('key').value.trim();$('key').value='';
    const verify=await (await api('/account/status','GET',undefined,key)).json();
    if(verify.account_id!==identity)throw Error('This key belongs to a different account.');
    await api('/account/delete','POST',{confirm:'DELETE'},key);location.replace('/account');
  });};
  $('export').onclick=e=>{e.preventDefault();action(async()=>{const r=await api('/account/export');download(await r.text(),'coahOS-cloud-backup.json');message('Cloud backup downloaded.');});};
  (async()=>{try {
    const session=await (await api('/api/cloud/session')).json();
    identity=session.account_id;
    await refresh();drafts();$('workspace').hidden=false;message('Signed in.');
  } catch(e){message(e.message || 'Could not load cloud tools.');}})();
})();
