/* HelixCar — choix de persistance du jeton Auth, jamais du mot de passe.
   Même adaptateur sur toutes les pages du site. Les sessions temporaires
   ont une clé et un canal Auth propres à l'onglet. */
(function (w) {
  'use strict';
  const contexts = new WeakMap();
  const validMode = m => m === 'remember' || /^tab:[a-f0-9-]{36}$/.test(m || '');
  const makeTab = () => 'tab:' + w.crypto.randomUUID();
  const keyFor = (base, mode) => mode === 'remember' ? base : base + '-' + mode.replace(':','-');
  const marker = base => 'hc-auth-mode:' + base;
  const baseKey = url => 'sb-' + new URL(url).hostname.split('.')[0] + '-auth-token';
  function storage(mode) {
    return mode === 'remember' ? w.localStorage : w.sessionStorage;
  }
  function read(s,k){try{return s.getItem(k);}catch(e){return null;}}
  function remove(s,k){try{s.removeItem(k);}catch(e){}}
  function verifyStorage(s,k) { const probe=k+'-probe';s.setItem(probe,'1');s.removeItem(probe); }
  function mode(url) {
    const base=baseKey(url);
    const previous=read(w.sessionStorage,marker(base));
    const recovery=/\btype=recovery(?:&|$)/.test((w.location.hash||'')+'&'+(w.location.search||''));
    if(validMode(previous)&&(!recovery||previous.startsWith('tab:')))return previous;
    // Ne pas faire migrer les sessions existantes (déjà persistantes).
    // Pour une nouvelle connexion sans opt-in : stockage par onglet.
    const chosen=!recovery && read(w.localStorage,base) ? 'remember' : makeTab();
    w.sessionStorage.setItem(marker(base),chosen);
    return chosen;
  }
  function passkeysAllowed() {
    // Configurer UNIQUEMENT sur l'origine HTTPS stable dont le RP ID a été
    // validé pour le projet Auth. Un flag UI ne confère jamais de droits.
    return w.HC_AUTH_PASSKEYS_READY === true && w.isSecureContext &&
      !!(w.PublicKeyCredential && w.navigator && w.navigator.credentials);
  }
  function options(url,selected) {
    const m=selected||mode(url), base=baseKey(url);
    const opts={storageKey:keyFor(base,m),storage:storage(m),
      persistSession:true,autoRefreshToken:true,detectSessionInUrl:true};
    if(passkeysAllowed())opts.experimental={passkey:true};
    return {auth:opts};
  }
  function create(sdk,url,key,selected) {
    const m=selected||mode(url), base=baseKey(url);
    const client=sdk.createClient(url,key,options(url,m));
    contexts.set(client,{sdk,url,key,base,mode:m});
    return client;
  }
  function info(client){const c=contexts.get(client);if(!c)throw new Error('CLIENT_AUTH_INCONNU');return c;}
  function markActivity(c,now=Date.now()){storage(c.mode).setItem(keyFor(c.base,c.mode)+'-hc-admin-activity',String(now));}
  function dispose(client){try{if(client.auth.dispose)client.auth.dispose();else client.auth.stopAutoRefresh?.();}catch(e){}}
  function clear(c){const k=keyFor(c.base,c.mode),s=storage(c.mode);[k,k+'-code-verifier',k+'-user',k+'-hc-admin-activity'].forEach(x=>remove(s,x));}
  let loginInProgress=false;
  async function login(client,remember,credentials,usePasskey=false) {
    if(loginInProgress)return{error:{code:'LOGIN_IN_PROGRESS'}};
    loginInProgress=true;
    let selected=client,other=false;
    try {
      const current=info(client);
      const m=remember?'remember':(current.mode==='remember'?makeTab():current.mode);
      verifyStorage(w.sessionStorage,marker(current.base));verifyStorage(storage(m),keyFor(current.base,m));
      if(m!==current.mode){selected=create(current.sdk,current.url,current.key,m);other=true;}
      const auth=selected.auth;
      if(usePasskey && (!passkeysAllowed() || typeof auth.signInWithPasskey!=='function'))return{error:{code:'PASSKEY_UNAVAILABLE'}};
      const response=usePasskey?await auth.signInWithPasskey():await auth.signInWithPassword(credentials);
      if(!response||response.error||!response.data?.session)return response;
      // Le jeton retourné par Supabase est déjà dans le stockage sélectionné.
      // L'autre client a sa propre clé. Si la connexion réussit, révoquer
      // uniquement sa session locale (jamais "global" qui déconnecterait le PC).
      if(other){
        try{await client.auth.signOut({scope:'local'});}catch(e){}
        clear(current);dispose(client);
      }
      w.sessionStorage.setItem(marker(current.base),m);
      try{markActivity(info(selected));}catch(e){}
      return response;
    } catch (e) {
      // Ne pas exposer les détails techniques de la session ni les secrets.
      return {error:{code:'AUTH_STORAGE_OR_NETWORK'}};
    } finally {
      if(other && contexts.get(selected)?.mode!==read(w.sessionStorage,marker(contexts.get(selected)?.base||'')))dispose(selected);
      loginInProgress=false;
    }
  }
  function canPasskeys(client){return passkeysAllowed()&&typeof client?.auth?.registerPasskey==='function'&&typeof client?.auth?.signInWithPasskey==='function';}
  async function registerPasskey(client){
    if(!canPasskeys(client))return{error:{code:'PASSKEY_UNAVAILABLE'}};
    const verified=await client.auth.getUser();
    if(verified.error||!verified.data?.user)return{error:{code:'SESSION_REQUIRED'}};
    return client.auth.registerPasskey();
  }
  function isRemembered(client){return info(client).mode==='remember';}
  function openDocument(url,client){
    // Session de l'onglet non persistante : ouvrir dans cet onglet pour ne
    // pas transférer artificiellement un jeton à une nouvelle fenêtre.
    const destination=new URL(url,w.location.href);
    if(destination.origin!==w.location.origin)throw Error('ORIGINE_DOCUMENT_INCORRECTE');
    if(isRemembered(client))w.open(destination.href,'_blank','noopener');
    else w.location.href=destination.href;
  }
  let idleStop=()=>{};
  function adminIdle(client,active,onExpire){
    idleStop();idleStop=()=>{};
    if(!active)return true;
    const c=info(client),s=storage(c.mode),k=keyFor(c.base,c.mode)+'-hc-admin-activity';
    let expired=false, timer;
    function last(){const n=Number(read(s,k));return Number.isFinite(n)&&n>0?n:null;}
    if(last()===null)markActivity(c);
    function check(){if(expired)return false;const t=last();if(t!==null&&Date.now()-t>=15*60*1000){expired=true;idleStop();onExpire();return false;}return true;}
    if(!check())return false;
    function activity(e){if(!check())return;if(e.isTrusted===true&&w.document.visibilityState!=='hidden')markActivity(c);}
    const gestures=['pointerdown','keydown','touchstart','wheel'];
    gestures.forEach(n=>w.addEventListener(n,activity,{capture:true,passive:true}));
    w.document.addEventListener('visibilitychange',check);
    w.addEventListener('focus',check);w.addEventListener('pageshow',check);
    timer=w.setInterval(check,1000);
    idleStop=()=>{w.clearInterval(timer);gestures.forEach(n=>w.removeEventListener(n,activity,true));w.document.removeEventListener('visibilitychange',check);w.removeEventListener('focus',check);w.removeEventListener('pageshow',check);};
    return true;
  }
  w.HCAuthSession={create,options,login,canPasskeys,registerPasskey,isRemembered,openDocument,adminIdle};
})(window);