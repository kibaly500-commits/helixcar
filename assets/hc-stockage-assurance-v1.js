/* Candidat recette uniquement. Aucun effet sur les autres dossiers. */
(function(){
'use strict';
const text={a_declarer:'Déclaration à compléter',non_confirme:'Stockage non confirmé',justificatif_manquant:'Justificatif à transmettre',a_controler:'Justificatif à contrôler',a_corriger:'Justificatif à corriger',valide:'Déclaration et justificatif vérifiés'};
const el=(tag,txt)=>{const a=document.createElement(tag);if(txt!==undefined)a.textContent=txt;return a;};
const isStockage=d=>['stockage','convoyage_stockage','convoyage'].includes(d?.type_service);
const dateFR=v=>/^\d{4}-\d{2}-\d{2}$/.test(String(v||''))?String(v).split('-').reverse().join('/'):'À préciser';
function payload(cid,ctx,v,decision,piece){
 if(!['oui','non','incertain'].includes(decision))return null;
 if(!ctx?.devis_id||!v?.vehicule||!v.empreinte||ctx.version_texte!=='stockage-assurance-v1')return null;
 return {p_client_id:cid,p_vehicule:v.vehicule,p_devis_id:ctx.devis_id,p_empreinte:v.empreinte,p_version_texte:ctx.version_texte,p_decision:decision,p_piece_id:decision==='oui'&&piece?piece:null};
}
function button(label,fn){const b=el('button',label);b.type='button';b.className='btn btn-sm btn-primary';b.addEventListener('click',fn);return b;}
function current(role){return typeof currentRole!=='undefined'&&currentRole===role&&typeof sbAuth!=='undefined'&&!!sbAuth}
function card(title){const a=el('section');a.className='hc-stockage-assurance';a.style.cssText='padding:14px;margin:12px 0;border:1px solid #d4dfeb;background:#f4f8fc;border-radius:12px;color:#172c44';a.append(el('strong',title));return a;}
async function lire(cid){const r=await sbAuth.rpc('hc_stockage_assurance_lire_v1',{p_client_id:cid});if(r.error||!r.data)throw Error('Indisponible');return r.data;}
const generation=new WeakMap();
function still(cid,target,role,ticket){return current(role)&&target?.isConnected&&generation.get(target)===ticket&&(role!=='admin'||typeof _infosDemandeEnCours!=='undefined'&&String(_infosDemandeEnCours)===String(cid));}
async function mount(cid,target,role){
 if(!current(role)||!target?.isConnected)return;
 const ticket=(generation.get(target)||0)+1;generation.set(target,ticket);
 if(!still(cid,target,role,ticket))return;
 target.querySelector(':scope > .hc-stockage-assurance')?.remove();
 let ctx;try{ctx=await lire(cid)}catch(e){return;}
 if(!still(cid,target,role,ticket)||ctx.active!==true)return;
 const box=card('Assurance des véhicules confiés en stockage');box.setAttribute('aria-live','polite');
 if(ctx.origine==='convoyage_stockage_auto_v161')box.append(el('p','Cette déclaration concerne uniquement les périodes de garde chez HelixCar. Votre demande et votre devis de convoyage ne sont pas bloqués ; la couverture doit être vérifiée avant la prise en charge nécessitant ce stockage.'));
 box.append(el('p',ctx.ok?'Déclaration et justificatifs vérifiés. Ce contrôle ne constitue pas une garantie d’assurance.':'Chaque véhicule ne peut être réceptionné en stockage qu’après vérification de sa déclaration et de son justificatif.'));
 if(ctx.code!=='OK'||!Array.isArray(ctx.vehicules)){box.append(el('p','Les données du dossier doivent être vérifiées avant de poursuivre. Contactez HelixCar.'));target.prepend(box);return;}
 if(ctx.scope_ouverte===false)box.append(el('p','Recette clôturée. Les déclarations et contrôles historiques restent consultables ; aucune nouvelle entrée.'));
 if(role==='client'&&ctx.vehicules.length)box.append(el('p',ctx.texte));
 if(role==='client'&&ctx.vehicules.length>1&&ctx.vehicules.some(v=>v.lot==='retour'))box.append(el('p','Un même justificatif peut être associé aux deux véhicules s’il couvre chacun pendant toute sa période de stockage.'));
 for(const v of ctx.lots_a_preciser||[]){const pending=el('section');pending.style.cssText='padding:12px 0;border-top:1px solid #d4dfeb';pending.append(el('strong',[(v.lot==='retour'?'Véhicule de restitution':'Véhicule'),v.modele,v.immatriculation].filter(Boolean).join(' · ')),el('p','Les informations de stockage de ce véhicule restent à préciser. Aucun dépôt ne peut être confirmé pour lui à ce stade.'));box.append(pending);}
 if(!ctx.vehicules.length&&!(ctx.lots_a_preciser||[]).length){box.append(el('p','Les données du dossier doivent être vérifiées avant de poursuivre. Contactez HelixCar.'));target.prepend(box);return;}
 for(const v of ctx.vehicules){
  const block=el('section');block.style.cssText='padding:12px 0;border-top:1px solid #d4dfeb';block.append(el('strong',[v.lot==='retour'?'Véhicule de restitution':null,(v.modele||'Véhicule'),v.immatriculation].filter(Boolean).join(' · ')),el('p',text[v.etat]||'À vérifier'));
  if(v.debut&&v.fin)block.append(el('p','Période de stockage : du '+dateFR(v.debut)+' au '+dateFR(v.fin)));
  if(ctx.origine==='convoyage_stockage_auto_v161'&&v.horaires_precises===false)block.append(el('small','Les horaires de réception et de départ seront confirmés dans le planning.'));
  if(v.cree_le){const date=new Date(v.cree_le);if(!isNaN(date))block.append(el('small','Déclaration enregistrée le '+date.toLocaleString('fr-FR',{timeZone:'Europe/Paris'})));}
  if(v.motif)block.append(el('p',v.motif));
  if(role==='client'&&ctx.scope_ouverte!==false){
   const f=el('fieldset');const legend=el('legend','Votre réponse pour ce véhicule');f.append(legend);
   const name='hc-assurance-'+v.vehicule;
   for(const [key,label] of [['oui','Oui, je certifie avoir vérifié cette couverture'],['non','Non'],['incertain','Je ne sais pas']]){const l=el('label');l.style.cssText='display:block;margin:10px 0';const input=el('input');input.type='radio';input.name=name;input.value=key;l.append(input,document.createTextNode(' '+label));f.append(l)}
   const docLabel=el('label','Justificatif écrit de l’assureur (à associer après son dépôt)');const select=el('select');select.style.cssText='display:block;width:100%;margin:8px 0';const none=el('option','Aucun justificatif associé');none.value='';select.append(none);
   for(const doc of ctx.documents||[]){const o=el('option',doc.libelle||'Document du dossier');o.value=doc.id;select.append(o)}if(v.piece_id&&Array.from(select.options).some(o=>o.value===v.piece_id))select.value=v.piece_id;
   docLabel.append(select);const help=el('p','Déposez le justificatif via « Ajouter un document », puis associez-le ici. Aucun document n’est transmis au convoyeur par ce formulaire.');
   const status=el('p');status.setAttribute('role','status');
   const send=button('Je confirme cette déclaration',async()=>{const decision=f.querySelector('input:checked')?.value;const p=payload(cid,ctx,v,decision,select.value);if(!p){status.textContent='Choisissez Oui, Non ou Je ne sais pas.';return;}if(!still(cid,target,role,ticket))return;send.disabled=true;try{const r=await sbAuth.rpc('hc_stockage_assurance_declarer_v1',p);if(r.error||!['ENREGISTREE','DEJA_ENREGISTREE'].includes(r.data?.code))throw Error();await mount(cid,target,role);}catch(e){status.textContent='Déclaration non enregistrée. Actualisez le dossier puis réessayez.';send.disabled=false;}});
   f.addEventListener('change',()=>{const d=f.querySelector('input:checked')?.value;select.disabled=d!=='oui';send.textContent=d==='oui'?'Je confirme cette déclaration':'Enregistrer ma réponse';if(d==='non'||d==='incertain')status.textContent='Dans ce cas, le stockage ne pourra pas être confirmé.';else status.textContent='';});
   select.disabled=true;block.append(f,docLabel,help,send,status);
  }else if(role==='admin'&&ctx.scope_ouverte!==false&&v.piece_id&&v.decision==='oui'&&v.etat==='a_controler'){
   const proof=button('Consulter le justificatif',async()=>{if(!still(cid,target,role,ticket))return;try{const r=await sbAuth.from('pieces_mission').select('chemin').eq('id',v.piece_id).eq('client_id',cid).single();if(r.error||!r.data?.chemin)throw Error();const signed=await sbAuth.storage.from('pieces-missions').createSignedUrl(r.data.chemin,120);if(signed.error||!signed.data?.signedUrl||!still(cid,target,role,ticket))throw Error();const a=el('a');a.href=signed.data.signedUrl;a.target='_blank';a.rel='noopener noreferrer';a.click();}catch(e){window.alert('Justificatif indisponible.');}});
   const d1=el('input');d1.type='date';const d2=el('input');d2.type='date';for(const [label,input] of [['Début de couverture vérifié',d1],['Fin de couverture vérifiée',d2]]){const l=el('label',label);l.style.cssText='display:block;margin:8px 0';l.append(input);block.append(l);}
   const motif=el('textarea');motif.maxLength=500;motif.rows=3;motif.setAttribute('aria-label','Contrôle / motif de la décision');motif.placeholder='Confirmer le véhicule, les garanties de garde et les dates figurant dans le justificatif';const status=el('p');status.setAttribute('role','status');
   let busy=false;for(const [decision,label] of [['valide','Valider le justificatif'],['a_corriger','Demander une correction']]){const b=button(label,async()=>{if(busy||!still(cid,target,role,ticket))return;if(motif.value.trim().length<3||decision==='valide'&&(!d1.value||!d2.value||d1.value>v.debut||d2.value<v.fin)){status.textContent='Vérifiez les dates de couverture et renseignez le motif.';return;}busy=true;b.disabled=true;try{const r=await sbAuth.rpc('hc_stockage_assurance_controler_v1',{p_declaration:v.declaration_id,p_decision:decision,p_debut:d1.value||null,p_fin:d2.value||null,p_motif:motif.value.trim()});if(r.error||r.data?.code!=='ENREGISTRE')throw Error();await mount(cid,target,role);}catch(e){status.textContent='Contrôle non enregistré. Actualisez le dossier.';busy=false;b.disabled=false;}});block.append(b);}
   block.prepend(proof);block.append(motif,status);
  }
  box.append(block);
 }
 target.prepend(box);
}
async function client(demandes,zone){if(!current('client'))return;for(const d of demandes||[]){if(!isStockage(d))continue;const target=Array.from(zone.querySelectorAll('article[data-demande]')).find(el=>el.dataset.demande===d.id);if(target)void mount(d.id,target,'client');}}
function admin(d,zone){if(isStockage(d))return mount(d.id,zone,'admin');}
if(typeof module!=='undefined'&&module.exports){module.exports={payload,isStockage,dateFR,text};return;}
window.HCStockageAssurance={client,admin};
})();