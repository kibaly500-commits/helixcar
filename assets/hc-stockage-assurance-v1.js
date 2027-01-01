/* Candidat recette uniquement. Aucun effet sur les autres dossiers. */
(function(){
'use strict';
const installStyle=()=>{if(document.getElementById('hc-stockage-layout-v230'))return;const link=document.createElement('link');link.id='hc-stockage-layout-v230';link.rel='stylesheet';link.href='assets/hc-stockage-layout-v230.css?v=231';document.head.append(link);};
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
const generation=new WeakMap(),clientOwners=new WeakMap();
function still(cid,target,role,ticket){return current(role)&&target?.isConnected&&generation.get(target)===ticket&&(role!=='admin'||typeof _infosDemandeEnCours!=='undefined'&&String(_infosDemandeEnCours)===String(cid))&&(role!=='client'||!!clientOwners.get(target)&&clientOwners.get(target)===window._dernierAuthUserTraite&&window._currentClient?.authUserId===clientOwners.get(target));}
const dateHeureFR=v=>{const d=new Date(v);return Number.isNaN(d.getTime())?'Date non disponible':d.toLocaleString('fr-FR',{timeZone:'Europe/Paris'});};
const decisionFR=v=>({oui:'Accepté',non:'Refusé',incertain:'Couverture incertaine',valide:'Validé',a_corriger:'Correction demandée',acceptee:'Acceptée',refusee:'Refusée',proposee:'Proposée',retiree:'Retirée',planifiee:'Planifiée'}[v]||String(v||'À vérifier'));
async function lireHistorique(cid,detail=false,offset=0){const r=await sbAuth.rpc('hc_stockage_assurance_historique_v166',{p_client_id:cid,p_detail:detail,p_offset:offset,p_limit:30});if(r.error||!r.data)throw Error('Indisponible');return r.data;}
function historique(cid,target,ticket,summary,wasOpen){
 const detail=el('details');detail.className='hc-assurance-history';detail.style.cssText='margin-top:12px;border:1px solid #d4dfeb;background:white;border-radius:8px;padding:12px;';
 const label=el('summary','Historique des déclarations et prolongations');label.style.cssText='cursor:pointer;color:#28528c;font-weight:600;';detail.append(label);
 const body=el('div');body.setAttribute('aria-live','polite');detail.append(body);
 let offset=0,loaded=false,busy=false;
 const valid=()=>still(cid,target,'admin',ticket)&&detail.isConnected&&detail.open;
 const line=(parent,name,val)=>{if(val===null||val===undefined||String(val).trim()==='')return;parent.append(el('p',name+' : '+String(val)));};
 const decisionBox=(z,title)=>{const a=el('section');a.style.cssText='border-top:1px solid #d4dfeb;padding:12px 0;margin-top:8px;overflow-wrap:anywhere;';a.append(el('strong',title));return a;};
 function renderDeclaration(row){const snap=row.snapshot, v=snap?.vehicule, doc=snap?.justificatif;
  const item=decisionBox(row,[v?.lot==='retour'?'Véhicule de restitution':'Déclaration de stockage',v?.modele,v?.immatriculation].filter(Boolean).join(' · '));
  line(item,'Réponse',decisionFR(row.decision));line(item,'Enregistrée le',dateHeureFR(row.date));
  line(item,'Compte déclarant',snap?.nom_compte||row.auteur);line(item,'Référence devis',snap?.reference_devis||row.devis_id);
  if(snap?.version_devis!=null)line(item,'Version du devis',snap.version_devis);
  if(v){line(item,'VIN',v.vin);line(item,'Période de garde',dateFR(v.debut)+' au '+dateFR(v.fin));}
  else item.append(el('p','Identité et période historiques détaillées non capturées à l’époque.'));
  line(item,'Texte accepté / déclaré (version '+row.version_texte+')',row.texte);
  if(row.controle){const c=row.controle;line(item,'Contrôle HelixCar',decisionFR(c.decision)+' le '+dateHeureFR(c.date));if(c.debut&&c.fin)line(item,'Couverture contrôlée',dateFR(c.debut)+' au '+dateFR(c.fin));line(item,'Motif',c.motif);}
  if(row.piece_id){line(item,'Justificatif original',doc?.libelle||doc?.nom||'Document associé');
   if(row.piece_disponible){const b=button('Voir le justificatif d’origine',async()=>{if(!valid())return;try{b.disabled=true;const r=await sbAuth.rpc('hc_stockage_assurance_justificatif_historique_v166',{p_client_id:cid,p_declaration:row.id});if(r.error||r.data?.code!=='OK'||!r.data.chemin||!valid())throw Error();const link=await sbAuth.storage.from('pieces-missions').createSignedUrl(r.data.chemin,120);if(link.error||!link.data?.signedUrl||!valid())throw Error();const a=el('a');a.href=link.data.signedUrl;a.target='_blank';a.rel='noopener noreferrer';a.click();}catch(e){if(valid())window.alert('Justificatif original indisponible.');}finally{b.disabled=false;}});item.append(b);}
   else item.append(el('p','Justificatif original indisponible ou différent du fichier enregistré.'));
  }else item.append(el('p','Aucun justificatif associé à cette déclaration.'));
  return item;
 }
 function renderProlongation(row){const item=decisionBox(row,'Prolongation de stockage');
  line(item,'Proposition',dateHeureFR(row.date));line(item,'Ancien rendez-vous',dateFR(row.date_avant)+' à '+row.heure_avant);line(item,'Nouveau rendez-vous proposé',dateFR(row.date_apres)+' à '+row.heure_apres);line(item,'Supplément proposé',(Number(row.montant_centimes)/100).toLocaleString('fr-FR',{style:'currency',currency:'EUR'}));
  line(item,'Conditions proposées (version '+row.version_texte+')',row.texte);
  for(const z of row.decisions||[]){line(item,'Décision',decisionFR(z.decision)+' le '+dateHeureFR(z.date));if(z.motif)line(item,'Motif',z.motif);}
  return item;
 }
 async function load(){if(busy||!valid())return;busy=true;body.append(el('p','Chargement des preuves…'));try{const data=await lireHistorique(cid,true,offset);if(!valid())return;body.replaceChildren(el('p',data.declarations_total+' déclaration(s) · '+data.prolongations_total+' prolongation(s)'));
   for(const row of data.declarations||[])body.append(renderDeclaration(row));for(const row of data.prolongations||[])body.append(renderProlongation(row));
   if(offset>0)body.append(button('Page précédente',()=>{offset=Math.max(0,offset-30);void load();}));if(data.has_more)body.append(button('Voir les entrées précédentes',()=>{offset+=30;void load();}));loaded=true;
  }catch(e){if(valid())body.replaceChildren(el('p','Historique indisponible. Réessayez.'),button('Réessayer',()=>void load()));}finally{busy=false;}}
 detail.addEventListener('toggle',()=>{if(detail.open&&!loaded)void load();});if(wasOpen)detail.open=true;return detail;
}
const clientRequests=new WeakMap(),clientDisplayed=new WeakMap();
async function mount(cid,target,role,force=false){
 if(!current(role)||!target?.isConnected)return;
 const prior=target.querySelector(':scope > .hc-stockage-assurance');const wasOpen=!!prior?.querySelector('details.hc-assurance-history')?.open;
 let ctx=null,hist=null,ticket;
 if(role==='client'){
  const uid=window._dernierAuthUserTraite;
  if(!uid||window._currentClient?.authUserId!==uid)return;
  const req=(clientRequests.get(target)||0)+1;clientRequests.set(target,req);
  const validRead=()=>current(role)&&target.isConnected&&clientRequests.get(target)===req&&window._dernierAuthUserTraite===uid&&window._currentClient?.authUserId===uid;
  try{ctx=await lire(cid);}catch(e){if(validRead()){generation.set(target,(generation.get(target)||0)+1);prior?.remove();clientDisplayed.delete(target);}return;}
  if(!validRead())return;
  const key=JSON.stringify(ctx),shown=clientDisplayed.get(target);
  if(!force&&prior?.isConnected&&shown?.uid===uid&&shown?.cid===cid&&shown?.key===key)return;
  ticket=(generation.get(target)||0)+1;generation.set(target,ticket);clientOwners.set(target,uid);
  if(ctx?.active!==true){prior?.remove();clientDisplayed.delete(target);return;}
  clientDisplayed.set(target,{uid,cid,key});
 }else{
  ticket=(generation.get(target)||0)+1;generation.set(target,ticket);
  if(!still(cid,target,role,ticket))return;
  prior?.remove();
  [ctx,hist]=await Promise.all([lire(cid).catch(()=>null),lireHistorique(cid,false).catch(()=>null)]);
 }
 if(!still(cid,target,role,ticket)||(ctx?.active!==true&&!hist?.active))return;
 const commit=box=>{if(!still(cid,target,role,ticket))return;if(role==='client'&&prior?.isConnected)prior.replaceWith(box);else target.prepend(box);};
 const box=card('Assurance des véhicules confiés en stockage');box.setAttribute('aria-live','polite');
 if(role==='admin'&&hist?.active)box.append(historique(cid,target,ticket,hist,wasOpen));
 if(ctx?.active!==true){commit(box);return;}
 if(ctx.origine==='convoyage_stockage_auto_v161')box.append(el('p','Cette déclaration concerne uniquement les périodes de garde chez HelixCar. Votre demande et votre devis de convoyage ne sont pas bloqués ; la couverture doit être vérifiée avant la prise en charge nécessitant ce stockage.'));
 box.append(el('p',ctx.ok?'Déclaration et justificatifs vérifiés. Ce contrôle ne constitue pas une garantie d’assurance.':'Chaque véhicule ne peut être réceptionné en stockage qu’après vérification de sa déclaration et de son justificatif.'));
 if(ctx.code!=='OK'||!Array.isArray(ctx.vehicules)){box.append(el('p','Les données du dossier doivent être vérifiées avant de poursuivre. Contactez HelixCar.'));commit(box);return;}
 if(ctx.scope_ouverte===false)box.append(el('p','Recette clôturée. Les déclarations et contrôles historiques restent consultables ; aucune nouvelle entrée.'));
 if(role==='client'&&ctx.vehicules.length)box.append(el('p',ctx.texte));
 if(role==='client'&&ctx.vehicules.length>1&&ctx.vehicules.some(v=>v.lot==='retour'))box.append(el('p','Un même justificatif peut être associé aux deux véhicules s’il couvre chacun pendant toute sa période de stockage.'));
 for(const v of ctx.lots_a_preciser||[]){const pending=el('section');pending.className='hc-assurance-vehicule';pending.style.cssText='padding:12px 0;border-top:1px solid #d4dfeb';pending.append(el('strong',[(v.lot==='retour'?'Véhicule de restitution':'Véhicule'),v.modele,v.immatriculation].filter(Boolean).join(' · ')),el('p','Les informations de stockage de ce véhicule restent à préciser. Aucun dépôt ne peut être confirmé pour lui à ce stade.'));box.append(pending);}
 if(!ctx.vehicules.length&&!(ctx.lots_a_preciser||[]).length){box.append(el('p','Les données du dossier doivent être vérifiées avant de poursuivre. Contactez HelixCar.'));commit(box);return;}
 for(const v of ctx.vehicules){
  const block=el('section');block.className='hc-assurance-vehicule';block.style.cssText='padding:12px 0;border-top:1px solid #d4dfeb';block.append(el('strong',[v.lot==='retour'?'Véhicule de restitution':null,(v.modele||'Véhicule'),v.immatriculation].filter(Boolean).join(' · ')),el('p',text[v.etat]||'À vérifier'));
  if(v.debut&&v.fin)block.append(el('p','Période de la déclaration : du '+dateFR(v.debut)+' au '+dateFR(v.fin)));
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
   const send=button('Je confirme cette déclaration',async()=>{const decision=f.querySelector('input:checked')?.value;const p=payload(cid,ctx,v,decision,select.value);if(!p){status.textContent='Choisissez Oui, Non ou Je ne sais pas.';return;}if(!still(cid,target,role,ticket))return;send.disabled=true;try{const r=await sbAuth.rpc('hc_stockage_assurance_declarer_v1',p);if(r.error||!['ENREGISTREE','DEJA_ENREGISTREE'].includes(r.data?.code))throw Error();await mount(cid,target,role,true);}catch(e){status.textContent='Déclaration non enregistrée. Actualisez le dossier puis réessayez.';send.disabled=false;}});
   f.addEventListener('change',()=>{const d=f.querySelector('input:checked')?.value;select.disabled=d!=='oui';send.textContent=d==='oui'?'Je confirme cette déclaration':'Enregistrer ma réponse';if(d==='non'||d==='incertain')status.textContent='Dans ce cas, le stockage ne pourra pas être confirmé.';else status.textContent='';});
   select.disabled=true;if(['valide','a_controler'].includes(v.etat)){const edit=el('details');edit.className='hc-assurance-edit';edit.append(el('summary','Modifier ma déclaration'),f,docLabel,help,send,status);block.append(edit);}else{block.append(f,docLabel,help,send,status);}
  }else if(role==='admin'&&ctx.scope_ouverte!==false&&v.piece_id&&v.decision==='oui'&&v.etat==='a_controler'){
   const proof=button('Consulter le justificatif',async()=>{if(!still(cid,target,role,ticket))return;try{const r=await sbAuth.from('pieces_mission').select('chemin').eq('id',v.piece_id).eq('client_id',cid).single();if(r.error||!r.data?.chemin)throw Error();const signed=await sbAuth.storage.from('pieces-missions').createSignedUrl(r.data.chemin,120);if(signed.error||!signed.data?.signedUrl||!still(cid,target,role,ticket))throw Error();const a=el('a');a.href=signed.data.signedUrl;a.target='_blank';a.rel='noopener noreferrer';a.click();}catch(e){window.alert('Justificatif indisponible.');}});
   const d1=el('input');d1.type='date';const d2=el('input');d2.type='date';for(const [label,input] of [['Début de couverture vérifié',d1],['Fin de couverture vérifiée',d2]]){const l=el('label',label);l.style.cssText='display:block;margin:8px 0';l.append(input);block.append(l);}
   const motif=el('textarea');motif.maxLength=500;motif.rows=3;motif.setAttribute('aria-label','Contrôle / motif de la décision');motif.placeholder='Confirmer le véhicule, les garanties de garde et les dates figurant dans le justificatif';const status=el('p');status.setAttribute('role','status');
   let busy=false;for(const [decision,label] of [['valide','Valider le justificatif'],['a_corriger','Demander une correction']]){const b=button(label,async()=>{if(busy||!still(cid,target,role,ticket))return;if(motif.value.trim().length<3||decision==='valide'&&(!d1.value||!d2.value||d1.value>v.debut||d2.value<v.fin)){status.textContent='Vérifiez les dates de couverture et renseignez le motif.';return;}busy=true;b.disabled=true;try{const r=await sbAuth.rpc('hc_stockage_assurance_controler_v1',{p_declaration:v.declaration_id,p_decision:decision,p_debut:d1.value||null,p_fin:d2.value||null,p_motif:motif.value.trim()});if(r.error||r.data?.code!=='ENREGISTRE')throw Error();await mount(cid,target,role);}catch(e){status.textContent='Contrôle non enregistré. Actualisez le dossier.';busy=false;b.disabled=false;}});block.append(b);}
   block.prepend(proof);block.append(motif,status);
  }
  box.append(block);
 }
 commit(box);
}
async function client(demandes,zone){
 if(!current('client')||!window._dernierAuthUserTraite||window._currentClient?.authUserId!==window._dernierAuthUserTraite)return;
 const rows=(demandes||[]).filter(isStockage),ids=new Set(rows.map(d=>String(d.id)));
 for(const target of zone.querySelectorAll('article[data-demande]')){
  if(!ids.has(String(target.dataset.demande))){
   clientRequests.set(target,(clientRequests.get(target)||0)+1);generation.set(target,(generation.get(target)||0)+1);
   target.querySelector(':scope > .hc-stockage-assurance')?.remove();clientDisplayed.delete(target);clientOwners.delete(target);
  }
 }
 for(const d of rows){const target=Array.from(zone.querySelectorAll('article[data-demande]')).find(el=>el.dataset.demande===d.id);if(target)void mount(d.id,target,'client');}
}
function admin(d,zone){if(d?.id)return mount(d.id,zone,'admin');}
if(typeof module!=='undefined'&&module.exports){module.exports={payload,isStockage,dateFR,dateHeureFR,decisionFR,text};return;}
installStyle();window.HCStockageAssurance={client,admin};
})();