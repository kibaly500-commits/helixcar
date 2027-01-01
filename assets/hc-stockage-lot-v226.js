/* Lot de stockage direct : retrait anticipé par véhicule, recette fermée par défaut. */
(function(root){
'use strict';
let epoch=0,inboxVersion=0,focus=null,mailFocus=null;
const clientRequests=new WeakMap(),clientDisplayed=new WeakMap();
const el=(tag,text)=>{const a=document.createElement(tag);if(text)a.textContent=text;return a;};
const date=d=>/^\d{4}-\d{2}-\d{2}$/.test(d||'')?d.split('-').reverse().join('/'):'—';
const moment=(d,h)=>date(d)+' à '+(h||'—');
const label=v=>[v.modele,v.immatriculation].filter(Boolean).join(' · ')||'Véhicule';
const btn=(text,action,outline=false)=>{const b=el('button',text);b.type='button';b.className='btn btn-sm '+(outline?'btn-outline':'btn-primary');b.addEventListener('click',action);return b;};
const status={DEMANDE_ENREGISTREE:'Demande transmise. Le rendez-vous actuel reste valable.',DEJA_DEMANDEE:'Cette demande a déjà été transmise.',DEMANDE_EN_COURS:'Une demande est déjà en cours pour ce véhicule.',DATE_INVALIDE:'Choisissez un horaire futur, après le dépôt et avant la récupération actuelle.',HEURE_A_REVOIR:'Choisissez une autre heure.',RETRAIT_CONFIRME:'Restitution anticipée confirmée. Aucun mouvement financier.',DEMANDE_REFUSEE:'Demande refusée. Le rendez-vous est maintenu.',DEJA_TRAITEE:'Demande déjà traitée.',COUVERTURE_A_VERIFIER:'Justificatif de ce véhicule à vérifier.',DISPONIBILITE_A_CONFIRMER:'Vérifiez la disponibilité du créneau.',RESTITUTION_DEJA_ENGAGEE:'La restitution de ce véhicule a déjà commencé.',PROLONGATION_A_TRAITER:'Traitez d’abord la prolongation liée à ce véhicule.',DOSSIER_A_RECONTROLER:'Le dossier a changé, actualisez la fiche.',MOTIF_REQUIS:'Indiquez le motif.'};
const actor=()=>window._dernierAuthUserTraite;
const valid=(t,uid,role,host)=>epoch===t&&actor()===uid&&uid&&currentRole===role&&host.isConnected;
async function rpc(name,args){let r=await sbAuth.rpc('hc_stockage_lot_'+name+'_v226',args||{});if(r.error)throw Error('Suivi du lot momentanément indisponible.');return r.data;}
function formField(name,type){const l=el('label',name+' '),i=el('input');i.type=type;i.required=true;l.append(i);return [l,i];}
function render(host,rows,role,refresh,t,uid,force=false){
 if(!valid(t,uid,role,host))return;
 if(role==='client'){
  if(window._currentClient?.authUserId!==uid)return;
  const key=JSON.stringify(rows),shown=clientDisplayed.get(host);
  if(!force&&shown?.uid===uid&&shown?.key===key)return;
  clientDisplayed.set(host,{uid,key});
 }
 host.replaceChildren(el('h3','Rendez-vous par véhicule'),el('p','Sélectionnez le véhicule concerné. Les autres rendez-vous restent inchangés.'));
 for(const v of rows){
  const card=el('article');card.dataset.hcLotVehicule=v.vehicule;card.className='card';card.append(el('h4',label(v)));
  if(v.code!=='OK'){card.append(el('p','Dossier de ce véhicule à vérifier avant toute modification.'));host.append(card);continue;}
  card.append(el('p','Récupération actuellement prévue : '+moment(v.date_fin,v.heure_fin)+'.'));
  const info=el('p');info.setAttribute('role','status');card.append(info);
  const history=Array.isArray(v.historique)?v.historique:[],pending=history.find(r=>r.decision==='en_attente');
  const action=async(b,fn)=>{
   if(!valid(t,uid,role,host)||!card.isConnected)return;
   b.disabled=true;try{const r=await fn();if(!valid(t,uid,role,host))return;info.textContent=status[r?.code]||'Action non enregistrée. Actualisez.';if(['DEMANDE_ENREGISTREE','DEJA_DEMANDEE','RETRAIT_CONFIRME','DEMANDE_REFUSEE','DEJA_TRAITEE'].includes(r?.code)){await refresh();if(role==='admin')void inbox();}}catch(e){if(card.isConnected)info.textContent=e.message;}finally{if(b.isConnected)b.disabled=false;}
  };
  if(history.length){const details=el('details');details.append(el('summary','Historique de ce véhicule'));for(const h of history){const hist=el('p',(h.decision==='confirmee'?'Confirmée':h.decision==='refusee'?'Refusée':'En attente')+' : '+moment(h.date_avant,h.heure_avant)+' → '+moment(h.date_souhaitee,h.heure_souhaitee));if(h.motif)hist.append(el('span',' · '+h.motif));if(role==='admin'&&h.decision!=='en_attente')hist.append(el('span',' · '+(({pending:'Courriel en attente',claimed:'Envoi en vérification',accepted:'Courriel accepté par le prestataire',failed:'Envoi non confirmé',ambiguous:'Résultat incertain, vérifier avant renvoi',absent:'Courriel non enregistré'})[h.mail_etat]||'État du courriel à vérifier')));details.append(hist);}card.append(details);}
  if(pending){card.append(el('p','Demande en attente : '+moment(pending.date_souhaitee,pending.heure_souhaitee)+'. Le rendez-vous actuel reste valable.'));}
  if(v.scope_ouvert&&v.projection_autorisee&&!v.restitution_engagee){
   if(role==='client'&&!pending){const [dl,d]=formField('Date souhaitée','date'),[hl,h]=formField('Heure souhaitée','time');d.min=v.date_depot;d.max=v.date_fin;h.value=v.heure_fin;
    const b=btn('Demander une restitution anticipée',()=>{if(!/^\d{4}-\d{2}-\d{2}$/.test(d.value)||!/^([01]\d|2[0-3]):[0-5]\d$/.test(h.value)||d.value+'T'+h.value>=v.date_fin+'T'+v.heure_fin){info.textContent=status.DATE_INVALIDE;return;}return action(b,()=>rpc('retrait_demander',{p_client_id:v.client_id,p_vehicule:v.vehicule,p_date:d.value,p_heure:h.value,p_empreinte:v.empreinte}));});card.append(dl,hl,b);
   }else if(role==='admin'&&pending){
    const l=el('label',' J’ai vérifié la disponibilité de ce créneau pour ce véhicule.'),check=el('input');check.type='checkbox';l.prepend(check);
    const ok=btn('Confirmer la restitution de ce véhicule',()=>action(ok,()=>rpc('retrait_decider',{p_id:pending.id,p_decision:'confirmee',p_disponibilite:check.checked,p_motif:'Créneau vérifié par HelixCar pour ce véhicule.'})));ok.disabled=true;check.addEventListener('change',()=>ok.disabled=!check.checked||v.couverture_ok!==true);
    if(v.couverture_ok!==true)card.append(el('p','Assurance de ce véhicule à vérifier avant confirmation.'));
    const reason=el('textarea');reason.maxLength=300;reason.placeholder='Motif du refus';const rl=el('label','Motif du refus ');rl.append(reason);
    const no=btn('Refuser la restitution de ce véhicule',()=>{if(reason.value.trim().length<3){info.textContent=status.MOTIF_REQUIS;return;}return action(no,()=>rpc('retrait_decider',{p_id:pending.id,p_decision:'refusee',p_disponibilite:false,p_motif:reason.value}));},true);card.append(l,ok,rl,no);
   }
  }else if(v.restitution_engagee)card.append(el('p','Restitution déjà engagée ; modification impossible.'));
  host.append(card);
 }
 if(focus&&role==='admin'){const row=Array.from(host.querySelectorAll('[data-hc-lot-vehicule]')).find(e=>e.dataset.hcLotVehicule===focus);if(row){focus=null;row.scrollIntoView({block:'center',behavior:'smooth'});}}
}
function shell(zone){let s=zone.querySelector('[data-hc-stockage-lot]');if(!s){s=el('section');s.dataset.hcStockageLot='';zone.append(s);}return s;}
const hostRequests=new WeakMap();
async function mount(zone,client,role,initial,t,uid){
 if(!valid(t,uid,role,zone))return;const host=shell(zone);
 if(role==='client')hostRequests.set(host,(hostRequests.get(host)||0)+1);
 const refresh=async()=>{
  const number=(hostRequests.get(host)||0)+1;hostRequests.set(host,number);
  const root=role==='client'?zone.closest('#client-demandes-liste'):null;
  if(root)clientRequests.set(root,(clientRequests.get(root)||0)+1);
  const latest=()=>valid(t,uid,role,host)&&hostRequests.get(host)===number;
  try{const rows=await rpc('liste',{p_client_id:client});if(latest())render(host,rows,role,refresh,t,uid,true);}
  catch(e){if(latest()){clientDisplayed.delete(host);host.textContent=e.message;}}
 };
 render(host,initial,role,refresh,t,uid);
}
async function client(demandes,zone,devis=[],devisIndisponibles=false){
 if(currentRole!=='client')return;const t=epoch,uid=actor(),req=(clientRequests.get(zone)||0)+1;clientRequests.set(zone,req);
 const active=()=>valid(t,uid,'client',zone)&&window._currentClient?.authUserId===uid&&clientRequests.get(zone)===req;
 try{const rows=await rpc('liste',{p_client_id:null});if(!active())return;if(!Array.isArray(rows)){zone.querySelectorAll('[data-hc-stockage-lot]').forEach(x=>x.remove());return;}
 const params=new URLSearchParams(location.search),refs=params.getAll('stockage_devis'),ids=params.getAll('stockage_vehicule');
 const route=refs.length===1&&/^DEV-\d{4}-\d{4,8}$/.test(refs[0])&&ids.length===1&&/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(ids[0]);
 const matches=route&&!devisIndisponibles?devis.filter(d=>d.reference===refs[0]):[];
 const target=matches.length===1?rows.filter(v=>v.client_id===String(matches[0].client_id)&&v.vehicule===ids[0]):[];
 const wanted=target.length===1?target[0]:null;
 const note=zone.querySelector('[data-hc-lot-mail-notice]');
 if(route&&!wanted){const message=devisIndisponibles?'Suivi momentanément indisponible. Actualisez.':'Impossible d’ouvrir ce véhicule avec ce compte. Retrouvez vos demandes ou vérifiez votre compte.';if(note){if(note.textContent!==message)note.textContent=message;}else{const msg=el('p',message);msg.dataset.hcLotMailNotice='';msg.setAttribute('role','status');zone.prepend(msg);}}else note?.remove();
 for(const d of demandes||[]){if(!active())return;const vehicles=rows.filter(v=>v.client_id===String(d.id));const card=Array.from(zone.querySelectorAll('article[data-demande]')).find(x=>x.dataset.demande===String(d.id));if(!vehicles.length){card?.querySelector('[data-hc-stockage-lot]')?.remove();continue;}if(card){await mount(card,String(d.id),'client',vehicles,t,uid);
 if(wanted&&wanted.client_id===String(d.id)&&active()&&mailFocus!==uid+'/'+ids[0]){const selected=Array.from(card.querySelectorAll('[data-hc-lot-vehicule]')).find(x=>x.dataset.hcLotVehicule===ids[0]);if(selected){const parent=card.closest('details');if(parent)parent.open=true;mailFocus=uid+'/'+ids[0];selected.scrollIntoView({block:'center',behavior:'smooth'});}}}}
 }catch(_){if(active())zone.querySelectorAll('[data-hc-stockage-lot]').forEach(x=>x.remove());}
}
async function admin(d,zone){if(currentRole!=='admin'||d?.type_service!=='stockage')return;const t=epoch,uid=actor();try{const rows=await rpc('liste',{p_client_id:d.id});if(valid(t,uid,'admin',zone)&&Array.isArray(rows)&&rows.length)await mount(zone,d.id,'admin',rows,t,uid);}catch(_){}}
async function inbox(){
 if(currentRole!=='admin')return;const t=epoch,i=++inboxVersion,uid=actor(),home=document.getElementById('page-admin-dashboard');if(!home)return;
 try{const rows=await rpc('boite_admin');if(i!==inboxVersion||!valid(t,uid,'admin',home)||!Array.isArray(rows))return;
 let card=document.getElementById('hc-stockage-lot-inbox');if(!rows.length){card?.remove();return;}if(!card){card=el('section');card.id='hc-stockage-lot-inbox';card.className='card';home.prepend(card);}
 card.replaceChildren(el('h3',rows.length+' restitution(s) anticipée(s) de véhicules en lot'));
 for(const r of rows){const row=el('div');row.append(el('strong',r.reference+' · '+label(r)),el('p','Date souhaitée : '+moment(r.date_souhaitee,r.heure_souhaitee)),btn('Examiner ce véhicule',()=>{if(!valid(t,uid,'admin',home))return;focus=r.vehicule;ouvrirFicheDemande(r.client_id);}));card.append(row);}
 }catch(_){}
}
root.HCStockageLot={client,admin,inbox};
root.addEventListener('hc-session-fermee',()=>{epoch++;inboxVersion++;focus=null;mailFocus=null;document.querySelectorAll('[data-hc-stockage-lot],[data-hc-lot-mail-notice],#hc-stockage-lot-inbox').forEach(e=>e.remove());});
})(window);
