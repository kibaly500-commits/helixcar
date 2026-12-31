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
 function login(x){if(x?.kind==='partenaire')return 'index.html?connexion=1&contrat=partenaire';if(x?.kind==='client'&&uuid.test(x.id||''))return 'index.html?connexion=1&contrat=client&devis_id='+encodeURIComponent(x.id);return 'index.html?connexion=1';}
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
 w.HCContractDeepLink=Object.freeze({parse:parse,current:current,destination:destination,login:login,notice:notice,focus:focus});
})(window,document);
