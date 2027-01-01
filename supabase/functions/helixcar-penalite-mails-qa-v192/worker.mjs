import {renderMail} from './catalogue.mjs';
const QA='helixcarpro+qa-mail-v44-2031@gmail.com',FROM='HelixCar <devis@helixcar.fr>',HOST='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app',REF='HC-2027-0006';
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const euro=n=>`${(n/100).toLocaleString('fr-FR',{style:'currency',currency:'EUR'})} (simulation)`;
const int=n=>Number.isSafeInteger(n)&&n>=0&&n<=1000000;
export function renderEvent(e){
 if(!e||!UUID.test(e.id??'')||e.financier_reel!==false||e.context?.reference!==REF)throw Error('UNVERIFIED_EVENT');
 const c=e.context,t=e.template_id;let details={'Référence':REF},taux,reason;const admin=t==='convoyage_withdrawal_admin';
 if(['convoyage_withdrawal_admin','convoyage_proof_accepted','convoyage_proof_rejected','convoyage_cancelled_compensation'].includes(t)){
  if(c.brut!==7000||!int(c.taux)||!int(c.montant))throw Error('INVALID_FACTS');
  if(t==='convoyage_withdrawal_admin'){if(c.etat!=='a_examiner'||c.taux!==0||c.montant!==0)throw Error('INVALID_FACTS');details['Rémunération prévue']=euro(c.brut);}
  if(t==='convoyage_proof_accepted'&&(c.etat!=='justifie'||c.taux!==0||c.montant!==0))throw Error('INVALID_FACTS');
  if(t==='convoyage_proof_rejected'){if(c.etat!=='penalite_decidee_fictive'||c.taux!==100||c.montant!==7000||!['insuffisant','incomplet','date','autre'].includes(c.code_refus))throw Error('INVALID_FACTS');details['Rémunération prévue']=euro(c.brut);details['Pénalité appliquée']=euro(c.montant);reason=c.code_refus;}
  if(t==='convoyage_cancelled_compensation'){if(c.etat!=='indemnite_a_preparer'||![40,80].includes(c.taux)||c.montant!==Math.round(c.brut*c.taux/100))throw Error('INVALID_FACTS');taux=c.taux+' %';details['Rémunération prévue']=euro(c.brut);details['Taux d’indemnité']=taux;details['Indemnité d’annulation']=euro(c.montant);}
 }else if(t==='convoyage_offset_recorded'){
  if(!['RECETTE-F1','RECETTE-F2'].includes(c.facture)||![c.brut,c.imputation,c.net,c.solde].every(int)||c.imputation<=0||c.brut-c.imputation!==c.net||c.brut!==(c.facture==='RECETTE-F1'?3000:8000))throw Error('INVALID_FACTS');
  details['Mission d’origine']=REF;details['Montant brut']=euro(c.brut);details['Montant imputé']=euro(c.imputation);details['Montant net']=euro(c.net);details['Solde restant']=euro(c.solde);
 }else if(['penalty_plan_proposed','penalty_plan_confirmed'].includes(t)){
  if(!int(c.solde)||c.solde<=0||!Array.isArray(c.lignes)||c.lignes.length<1||c.lignes.length>12||c.etat!==(t==='penalty_plan_proposed'?'propose':'accepte')||c.lignes.some(x=>!/^\d{4}-\d{2}-\d{2}$/.test(x.date??'')||!int(x.montant_centimes)||x.montant_centimes<=0)||c.lignes.reduce((n,x)=>n+x.montant_centimes,0)!==c.solde)throw Error('INVALID_FACTS');
  details={'Dossier de pénalité':REF,'Solde restant':euro(c.solde),'Échéancier':c.lignes.map(x=>x.date.split('-').reverse().join('/')+' : '+euro(x.montant_centimes)).join(' ; '),'Mode de règlement':'Simulation — aucun prélèvement'};
 }else throw Error('UNSUPPORTED');
 const r=renderMail(t,{prenom:admin?'':'Aya',ref:REF,taux,refusalReasonCode:reason,details,actionUrl:'https://'+HOST+'/dashboard.html',allowedHosts:[HOST],test:true,preview:true,financialSimulation:true});
 if(r.attachments||!r.html.includes('Aperçu de recette')||!r.html.includes('#234b85'))throw Error('UNSAFE_RENDER');
 return Object.freeze({from:FROM,to:[QA],subject:'[TEST HELIXCAR] '+r.subject,html:r.html,text:r.text});
}
async function rpc(db,name,args){let r=await db.rpc(name,args);if(r.error)throw Error('PERSISTENCE');return r.data;}
export async function processOne({db,eventId,apiKey,fetchFn=fetch}){
 if(!UUID.test(eventId??'')||!apiKey)return {ok:false,state:'invalid'};
 const e=await rpc(db,'hc_penalite_mail_claim_qa_v192',{eid:eventId});if(!e||e.id!==eventId||!UUID.test(e.claim_token??''))return {ok:false,state:'not_claimed'};
 const finish=(state,provider=null)=>rpc(db,'hc_penalite_mail_finish_qa_v192',{eid:eventId,claim:e.claim_token,etat:state,provider});let msg;
 try{msg=renderEvent(e);}catch{await finish('failed');return {ok:false,state:'failed'};}
 try{const res=await fetchFn('https://api.resend.com/emails',{method:'POST',headers:{Authorization:'Bearer '+apiKey,'Content-Type':'application/json','Idempotency-Key':'helixcar-penalite-qa-v192/'+eventId},body:JSON.stringify(msg)});if(!res.ok){const st=res.status>=400&&res.status<500&&res.status!==408&&res.status!==429?'failed':'ambiguous';await finish(st);return {ok:false,state:st};}const p=await res.json();if(!UUID.test(p?.id??'')){await finish('ambiguous');return {ok:false,state:'ambiguous'};}if(await finish('accepted',p.id)!==true)return {ok:false,state:'ambiguous'};return {ok:true,state:'accepted'};}catch{try{await finish('ambiguous')}catch{}return {ok:false,state:'ambiguous'};}
}
