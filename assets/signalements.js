(function(){
'use strict';
const kinds={retard:'Retard',empechement:'Empêchement',panne:'Panne',accident:'Accident',sur_place:'Difficulté sur place',document:'Document',autre:'Autre'};
const states={ouvert:'À traiter',en_cours:'En cours de traitement',resolu:'Résolu'};
let epoch=0,dialog=null;const requests=new WeakMap();
const el=(tag,cls,label)=>{const e=document.createElement(tag);if(cls)e.className=cls;if(label!=null)e.textContent=label;return e};
const btn=(label,fn,primary=false)=>{const b=el('button','btn '+(primary?'btn-primary':'btn-outline'),label);b.type='button';b.onclick=fn;return b};
const role=()=>typeof currentRole==='string'?currentRole:'';
const identity=()=>window._dernierAuthUserTraite||window._currentConvoyeur?.id||null;
const rpc=async(name,params)=>{const r=await sbAuth.rpc(name,params);if(r.error)throw r.error;return r.data};
const read=async q=>{const r=await q;if(r.error)throw r.error;return r.data||[]};
const format=x=>x?new Date(x).toLocaleString('fr-FR',{timeZone:'Europe/Paris',dateStyle:'short',timeStyle:'short'}):'';
function close(){epoch++;dialog?.close();dialog?.remove();dialog=null}
function shell(title){close();dialog=el('dialog','hc-signal-dialog');dialog.setAttribute('aria-labelledby','hc-signal-title');const head=el('header','hc-signal-head'),heading=el('h2','',title);heading.id='hc-signal-title';head.append(heading,btn('Fermer',close));const status=el('p','hc-signal-status');status.setAttribute('role','status');const body=el('div','hc-signal-body');dialog.append(head,status,body);dialog.addEventListener('cancel',e=>{e.preventDefault();close()});document.body.append(dialog);dialog.showModal();return {body,status,ticket:epoch}}
function fail(status){status.textContent='Impossible de charger ou d’enregistrer le signalement. Réessayez.'}
function sortRows(rows){return rows.slice().sort((a,b)=>Number(a.etat==='resolu')-Number(b.etat==='resolu')||Number(b.priorite==='urgente')-Number(a.priorite==='urgente')||String(b.maj_le||'').localeCompare(String(a.maj_le||'')))}
function badges(s){const box=el('div','hc-signal-badges');box.append(el('span',s.etat==='resolu'?'hc-signal-badge':'hc-signal-pending',states[s.etat]||s.etat));if(s.priorite==='urgente')box.append(el('span','hc-signal-urgent'+(s.etat==='resolu'?' hc-signal-urgent-past':''),'Urgent'));else box.append(el('span','hc-signal-normal','Priorité normale'));return box;}
async function initialMessages(rows){const ids=[...new Set(rows.map(s=>s.id))],out=new Map();for(let i=0;i<ids.length;i+=40){const data=await read(sbAuth.from('signalements_messages').select('signalement_id,auteur_role,message,cree_le,id').in('signalement_id',ids.slice(i,i+40)).eq('auteur_role','convoyeur').order('cree_le',{ascending:true}).order('id',{ascending:true}));for(const m of data)if(!out.has(m.signalement_id))out.set(m.signalement_id,m.message);}return out;}
function excerpt(s,message){const box=el('article','hc-signal-card');box.append(el('strong','',kinds[s.type]||s.type),badges(s));if(message){const text=message.length>240?message.slice(0,240)+'…':message;box.append(el('p','hc-signal-message',text));}else box.append(el('p','hc-signal-message hc-signal-muted','Motif détaillé disponible dans le suivi.'));if(s.cree_le)box.append(el('small','hc-signal-muted','Signalé le '+format(s.cree_le)));return box;}
async function categories(mid){const value=await rpc('hc_signalement_categories',{mid});return Array.isArray(value)?value.filter(k=>Object.hasOwn(kinds,k)):[];}
async function open(mid=null){
 const {body,status,ticket}=shell(mid?'Signalements de la mission':'Signalements à traiter');const current=()=>ticket===epoch;
 status.textContent='Chargement…';
 try{
  let q=sbAuth.from('signalements_mission').select('*').order('maj_le',{ascending:false});if(mid)q=q.eq('mission_id',mid);else q=q.in('etat',['ouvert','en_cours']);
  const rows=sortRows(await read(q));if(!current())return;let messages=new Map();try{messages=await initialMessages(rows)}catch(_){/* pas de motif inventé en cas de lecture indisponible */}if(!current())return;body.replaceChildren();status.textContent='';
  if(role()==='convoyeur'&&mid){let types=[];try{types=await categories(mid)}catch(_){if(current())status.textContent='Création temporairement indisponible. Réessayez.';}if(!current())return;if(types.length)body.append(btn('Signaler un problème',()=>create(mid),true));}
  for(const s of rows){const box=excerpt(s,messages.get(s.id));if(!mid){const m=await sbAuth.from('missions').select('reference_courte,reference').eq('id',s.mission_id).maybeSingle();if(!current())return;box.append(el('p','',m.data?.reference_courte||m.data?.reference||'Mission'));box.append(btn('Voir la mission',()=>{close();showPage('admin-operations');window.HCMissions?.openMission(s.mission_id)}))}box.append(btn('Voir le signalement',()=>detail(s,mid)));body.append(box);}
 }catch(e){if(current())fail(status)}
}
async function create(mid){
 const {body,status,ticket}=shell('Signaler un problème');status.textContent='Chargement des situations…';
 let allowed;try{allowed=await categories(mid)}catch(e){if(ticket===epoch){fail(status);body.append(btn('Réessayer',()=>create(mid)),btn('Retour',()=>open(mid)));}return;}
 if(ticket!==epoch)return;status.textContent='';if(!allowed.length){status.textContent='Ce signalement ne peut plus être créé à cette étape.';body.append(btn('Retour',()=>open(mid)));return;}
 const note=el('p','','En cas d’urgence immédiate, contactez les services d’urgence puis HelixCar.');
 const label=el('label','','Type de situation');const select=el('select');select.setAttribute('aria-label','Type de situation');for(const v of allowed)select.add(new Option(kinds[v],v));label.append(select);
 const message=el('label','','Expliquez ce qui se passe');const input=el('textarea');input.rows=4;input.maxLength=2000;message.append(input);
 const urg=el('label','hc-signal-check','');const cb=el('input');cb.type='checkbox';urg.append(cb,document.createTextNode(' Situation urgente'));
 let sid=crypto.randomUUID(),msgid=crypto.randomUUID();
 const send=btn('Envoyer à HelixCar',async()=>{if(send.disabled)return;if(input.value.trim().length<3){status.textContent='Précisez la situation.';return}send.disabled=true;try{await rpc('hc_creer_signalement',{mid,sid,msgid,kind:select.value,urg:cb.checked,body:input.value});if(ticket===epoch){window.HCNotifications?.refresh();refreshVisible();await open(mid)}}catch(e){if(ticket===epoch){status.textContent=e?.message||'Impossible d’enregistrer le signalement. Réessayez.';send.disabled=false;}}},true);
 body.append(note,label,message,urg,send,btn('Retour',()=>open(mid)));
}
async function detail(s,mid){
 const {body,status,ticket}=shell(kinds[s.type]||'Signalement');status.textContent='Chargement…';
 try{
  // Relire l’état réel avant d’afficher les actions, même si la carte a été ouverte depuis un aperçu ancien.
  const r=await sbAuth.from('signalements_mission').select('*').eq('id',s.id).maybeSingle();if(r.error||!r.data)throw Error('Signalement indisponible');s=r.data;
  const messages=await read(sbAuth.from('signalements_messages').select('auteur_role,message,cree_le').eq('signalement_id',s.id).order('cree_le',{ascending:true}).order('id',{ascending:true}));if(ticket!==epoch)return;
  status.textContent='';body.append(badges(s));
  for(const m of messages){const card=el('article','hc-signal-card');card.append(el('strong','',m.auteur_role==='admin'?'HelixCar':'Partenaire'),el('p','hc-signal-message',m.message),el('small','',format(m.cree_le)));body.append(card)}
  if(s.etat!=='resolu'){const label=el('label','',role()==='admin'?'Votre réponse':'Ajouter une précision');const input=el('textarea');input.rows=3;input.maxLength=2000;label.append(input);const msgid=crypto.randomUUID();let busy=false;
   const send=async action=>{if(busy)return;if(input.value.trim().length<3){status.textContent='Renseignez un message.';return}busy=true;for(const b of body.querySelectorAll('button'))b.disabled=true;try{await rpc('hc_repondre_signalement',{sid:s.id,msgid,body:input.value,action});if(ticket===epoch){window.HCNotifications?.refresh();window.HCMissions&&window.chargerMissionsUnifiees?.();refreshVisible();await open(mid)}}catch(e){if(ticket===epoch){fail(status);busy=false;for(const b of body.querySelectorAll('button'))b.disabled=false}}};
   body.append(label,btn(role()==='admin'?'Répondre et prendre en charge':'Envoyer',()=>send(role()==='admin'?'en_cours':null),true));if(role()==='admin')body.append(btn('Répondre et marquer résolu',()=>send('resolu')));
  }
  body.append(btn('Retour aux signalements',()=>open(mid)));
 }catch(e){if(ticket===epoch)fail(status)}
}
async function mount(zone){
 if(!zone||role()!=='convoyeur')return;const nodes=[...zone.querySelectorAll('[data-hc-signal-mission]')];await hydrate(nodes,'convoyeur');
}
async function mountAdmin(zone){if(!zone||role()!=='admin')return;const nodes=[...(zone.matches?.('[data-hc-signal-mission-admin]')?[zone]:zone.querySelectorAll('[data-hc-signal-mission-admin]'))];await hydrate(nodes,'admin');}
async function hydrate(nodes,expectedRole){
 if(!nodes.length)return;const uid=identity(),tokens=new Map(nodes.map(n=>{const token={};requests.set(n,token);return[n,token]}));const valid=n=>n.isConnected&&role()===expectedRole&&identity()===uid&&requests.get(n)===tokens.get(n);
 const mid=n=>n.dataset.hcSignalMission||n.dataset.hcSignalMissionAdmin;
 const ids=[...new Set(nodes.map(mid))];const result=[];
 try{for(let i=0;i<ids.length;i+=40){result.push(...await read(sbAuth.from('signalements_mission').select('id,mission_id,type,priorite,etat,cree_le,maj_le').in('mission_id',ids.slice(i,i+40))));}}
 catch(e){for(const n of nodes)if(valid(n)&&expectedRole==='admin'&&!n.querySelector('button')){n.append(btn('Signalements',()=>open(mid(n))));n.hidden=false;}return;}
 let messages=new Map();try{messages=await initialMessages(result)}catch(_){}
 await Promise.all(nodes.map(async n=>{let allowed=[];if(expectedRole==='convoyeur'&&!['terminee','annule','annulee'].includes(n.dataset.hcSignalStatus)){try{allowed=await categories(mid(n))}catch(_){/* conserver historique consultable plutôt que proposer un formulaire non autorisé */}}if(!valid(n))return;const rows=sortRows(result.filter(s=>s.mission_id===mid(n))),sig=JSON.stringify([rows,rows.map(s=>messages.get(s.id)),allowed,expectedRole]);if(n.dataset.hcSignalSignature===sig)return;n.dataset.hcSignalSignature=sig;n.replaceChildren();
  if(rows.length){const header=el('p','hc-signal-summary-title',rows.length===1?'Signalement de mission':rows.length+' signalements de mission');n.append(header);for(const s of rows.slice(0,2)){const box=excerpt(s,messages.get(s.id));box.append(btn('Voir le suivi',()=>detail(s,mid(n))));n.append(box);}if(rows.length>2)n.append(btn('Voir tous les signalements ('+rows.length+')',()=>open(mid(n))));}
  if(expectedRole==='admin')n.append(btn('Signalements',()=>open(mid(n))));else if(allowed.length)n.append(btn('Signaler un problème',()=>open(mid(n))));n.hidden=!n.children.length;
 }));
}
function refreshVisible(){if(role()==='convoyeur')mount(document);else if(role()==='admin'){mountAdmin(document);const zone=document.getElementById('hc-signal-priority');if(zone)priority(zone);}}
async function priority(zone){
 if(!zone||role()!=='admin')return;const uid=identity(),ticket={};requests.set(zone,ticket);const valid=()=>role()==='admin'&&identity()===uid&&zone.isConnected&&requests.get(zone)===ticket;
 // Ne jamais remplacer le bouton pendant que son compteur se met à jour.
 let button=zone.querySelector('[data-hc-signal-priority-button]');
 if(!button||zone.dataset.hcSignalOwner!==String(uid)){button=btn('Signalements à traiter',()=>{if(role()==='admin'&&identity()===uid)open()});button.dataset.hcSignalPriorityButton='';zone.dataset.hcSignalOwner=String(uid);zone.replaceChildren(button);}
 try{const rows=await read(sbAuth.from('signalements_mission').select('id').in('etat',['ouvert','en_cours']));if(!valid())return;const label='Signalements à traiter · '+rows.length;if(button.textContent!==label)button.textContent=label;button.removeAttribute('title');}catch(e){if(valid())button.title='Compteur momentanément indisponible. Le suivi reste accessible.';}
}
document.addEventListener('click',e=>{const b=e.target.closest('[data-hc-signal-admin]');if(b&&role()==='admin')open(b.dataset.hcSignalAdmin)});
window.addEventListener('hc-session-fermee',close);
window.HCSignalements={open,mount,mountAdmin,priority,refreshVisible};
})();
