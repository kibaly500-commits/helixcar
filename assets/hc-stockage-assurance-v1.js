/* Candidat recette uniquement. Aucun effet sur les autres dossiers. */
(function(){
'use strict';
const installStyle=()=>{
 if(!document.getElementById('hc-stockage-layout-v230')){const link=document.createElement('link');link.id='hc-stockage-layout-v230';link.rel='stylesheet';link.href='assets/hc-stockage-layout-v230.css?v=231';document.head.append(link);}
 if(!document.getElementById('hc-assurance-lisible-v336')){
  const sheet=document.createElement('style');sheet.id='hc-assurance-lisible-v336';
  sheet.textContent=`
#page-client-dashboard .hc-stockage-assurance[data-hc-assurance-v336]{grid-column:1/-1;width:100%;min-width:0;box-sizing:border-box;display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,310px),1fr));gap:14px;align-items:start;padding:18px!important;margin:16px 0!important;background:#f6f9fd!important;border:1px solid #d5e0eb!important;border-radius:12px!important;color:#172c44!important;}
#page-client-dashboard [data-hc-assurance-v336]>:not(.hc-assurance-vehicule){grid-column:1/-1;margin:0;}
#page-client-dashboard [data-hc-assurance-v336]>strong{font-size:1.04rem;line-height:1.35;color:#19395c;}
#page-client-dashboard [data-hc-assurance-v336]>p,#page-client-dashboard [data-hc-assurance-v336] .hc-assurance-texte-v336 p{line-height:1.55;font-size:.92rem;}
#page-client-dashboard [data-hc-assurance-v336] .hc-assurance-texte-v336{background:#eaf1fa;border:1px solid #dce5ef;border-radius:9px;padding:12px 14px;line-height:1.55;}
#page-client-dashboard [data-hc-assurance-v336] :is(details,summary){min-width:0;white-space:normal;overflow-wrap:anywhere;}
#page-client-dashboard [data-hc-assurance-v336] summary{font-weight:600;cursor:pointer;color:#285b97;padding:5px 0;line-height:1.45;}
#page-client-dashboard [data-hc-assurance-v336] .hc-assurance-vehicule{display:grid;gap:12px;min-width:0;box-sizing:border-box;padding:16px!important;margin:0!important;border:1px solid #dce5ef!important;border-radius:10px;background:#fff;align-content:start;}
#page-client-dashboard [data-hc-assurance-v336] .hc-assurance-vehicule>*{margin:0;min-width:0;}
#page-client-dashboard [data-hc-assurance-v336] .hc-assurance-entete-v336{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:start;gap:8px;line-height:1.4;}
#page-client-dashboard [data-hc-assurance-v336] .hc-assurance-statut-v336{border-radius:7px;background:#e8f0fa;color:#234b85;font-size:.79rem;line-height:1.35;font-weight:650;padding:5px 8px;display:inline-block;}
#page-client-dashboard [data-hc-assurance-v336] [data-etat-assurance="valide"]{background:#e7f4ec;color:#22603c;}
#page-client-dashboard [data-hc-assurance-v336] :is([data-etat-assurance="non_confirme"],[data-etat-assurance="a_corriger"]){background:#fceced;color:#9a343d;}
#page-client-dashboard [data-hc-assurance-v336] .hc-assurance-periode-v336{background:#f2f6fb;border:1px solid #e0e8f2;padding:10px 12px;border-radius:8px;line-height:1.5;}
#page-client-dashboard [data-hc-assurance-v336] fieldset{border:0;padding:0;min-width:0;margin:0;}
#page-client-dashboard [data-hc-assurance-v336] fieldset legend{font-weight:650;margin-bottom:8px;line-height:1.4;}
#page-client-dashboard [data-hc-assurance-v336] fieldset label{display:flex!important;gap:9px;align-items:start;padding:9px 10px;margin:6px 0!important;border:1px solid #e1e8f0;border-radius:7px;line-height:1.4;}
#page-client-dashboard [data-hc-assurance-v336] fieldset input{flex:0 0 auto;margin:3px 0 0;}
#page-client-dashboard [data-hc-assurance-v336] .hc-assurance-doc-v336{display:grid;gap:6px;line-height:1.5;font-weight:600;}
#page-client-dashboard [data-hc-assurance-v336] button{min-height:44px;max-width:100%;white-space:normal;justify-self:start;}
#page-client-dashboard [data-hc-assurance-v336] .hc-assurance-help-v336{color:#4f6277;font-size:.84rem;line-height:1.45;}
#page-client-dashboard [data-hc-assurance-v336] .hc-assurance-detail-v336{border-top:1px solid #dce5ef;padding-top:5px;}
.hc-mode-sombre #page-client-dashboard .hc-stockage-assurance[data-hc-assurance-v336]{background:#203149!important;border-color:#3b536d!important;color:#e5edf7!important;}
.hc-mode-sombre #page-client-dashboard [data-hc-assurance-v336]>strong,.hc-mode-sombre #page-client-dashboard [data-hc-assurance-v336] summary{color:#b4d7ff!important;}
.hc-mode-sombre #page-client-dashboard [data-hc-assurance-v336] :is(.hc-assurance-vehicule,.hc-assurance-periode-v336,.hc-assurance-texte-v336){background:#17273a!important;border-color:#3b536d!important;color:#e5edf7!important;}
.hc-mode-sombre #page-client-dashboard [data-hc-assurance-v336] .hc-assurance-help-v336{color:#bfcedf;}
.hc-mode-sombre #page-client-dashboard [data-hc-assurance-v336] fieldset label{border-color:#3b536d;}
@media(max-width:600px){#page-client-dashboard .hc-stockage-assurance[data-hc-assurance-v336]{grid-template-columns:minmax(0,1fr);padding:14px!important;gap:12px;}#page-client-dashboard [data-hc-assurance-v336] button{width:100%;}}

#modal-fiche-demande .hc-stockage-assurance[data-hc-assurance-admin-v338]{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,290px),1fr));gap:14px;padding:16px!important;margin:16px 0!important;min-width:0;background:#f6f9fd!important;border:1px solid #d5e0eb!important;color:#172c44!important;}
#modal-fiche-demande [data-hc-assurance-admin-v338]>:not(.hc-assurance-vehicule){grid-column:1/-1;margin:0;}
#modal-fiche-demande [data-hc-assurance-admin-v338]>strong{font-size:1.04rem;color:#19395c;}
#modal-fiche-demande [data-hc-assurance-admin-v338] p{line-height:1.5;}
#modal-fiche-demande [data-hc-assurance-admin-v338] .hc-assurance-vehicule{display:grid;gap:12px;min-width:0;padding:14px!important;margin:0!important;background:white;border:1px solid #dce5ef!important;border-radius:10px;}
#modal-fiche-demande [data-hc-assurance-admin-v338] .hc-assurance-vehicule>*{margin:0;min-width:0;}
#modal-fiche-demande [data-hc-assurance-admin-v338] .hc-assurance-entete-v336{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:start;gap:8px;line-height:1.4;}
#modal-fiche-demande [data-hc-assurance-admin-v338] .hc-assurance-statut-v336{display:inline-block;background:#e8f0fa;color:#234b85;font-size:.79rem;line-height:1.35;font-weight:650;padding:5px 8px;border-radius:7px;}
#modal-fiche-demande [data-hc-assurance-admin-v338] [data-etat-assurance="valide"]{background:#e7f4ec;color:#22603c;}
#modal-fiche-demande [data-hc-assurance-admin-v338] :is([data-etat-assurance="non_confirme"],[data-etat-assurance="a_corriger"]){background:#fceced;color:#9a343d;}
#modal-fiche-demande [data-hc-assurance-admin-v338] .hc-assurance-periode-v336{padding:10px 12px;border:1px solid #dce5ef;border-radius:8px;background:#f2f6fb;line-height:1.5;}
#modal-fiche-demande [data-hc-assurance-admin-v338] .hc-assurance-controle-dates-v338{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,148px),1fr));gap:10px;}
#modal-fiche-demande [data-hc-assurance-admin-v338] :is(.hc-assurance-controle-dates-v338 label,.hc-assurance-motif-v338){display:grid;gap:6px;min-width:0;font-weight:600;line-height:1.4;}
#modal-fiche-demande [data-hc-assurance-admin-v338] :is(input[type=date],textarea){min-width:0;width:100%;max-width:100%;box-sizing:border-box;min-height:44px;padding:9px 10px;border:1px solid #d5e0eb;border-radius:7px;background:white;color:#172c44;}
#modal-fiche-demande [data-hc-assurance-admin-v338] .hc-assurance-actions-v338{display:flex;flex-wrap:wrap;gap:8px;}
#modal-fiche-demande [data-hc-assurance-admin-v338] button{min-height:44px;max-width:100%;white-space:normal;justify-self:start;}
#modal-fiche-demande [data-hc-assurance-admin-v338] .btn.btn-primary{background:#23548f!important;background-image:none!important;border-color:#23548f!important;color:white!important;box-shadow:none!important;}
#modal-fiche-demande [data-hc-assurance-admin-v338] .btn.btn-outline{background:#fff!important;background-image:none!important;border:1px solid #285b97!important;color:#285b97!important;box-shadow:none!important;}
#modal-fiche-demande [data-hc-assurance-admin-v338] summary{color:#285b97!important;cursor:pointer;font-weight:600;line-height:1.45;padding:5px 0;}
#modal-fiche-demande [data-hc-assurance-admin-v338] .hc-assurance-detail-v336{border-top:1px solid #dce5ef;padding-top:5px;}
.hc-mode-sombre #modal-fiche-demande .hc-stockage-assurance[data-hc-assurance-admin-v338]{background:#203149!important;border-color:#3b536d!important;color:#e5edf7!important;}
.hc-mode-sombre #modal-fiche-demande [data-hc-assurance-admin-v338] :is(.hc-assurance-vehicule,.hc-assurance-periode-v336,input[type=date],textarea){background:#17273a!important;border-color:#3b536d!important;color:#e5edf7!important;}
.hc-mode-sombre #modal-fiche-demande [data-hc-assurance-admin-v338]>strong,.hc-mode-sombre #modal-fiche-demande [data-hc-assurance-admin-v338] summary{color:#b4d7ff!important;}
.hc-mode-sombre #modal-fiche-demande [data-hc-assurance-admin-v338] .btn.btn-outline{background:#203149!important;color:#b4d7ff!important;border-color:#6286aa!important;}
`;document.head.append(sheet);
 }
};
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
 const commit=box=>{if(!still(cid,target,role,ticket))return;if(role==='client'){prior?.remove();const details=target.querySelector('.hc-demande-details');if(details)details.after(box);else target.append(box);}else target.prepend(box);};
 const box=card('Assurance du stockage');box.setAttribute('aria-live','polite');if(role==='client')box.dataset.hcAssuranceV336='';else box.dataset.hcAssuranceAdminV338='';
 if(role==='admin'&&hist?.active)box.append(historique(cid,target,ticket,hist,wasOpen));
 if(ctx?.active!==true){commit(box);return;}
 if(ctx.origine==='convoyage_stockage_auto_v161')box.append(el('p','Cette déclaration concerne uniquement les périodes de garde chez HelixCar. Votre demande et votre devis de convoyage ne sont pas bloqués ; la couverture doit être vérifiée avant la prise en charge nécessitant ce stockage.'));
 box.append(el('p',ctx.ok?'Tous les justificatifs demandés ont été vérifiés. Ce contrôle ne constitue pas une garantie d’assurance.':role==='client'?'Pour chaque véhicule, confirmez que votre assurance couvre le stockage, puis transmettez le justificatif. HelixCar le vérifiera avant le dépôt.':'Contrôlez chaque justificatif : identité du véhicule, garanties et dates de couverture avant de confirmer la prise en charge.'));
 if(ctx.code!=='OK'||!Array.isArray(ctx.vehicules)){box.append(el('p','Les données du dossier doivent être vérifiées avant de poursuivre. Contactez HelixCar.'));commit(box);return;}
 if(ctx.scope_ouverte===false){const p=el('p',role==='client'?'Recette clôturée · Consultation uniquement':'Recette clôturée. Les déclarations et contrôles historiques restent consultables ; aucune nouvelle entrée.');if(role==='client')p.className='hc-assurance-help-v336';box.append(p);}
 if(role==='client'&&ctx.vehicules.length&&ctx.texte){
  const needsText=ctx.scope_ouverte!==false&&ctx.vehicules.some(v=>!['valide','a_controler'].includes(v.etat));
  const terms=el(needsText?'section':'details');terms.className='hc-assurance-texte-v336';
  terms.append(el(needsText?'strong':'summary',needsText?'Déclaration à lire avant de répondre':'Voir le texte de la déclaration'),el('p',ctx.texte));box.append(terms);
 }
 if(role==='client'&&ctx.vehicules.length>1&&ctx.vehicules.some(v=>v.lot==='retour'))box.append(el('p','Un même justificatif peut être associé aux deux véhicules s’il couvre chacun pendant toute sa période de stockage.'));
 for(const v of ctx.lots_a_preciser||[]){const pending=el('section');pending.className='hc-assurance-vehicule';pending.style.cssText='padding:12px 0;border-top:1px solid #d4dfeb';pending.append(el('strong',[(v.lot==='retour'?'Véhicule de restitution':'Véhicule'),v.modele,v.immatriculation].filter(Boolean).join(' · ')),el('p','Les informations de stockage de ce véhicule restent à préciser. Aucun dépôt ne peut être confirmé pour lui à ce stade.'));box.append(pending);}
 if(!ctx.vehicules.length&&!(ctx.lots_a_preciser||[]).length){box.append(el('p','Les données du dossier doivent être vérifiées avant de poursuivre. Contactez HelixCar.'));commit(box);return;}
 for(const v of ctx.vehicules){
  const block=el('section');block.className='hc-assurance-vehicule';block.style.cssText='padding:12px 0;border-top:1px solid #d4dfeb';
  const carTitle=el('strong',[v.lot==='retour'?'Véhicule de restitution':null,(v.modele||'Véhicule'),v.immatriculation].filter(Boolean).join(' · '));
  const header=el('header');header.className='hc-assurance-entete-v336';const badge=el('span',({valide:'Assurance validée',a_controler:role==='admin'?'Justificatif à contrôler':'En cours de vérification',a_declarer:'Déclaration à compléter',justificatif_manquant:'Justificatif à transmettre',a_corriger:'Justificatif à corriger',non_confirme:'Stockage non confirmé'})[v.etat]||'À vérifier');badge.className='hc-assurance-statut-v336';badge.dataset.etatAssurance=v.etat||'inconnu';header.append(carTitle,badge);block.append(header);
  const controlled=v.etat==='valide'&&v.couverture_debut&&v.couverture_fin;
  const start=controlled?v.couverture_debut:v.debut,end=controlled?v.couverture_fin:v.fin;
  if(start&&end){const period=el('p');period.className='hc-assurance-periode-v336';period.append(el('strong',controlled?'Couverture vérifiée':'Période à couvrir'),el('br'),document.createTextNode('Du '+dateFR(start)+' au '+dateFR(end)));block.append(period);}
  if(ctx.origine==='convoyage_stockage_auto_v161'&&v.horaires_precises===false)block.append(el('small','Les horaires de réception et de départ seront confirmés dans le planning.'));
  const controlDetail=(v.etat==='valide'||ctx.scope_ouverte===false)?el('details'):null;
  if(controlDetail){controlDetail.className='hc-assurance-detail-v336';controlDetail.append(el('summary','Détail du contrôle'));}
  const detailTarget=controlDetail||block;
  if(v.cree_le){const date=new Date(v.cree_le);if(!isNaN(date))detailTarget.append(el('small','Déclaration enregistrée le '+date.toLocaleString('fr-FR',{timeZone:'Europe/Paris'})));}
  if(v.motif)detailTarget.append(el('p',v.motif));
  if(controlDetail&&controlDetail.children.length>1)block.append(controlDetail);
  if(v.piece_id&&(role==='client'||role==='admin'&&(ctx.scope_ouverte===false||v.etat!=='a_controler'))){
   const b=button('Consulter le justificatif',async()=>{if(!still(cid,target,role,ticket)||b.disabled)return;b.disabled=true;try{const r=await sbAuth.from('pieces_mission').select('chemin').eq('id',v.piece_id).eq('client_id',cid).single();if(r.error||!r.data?.chemin||!still(cid,target,role,ticket))throw Error();const signed=await sbAuth.storage.from('pieces-missions').createSignedUrl(r.data.chemin,120);if(signed.error||!signed.data?.signedUrl||!still(cid,target,role,ticket))throw Error();const a=el('a');a.href=signed.data.signedUrl;a.target='_blank';a.rel='noopener noreferrer';a.click();}catch(e){if(still(cid,target,role,ticket))window.alert('Justificatif indisponible.');}finally{b.disabled=false;}});b.className='btn btn-sm btn-outline';block.append(b);
  }
  if(role==='client'&&ctx.scope_ouverte!==false){
   const f=el('fieldset');const legend=el('legend','1. Confirmez la couverture de ce véhicule');f.append(legend);
   const name='hc-assurance-'+v.vehicule;
   for(const [key,label] of [['oui','Oui, je certifie avoir vérifié cette couverture'],['non','Non'],['incertain','Je ne sais pas']]){const l=el('label');l.style.cssText='display:block;margin:10px 0';const input=el('input');input.type='radio';input.name=name;input.value=key;l.append(input,document.createTextNode(' '+label));f.append(l)}
   const docLabel=el('label','2. Associez votre justificatif d’assurance');docLabel.className='hc-assurance-doc-v336';const select=el('select');select.style.cssText='display:block;width:100%;margin:8px 0';const none=el('option','Aucun justificatif associé');none.value='';select.append(none);
   for(const doc of ctx.documents||[]){const o=el('option',doc.libelle||'Document du dossier');o.value=doc.id;select.append(o)}if(v.piece_id&&Array.from(select.options).some(o=>o.value===v.piece_id))select.value=v.piece_id;
   docLabel.append(select);const help=el('p','Si le justificatif n’est pas encore déposé, utilisez « Ajouter un document », puis sélectionnez-le ici. Le justificatif reste privé.');help.className='hc-assurance-help-v336';
   const status=el('p');status.setAttribute('role','status');
   const send=button('Je confirme cette déclaration',async()=>{const decision=f.querySelector('input:checked')?.value;const p=payload(cid,ctx,v,decision,select.value);if(!p){status.textContent='Choisissez Oui, Non ou Je ne sais pas.';return;}if(!still(cid,target,role,ticket))return;send.disabled=true;try{const r=await sbAuth.rpc('hc_stockage_assurance_declarer_v1',p);if(r.error||!['ENREGISTREE','DEJA_ENREGISTREE'].includes(r.data?.code))throw Error();await mount(cid,target,role,true);}catch(e){status.textContent='Déclaration non enregistrée. Actualisez le dossier puis réessayez.';send.disabled=false;}});
   f.addEventListener('change',()=>{const d=f.querySelector('input:checked')?.value;select.disabled=d!=='oui';send.textContent=d==='oui'?'Je confirme cette déclaration':'Enregistrer ma réponse';if(d==='non'||d==='incertain')status.textContent='Dans ce cas, le stockage ne pourra pas être confirmé.';else status.textContent='';});
   select.disabled=true;if(['valide','a_controler'].includes(v.etat)){const edit=el('details');edit.className='hc-assurance-edit';edit.append(el('summary','Modifier ma déclaration'));if(ctx.texte){const terms=el('section');terms.className='hc-assurance-texte-v336';terms.append(el('strong','Déclaration à lire'),el('p',ctx.texte));edit.append(terms);}edit.append(f,docLabel,help,send,status);block.append(edit);}else{block.append(f,docLabel,help,send,status);}
  }else if(role==='admin'&&ctx.scope_ouverte!==false&&v.piece_id&&v.decision==='oui'&&v.etat==='a_controler'){
   const proof=button('Consulter le justificatif',async()=>{if(!still(cid,target,role,ticket))return;try{const r=await sbAuth.from('pieces_mission').select('chemin').eq('id',v.piece_id).eq('client_id',cid).single();if(r.error||!r.data?.chemin)throw Error();const signed=await sbAuth.storage.from('pieces-missions').createSignedUrl(r.data.chemin,120);if(signed.error||!signed.data?.signedUrl||!still(cid,target,role,ticket))throw Error();const a=el('a');a.href=signed.data.signedUrl;a.target='_blank';a.rel='noopener noreferrer';a.click();}catch(e){window.alert('Justificatif indisponible.');}});
   proof.className='btn btn-sm btn-outline';block.append(proof);
   const fields=el('div');fields.className='hc-assurance-controle-dates-v338';
   const d1=el('input');d1.type='date';const d2=el('input');d2.type='date';for(const [label,input] of [['Début de couverture vérifié',d1],['Fin de couverture vérifiée',d2]]){const l=el('label',label);l.append(input);fields.append(l);}block.append(fields);
   const motif=el('textarea');motif.maxLength=500;motif.rows=3;motif.setAttribute('aria-label','Observation facultative · motif requis pour une correction');motif.placeholder='Ajoutez une observation si nécessaire, ou expliquez la correction demandée.';const status=el('p');status.setAttribute('role','status');const motifLabel=el('label','Observation facultative · motif requis pour une correction');motifLabel.className='hc-assurance-motif-v338';motifLabel.append(motif);block.append(motifLabel);const actions=el('div');actions.className='hc-assurance-actions-v338';
   let busy=false;for(const [decision,label] of [['valide','Valider le justificatif'],['a_corriger','Demander une correction']]){const b=button(label,async()=>{if(busy||!still(cid,target,role,ticket))return;if(decision==='a_corriger'&&motif.value.trim().length<3){status.textContent='Indiquez le motif de correction (3 caractères minimum).';return;}if(decision==='valide'&&(!d1.value||!d2.value||d1.value>v.debut||d2.value<v.fin||d2.value<d1.value)){status.textContent='Vérifiez les dates de couverture.';return;}if(motif.value.trim().length>0&&motif.value.trim().length<3){status.textContent='Précisez votre observation (3 caractères minimum) ou laissez-la vide pour valider.';return;}busy=true;b.disabled=true;try{const r=await sbAuth.rpc('hc_stockage_assurance_controler_v1',{p_declaration:v.declaration_id,p_decision:decision,p_debut:d1.value||null,p_fin:d2.value||null,p_motif:motif.value.trim()});if(r.error||r.data?.code!=='ENREGISTRE')throw Error();await mount(cid,target,role);}catch(e){status.textContent='Contrôle non enregistré. Actualisez le dossier.';busy=false;b.disabled=false;}});if(decision==='a_corriger')b.className='btn btn-sm btn-outline';actions.append(b);}
   block.append(actions,status);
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