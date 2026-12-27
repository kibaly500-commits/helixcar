(function(){
'use strict';
const kinds={retard:'Retard',panne:'Panne',accident:'Accident',sur_place:'Difficulté sur place',document:'Document',autre:'Autre'};
const states={ouvert:'À traiter',en_cours:'En cours de traitement',resolu:'Résolu'};
let epoch=0,dialog=null;
const el=(tag,cls,label)=>{const e=document.createElement(tag);if(cls)e.className=cls;if(label!=null)e.textContent=label;return e};
const btn=(label,fn,primary=false)=>{const b=el('button','btn '+(primary?'btn-primary':'btn-outline'),label);b.type='button';b.onclick=fn;return b};
const role=()=>typeof currentRole==='string'?currentRole:'';
const rpc=async(name,params)=>{const r=await sbAuth.rpc(name,params);if(r.error)throw r.error;return r.data};
const read=async q=>{const r=await q;if(r.error)throw r.error;return r.data||[]};
const format=x=>new Date(x).toLocaleString('fr-FR',{timeZone:'Europe/Paris',dateStyle:'short',timeStyle:'short'});
function close(){epoch++;dialog?.close();dialog?.remove();dialog=null}
function shell(title){close();dialog=el('dialog','hc-signal-dialog');const head=el('header','hc-signal-head');head.append(el('h2','',title),btn('Fermer',close));const status=el('p','hc-signal-status');status.setAttribute('role','status');const body=el('div','hc-signal-body');dialog.append(head,status,body);dialog.addEventListener('cancel',e=>{e.preventDefault();close()});document.body.append(dialog);dialog.showModal();return {body,status,ticket:epoch,valid:()=>!!dialog&&dialog.isConnected}}
function fail(status){status.textContent='Impossible de charger ou d’enregistrer le signalement. Réessayez.'}
async function open(mid=null){
 const {body,status,ticket}=shell(mid?'Signalements de la mission':'Signalements à traiter');const current=()=>ticket===epoch;
 async function render(){
  status.textContent='Chargement…';
  try{
   let q=sbAuth.from('signalements_mission').select('*').order('maj_le',{ascending:false});if(mid)q=q.eq('mission_id',mid);else q=q.in('etat',['ouvert','en_cours']);
   let rows=await read(q);if(!current())return;body.replaceChildren();status.textContent='';
   if(role()==='convoyeur'&&mid){const allowed=await rpc('hc_signalement_disponible',{mid});if(!current())return;if(allowed)body.append(btn('Signaler un problème',()=>create(mid),true))}
   if(!rows.length)body.append(el('p','hc-signal-empty','Aucun signalement.'));
   rows.sort((a,b)=>Number(b.priorite==='urgente')-Number(a.priorite==='urgente'));
   for(const s of rows){const box=el('article','hc-signal-card'),h=el('div','hc-signal-line');h.append(el('strong','',kinds[s.type]||s.type),el('span',s.priorite==='urgente'&&s.etat!=='resolu'?'hc-signal-urgent':s.etat==='resolu'?'hc-signal-badge':'hc-signal-pending',s.priorite==='urgente'&&s.etat!=='resolu'?'Urgent':states[s.etat]||s.etat));box.append(h,el('small','',format(s.maj_le)));
    if(!mid){const m=await sbAuth.from('missions').select('reference_courte,reference').eq('id',s.mission_id).maybeSingle();if(!current())return;box.append(el('p','',m.data?.reference_courte||m.data?.reference||'Mission'));box.append(btn('Voir la mission',()=>{close();showPage('admin-operations');window.HCMissions?.openMission(s.mission_id)}))}
    box.append(btn('Voir le signalement',()=>detail(s,mid)));body.append(box);
   }
  }catch(e){if(current())fail(status)}
 }
 await render();
}
function create(mid){
 const {body,status,ticket}=shell('Signaler un problème');
 const note=el('p','','En cas d’urgence immédiate, contactez les services d’urgence puis HelixCar.');
 const label=el('label','','Type de situation');const select=el('select');for(const [v,t] of Object.entries(kinds))select.add(new Option(t,v));label.append(select);
 const message=el('label','','Expliquez ce qui se passe');const input=el('textarea');input.rows=4;input.maxLength=2000;message.append(input);
 const urg=el('label','hc-signal-check','');const cb=el('input');cb.type='checkbox';urg.append(cb,document.createTextNode(' Situation urgente'));
 let sid=crypto.randomUUID(),msgid=crypto.randomUUID();
 const send=btn('Envoyer à HelixCar',async()=>{if(input.value.trim().length<3){status.textContent='Précisez la situation.';return}send.disabled=true;try{await rpc('hc_creer_signalement',{mid,sid,msgid,kind:select.value,urg:cb.checked,body:input.value});if(ticket===epoch){window.HCNotifications?.refresh();await open(mid)}}catch(e){if(ticket===epoch){fail(status);send.disabled=false}}},true);
 body.append(note,label,message,urg,send,btn('Retour',()=>open(mid)));
}
async function detail(s,mid){
 const {body,status,ticket}=shell(kinds[s.type]||'Signalement');status.textContent='Chargement…';
 try{
  const messages=await read(sbAuth.from('signalements_messages').select('auteur_role,message,cree_le').eq('signalement_id',s.id).order('cree_le',{ascending:true}).order('id',{ascending:true}));if(ticket!==epoch)return;
  status.textContent='';body.append(el('strong',s.etat==='resolu'?'hc-signal-badge':'hc-signal-pending',states[s.etat]||s.etat));
  for(const m of messages){const card=el('article','hc-signal-card');card.append(el('strong','',m.auteur_role==='admin'?'HelixCar':'Partenaire'),el('p','hc-signal-message',m.message),el('small','',format(m.cree_le)));body.append(card)}
  if(s.etat!=='resolu'){const label=el('label','',role()==='admin'?'Votre réponse':'Ajouter une précision');const input=el('textarea');input.rows=3;input.maxLength=2000;label.append(input);const msgid=crypto.randomUUID();
   const send=async action=>{if(input.value.trim().length<3){status.textContent='Renseignez un message.';return}for(const b of body.querySelectorAll('button'))b.disabled=true;try{await rpc('hc_repondre_signalement',{sid:s.id,msgid,body:input.value,action});if(ticket===epoch){window.HCNotifications?.refresh();window.HCMissions&&window.chargerMissionsUnifiees?.();await open(mid)}}catch(e){if(ticket===epoch){fail(status);for(const b of body.querySelectorAll('button'))b.disabled=false}}};
   body.append(label,btn(role()==='admin'?'Répondre et prendre en charge':'Envoyer',()=>send(role()==='admin'?'en_cours':null),true));if(role()==='admin')body.append(btn('Répondre et marquer résolu',()=>send('resolu')));
  }
  body.append(btn('Retour aux signalements',()=>open(mid)));
 }catch(e){if(ticket===epoch)fail(status)}
}
async function mount(zone){if(!zone||role()!=='convoyeur')return;const nodes=[...zone.querySelectorAll('[data-hc-signal-mission]:not([data-montage])')];await Promise.all(nodes.map(async n=>{n.dataset.montage='1';const mid=n.dataset.hcSignalMission,conv=window._currentConvoyeur?.id;try{const ok=await rpc('hc_signalement_disponible',{mid});if(!n.isConnected||role()!=='convoyeur'||conv!==window._currentConvoyeur?.id)return;if(ok){const b=btn('Signaler un problème',()=>open(mid));n.replaceChildren(b);n.hidden=false}}catch(e){delete n.dataset.montage}}))}
async function priority(zone){if(!zone||role()!=='admin')return;try{const rows=await read(sbAuth.from('signalements_mission').select('id').in('etat',['ouvert','en_cours']));if(role()!=='admin'||!zone.isConnected)return;zone.replaceChildren(btn('Signalements à traiter · '+rows.length,()=>open()));}catch(e){if(zone.isConnected)zone.textContent='Signalements à actualiser'}}
document.addEventListener('click',e=>{const b=e.target.closest('[data-hc-signal-admin]');if(b&&role()==='admin')open(b.dataset.hcSignalAdmin)});
window.addEventListener('hc-session-fermee',close);
window.HCSignalements={open,mount,priority};
})();
