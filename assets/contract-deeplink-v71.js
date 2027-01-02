/* A contract destination is an intent, never a credential or proof of ownership. */
(function(w,d){
 'use strict';
 var uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
 function parse(surface,search,hash){
   var p=new URLSearchParams(search||'');
   if(!p.has('contrat'))return null;
   // Strict allowlist; no credentials, arbitrary return URL, activation, or competing destinations.
   if(hash || p.getAll('contrat').length!==1)return {kind:'invalid'};
   var kind=p.get('contrat'),keys=Array.from(p.keys());
   var allowed=surface==='login'?(kind==='partenaire'?['connexion','contrat']:['connexion','contrat','devis_id']):
      surface==='dashboard'?['contrat']:surface==='quote'?['contrat','id']:[];
   if(keys.some(k=>!allowed.includes(k)) || new Set(keys).size!==keys.length)return {kind:'invalid'};
   if(surface==='login'&&p.get('connexion')!=='1')return {kind:'invalid'};
   if(kind==='partenaire'&&(surface==='login'||surface==='dashboard'))return {kind:kind};
   var id=p.get(surface==='login'?'devis_id':'id');
   if(kind==='client'&&(surface==='login'||surface==='quote')&&uuid.test(id||''))return {kind:kind,id:id.toLowerCase()};
   return {kind:'invalid'};
 }
 function destination(x){if(x?.kind==='partenaire')return 'dashboard.html?contrat=partenaire';if(x?.kind==='client'&&uuid.test(x.id||''))return 'devis.html?id='+encodeURIComponent(x.id)+'&contrat=client';return 'dashboard.html';}
 function login(x){if(x?.kind==='client'&&uuid.test(x.id||''))return 'index.html?connexion=1&devis_id='+encodeURIComponent(x.id);return 'index.html?connexion=1';}
 // Not a credential, just a one-tab navigation intent. No URL, token, identity or PDF stored.
 var storageKey='hc_contract_intent_v73', ttl=600000;
 function clear(){try{w.sessionStorage.removeItem(storageKey);}catch(e){}}
 function pending(){
  try{
   var raw=w.sessionStorage.getItem(storageKey);if(!raw)return null;
   if(raw.length>256){clear();return null;}
   var x=JSON.parse(raw),now=Date.now();
   if(!x||Object.getPrototypeOf(x)!==Object.prototype||x.v!==1||!Number.isSafeInteger(x.createdAt)||!Number.isSafeInteger(x.expiresAt)||x.expiresAt-x.createdAt!==ttl||x.createdAt>now||x.expiresAt<=now){clear();return null;}
   var keys=Object.keys(x), expected=x.kind==='client'?['v','kind','id','createdAt','expiresAt']:['v','kind','createdAt','expiresAt'];
   if(!['client','partenaire'].includes(x.kind)||keys.length!==expected.length||keys.some(k=>!expected.includes(k))||x.kind==='client'&&!uuid.test(x.id||'')){clear();return null;}
   return x;
  }catch(e){clear();return null;}
 }
 function stash(x){
  if(!x||!['client','partenaire'].includes(x.kind)||x.kind==='client'&&!uuid.test(x.id||''))return false;
  try{
    var old=pending();if(old&&old.kind===x.kind&&(x.kind==='partenaire'||old.id===x.id.toLowerCase()))return true;
    var now=Date.now(),obj={v:1,kind:x.kind,createdAt:now,expiresAt:now+ttl};
    if(x.kind==='client')obj.id=x.id.toLowerCase();
    w.sessionStorage.setItem(storageKey,JSON.stringify(obj));return !!pending();
  }catch(e){return false;}
 }
 function matching(surface){
  var x=pending();if(!x)return null;
  var p=new URLSearchParams(w.location.search||'');if(w.location.hash)return null;
  if(surface==='dashboard'&&x.kind==='partenaire'&&Array.from(p.keys()).length===0)return {kind:'partenaire'};
  if(surface==='quote'&&x.kind==='client'&&Array.from(p.keys()).length===1&&p.getAll('id').length===1&&String(p.get('id')||'').toLowerCase()===x.id)return {kind:'client',id:x.id};
  return null;
 }
 // Only after verified login; consume even on mismatch so stale intent cannot follow another dossier.
 function resume(surface){
  var x=matching(surface);clear();
  if(!x)return null;
  try{w.history.replaceState(w.history.state||null,'',destination(x));}catch(e){return null;}
  return x;
 }
 function current(surface){return parse(surface,w.location.search,w.location.hash);}
 function notice(container,label){
   if(!container)return;
   var prior=d.getElementById('hc-contrat-indisponible');if(prior)prior.remove();
   var s=d.createElement('section');s.id='hc-contrat-indisponible';s.className='card';s.setAttribute('role','status');
   var h=d.createElement('h3');h.textContent=label;s.appendChild(h);
   var p=d.createElement('p');p.textContent='Ce parcours de signature n’est pas encore ouvert. Aucune signature ni acceptation n’est enregistrée.';s.appendChild(p);
   container.prepend(s);return s;
 }
 function focus(el){if(!el)return;el.tabIndex=-1;requestAnimationFrame(function(){if(!el.isConnected)return;el.focus({preventScroll:true});el.scrollIntoView({block:'start'});});}
 w.HCContractDeepLink=Object.freeze({parse:parse,current:current,destination:destination,login:login,notice:notice,focus:focus,stash:stash,matching:matching,resume:resume,clear:clear});
})(window,document);
