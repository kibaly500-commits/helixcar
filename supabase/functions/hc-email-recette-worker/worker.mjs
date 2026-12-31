const QA='helixcarpro+qa-mail-v44-2031@gmail.com';
const FROM='HelixCar <devis@helixcar.fr>';
const allowedTypes=new Set(['qa_client_confirmation','qa_admin_demande','qa_v71_contract_invite','qa_v71_referral_invite']);
const v71Types=new Set(['qa_v71_contract_invite','qa_v71_referral_invite']);
const v71Specimen=(q)=>!v71Types.has(q.event_type)||(
  typeof q.event_key==='string' && q.event_key.startsWith('qa-v71-specimen/') &&
  typeof q.payload?.subject==='string' && q.payload.subject.startsWith('[TEST HELIXCAR] ') &&
  typeof q.payload?.html==='string' && q.payload.html.includes('Aperçu de recette') &&
  !q.payload?.cc && !q.payload?.bcc && !q.payload?.attachments
);
async function checked(sb,name,args={}) {const r=await sb.rpc(name,args);if(r.error)throw Error('PERSISTENCE_'+name);return r.data}
export async function processEmailBatch({sb,apiKey,fetchFn=fetch}) {
  if(!apiKey)throw Error('EMAIL_CONFIGURATION_MISSING');
  const rows=await checked(sb,'hc_claim_email_batch',{p_limit:2});
  const result={accepted:0,retry:0,failed:0,stale:0,polled:0,pollErrors:0};
  for(const q of rows??[]){
    let kind='retry',providerId=null,error='NETWORK_ERROR';
    // Defensive allowlist independent of SQL.
    if(!allowedTypes.has(q.event_type)||!v71Specimen(q)||q.recipient!==QA||q.payload?.from!==FROM||
      !Array.isArray(q.payload?.to)||q.payload.to.length!==1||q.payload.to[0]!==QA){
      kind='failed';error='QA_DESTINATION_BLOCKED';
    }else try{
      const r=await fetchFn('https://api.resend.com/emails',{
        method:'POST',headers:{Authorization:'Bearer '+apiKey,'Content-Type':'application/json','Idempotency-Key':'helixcar-mail/'+q.id},body:JSON.stringify(q.payload),signal:AbortSignal.timeout(15000)
      });
      const data=await r.json().catch(()=>({}));
      if(r.ok&&typeof data.id==='string'&&data.id){kind='accepted';providerId=data.id;error=null}
      else if(r.status===429||r.status===408||r.status>=500||r.ok){kind='retry';error='HTTP_'+r.status}
      else if(r.status===409&&['concurrent_idempotent_request','concurrent_idempotent_requests'].includes(data.name)){kind='retry';error='PROVIDER_CONCURRENT'}
      else{kind='failed';error='HTTP_'+r.status}
    }catch{kind='retry';error='NETWORK_ERROR'}
    const saved=await checked(sb,'hc_finish_email',{p_id:q.id,p_token:q.lease_token,p_provider_id:providerId,p_result:kind,p_error:error});
    result[saved?kind:'stale']++;
  }
  const due=await checked(sb,'hc_email_recette_delivery_due');
  const types={sent:'sent',delivered:'delivered',delivery_delayed:'delayed',bounced:'bounced',complained:'complained',failed:'failed',suppressed:'suppressed'};
  for(const q of due??[]){
    let statusError=null;
    try{
      if(!/^[a-f0-9-]{36}$/i.test(q.provider_id))throw Error('INVALID_PROVIDER_ID');
      const r=await fetchFn('https://api.resend.com/emails/'+q.provider_id,{method:'GET',headers:{Authorization:'Bearer '+apiKey},signal:AbortSignal.timeout(10000)});
      const x=await r.json();
      if(!r.ok)statusError='HTTP_'+r.status;
      else if(x.id!==q.provider_id||!(Array.isArray(x.to)?x.to.includes(QA):x.to===QA))statusError='STATUS_MISMATCH';
      else if(types[x.last_event]){await checked(sb,'hc_record_email_event',{p_event_id:'poll/'+q.provider_id+'/'+x.last_event,p_provider_id:q.provider_id,p_type:types[x.last_event],p_time:new Date().toISOString()});result.polled++}
    }catch{statusError='STATUS_UNAVAILABLE'}
    await checked(sb,'hc_email_recette_delivery_error',{p_id:q.id,p_error:statusError});if(statusError)result.pollErrors++;
  }
  return result
}
