/* Prolongation de stockage direct — candidat recette, aucun paiement ni envoi. */
(function(root){
'use strict';
const textDate=d=>typeof d==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(d)?d.split('-').reverse().join('/'):String(d||'');
const money=c=>new Intl.NumberFormat('fr-FR',{style:'currency',currency:'EUR'}).format(Number(c||0)/100);
const LABEL={proposee:'En attente de votre décision',acceptee:'Acceptée · couverture et nouvelle date à confirmer',refusee:'Refusée',retiree:'Retirée',planifiee:'Nouvelle date confirmée'};
function cents(raw){if(typeof raw!=='string'||!/^\d{1,6}(?:[.,]\d{1,2})?$/.test(raw.trim()))return null;const p=raw.trim().replace(',','.').split('.');const n=Number(p[0])*100+Number((p[1]||'').padEnd(2,'0'));return Number.isSafeInteger(n)&&n<=10000000?n:null;}
function valid(d,h,c){return /^\d{4}-\d{2}-\d{2}$/.test(d||'')&&/^([01]\d|2[0-3]):[0-5]\d$/.test(h||'')&&Number.isInteger(c)&&c>=0&&c<=10000000;}
const REQUEST_LABEL={en_attente:'Demande transmise · en attente de HelixCar',refusee_admin:'Demande refusée par HelixCar',proposee:'Proposition disponible',acceptee:'Proposition acceptée · à confirmer',refusee:'Proposition refusée',retiree:'Proposition retirée',planifiee:'Nouvelle date confirmée'};
function requestValid(d,h,base){return /^\d{4}-\d{2}-\d{2}$/.test(d||'')&&/^([01]\d|2[0-3]):[0-5]\d$/.test(h||'')&&typeof base==='string'&&d>base;}
if(typeof module==='object'&&module.exports){module.exports={cents,valid,requestValid,textDate,money,LABEL,REQUEST_LABEL};return;}
let epoch=0,rappels=new Set(),inboxGeneration=0,ouvrirDossierDevis=null,mailFocus=null,quoteFocus=null;
function mailTarget(ref,demandes,devis){
 if(!/^DEV-\d{4}-\d{4,8}$/.test(ref||'')||!Array.isArray(demandes)||!Array.isArray(devis))return null;
 const matches=devis.filter(d=>d.reference===ref);
 if(matches.length!==1||!matches[0].client_id)return null;
 const rows=demandes.filter(d=>d.id===matches[0].client_id&&d.type_service==='stockage');
 return rows.length===1?String(rows[0].id):null;
}
function initialRendezvous(d,quote){
 if(d?.type_service!=='stockage'||!quote||quote.client_id!==d.id||quote.statut!=='accepte'||quote.paiement_statut!=='paye')return [];
 const n=Number(d.stockage_nb_vehicules),rows=[];
 if(!Number.isInteger(n)||n<1||n>100)return [];
 const label=n===1?'de votre véhicule':'de vos '+n+' véhicules';
 const add=(name,date,heure)=>{
  if(typeof date!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(date))return false;
  const dt=new Date(date+'T00:00:00Z');if(!Number.isFinite(dt.valueOf())||dt.toISOString().slice(0,10)!==date)return false;
  if(typeof heure!=='string'||!/^([01]\d|2[0-3]):[0-5]\d(?::[0-5]\d)?$/.test(heure))return false;
  rows.push([name+' '+label,textDate(date)+' à '+heure.slice(0,5)]);return true;
 };
 if(d.stockage_acheminement==='depot_client'&&!add('Dépôt',d.stockage_date_debut,d.stockage_heure_entree))return [];
 if(d.stockage_sortie==='recuperation_client'&&!add('Récupération',d.stockage_date_fin,d.stockage_heure_sortie))return [];
 if(rows.length===2&&d.stockage_date_debut+'T'+d.stockage_heure_entree.slice(0,5)>=d.stockage_date_fin+'T'+d.stockage_heure_sortie.slice(0,5))return [];
 return rows;
}
function initialRendezvousPanel(card,d,quote){
 const already=card.querySelector('[data-hc-stockage-rdv-initial]');
 const point=card.querySelector('[data-point-remise]');
 const rows=point?initialRendezvous(d,quote):[];
 if(!rows.length){already?.remove();return null;}
 const section=already||E('section');section.dataset.hcStockageRdvInitial='';section.style.cssText='margin-top:12px;padding:14px;border:1px solid #d5e0eb;border-radius:10px';
 const title=E('h4','Créneaux prévus à la réservation');const content=rows.map(([label,value])=>{const row=E('p');row.append(E('strong',label),E('br'),document.createTextNode(value));return row;});
 section.replaceChildren(title,...content,E('p','Attendez la validation de votre dossier et de votre assurance avant de vous déplacer. Les éventuelles modifications figurent dans votre suivi.'));
 if(!already)point.after(section);return section;
}
function E(t,s){const e=document.createElement(t);if(s)e.textContent=s;return e;}
function btn(label,fn,secondary=false){const b=E('button',label);b.type='button';b.className='btn btn-sm '+(secondary?'btn-outline':'btn-primary');b.addEventListener('click',fn);return b;}
function field(label,type){const l=E('label',label+' '),i=E('input');i.type=type;i.required=true;i.style.cssText='display:block;width:100%;margin:4px 0 10px';l.append(i);return [l,i];}
async function rpc(name,args){let r=await sbAuth.rpc('hc_stockage_prolongation_'+name+'_v1',args);if(r.error)throw new Error('Prolongation momentanément indisponible.');return r.data;}
async function rpc2(name,args){let r=await sbAuth.rpc('hc_stockage_prolongation_'+name+'_v2',args);if(r.error)throw new Error('Demande de prolongation momentanément indisponible.');return r.data;}
async function envoyerConfirmationRecette(id){let r=await sbAuth.functions.invoke('helixcar-mail-prolongation-qa-v210',{body:{prolongation_id:id}});if(r.error||!r.data?.ok)throw Error('Envoi à vérifier.');return r.data;}
async function etatConfirmationRecette(id){let r=await sbAuth.rpc('hc_stockage_prolongation_mail_status_v210',{p_id:id});if(r.error)throw Error('Indisponible');return r.data;}
async function retraitRpc(name,args){let r=await sbAuth.rpc('hc_stockage_retrait_anticipe_'+name+'_v212',args);if(r.error)throw Error('Demande de restitution momentanément indisponible.');return r.data;}
async function statutSupplement(id){let r=await sbAuth.rpc('hc_stockage_prolongation_payment_status_v213',{p_id:id});if(r.error||r.data?.code!=='OK')throw Error('Statut de paiement indisponible.');return r.data;}
async function lireAvenant(id){let r=await sbAuth.rpc('hc_stockage_avenant_lire_v215',{p_id:id});if(r.error||r.data?.code!=='OK')throw Error('Devis complémentaire indisponible.');return r.data;}
async function accepterAvenant(id,q){let r=await sbAuth.rpc('hc_stockage_avenant_accepter_v215',{p_id:id,p_hash:q.empreinte,p_version:q.version});if(r.error)throw Error('Accord non enregistré.');return r.data;}
async function mailAvenant(id,event){let r=await sbAuth.functions.invoke('helixcar-stockage-avenant-mail-v216',{body:{prolongation_id:id,event}});if(r.error||!r.data?.ok)throw Error('Courriel à vérifier.');return r.data;}
async function proposerAvenant(fn){let r=await fn();if(r?.code==='PROPOSEE'&&r.id){try{await mailAvenant(r.id,'quote_available');}catch(_){}}return r;}
async function pdfAvenant(id){let r=await sbAuth.functions.invoke('helixcar-stockage-avenant-mail-v216',{body:{prolongation_id:id,event:'download'}});if(r.error||!r.data?.ok||typeof r.data.pdf!=='string'||!/^DEV-[0-9]+-[0-9]+-C[0-9]+-SPECIMEN\.pdf$/.test(r.data.filename||''))throw Error('PDF momentanément indisponible.');let bytes=Uint8Array.from(atob(r.data.pdf),c=>c.charCodeAt(0)),url=URL.createObjectURL(new Blob([bytes],{type:'application/pdf'}));let a=E('a');a.href=url;a.download=r.data.filename;a.click();setTimeout(()=>URL.revokeObjectURL(url),2000);}

async function agirSupplement(id,action){let r=await sbAuth.functions.invoke('helixcar-stripe-prolongation-qa-v213',{body:{prolongation_id:id,action}});if(r.error||!r.data?.ok)throw Error('Paiement non confirmé. Votre réservation reste inchangée.');if(['PAYE','DEJA_PAYE'].includes(r.data.code)){try{await mailAvenant(id,'payment_received');}catch(_){}}return r.data;}

async function envoyerRetraitRecette(id){let r=await sbAuth.functions.invoke('helixcar-mail-retrait-anticipe-qa-v212',{body:{retrait_id:id}});if(r.error||!r.data?.ok)throw Error('Envoi à vérifier.');return r.data;}
async function etatRetraitMail(id){let r=await sbAuth.rpc('hc_stockage_retrait_anticipe_mail_status_v212',{p_id:id});if(r.error)throw Error('Indisponible');return r.data;}

function retraitPanel(section,data,admin,run,early){
 if(!early||early.code==='HORS_SCOPE'||!Array.isArray(early.historique))return;
 const rows=early.historique,waiting=rows.find(p=>p.decision==='en_attente');
 if(!rows.length&&(!early.scope_ouvert||admin||early.code!=='OK'))return;
 const box=E('details');box.style.cssText='margin-top:14px;padding:12px;border:1px solid #d5e0eb;border-radius:10px';
 box.append(E('summary',waiting?'Restitution anticipée · demande en attente':'Restitution anticipée'));
 if(rows.length)box.open=true;
 for(const p of rows){
   const f=E('div');f.style.cssText='margin:10px 0;padding-top:8px;border-top:1px solid #d5e0eb';
   f.append(E('strong',({en_attente:'Demande transmise · en attente de HelixCar',confirmee:'Restitution anticipée confirmée',refusee:'Demande refusée par HelixCar'})[p.decision]||p.decision),
    E('p','Rendez-vous précédent : '+textDate(p.date_avant)+' à '+p.heure_avant+'.'),
    E('p','Date souhaitée : '+textDate(p.date_souhaitee)+' à '+p.heure_souhaitee+'.'));
   if(p.motif)f.append(E('p','Motif : '+p.motif));
   if(['confirmee','refusee'].includes(p.decision)){
     f.append(E('p',p.decision==='confirmee'?'Le planning est actualisé. Aucun débit ni remboursement automatique.':'Votre rendez-vous précédent reste valable. Aucun mouvement financier.'));
     if(admin){
       const note=E('p','Vérification du courriel…');note.setAttribute('role','status');f.append(note);
       const update=async()=>{try{const e=await etatRetraitMail(p.id);if(!f.isConnected)return;note.textContent=({pending:'Courriel de restitution en attente.',claimed:'Envoi en cours de vérification.',accepted:'Courriel de restitution accepté par le prestataire d’envoi.',failed:'Envoi non confirmé : vérifier avant de renvoyer.',ambiguous:'Résultat incertain : vérifier avant toute nouvelle tentative.'})[e]||'État du courriel indisponible.';if(e==='pending'&&early.scope_ouvert&&!f.querySelector('[data-hc-retrait-mail-reprise]')){
         const send=btn('Envoyer le courriel de restitution (recette)',async()=>{send.disabled=true;try{await envoyerRetraitRecette(p.id);}catch(_){}finally{send.remove();await update();void adminInbox();}});send.dataset.hcRetraitMailReprise='';f.append(send);}}catch(_){if(f.isConnected)note.textContent='État du courriel indisponible.';}};
       void update();
     }
   }
   if(admin&&early.scope_ouvert&&early.code==='OK'&&p.decision==='en_attente'){
    const check=E('input');check.type='checkbox';const label=E('label',' J’ai vérifié la disponibilité du créneau.');label.prepend(check);
    const status=E('p');status.setAttribute('role','status');
    const ok=btn('Confirmer la restitution anticipée',()=>run(ok,async()=>{const r=await retraitRpc('decider',{p_id:p.id,p_decision:'confirmee',p_disponibilite:check.checked,p_motif:'Créneau de restitution vérifié par HelixCar.'});if(r?.code==='RETRAIT_CONFIRME'){try{await envoyerRetraitRecette(p.id);}catch(_){}}return r;}));
    ok.disabled=true;check.onchange=()=>ok.disabled=!check.checked;
    const lab=E('label','Motif du refus '),reason=E('textarea');reason.maxLength=300;reason.placeholder='Indisponibilité, etc.';lab.append(reason);
    const no=btn('Refuser la restitution anticipée',()=>{if(reason.value.trim().length<3){status.textContent='Indiquez le motif.';return;}run(no,async()=>{const r=await retraitRpc('decider',{p_id:p.id,p_decision:'refusee',p_disponibilite:false,p_motif:reason.value});if(r?.code==='DEMANDE_REFUSEE'){try{await envoyerRetraitRecette(p.id);}catch(_){}}return r;});},true);
    f.append(label,E('br'),ok,E('p','Si le créneau est impossible, le rendez-vous précédemment confirmé reste valable.'),lab,no,status);
   }
   box.append(f);
 }
 if(!admin&&early.scope_ouvert&&early.code==='OK'&&!waiting){
   const form=E('div');form.append(E('p','Vous souhaitez récupérer votre véhicule plus tôt ? Choisissez un créneau. Le rendez-vous déjà confirmé reste valable tant que HelixCar ne l’a pas modifié.'));
   const [dl,d]=field('Date de récupération souhaitée','date'),[hl,h]=field('Heure de récupération souhaitée','time');
   d.max=early.date_fin;h.value=early.heure_fin;
   const status=E('p');status.setAttribute('role','status');
   const b=btn('Demander une restitution anticipée',()=>{if(!valid(d.value,h.value,0)||d.value+'T'+h.value>=early.date_fin+'T'+early.heure_fin){status.textContent='Choisissez un créneau antérieur au rendez-vous prévu.';return;}run(b,()=>retraitRpc('demander',{p_client_id:data.client_id,p_date:d.value,p_heure:h.value,p_empreinte:early.empreinte}));});
   form.append(dl,hl,b,status);box.append(form);
 }
 section.append(box);
}


function notice(code){return ({DEMANDE_ENREGISTREE:'Votre demande a été transmise à HelixCar. Votre réservation initiale reste valable.',DEJA_DEMANDEE:'Cette demande a déjà été transmise.',DEMANDE_EN_COURS:'Une demande est déjà en cours.',DEMANDE_INVALIDE:'Choisissez une date postérieure à la réservation initiale.',DEMANDE_REFUSEE:'Demande refusée. La réservation initiale reste valable.',DEJA_REFUSEE:'Demande déjà refusée.',DEJA_PROPOSEE:'Une proposition existe déjà.',MOTIF_REQUIS:'Indiquez le motif du refus.',DEMANDE_CLOSE:'Cette demande a déjà été traitée.',PROPOSEE:'Proposition enregistrée.',DECISION_ENREGISTREE:'Décision enregistrée. Aucune somme prélevée.',PLANIFIEE:'Nouvelle date de restitution confirmée en recette.',PAIEMENT_SUPPLEMENT_REQUIS:'Le supplément doit être réglé avant la confirmation.',DEVIS_COMPLEMENTAIRE_REQUIS:'Acceptez le devis complémentaire avant de régler.',DEVIS_COMPLEMENTAIRE_A_RECONTROLER:'Le devis a changé. Actualisez et consultez la version actuelle.',DEVIS_COMPLEMENTAIRE_EXPIRE:'Le devis complémentaire a expiré.',RETRAIT_CONFIRME:'Restitution anticipée confirmée. Aucun mouvement financier.',SUPPLEMENT_DEJA_REGLE_A_TRAITER:'Une prolongation déjà réglée reste en attente de confirmation. Vérifiez le dossier financier avant de modifier le rendez-vous.',DATE_INVALIDE:'Choisissez un créneau antérieur, valide et à venir.',DEJA_TRAITEE:'Demande déjà traitée.',DEJA_PLANIFIEE:'Nouvelle date déjà confirmée.',DISPONIBILITE_A_CONFIRMER:'Vérifiez la disponibilité du créneau.',COUVERTURE_A_VERIFIER:'Vérifiez la déclaration et son justificatif.',COUVERTURE_PROLONGEE_INSUFFISANTE:'La couverture ne va pas jusqu’à la nouvelle date : demandez un justificatif actualisé.',RESTITUTION_DEJA_ENGAGEE:'La restitution a déjà été engagée. Vérifiez le dossier avant de modifier le rendez-vous.',ACCORD_CLIENT_REQUIS:'L’accord du client est requis.',DEJA_ENREGISTREE:'Décision déjà enregistrée.',RETIREE:'Proposition retirée.',PROPOSITION_EN_COURS:'Une proposition est déjà en cours.',PROPOSITION_INVALIDE:'Vérifiez la date, l’heure et le supplément.',HEURE_A_REVOIR:'Choisissez un autre créneau.',PROPOSITION_A_RECONTROLER:'Le dossier a changé ; actualisez.',DOSSIER_A_RECONTROLER:'Le dossier a changé ; actualisez.',PROPOSITION_CADUQUE:'Proposition caduque.',RECETTE_FERMEE:'Recette fermée.'})[code]||'Action non enregistrée. Actualisez le dossier.';}
function requestPanel(section,data,admin,refresh,requests,history,run){
 if(!requests||!Array.isArray(requests.demandes)){section.append(E('p','Suivi des demandes momentanément indisponible. Actualisez pour reprendre.'));return true;}
 const rows=requests.demandes,waiting=rows.find(p=>p.etat==='en_attente'),offerPending=history.some(p=>['proposee','acceptee'].includes(p.etat));
 if(rows.length)section.append(E('h4','Demandes de prolongation'));
 for(const p of rows){
   const f=E('div');f.style.cssText='margin-top:10px;padding:12px;border:1px solid #d5e0eb;border-radius:10px';
   f.append(E('strong',REQUEST_LABEL[p.etat]||p.etat),E('p','Date souhaitée : '+textDate(p.date_souhaitee)+' à '+p.heure_souhaitee+'.'),E('p','Réservation initiale : '+textDate(p.date_initiale)+' à '+p.heure_initiale+'.'));
   if(p.motif_refus)f.append(E('p','Motif : '+p.motif_refus));
   if(admin&&p.etat==='en_attente'){
     if(p.traitable&&!offerPending){
       const [dl,d]=field('Date proposée','date'),[hl,h]=field('Heure proposée','time'),[cl,c]=field('Supplément total TTC en EUR','text');d.value=p.date_souhaitee;d.min=data.date_fin;h.value=p.heure_souhaitee;c.inputMode='decimal';c.placeholder='0,00';
       f.append(dl,hl,cl,E('p','Vous pouvez proposer une autre date si le planning ne permet pas celle demandée.'));
       const b=btn('Envoyer la proposition',()=>{let n=cents(c.value);if(!requestValid(d.value,h.value,data.date_fin)||!valid(d.value,h.value,n)){f.querySelector('[data-hc-request-feedback]').textContent='Vérifiez la date, l’heure et le supplément.';return;}run(b,()=>proposerAvenant(()=>rpc2('proposer_demande',{p_id:p.id,p_date:d.value,p_heure:h.value,p_montant_centimes:n})));});f.append(b);
     }
     if(p.refusable){const reason=E('textarea');reason.placeholder='Motif du refus (indisponibilité, etc.)';reason.maxLength=300;reason.required=true;const lab=E('label','Motif du refus ');lab.append(reason);f.append(E('p','Si le stockage ne peut pas être prolongé, refusez la demande. La date initiale reste valable.'),lab);
       const b=btn('Refuser la demande',()=>{if(reason.value.trim().length<3){f.querySelector('[data-hc-request-feedback]').textContent='Indiquez le motif du refus.';return;}run(b,()=>rpc2('refuser_demande',{p_id:p.id,p_motif:reason.value}));},true);f.append(b);}
     const feedback=E('p');feedback.dataset.hcRequestFeedback='';feedback.setAttribute('role','status');f.append(feedback);
   }
   section.append(f);
 }
 if(!admin&&data.code==='OK'&&data.scope_ouvert&&!waiting&&!offerPending){
   const form=E('div');form.style.cssText='margin-top:12px;padding:12px;border:1px solid #d5e0eb;border-radius:10px';
   form.append(E('h4','Demander une prolongation'),E('p','Indiquez la nouvelle date souhaitée. HelixCar vous confirmera sa disponibilité et le supplément. La réservation initiale reste valable.'));
   const [dl,d]=field('Nouvelle date souhaitée','date'),[hl,h]=field('Heure souhaitée','time');d.min=data.date_fin;h.value=data.heure_fin;
   const feedback=E('p');feedback.setAttribute('role','status');form.append(dl,hl,feedback);
   const b=btn('Transmettre ma demande',()=>{if(!requestValid(d.value,h.value,data.date_fin)){feedback.textContent='Choisissez une nouvelle date postérieure à la date prévue.';return;}run(b,()=>rpc2('demander',{p_client_id:data.client_id,p_empreinte:data.empreinte,p_date:d.value,p_heure:h.value}));});
   form.append(b);section.append(form);
 }
 return !!waiting;
}
async function adminInbox(){
 const t=epoch,g=++inboxGeneration,host=document.getElementById('page-admin-dashboard');
 if(currentRole!=='admin'||!host)return;
 try{
  const response=await sbAuth.rpc('hc_stockage_prolongation_boite_admin_v5',{}); if(response.error)throw Error('Boîte prolongations momentanément indisponible.'); const rows=response.data;
  if(t!==epoch||g!==inboxGeneration||currentRole!=='admin'||!host.isConnected)return;
  let card=document.getElementById('hc-stockage-prolongation-inbox');
  if(!Array.isArray(rows)||!rows.length){card?.remove();return;}
  if(!card){card=E('section');card.id='hc-stockage-prolongation-inbox';card.className='card';host.prepend(card);}
  const pending=rows.filter(p=>!['a_confirmer','mail_en_attente','retrait_anticipe','retrait_mail'].includes(p.etat)).length,accepted=rows.filter(p=>p.etat==='a_confirmer').length,mails=rows.filter(p=>p.etat==='mail_en_attente').length,early=rows.filter(p=>p.etat==='retrait_anticipe').length,earlyMails=rows.filter(p=>p.etat==='retrait_mail').length;
  const title=E('h3',[pending?pending+' demande'+(pending===1?'':'s')+' de prolongation de stockage':'',accepted?accepted+' prolongation'+(accepted===1?'':'s')+' à confirmer':'',mails?mails+' courriel'+(mails===1?'':'s')+' de prolongation à traiter':'',early?early+' demande'+(early===1?'':'s')+' de restitution anticipée':'',earlyMails?earlyMails+' courriel'+(earlyMails===1?'':'s')+' de restitution à traiter':''].filter(Boolean).join(' · '));
  card.replaceChildren(title,E('p','Examinez la disponibilité avant de proposer, refuser ou confirmer une prolongation.'));
  for(const p of rows){
   const row=E('div');row.style.cssText='display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap;border-top:1px solid #d5e0eb;padding:10px 0';
   const description=E('div');description.append(E('strong',p.reference||p.devis_reference||'Dossier'),E('p',(['mail_en_attente','retrait_mail'].includes(p.etat)?'Nouvelle date confirmée : ':p.etat==='a_confirmer'?'Date acceptée par le client : ':'Date souhaitée : ')+textDate(p.date_souhaitee)+' à '+p.heure_souhaitee+(p.traitable?'':' · Dossier à contrôler')));
   const b=btn(p.etat==='retrait_mail'?'Examiner le courriel de restitution':p.etat==='retrait_anticipe'?'Examiner la restitution anticipée':p.etat==='mail_en_attente'?'Examiner le courriel':p.etat==='a_confirmer'?'Examiner la confirmation':'Examiner la demande',async()=>{if(currentRole!=='admin')return;b.disabled=true;try{await ouvrirFicheDemande(p.client_id);if(currentRole==='admin'&&_ficheDemandeActive===p.client_id)await mount(p.client_id,document.getElementById('fiche-demande-infos')||document.getElementById('fiche-demande-corps'),true);}finally{b.disabled=false;}},true);
   row.append(description,b);card.append(row);
  }
 }catch(_){/* Aucun chiffre inventé ni action sans lecture serveur. */}
}
function draw(section,data,admin,refresh,requests,early){
 if(data.code==='HORS_SCOPE'){section.remove();return;} section.replaceChildren(E('h4','Prolongation du stockage'));
 const status=E('p');status.setAttribute('role','status');
 section.append(E('small','Recette · aucun paiement automatique'),status);
 if(data.code==='OK'){section.append(E('p','Fin du stockage actuellement prévue : '+textDate(data.date_fin)+' à '+data.heure_fin+'.'));if(data.rappel)section.append(E('p','Échéance dans les prochaines 24 heures. Demandez une prolongation si nécessaire.'));}
 else section.append(E('p','Dossier à vérifier avant toute modification du planning.'));
 const history=Array.isArray(data.historique)?data.historique:[];
 async function run(b,fn){b.disabled=true;try{const result=await fn();status.textContent=notice(result?.code);await refresh();if(admin)void adminInbox();}catch(e){status.textContent=e.message;}finally{b.disabled=false;}}
 for(const p of history){
   const f=E('div');f.style.cssText='margin-top:10px;padding:12px;border:1px solid #d5e0eb;border-radius:10px';
   const historiqueRemplace=p.etat==='planifiee'&&(data.date_fin!==p.date_apres||data.heure_fin!==p.heure_apres); f.append(E('strong',historiqueRemplace?'Prolongation confirmée (historique)':LABEL[p.etat]||p.etat),E('p','Date proposée par HelixCar : '+textDate(p.date_apres)+' à '+p.heure_apres+' · Supplément total : '+money(p.montant_centimes)));
   if(p.etat==='planifiee'){const h=E('details');h.append(E('summary','Déclaration acceptée (historique)'),E('p',p.texte));f.append(h);}else f.append(E('p',p.texte));
   let quote=null;let quoteRefresh=()=>{};
   const quoteBox=E('div');f.append(quoteBox);
   const loadQuote=async()=>{try{quote=await lireAvenant(p.id);if(!f.isConnected)return;const q=quote.snapshot;quoteBox.replaceChildren(E('strong','Devis complémentaire '+q.reference),E('p','Devis initial : '+q.devis_initial+' · Supplément TTC : '+money(q.montant_centimes)),E('p',q.conditions));
     const dl=btn('Télécharger le devis complémentaire (PDF)',async()=>{dl.disabled=true;try{await pdfAvenant(p.id);}catch(e){quoteBox.append(E('p',e.message));}finally{dl.disabled=false;}},true);quoteBox.append(dl);quoteRefresh();
   }catch(_){if(f.isConnected&&p.etat==='proposee'){quoteBox.replaceChildren(E('p','Devis complémentaire indisponible. Actualisez pour l’ouvrir.'));quoteRefresh();}}};
   void loadQuote();

   if(p.etat==='acceptee'){
     f.append(E('p','Accord du client enregistré. Le rendez-vous initial reste valable tant que le supplément, la couverture et le créneau ne sont pas confirmés.'));
     const payNote=E('p','Vérification du règlement…');payNote.setAttribute('role','status');f.append(payNote);
     let payOk=false;let payRefresh=()=>{};
     const lirePaiement=async()=>{try{const st=await statutSupplement(p.id);if(!f.isConnected)return;payOk=st.paye===true;payNote.textContent=st.paye?(st.etat==='gratuit'?'Aucun supplément à régler.':'Supplément réglé en recette Stripe (aucun débit réel).'):'Supplément à régler avant toute confirmation.';payRefresh();}catch(_){if(f.isConnected){payOk=false;payNote.textContent='Statut de paiement indisponible. Actualisez pour reprendre.';payRefresh();}}};
     if(!admin&&p.montant_centimes>0&&data.scope_ouvert){
       const pay=btn('Régler le supplément (Stripe test)',async()=>{pay.disabled=true;try{const result=await agirSupplement(p.id,'start');if(result.code==='SESSION'&&typeof result.url==='string'&&new URL(result.url).origin==='https://checkout.stripe.com'){window.location.assign(result.url);return;}await lirePaiement();}catch(e){payNote.textContent=e.message;}finally{pay.disabled=payOk;}});
       const verify=btn('Vérifier le paiement',async()=>{verify.disabled=true;try{await agirSupplement(p.id,'confirm');await lirePaiement();}catch(e){payNote.textContent=e.message;}finally{verify.disabled=payOk;}},true);
       pay.disabled=true;verify.disabled=true;payRefresh=()=>{pay.disabled=payOk;verify.disabled=payOk;};
       f.append(pay,verify);
       try{const u=new URL(window.location.href);if(u.searchParams.get('prolongation_paiement')===String(p.id)&&u.searchParams.get('resultat')==='retour'){void agirSupplement(p.id,'confirm').then(lirePaiement).catch(()=>{});}}catch(_){}
     }

     if(admin&&data.code==='OK'&&data.scope_ouvert&&data.projection_autorisee){
       const check=E('input');check.type='checkbox';const label=E('label',' J’ai vérifié la disponibilité de ce créneau et la couverture jusqu’à la nouvelle date.');label.prepend(check);
       const b=btn('Confirmer la nouvelle date',()=>run(b,async()=>{const r=await rpc2('planifier',{p_id:p.id,p_disponibilite_confirmee:check.checked});if(r?.code==='PLANIFIEE'){try{await envoyerConfirmationRecette(p.id);}catch(_){/* L’accord est enregistré indépendamment du transport; file conservée. */}}return r;}));
       b.disabled=true;payRefresh=()=>b.disabled=!check.checked||!payOk;check.onchange=payRefresh;
       f.append(label,E('br'),b,E('p','En recette Stripe, aucun débit réel. Le règlement doit toutefois être vérifié avant de confirmer.'));
     }
     void lirePaiement();
   }
   if(p.etat==='planifiee'){
     f.append(E('p',(historiqueRemplace?'Ancienne modification du rendez-vous : ':'Rendez-vous de restitution modifié : ')+textDate(p.date_avant)+' à '+p.heure_avant+' → '+textDate(p.date_apres)+' à '+p.heure_apres+'. Le dépôt reste inchangé.'));
     const paiementHistorique=E('p','Supplément : '+money(p.montant_centimes)+' · statut à vérifier.');f.append(paiementHistorique);void statutSupplement(p.id).then(st=>{if(f.isConnected)paiementHistorique.textContent='Supplément : '+money(p.montant_centimes)+(st.paye?(st.etat==='gratuit'?' · gratuit.':' · réglé en recette Stripe (aucun débit réel).'):' · non encaissé dans cette ancienne recette.');}).catch(()=>{});
     if(admin){
       const note=E('p','Vérification du courriel de confirmation…');note.setAttribute('role','status');f.append(note);
       const updateMail=async()=>{try{const e=await etatConfirmationRecette(p.id);if(!f.isConnected)return;note.textContent=({pending:'Courriel de confirmation en attente.',claimed:'Envoi en cours de vérification.',accepted:'Courriel de confirmation accepté par le prestataire d’envoi.',failed:'Envoi non confirmé : vérifier avant de renvoyer.',ambiguous:'Résultat incertain : vérifier avant toute nouvelle tentative.',absent:'Aucun courriel de confirmation enregistré.'})[e]||'État du courriel indisponible.';if(e==='pending'&&data.scope_ouvert&&!f.querySelector('[data-hc-mail-reprise]')){
         const send=btn('Envoyer le courriel de confirmation (recette)',async()=>{send.disabled=true;try{await envoyerConfirmationRecette(p.id);}catch(_){}finally{send.remove();await updateMail();void adminInbox();}});send.dataset.hcMailReprise='';f.append(send);
       }}catch(_){if(f.isConnected)note.textContent='État du courriel indisponible.';}};
       void updateMail();
     }
   }
   if(data.code==='OK'&&data.scope_ouvert&&p.etat==='proposee'){
     if(admin){const reason=E('textarea');reason.placeholder='Motif du retrait de la proposition';reason.maxLength=300;f.append(reason);
       const b=btn('Retirer la proposition',()=>run(b,()=>rpc('retirer',{p_id:p.id,p_motif:reason.value})),true);f.append(b);}
     else{const check=E('input');check.type='checkbox';const label=E('label',' J’ai lu le devis complémentaire et son supplément.');label.prepend(check);const a=btn('Accepter le devis complémentaire',()=>{if(!quote||!check.checked)return;run(a,()=>accepterAvenant(p.id,quote));});a.disabled=true;quoteRefresh=()=>a.disabled=!check.checked||!quote;check.onchange=quoteRefresh;
       const r=btn('Refuser',()=>run(r,()=>rpc('decider',{p_id:p.id,p_decision:'refusee',p_version_texte:p.version_texte,p_empreinte:p.empreinte})),true);f.append(label,E('br'),a,r);}
   }
   section.append(f);
 }
 const demandeEnAttente=requestPanel(section,data,admin,refresh,requests,history,run);
 retraitPanel(section,data,admin,run,early);
 if(admin&&data.code==='OK'&&data.scope_ouvert&&!demandeEnAttente&&!history.some(p=>['proposee','acceptee'].includes(p.etat))){
  const [dl,d]=field('Nouvelle date','date'),[hl,h]=field('Nouvelle heure','time'),[cl,c]=field('Supplément total TTC en EUR','text');c.inputMode='decimal';c.placeholder='0,00';h.value=data.heure_fin;d.min=data.date_fin;
  section.append(dl,hl,cl);
  const b=btn('Préparer la proposition',()=>{let n=cents(c.value);if(!valid(d.value,h.value,n)){status.textContent='Vérifiez la date, l’heure et le montant.';return;}run(b,()=>proposerAvenant(()=>rpc('proposer',{p_client_id:data.client_id,p_empreinte:data.empreinte,p_date:d.value,p_heure:h.value,p_montant_centimes:n})));});
  section.append(b,E('p','L’acceptation ne déclenche ni encaissement ni changement automatique des rendez-vous.'));
 }
}
const clientRefreshers=new WeakMap(),clientCycles=new WeakMap();
async function mount(id,container,admin){
 if(!container||!id)return;
 const existing=container.querySelector('[data-hc-stockage-prolongation]');
 if(existing){if(!admin&&existing.dataset.hcStockageProlongation===String(id))await clientRefreshers.get(existing)?.(false);return;}
 const t=epoch,uid=window._dernierAuthUserTraite,section=E('section');
 if(!admin&&(!uid||window._currentClient?.authUserId!==uid))return;
 section.dataset.hcStockageProlongation=id;section.style.cssText='margin-top:12px;padding:14px;border:1px solid #d5e0eb;border-radius:10px';container.append(section);
 let req=0,previous=null;
 const active=()=>t===epoch&&section.isConnected&&(admin||currentRole==='client'&&window._dernierAuthUserTraite===uid&&window._currentClient?.authUserId===uid);
 async function refresh(force=true){
  const ticket=++req;
  try{
   const [d,requests,early]=await Promise.all([rpc('lire',{p_client_id:id}),rpc2('demandes_lire',{p_client_id:id}).catch(()=>null),retraitRpc('lire',{p_client_id:id}).catch(()=>null)]);
   if(!active()||ticket!==req)return;
   const signature=JSON.stringify([d,requests,early]);
   if(!admin&&!force&&previous===signature)return;
   previous=signature;
   draw(section,d,admin,()=>refresh(true),requests,early);
  }catch(e){if(active()&&ticket===req)section.remove();}
 }
 if(!admin)clientRefreshers.set(section,refresh);
 await refresh();
}
async function listeDevis(zone){
 if(currentRole!=='client'||!zone)return;const t=epoch;
 let data;try{const r=await sbAuth.rpc('hc_stockage_avenants_mes_v218');if(r.error)throw r.error;data=r.data;}catch(_){return;}
 if(t!==epoch||currentRole!=='client'||!zone.isConnected||!Array.isArray(data))return;
 const params=new URLSearchParams(location.search),refs=params.getAll('stockage_avenant'),acteur=window._dernierAuthUserTraite;
 const ref=refs.length===1&&!params.has('stockage_devis')&&/^DEV-\d{4}-\d{4,8}-C\d{2,8}$/.test(refs[0])?refs[0]:null;
 const active=()=>t===epoch&&currentRole==='client'&&acteur&&window._dernierAuthUserTraite===acteur&&window._currentClient?.authUserId===acteur&&zone.isConnected&&document.getElementById('page-client-devis')?.classList.contains('active');
 const route=ref&&active(),focus=route&&quoteFocus!==acteur+'/'+ref;
 const matches=route?data.filter(q=>q.reference===ref&&q.devis_initial===ref.replace(/-C\d+$/,'')):[];
 const target=matches.length===1?matches[0]:null;
 if(!data.length&&!route)return;
 const old=zone.querySelector('[data-hc-stockage-avenants]');if(old)old.remove();
 const section=E('section');section.dataset.hcStockageAvenants='1';section.style.cssText='margin-top:24px;padding-top:14px;border-top:1px solid #d5e0eb';
 const filter=zone.querySelector('select');
 if(focus&&filter)filter.value='tous';
 let focusedRow=null;
 const render=()=>{if(!section.isConnected)return;const f=filter?.value||'tous';
   const list=data.filter(q=>f==='tous'||f==='attente'&&q.etat==='proposee'||f==='accepte'&&['acceptee','planifiee'].includes(q.etat)||f==='refuse'&&['refusee','retiree'].includes(q.etat)||f==='archives'&&q.etat==='expiree');
   section.replaceChildren(E('h3','Devis complémentaires'));
   if(route&&!target)section.append(E('p','Impossible d’ouvrir ce devis complémentaire avec ce compte. Retrouvez vos devis ou vérifiez votre compte.'));
   if(!list.length){section.append(E('p','Aucun devis complémentaire dans cette rubrique.'));return;}
   for(const q of list){const row=E('article');row.className='hc-devis-item';const title=E('div');title.append(E('strong',q.reference),E('small','Devis initial : '+q.devis_initial));const state=E('span',q.etat==='expiree'?'Date dépassée':(LABEL[q.etat]||q.etat)+' · '+money(q.montant_centimes)+(q.paye&&q.montant_centimes>0?' · Réglé en recette':''));state.className='hc-devis-statut';
    const b=btn('Télécharger le PDF',async()=>{b.disabled=true;try{await pdfAvenant(q.id);}catch(e){row.append(E('p',e.message));}finally{b.disabled=false;}},true);
    row.append(title,state,b);
    const v=btn('Voir ma prestation',async()=>{if(currentRole!=='client')return;ouvrirDossierDevis=String(q.client_id);showPage('client-dashboard');},true);row.append(v);section.append(row);if(target&&q===target)focusedRow=row;
   }
 };
 zone.append(section);render();if(focus&&active()){quoteFocus=acteur+'/'+ref;if(focusedRow?.isConnected){focusedRow.setAttribute('tabindex','-1');focusedRow.scrollIntoView({block:'center',behavior:'smooth'});}}if(filter)filter.addEventListener('change',render);
}
root.HCStockageProlongation={
 adminInbox,listeDevis,
 async planningLoad(){const t=epoch;try{const d=await rpc('rappels',{});if(t===epoch)rappels=new Set((Array.isArray(d)?d:[]).map(x=>String(x.evenement)));}catch{if(t===epoch)rappels.clear();}},
 planningBadge(row){return row?.clientPassage&&row?.plan?.kind==='apres_stockage'&&rappels.has(String(row.id))?'<p class="hc-planning-warning">Fin du stockage dans les prochaines 24 heures. Vérifier si une prolongation est nécessaire.</p>':'';},
 async client(demandes,zone,devis=[],devisIndisponibles=false){
 if(currentRole!=='client')return;
 const t=epoch,acteur=window._dernierAuthUserTraite,refs=new URLSearchParams(location.search).getAll('stockage_devis'),cycle=(clientCycles.get(zone)||0)+1;clientCycles.set(zone,cycle);
 const active=()=>t===epoch&&clientCycles.get(zone)===cycle&&currentRole==='client'&&acteur&&window._dernierAuthUserTraite===acteur&&window._currentClient?.authUserId===acteur&&zone.isConnected&&document.getElementById('page-client-dashboard')?.classList.contains('active');
 const ref=!new URLSearchParams(location.search).has('stockage_vehicule')&&refs.length===1&&/^DEV-\d{4}-\d{4,8}$/.test(refs[0])?refs[0]:null;
 const focus=ref&&active()&&mailFocus!==acteur+'/'+ref;
 const target=ref&&active()&&!devisIndisponibles?mailTarget(ref,demandes,devis):null;
 let focused=false,needsNotice=false;
 const notice=(message)=>{if(!active())return;needsNotice=true;const old=zone.querySelector('[data-hc-stockage-link-notice]');if(old){if(old.textContent!==message)old.textContent=message;return;}const n=E('p',message);n.dataset.hcStockageLinkNotice='';n.setAttribute('role','status');zone.prepend(n);};
 const rows=Array.isArray(demandes)?demandes:[];
 const ordered=target?[...rows.filter(d=>String(d.id)===target),...rows.filter(d=>String(d.id)!==target)]:rows;
 for(const d of ordered){
  if(!active())return;
  if(d.type_service!=='stockage')continue;
  const card=Array.from(zone.querySelectorAll('article[data-demande]')).find(el=>el.dataset.demande===String(d.id));
  if(!card)continue;
  await mount(d.id,card,false);
  if(!active()||!card.isConnected)continue;
  if(target===String(d.id)){
   const suivi=card.querySelector('[data-hc-stockage-prolongation]');
   if(suivi){card.querySelector('[data-hc-stockage-rdv-initial]')?.remove();zone.querySelector('[data-hc-stockage-link-notice]')?.remove();}
   else if(!initialRendezvousPanel(card,d,devis.find(q=>q.reference===ref&&q.client_id===d.id)))notice('Rendez-vous indisponible pour le moment. Retrouvez vos prestations ou actualisez.');
   else zone.querySelector('[data-hc-stockage-link-notice]')?.remove();
  }
  if((focus&&target===String(d.id))||ouvrirDossierDevis===String(d.id)){
   ouvrirDossierDevis=null;const details=card.closest('details');if(details)details.open=true;
   const rendezvous=card.querySelector('[data-hc-stockage-prolongation]')||card.querySelector('[data-hc-stockage-rdv-initial]');
   if(focus&&target===String(d.id)){focused=true;mailFocus=acteur+'/'+ref;}
   (rendezvous||card).scrollIntoView({block:'center',behavior:'smooth'});
  }
 }
 if(ref&&active()&&!target){notice(devisIndisponibles?'Suivi momentanément indisponible. Actualisez pour reprendre.':'Impossible d’ouvrir ce rendez-vous avec ce compte. Retrouvez vos demandes ou vérifiez votre compte.');}
 if(active()&&!needsNotice)zone.querySelector('[data-hc-stockage-link-notice]')?.remove();
 },
 async admin(d,zone){if(currentRole!=='admin'||d?.type_service!=='stockage')return;await mount(d.id,zone,true);}};
root.addEventListener('hc-session-fermee',()=>{epoch++;inboxGeneration++;rappels.clear();ouvrirDossierDevis=null;mailFocus=null;quoteFocus=null;document.querySelectorAll('[data-hc-stockage-prolongation],[data-hc-stockage-rdv-initial],[data-hc-stockage-avenants],[data-hc-stockage-link-notice],#hc-stockage-prolongation-inbox').forEach(e=>e.remove());});
})(typeof window==='object'?window:globalThis);


