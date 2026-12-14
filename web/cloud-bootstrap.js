(() => {
  const canonical = location.hostname === 'gymmane-preview.vercel.app';
  function launch() {
    const script = document.createElement('script');
    script.src = 'flutter_bootstrap.js';
    script.async = true;
    document.body.appendChild(script);
  }
  if (!canonical) { launch(); return; }
  const msg = document.getElementById('gm-text');
  function fail() {
    if (msg) {
      msg.textContent = 'Could not load your private cloud workspace. ';
      const retry = document.createElement('a');
      retry.href = '/'; retry.textContent = 'Retry';
      retry.style.color = 'inherit'; msg.appendChild(retry);
      const account = document.createElement('a');
      account.href = '/account'; account.textContent = ' Account';
      account.style.color = 'inherit'; msg.appendChild(account);
    }
  }
  async function boot() {
    // Remove only service workers on this app origin. Private account data
    // must not be served by an older offline preview service worker.
    try {
      for (const registration of await navigator.serviceWorker?.getRegistrations() ?? []) {
        await registration.unregister();
      }
    } catch {}
    try {
      const response = await fetch('/api/cloud/session', {credentials:'same-origin',cache:'no-store'});
      if (response.status === 401) { location.replace('/account'); return; }
      if (!response.ok) throw Error('Session unavailable');
      const session = await response.json();
      if (!/^[a-f0-9]{64}$/.test(session.account_id)) throw Error('Invalid identity');
      for (const [name,value] of [
        ['gymmane-person',session.account_id],
        ['coahos-cloud-account',session.account_id],
      ]) {
        const tag = document.createElement('meta');
        tag.name = name; tag.content = value;
        document.head.appendChild(tag);
      }
      // A stale local guest cache is never uploaded. The server state must be
      // available before the cloud app starts.
      const state = await fetch('/api/state', {credentials:'same-origin',cache:'no-store',headers:{'x-coahos-account':session.account_id}});
      if (!state.ok) throw Error('Cloud state unavailable');
      if (msg) msg.textContent = 'Loading your private training workspace…';
      launch();
    } catch { fail(); }
  }
  boot();
})();
