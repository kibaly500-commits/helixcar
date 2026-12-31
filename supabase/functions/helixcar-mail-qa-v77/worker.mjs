import {templates,renderMail} from '../helixcar-mails-v56/catalogue.mjs';
export const supported=new Set('callback_admin application_admin quote_accepted quote_expired payment_failed refund_client info_received_admin info_correction_client mission_assigned_admin onsite_start onsite_finish mission_control_admin mission_cancelled_client mission_cancelled_partner mission_reminder_24_neutral mission_reminder_3h mission_reminder_30m cleaning_partner_reminder staffing_partner_reminder client_appointment_reminder document_request document_received document_correction document_validated partner_invoice_admin partner_invoice_correction partner_invoice_approved mission_changed mission_delay_admin billing_partner referral_reward loyalty_threshold partner_waitlisted review_request renewal_open renewal_mid renewal_final renewal_overdue info_client'.split(' '));
const QA='helixcarpro+qa-mail-v44-2031@gmail.com';
const FROM='HelixCar <devis@helixcar.fr>';
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const serviceLabels=Object.freeze({convoyage:'Convoyage automobile',nettoyage:'Nettoyage automobile',professionnel:'Renfort professionnel',stockage:'Stockage automobile',convoyage_stockage:'Convoyage et stockage',recette:'Activité de recette'});
// Context is the verified RPC response, not request payload. All details except the métier enum
// are deliberately synthetic; no actual amount/date/name/document/URL from business records.
export function renderSourceQA(template,metier){
 if(!supported.has(template)||!Object.hasOwn(serviceLabels,metier))throw Error('UNSUPPORTED_TEMPLATE');
 const def=templates.find(x=>x.id===template);
 const fields={'Référence':'TEST-HC-V77','Date et heure':'12 janvier 2031 à 8 h 30 (fictif)','Montant TTC':'123,99 € (fictif)','Total remboursé à ce jour':'123,99 € (fictif)','Activités':serviceLabels[metier],'Prestation':serviceLabels[metier],'Document':'Document de recette','Avantage':'10 % (fictif)','Points':'200 (fictif)','Palier':'2 000 (fictif)','Année concernée':'2032 (fictif)','Date limite':'31 décembre 2031 (fictif)','Documents attendus':'2 documents (fictif)'};
 const details=Object.fromEntries(def.fields.map(k=>[k,fields[k]??'Valeur fictive']));
 const r=renderMail(template,{prenom:'Camille',ref:'TEST-HC-V77',moment:'le 12 janvier 2031 à 8 h 30 (fictif)',details,actionUrl:'https://helixcar-qa.example.invalid/preview',allowedHosts:['helixcar-qa.example.invalid'],test:true,preview:true,reviewTest:template==='review_request'});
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
 try{mail=renderSourceQA(c.template_id,c.metier);}catch{await finish('failed');return {ok:false,state:'failed'};}
 if(await rpc(db,'hc_mail_qa_confirm_claim_v77',{p_run:runId,p_queue:queueId,p_claim:c.claim_token})!==true)return {ok:false,state:'obsolete'};
 try{
  const res=await fetchFn('https://api.resend.com/emails',{method:'POST',headers:{Authorization:'Bearer '+apiKey,'Content-Type':'application/json','Idempotency-Key':'helixcar-qa-v77/'+c.event_id},body:JSON.stringify(mail)});
  if(!res.ok){const s=res.status>=400&&res.status<500&&res.status!==408&&res.status!==429?'failed':'ambiguous';await finish(s);return {ok:false,state:s};}
  const parsed=await res.json();if(!UUID.test(parsed?.id??'')){await finish('ambiguous');return {ok:false,state:'ambiguous'};}
  if(await finish('accepted',parsed.id)!==true)return {ok:false,state:'ambiguous'};
  return {ok:true,state:'accepted'}; // only signed webhook can mark delivered
 }catch{try{await finish('ambiguous');}catch{/* claimed is terminal, no retry */}return {ok:false,state:'ambiguous'};}
}

