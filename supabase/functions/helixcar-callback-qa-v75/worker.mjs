// One dedicated QA callback specimen; no queue scan, arbitrary recipient or body.
const QA='helixcarpro+qa-mail-v44-2031@gmail.com';
const FROM='HelixCar <devis@helixcar.fr>';
const SUBJECT='[TEST HELIXCAR] Nouvelle demande de rappel';
const HTML='<!doctype html><html lang="fr"><body><h1>HELIXCAR</h1><h2>Un rappel est à organiser</h2><p>Bonjour Camille,</p><p>Une demande de rappel a été enregistrée. Retrouvez les coordonnées, le motif et le message dans votre espace administrateur.</p><p>Référence : TEST-CALLBACK-V75</p><p><strong>Aperçu de recette — aucune donnée réelle. Ne contacter personne.</strong></p><p>L’équipe HelixCar</p></body></html>';
const ID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const providerID=/^[A-Za-z0-9_-]{1,100}$/;
async function rpc(db,name,args){const r=await db.rpc(name,args);if(r.error)throw Error('PERSISTENCE');return r.data;}
export async function runCallbackQA({db,apiKey,runId,action='send',fetchFn=fetch}){
 if(!ID.test(runId)||!apiKey||!['send','check'].includes(action))return {ok:false,state:'invalid'};
 if(action==='check'){
  const provider=await rpc(db,'hc_callback_qa_provider_v75',{p_run:runId});if(!providerID.test(provider??''))return {ok:false,state:'unavailable'};
  const r=await fetchFn('https://api.resend.com/emails/'+encodeURIComponent(provider),{headers:{Authorization:'Bearer '+apiKey}});
  if(!r.ok)return {ok:false,state:'unconfirmed',reason:'http_'+r.status};
  const d=await r.json();const recipients=Array.isArray(d.to)?d.to:typeof d.to==='string'?[d.to]:[];
  if(d.id!==provider)return {ok:false,state:'unconfirmed',reason:'provider_id_mismatch'};
  if(recipients.length!==1||recipients[0]!==QA)return {ok:false,state:'unconfirmed',reason:'recipient_mismatch'};
  if(d.subject!==SUBJECT)return {ok:false,state:'unconfirmed',reason:'subject_mismatch'};
  if(d.last_event==='delivered'){await rpc(db,'hc_callback_qa_delivery_v75',{p_run:runId,p_provider:provider,p_state:'delivered'});return {ok:true,state:'delivered'};}
  if(['bounced','complained','failed','suppressed'].includes(d.last_event)){await rpc(db,'hc_callback_qa_delivery_v75',{p_run:runId,p_provider:provider,p_state:'failed'});return {ok:false,state:'failed'};}
  return {ok:false,state:'accepted_not_delivered'};
 }
 const claim=await rpc(db,'hc_callback_qa_claim_v75',{p_run:runId});
 if(!claim||claim.run_id!==runId||!ID.test(claim.event_id??'')||!ID.test(claim.claim_token??''))return {ok:false,state:'not_claimed'};
 const finish=async(state,provider=null)=>rpc(db,'hc_callback_qa_finish_v75',{p_run:runId,p_claim:claim.claim_token,p_state:state,p_provider:provider});
 let res;
 try{
  res=await fetchFn('https://api.resend.com/emails',{method:'POST',headers:{Authorization:'Bearer '+apiKey,'Content-Type':'application/json','Idempotency-Key':'helixcar-callback-qa-v75/'+claim.event_id},body:JSON.stringify({from:FROM,to:[QA],subject:SUBJECT,html:HTML})});
  if(!res.ok){const st=res.status>=400&&res.status<500&&res.status!==408&&res.status!==429?'failed':'ambiguous';await finish(st);return {ok:false,state:st};}
  const parsed=await res.json();
  if(!providerID.test(parsed?.id??'')){await finish('ambiguous');return {ok:false,state:'ambiguous'};}
  if(await finish('accepted',parsed.id)!==true)return {ok:false,state:'ambiguous'};
  return {ok:true,state:'accepted'};
 }catch{try{await finish('ambiguous');}catch{/* claim remains terminal, no replay */}return {ok:false,state:'ambiguous'};}
}
