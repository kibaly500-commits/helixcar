import {templates,renderMail} from '../helixcar-mails-v56/catalogue.mjs';
const QA='helixcarpro+qa-mail-v44-2031@gmail.com';
const FROM='HelixCar <devis@helixcar.fr>';
const HOST='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ROLES=Object.freeze({mission_assigned_client:'client',mission_assigned_partner:'partenaire',mission_assigned_admin:'admin'});
export function renderAssignmentQA(d){
 if(!d||!Object.hasOwn(ROLES,d.template_id)||ROLES[d.template_id]!==d.role||d.metier!=='convoyage'||!/^HC-\d{4}-\d{4,8}$/.test(d.reference??'')||d.prenom!==({client:'Camille',partenaire:'Aya',admin:''})[d.role])throw Error('UNVERIFIED_ASSIGNMENT_SOURCE');
 const path=d.role==='client'?'/index.html?connexion=1':'/dashboard.html';
 const r=renderMail(d.template_id,{prenom:d.prenom,ref:d.reference,details:{'Référence':d.reference,'Prestation':'Convoyage automobile'},actionUrl:'https://'+HOST+path,allowedHosts:[HOST],test:true,preview:true});
 if(r.attachments||!r.html.includes('Aperçu de recette'))throw Error('UNSAFE_RENDER');
 return Object.freeze({from:FROM,to:[QA],subject:'[TEST HELIXCAR] '+r.subject,html:r.html});
}
async function rpc(db,name,args){const v=await db.rpc(name,args);if(v.error)throw Error('PERSISTENCE');return v.data;}
export async function processOneRecipe({db,apiKey,runId,queueId,fetchFn=fetch}){
 if(!UUID.test(runId??'')||!UUID.test(queueId??'')||!apiKey)return {ok:false,state:'invalid'};
 // No generic queue claim: the service-role gate must identify the dedicated job before a claim.
 const eligible=await rpc(db,'hc_assignment_preview_queue_v184',{p_run:runId,p_queue:queueId});
 if(eligible!==true)return {ok:false,state:'not_eligible'};
 const c=await rpc(db,'hc_mail_qa_claim_v77',{p_run:runId,p_queue:queueId});
 if(!c||c.run_id!==runId||c.queue_id!==queueId||!UUID.test(c.event_id??'')||!UUID.test(c.claim_token??''))return {ok:false,state:'not_claimed'};
 const finish=async(state,provider=null)=>rpc(db,'hc_mail_qa_finish_v77',{p_run:runId,p_queue:queueId,p_claim:c.claim_token,p_state:state,p_provider:provider});
 let mail;
 try{const d=await rpc(db,'hc_assignment_preview_context_v184',{p_run:runId,p_queue:queueId,p_claim:c.claim_token});
 if(!d||d.template_id!==c.template_id||d.role!==c.role)throw Error('UNSAFE_CONTEXT');mail=renderAssignmentQA(d);}catch{await finish('failed');return {ok:false,state:'failed'};}
 if(await rpc(db,'hc_mail_qa_confirm_claim_v77',{p_run:runId,p_queue:queueId,p_claim:c.claim_token})!==true)return {ok:false,state:'obsolete'};
 try{
  const res=await fetchFn('https://api.resend.com/emails',{method:'POST',headers:{Authorization:'Bearer '+apiKey,'Content-Type':'application/json','Idempotency-Key':'helixcar-qa-v77/'+c.event_id},body:JSON.stringify(mail)});
  if(!res.ok){const st=res.status>=400&&res.status<500&&res.status!==408&&res.status!==429?'failed':'ambiguous';await finish(st);return {ok:false,state:st};}
  const parsed=await res.json();if(!UUID.test(parsed?.id??'')){await finish('ambiguous');return {ok:false,state:'ambiguous'};}
  if(await finish('accepted',parsed.id)!==true)return {ok:false,state:'ambiguous'};
  return {ok:true,state:'accepted'};
 }catch{try{await finish('ambiguous');}catch{}return {ok:false,state:'ambiguous'};}
}
