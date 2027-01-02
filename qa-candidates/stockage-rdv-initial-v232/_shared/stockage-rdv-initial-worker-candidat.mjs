// QA only. No queue enumeration, no activation, no transport unless the exact service claim succeeds.
import {renderInitialStockageQa} from '../../../supabase/functions/_shared/stockage-rdv-initial-qa-v232.mjs';
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const FROM='HelixCar <devis@helixcar.fr>';
const eqPayload=(a,b)=>a&&b&&Object.keys(a).sort().join(',')===Object.keys(b).sort().join(',')&&a.from===b.from&&a.subject===b.subject&&a.text===b.text&&a.html===b.html&&Array.isArray(a.to)&&a.to.length===1&&a.to[0]===b.to[0];
function payload(context){const m=renderInitialStockageQa(context);return {from:FROM,to:[context.email],subject:m.subject,text:m.text,html:m.html};}
const rpc=async(db,name,args)=>{const r=await db.rpc(name,args);if(r.error)throw Error('PERSISTENCE');return r.data;};
async function update(db,id,lease,values,first=false){
 let q=db.from('notifications_stockage').update(values).eq('id',id).eq('verrou_jusqua',lease).is('fournisseur_id',null);
 if(first)q=q.is('premier_essai',null);
 const r=await q.select('id').single();
 if(r.error||r.data?.id!==id)throw Error('LEASE_LOST');
}
export async function processInitialQa({db,id,apiKey,fetchFn=fetch,now=()=>Date.now()}){
 if(!UUID.test(id??'')||typeof apiKey!=='string'||!apiKey)return {ok:false,state:'invalid'};
 let c;try{c=await rpc(db,'hc_stockage_rdv_initial_claim_v232',{p_notification:id});}catch{return {ok:false,state:'persistence'};}
 if(c?.kind!=='qa'||typeof c.lease!=='string')return {ok:false,state:'not_claimed'};
 const lease=c.lease,leaseMs=Date.parse(lease);
 if(!Number.isFinite(leaseMs)||leaseMs<=now()||leaseMs>now()+360000)return {ok:false,state:'invalid_lease'};
 const mark=async(error,wait=false)=>{try{await update(db,id,lease,{erreur:error,verrou_jusqua:wait?new Date(now()+300000).toISOString():null});return true;}catch{return false;}};
 let mail;
 try{mail=payload(c.context);}catch{await mark('DOSSIER_MODIFIE');return {ok:false,state:'invalid_context'};}
 if(c.premier_essai!=null){
  let at=Date.parse(c.premier_essai);
  if(!Number.isFinite(at)||at>now()||now()-at>=23*3600000||!eqPayload(c.payload,mail)){
   await mark('RECONCILIATION_REQUIRED');return {ok:false,state:'reconciliation'};
  }
  mail=c.payload;
 } else {
  if(c.payload!=null){await mark('RECONCILIATION_REQUIRED');return {ok:false,state:'reconciliation'};}
  try{await update(db,id,lease,{payload:mail,premier_essai:new Date(now()).toISOString()},true);}
  catch{return {ok:false,state:'lease_lost'};}
 }
 // Read the authorized business context a second time before any external transport.
 try{
  const fresh=await rpc(db,'hc_stockage_rdv_initial_context_v232',{p_notification:id});
  if(fresh?.kind!=='qa'||!eqPayload(payload(fresh.context),mail)||Date.parse(lease)<=now()){
   await mark('DOSSIER_MODIFIE');return {ok:false,state:'context_changed'};
  }
 }catch{await mark('EMAIL_RETRY',true);return {ok:false,state:'persistence'};}
 let response;
 try{response=await fetchFn('https://api.resend.com/emails',{method:'POST',headers:{Authorization:'Bearer '+apiKey,'Content-Type':'application/json','Idempotency-Key':'helixcar-stockage/'+id},body:JSON.stringify(mail)});}
 catch{await mark('EMAIL_RETRY',true);return {ok:false,state:'ambiguous'};}
 if(!response?.ok){
  const status=response?.status;
  if(status>=400&&status<500&&status!==408&&status!==429){await mark('RECONCILIATION_REQUIRED');return {ok:false,state:'reconciliation'};}
  await mark('EMAIL_RETRY',true);return {ok:false,state:'ambiguous'};
 }
 let provider;try{provider=(await response.json())?.id;}catch{}
 if(!UUID.test(provider??'')){await mark('RECONCILIATION_REQUIRED');return {ok:false,state:'ambiguous'};}
 try{await update(db,id,lease,{fournisseur_id:provider,erreur:null,verrou_jusqua:null});return {ok:true,state:'accepted'};}
 catch{return {ok:false,state:'ambiguous'};}
}
