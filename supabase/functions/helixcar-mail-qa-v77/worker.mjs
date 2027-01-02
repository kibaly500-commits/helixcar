import {templates,renderMail} from '../helixcar-mails-v56/catalogue.mjs';
export const supported=new Set('callback_admin application_admin quote_accepted quote_expired payment_failed refund_client info_received_admin info_correction_client mission_assigned_admin onsite_start onsite_finish mission_control_admin mission_cancelled_client mission_cancelled_partner mission_reminder_24_neutral mission_reminder_3h mission_reminder_30m mission_reminder_immediate cleaning_partner_reminder staffing_partner_reminder client_appointment_reminder document_request document_received document_correction document_validated partner_invoice_admin partner_invoice_correction partner_invoice_approved mission_changed mission_delay_admin billing_partner referral_reward loyalty_threshold partner_waitlisted review_request renewal_open renewal_mid renewal_final renewal_overdue info_client request_client request_admin callback_client opportunity mission_assigned_partner mission_assigned_client referral_sponsor account_welcome mission_closed_client mission_closed_partner storage_client_reminder'.split(' '));
const QA='helixcarpro+qa-mail-v44-2031@gmail.com';
const FROM='HelixCar <devis@helixcar.fr>';
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const serviceLabels=Object.freeze({convoyage:'Convoyage automobile',nettoyage:'Nettoyage automobile',professionnel:'Renfort professionnel',stockage:'Stockage automobile',convoyage_stockage:'Convoyage et stockage',recette:'Activité de recette'});
// Context is the verified RPC response, not request payload. All details except the métier enum
// are deliberately synthetic; no actual amount/date/name/document/URL from business records.
export function renderSourceQA(template,metier,appointmentKind){
 if(!supported.has(template)||!Object.hasOwn(serviceLabels,metier))throw Error('UNSUPPORTED_TEMPLATE');
 if(template==='mission_reminder_immediate'&&metier!=='convoyage')throw Error('UNVERIFIED_IMMEDIATE_KIND');
 if(template==='storage_client_reminder'&&(metier!=='stockage'||!['depot','retrait'].includes(appointmentKind)))throw Error('UNVERIFIED_APPOINTMENT_KIND');
 const def=templates.find(x=>x.id===template);
 const fields={'Numéro client':'CLI-TESTX (fictif)','Code parrainage':'HC0000 (fictif)','Référence':'TEST-HC-V77','Date et heure':'12 janvier 2031 à 8 h 30 (fictif)','Montant TTC':'123,99 € (fictif)','Total remboursé à ce jour':'123,99 € (fictif)','Activités':serviceLabels[metier],'Prestation':serviceLabels[metier],'Document':'Document de recette','Avantage':'10 % (fictif)','Points':'200 (fictif)','Palier':'2 000 (fictif)','Année concernée':'2032 (fictif)','Date limite':'31 décembre 2031 (fictif)','Documents attendus':'2 documents (fictif)'};
 if(template==='storage_client_reminder'){fields['Rendez-vous']=appointmentKind==='depot'?'Dépôt du véhicule (fictif)':'Retrait du véhicule (fictif)';fields['Point de remise']='12 rue de l’Université, 93160 Noisy-le-Grand (repère : ALDI)';}
 const details=Object.fromEntries(def.fields.map(k=>[k,fields[k]??'Valeur fictive']));
 const r=renderMail(template,{prenom:'Camille',ref:'TEST-HC-V77',moment:'le 12 janvier 2031 à 8 h 30 (fictif)',details,actionUrl:'https://helixcar-qa.example.invalid/preview',allowedHosts:['helixcar-qa.example.invalid'],test:true,preview:true,reviewTest:template==='review_request'});
 if(r.attachments||!r.html.includes('Aperçu de recette'))throw Error('UNSAFE_RENDER');
 return Object.freeze({from:FROM,to:[QA],subject:'[TEST HELIXCAR] '+r.subject,html:r.html});
}
// Client document mail is derived only from a proved, exact QA source event. No recipient override.
export function renderClientDocumentsQA(d){
 if(!d||!['initial','reminder'].includes(d.phase)||typeof d.urgent!=='boolean'||d.convoyage!==true||d.storage!==false||typeof d.restitution!=='boolean'||!Number.isInteger(d.missing)||d.missing<1||d.missing>100||!UUID.test(d.client_id??'')||!/^DEV-[A-Za-z0-9-]{1,60}$/.test(d.reference??'')||(!d.urgent&&!/^\d{2}\/\d{2}\/\d{4} à \d{2}:\d{2}$/.test(d.deadline??'')))throw Error('UNVERIFIED_CLIENT_DOCUMENT_SOURCE');
 const host='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
 const actionUrl='https://'+host+'/index.html?connexion=1&documents_dossier='+encodeURIComponent(d.client_id);
 const details={'Référence':d.reference,'Document':'Carte grise / titre de circulation · '+d.missing+' véhicule'+(d.missing===1?'':'s')};
 const r=renderMail('document_request',{prenom:'Camille',ref:d.reference,details,actionUrl,allowedHosts:[host],clientDocuments:d,test:true,preview:true});
 if(r.attachments||!r.html.includes('Aperçu de recette'))throw Error('UNSAFE_RENDER');
 return Object.freeze({from:FROM,to:[QA],subject:'[TEST HELIXCAR] '+r.subject,html:r.html});
}
// Confirmation d'une demande authentifiée, à partir de la seule preuve QA V110.
export function renderClientRequestQA(d){
 if(!d||!/^HC-\d{4}-\d{4,8}$/.test(d.reference??'')||!/^CLI-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{5}$/.test(d.numero_client??'')||typeof d.prenom!=='string'||!d.prenom.trim()||d.prenom.length>60||/[\r\n]/.test(d.prenom))throw Error('UNVERIFIED_CLIENT_REQUEST_SOURCE');
 const host='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
 const r=renderMail('request_client',{prenom:d.prenom,ref:d.reference,details:{'Référence':d.reference,'Numéro client':d.numero_client},actionUrl:'https://'+host+'/index.html?connexion=1&demande_client='+encodeURIComponent(d.reference),allowedHosts:[host],clientRequest:true,test:true,preview:true});
 if(r.attachments||!r.html.includes('Aperçu de recette'))throw Error('UNSAFE_RENDER');
 return Object.freeze({from:FROM,to:[QA],subject:'[TEST HELIXCAR] '+r.subject,html:r.html});
}
// Notification admin de la demande pilote réellement enregistrée (recette uniquement).
export function renderAdminRequestQA(d,metier){
 if(!d||!/^HC-\d{4}-\d{4,8}$/.test(d.reference??'')||typeof d.prenom!=='string'||!d.prenom.trim()||d.prenom.length>60||/[\r\n]/.test(d.prenom)||!Object.hasOwn(serviceLabels,metier)||metier==='recette')throw Error('UNVERIFIED_ADMIN_REQUEST_SOURCE');
 const host='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
 const r=renderMail('request_admin',{prenom:'',ref:d.reference,details:{'Référence':d.reference,'Prestation':serviceLabels[metier],'Client':d.prenom+' (recette)'},actionUrl:'https://'+host+'/index.html?connexion=1&demande_admin='+encodeURIComponent(d.reference),allowedHosts:[host],test:true,preview:true});
 if(r.attachments||!r.html.includes('Aperçu de recette'))throw Error('UNSAFE_RENDER');
 return Object.freeze({from:FROM,to:[QA],subject:'[TEST HELIXCAR] '+r.subject,html:r.html});
}
// Destination métier exacte pour les futures recettes de mission. Les anciens
// spécimens restent conservés ; aucune remise en file ni envoi automatique ajouté.
const missionTemplates=Object.freeze({admin:new Set(['mission_assigned_admin','mission_control_admin','mission_delay_admin'])});
export function renderMissionSourceQA(template,role,metier,context){
 if(!Object.hasOwn(missionTemplates,role)||!missionTemplates[role].has(template)||!supported.has(template)||!Object.hasOwn(serviceLabels,metier)||metier==='recette'||context?.role!==role||context?.template_id!==template||!UUID.test(context?.id??'')||!/^HC-\d{4}-\d{4,8}$/.test(context?.reference??''))throw Error('UNVERIFIED_MISSION_ROUTE');
 const def=templates.find(x=>x.id===template);
 if(def.fields.includes('Date et heure')&&!/^\d{2}\/\d{2}\/\d{4} à \d{2}:\d{2}$/.test(context.date_heure??''))throw Error('UNVERIFIED_MISSION_TIME');
 const host='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
 const actionUrl='https://'+host+'/index.html?connexion=1&mission_'+role+'='+encodeURIComponent(context.id);
 const fields={'Référence':context.reference,'Date et heure':context.date_heure,'Prestation':serviceLabels[metier]};
 const details=Object.fromEntries(def.fields.map(k=>[k,fields[k]]));
 if(Object.values(details).some(v=>typeof v!=='string'||!v))throw Error('UNVERIFIED_MISSION_DETAIL');
 const r=renderMail(template,{prenom:role==='admin'?'':'Camille',ref:context.reference,moment:context.date_heure?'le '+context.date_heure:'',details,actionUrl,allowedHosts:[host],test:true,preview:true});
 if(r.attachments||!r.html.includes('Aperçu de recette'))throw Error('UNSAFE_RENDER');
 return Object.freeze({from:FROM,to:[QA],subject:'[TEST HELIXCAR] '+r.subject,html:r.html});
}
const accountTemplates=Object.freeze({client:new Set(['loyalty_threshold']),parrain:new Set(['referral_reward','referral_sponsor'])});
export function renderAccountSourceQA(template,role,context){
 if(!Object.hasOwn(accountTemplates,role)||!accountTemplates[role].has(template)||context?.role!==role||context?.template_id!==template)throw Error('UNVERIFIED_ACCOUNT_ROUTE');
 const count=v=>Number.isSafeInteger(v)&&v>=0,format=v=>v.toLocaleString('fr-FR');let fields={},target;
 if(template==='loyalty_threshold'){
  if(context.target!=='fidelite'||!count(context.points)||!count(context.threshold)||context.threshold<1||context.points<context.threshold)throw Error('UNVERIFIED_LOYALTY_CONTEXT');
  target='fidelite';fields={'Points':format(context.points),'Palier':format(context.threshold)};
 }else if(template==='referral_reward'){
  if(context.target!=='parrainage'||context.discount!==10||context.points!==200)throw Error('UNVERIFIED_REFERRAL_REWARD');
  target='parrainage';fields={'Avantage':'10 %','Points':'200'};
 }else{
  if(context.target!=='parrainage'||!/^HC[0-9]{4}$/.test(context.code??''))throw Error('UNVERIFIED_REFERRAL_CODE');
  target='parrainage';fields={'Code parrainage':context.code};
 }
 const host='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
 const r=renderMail(template,{prenom:'Camille',details:fields,actionUrl:'https://'+host+'/index.html?connexion=1&espace_mail='+target,allowedHosts:[host],test:true,preview:true});
 if(r.attachments||!r.html.includes('Aperçu de recette'))throw Error('UNSAFE_RENDER');
 return Object.freeze({from:FROM,to:[QA],subject:'[TEST HELIXCAR] '+r.subject,html:r.html});
}
const infoTemplates=Object.freeze({client:new Set(['info_client'])});
export function renderInfoSourceQA(template,role,metier,context){
 if(!Object.hasOwn(infoTemplates,role)||!infoTemplates[role].has(template)||context?.role!==role||context?.template_id!==template||!/^HC-\d{4}-\d{4,8}$/.test(context.reference??'')||!Object.hasOwn(serviceLabels,metier)||metier==='recette')throw Error('UNVERIFIED_INFO_ROUTE');
 const host='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
 const actionUrl='https://'+host+'/index.html?connexion=1&demande_'+role+'='+encodeURIComponent(context.reference);
 const details={'Référence':context.reference};if(template==='info_client')details['Prestation']=serviceLabels[metier];
 const r=renderMail(template,{prenom:role==='admin'?'':'Camille',ref:context.reference,details,actionUrl,allowedHosts:[host],test:true,preview:true});
 if(r.attachments||!r.html.includes('Aperçu de recette'))throw Error('UNSAFE_RENDER');
 return Object.freeze({from:FROM,to:[QA],subject:'[TEST HELIXCAR] '+r.subject,html:r.html});
}
export function renderTitleCorrectionQA(ctx){
 if(ctx?.kind!=='titre'||ctx.role!=='client'||ctx.template_id!=='document_correction'||!UUID.test(ctx.id??'')||!/^HC-\d{4}-\d{4,8}$/.test(ctx.reference??'')||!['aller','retour'].includes(ctx.lot)||!Number.isInteger(ctx.rank)||ctx.rank<1||ctx.rank>100||ctx.label!==('Carte grise / titre de circulation · véhicule '+ctx.rank+(ctx.lot==='retour'?' · retour':'')))throw Error('UNVERIFIED_TITLE_CORRECTION');
 const host='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
 const r=renderMail('document_correction',{prenom:'Camille',ref:ctx.reference,details:{'Référence':ctx.reference,'Document':ctx.label},actionUrl:'https://'+host+'/index.html?connexion=1&document_piece_client='+encodeURIComponent(ctx.id),allowedHosts:[host],test:true,preview:true});
 if(r.attachments||!r.html.includes('Aperçu de recette'))throw Error('UNSAFE_RENDER');
 return Object.freeze({from:FROM,to:[QA],subject:'[TEST HELIXCAR] '+r.subject,html:r.html});
}
async function rpc(db,name,args){const v=await db.rpc(name,args);if(v.error)throw Error('PERSISTENCE');return v.data;}
export async function processOneRecipe({db,apiKey,runId,queueId,fetchFn=fetch}){
 if(!UUID.test(runId??'')||!UUID.test(queueId??'')||!apiKey)return {ok:false,state:'invalid'};
 const c=await rpc(db,'hc_mail_qa_claim_v77',{p_run:runId,p_queue:queueId});
 if(!c||c.run_id!==runId||c.queue_id!==queueId||!UUID.test(c.event_id??'')||!UUID.test(c.claim_token??''))return {ok:false,state:'not_claimed'};
 const finish=async(state,provider=null)=>rpc(db,'hc_mail_qa_finish_v77',{p_run:runId,p_queue:queueId,p_claim:c.claim_token,p_state:state,p_provider:provider});
 let mail;
 try{if(c.template_id==='document_correction'&&c.role==='client'){const context=await rpc(db,'hc_mail_qa_titre_correction_route_v407',{p_run:runId,p_queue:queueId,p_claim:c.claim_token});mail=renderTitleCorrectionQA(context);}else {if(Object.values(infoTemplates).some(v=>v.has(c.template_id))&&!infoTemplates[c.role]?.has(c.template_id))throw Error('UNVERIFIED_INFO_ROLE');if(infoTemplates[c.role]?.has(c.template_id)){const context=await rpc(db,'hc_mail_qa_info_route_v398',{p_run:runId,p_queue:queueId,p_claim:c.claim_token});mail=renderInfoSourceQA(c.template_id,c.role,c.metier,context);}else {if(Object.values(accountTemplates).some(v=>v.has(c.template_id))&&!accountTemplates[c.role]?.has(c.template_id)||Object.values(missionTemplates).some(v=>v.has(c.template_id))&&!missionTemplates[c.role]?.has(c.template_id))throw Error('UNVERIFIED_ROUTED_ROLE');if(accountTemplates[c.role]?.has(c.template_id)){const context=await rpc(db,'hc_mail_qa_account_route_v392',{p_run:runId,p_queue:queueId,p_claim:c.claim_token});mail=renderAccountSourceQA(c.template_id,c.role,context);}else if(missionTemplates[c.role]?.has(c.template_id)){const context=await rpc(db,'hc_mail_qa_mission_route_v385',{p_run:runId,p_queue:queueId,p_claim:c.claim_token});mail=renderMissionSourceQA(c.template_id,c.role,c.metier,context);}else mail=c.template_id==='document_request'&&c.role==='client'?renderClientDocumentsQA(c.client_documents):c.template_id==='request_client'&&c.role==='client'&&Object.hasOwn(c,'client_request')?renderClientRequestQA(c.client_request):c.template_id==='request_admin'&&c.role==='admin'&&Object.hasOwn(c,'admin_request')?renderAdminRequestQA(c.admin_request,c.metier):renderSourceQA(c.template_id,c.metier,c.appointment_kind);}}}catch{await finish('failed');return {ok:false,state:'failed'};}
 // Per-queue routing is chosen only by the protected server scope.
 // No request JSON can nominate or override a recipient.
 let route;
 try{route=await rpc(db,'hc_zimbra_contact_route_v111',{p_run:runId,p_queue:queueId,p_claim:c.claim_token});}catch{await finish('failed');return {ok:false,state:'failed'};}
 if(route==='contact'){
   if(c.role!=='admin'||c.template_id!=='request_admin'){await finish('failed');return {ok:false,state:'failed'};}
   mail=Object.freeze({...mail,to:['contact@helixcar.fr']});
 }else if(route!=='qa'){await finish('failed');return {ok:false,state:'failed'};}
 if(await rpc(db,'hc_mail_qa_confirm_claim_v77',{p_run:runId,p_queue:queueId,p_claim:c.claim_token})!==true)return {ok:false,state:'obsolete'};
 // Verify the exact Zimbra scope again at the last possible moment.
 if(route==='contact'){
   let recheck;try{recheck=await rpc(db,'hc_zimbra_contact_route_v111',{p_run:runId,p_queue:queueId,p_claim:c.claim_token});}catch{await finish('failed');return {ok:false,state:'failed'};}
   if(recheck!=='contact'){await finish('failed');return {ok:false,state:'failed'};}
 }
 try{
  const res=await fetchFn('https://api.resend.com/emails',{method:'POST',headers:{Authorization:'Bearer '+apiKey,'Content-Type':'application/json','Idempotency-Key':'helixcar-qa-v77/'+c.event_id},body:JSON.stringify(mail)});
  if(!res.ok){const s=res.status>=400&&res.status<500&&res.status!==408&&res.status!==429?'failed':'ambiguous';await finish(s);return {ok:false,state:s};}
  const parsed=await res.json();if(!UUID.test(parsed?.id??'')){await finish('ambiguous');return {ok:false,state:'ambiguous'};}
  if(await finish('accepted',parsed.id)!==true)return {ok:false,state:'ambiguous'};
  return {ok:true,state:'accepted'}; // only signed webhook can mark delivered
 }catch{try{await finish('ambiguous');}catch{/* claimed is terminal, no retry */}return {ok:false,state:'ambiguous'};}
}

