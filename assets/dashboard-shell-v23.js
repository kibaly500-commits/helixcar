/* Décoration de navigation uniquement. Aucune nouvelle route, aucun accès
   aux données, aucun remplacement des boutons/handlers existants. */
(function(){
'use strict';
const paths={
 dashboard:'<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/>',
 missions:'<path d="M5 17h14l1-5-2-5H6l-2 5 1 5ZM7 17v3M17 17v3M4 12h16M8 14h.01M16 14h.01"/>',
 planning:'<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M8 3v4M16 3v4M3 10h18M8 14h2M14 14h2M8 17h2"/>',
 dossier:'<path d="M3 7h7l2 2h9v10H3z"/>',
 doc:'<path d="M6 3h8l4 4v14H6zM14 3v5h5M9 13h6M9 17h6"/>',
 person:'<circle cx="12" cy="8" r="3.5"/><path d="M5 21c.5-4 3-6 7-6s6.5 2 7 6"/>',
 people:'<circle cx="9" cy="8" r="3"/><circle cx="17" cy="9" r="2.5"/><path d="M3 21c.5-4 2.5-6 6-6s5.5 2 6 6M15 15c3.3 0 5.2 2 5.7 5"/>',
 menu:'<path d="M4 6h16M4 12h16M4 18h16"/>',
 settings:'<circle cx="12" cy="12" r="3"/><path d="M12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M19 5l-2 2M7 17l-2 2"/>',
 check:'<path d="M4 12l5 5L20 6"/>',
 clipboard:'<rect x="5" y="4" width="14" height="17" rx="2"/><path d="M9 4V2h6v2M8 10h8M8 14h8M8 18h5"/>',
 announcement:'<path d="M4 13V8l13-4v13L4 13zM7 14l2 6h4l-2-7M20 8l2-1M20 12h2"/>',
 receipt:'<path d="M6 3h12v18l-3-2-3 2-3-2-3 2zM9 8h6M9 12h6M9 16h4"/>',
 gift:'<rect x="3" y="9" width="18" height="12" rx="1"/><path d="M12 9v12M3 13h18M12 9H7.5a2.5 2.5 0 1 1 2.2-3.7L12 9zm0 0h4.5a2.5 2.5 0 1 0-2.2-3.7L12 9z"/>',
 trophy:'<path d="M8 3h8v5a4 4 0 0 1-8 0V3zM8 5H4v2a4 4 0 0 0 4 4M16 5h4v2a4 4 0 0 1-4 4M12 12v6M8 21h8M9 18h6v3"/>',
 chart:'<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>',
 mail:'<rect x="3" y="5" width="18" height="14" rx="2"/><path d="m4 7 8 6 8-6"/>',
 archive:'<path d="M4 7h16v14H4zM3 3h18v4H3zM9 12h6"/>',
 star:'<path d="m12 3 2.7 5.5 6.1.9-4.4 4.3 1 6.1-5.4-2.9-5.4 2.9 1-6.1-4.4-4.3 6.1-.9L12 3z"/>',
 logout:'<path d="M10 17l5-5-5-5m5 5H3m10-9h6a2 2 0 012 2v14a2 2 0 01-2 2h-6"/>'
};
const names={dashboard:'dashboard',devis:'doc',operations:'missions',missions:'missions','autres-missions':'missions',planning:'planning',infos:'clipboard',candidatures:'clipboard',metiers:'check',professionnels:'people',communications:'announcement',clients:'people',facturation:'receipt',recompenses:'gift',challenge:'trophy',acquisition:'chart',recontact:'mail',archivage:'archive',parametres:'settings',opportunites:'announcement',profil:'person',notation:'star',fidelite:'gift',historique:'archive'};
function icon(el,name){
 if(!el||el.dataset.hcShellIcon===name)return;
 el.dataset.hcShellIcon=name;el.classList.add('hc-shell-icon');el.setAttribute('aria-hidden','true');
 el.innerHTML='<svg viewBox="0 0 24 24" focusable="false" aria-hidden="true">'+(paths[name]||paths.dossier)+'</svg>';
}
function current(el,active){if(active)el.setAttribute('aria-current','page');else el.removeAttribute('aria-current');}
function decorate(){
 const app=document.getElementById('app');if(!app)return;
 const page=app.querySelector('.main')?.dataset.hcPage||'';
 const role=page.split('-')[0];
 const activeNav=app.querySelector('#sidebar-nav .nav-item.active');
 app.querySelectorAll('#sidebar-nav .nav-item').forEach(btn=>{
  let key=btn.id.replace(/^nav-(admin|client|convoyeur)-/,'');
  icon(btn.querySelector('.nav-icon'),names[key]||'dossier');current(btn,btn===activeNav);
 });
 icon(app.querySelector('.sidebar-footer .nav-icon'),'logout');
 const mob=document.getElementById('mobile-bottom-nav');
 if(mob){
  const currentPage=page.split('-').slice(1).join('-');
  const activeKey=currentPage==='dashboard'?'home':currentPage==='missions'||currentPage==='operations'||currentPage==='autres-missions'?'missions':currentPage==='planning'?'planning':role==='admin'&&currentPage==='clients'||role==='convoyeur'&&currentPage==='opportunites'?'history':currentPage==='profil'||role==='admin'&&currentPage==='parametres'?'profil':'menu';
  const mapping={home:'dashboard',missions:'missions',planning:'planning',history:role==='admin'?'people':role==='convoyeur'?'announcement':'archive',profil:role==='admin'?'settings':'person',menu:'menu'};
  Object.entries(mapping).forEach(([key,name])=>{
    const btn=document.getElementById('mbn-'+key);if(!btn)return;
    icon(btn.querySelector('.mbn-icon'),name);
    // Libellés courts et lisibles, sans modifier la destination native.
    const labels={home:'Accueil',missions:role==='client'?'Prestations':'Missions',planning:'Planning',history:role==='admin'?'Clients':role==='convoyeur'?'Offres':'Historique',profil:role==='admin'?'Paramètres':'Profil',menu:'Menu'};
    const label=labels[key];
    if(label){const txt=[...btn.childNodes].find(n=>n.nodeType===3&&n.textContent.trim());if(txt&&txt.textContent.trim()!==label)txt.textContent=label;}
    if(page){const active=key===activeKey;btn.classList.toggle('active',active);current(btn,active);}else current(btn,btn.classList.contains('active'));
  });
 }
 // Actualiser et l'accessibilité du menu restent gérés par le code natif.
 const close=document.querySelector('#mobile-menu-overlay>div:first-child>button');
 if(close)close.setAttribute('aria-label','Fermer le menu');
 const menu=document.getElementById('mobile-menu-items');
 if(menu&&activeNav){
   const activeText=activeNav.textContent.trim();
   [...menu.children].filter(e=>e.tagName==='BUTTON').forEach(btn=>current(btn,btn.textContent.trim()===activeText));
 }
}
let queued=false;
function refresh(){if(queued)return;queued=true;requestAnimationFrame(()=>{queued=false;decorate();});}
function init(){
 decorate();
 const obs=new MutationObserver(refresh);
 ['sidebar-nav','mobile-bottom-nav','mobile-menu-items'].forEach(id=>{const el=document.getElementById(id);if(el)obs.observe(el,{childList:true,subtree:true,attributes:true,attributeFilter:['class']});});
 window.addEventListener('hc:page',refresh);
 window.addEventListener('hc:role-ready',refresh);
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();
