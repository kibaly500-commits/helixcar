import {creerDocumentPaiementTest} from './document-paiement-test.mjs';
import {renderPaymentTestEmails} from './payment-test-mail-style-v185.mjs';
const bucket='factures-client-test';
async function checked(p){const r=await p;if(r.error)throw new Error('PERSISTENCE_FAILED');return r.data;}
export async function suitePaiementTest(devisId,{sb,jsPDF,env,fetchFn=fetch,now=()=>Date.now(),documentSeulement=false}){
 let f=await checked(sb.rpc(documentSeulement?'preparer_document_paiement_test':'preparer_suite_paiement_test',{p_devis_id:devisId}));
 const path=f.id+'/document.pdf';
 let bytes;
 const download=await sb.storage.from(bucket).download(path);
 if(!download.error&&download.data) bytes=new Uint8Array(await download.data.arrayBuffer());
 else {
   bytes=creerDocumentPaiementTest(jsPDF,f);
   const upload=await sb.storage.from(bucket).upload(path,bytes,{contentType:'application/pdf',upsert:false});
   if(upload.error){ // autre worker ou reprise après upload : toujours relire le fichier canonique
     const blob=await checked(sb.storage.from(bucket).download(path));
     bytes=new Uint8Array(await blob.arrayBuffer());
   }
 }
 if(!f.pdf_path) await checked(sb.from('documents_paiement_test').update({pdf_path:path}).eq('id',f.id));
 // Une consultation client peut réparer un PDF absent sans déclencher les e-mails.
 // Le webhook/worker conserve la responsabilité des notifications idempotentes.
 if(documentSeulement||f.email_id&&f.email_admin_id)return {ok:true,numero:f.numero};
 if(!env.RESEND_API_KEY||!env.RESEND_FROM) throw new Error('EMAIL_CONFIGURATION_MISSING');
 const pending=f.informations_attendues.filter(i=>['attendue','a_corriger'].includes(i.statut));
 const {clientPayload,adminPayload}=renderPaymentTestEmails(f,{pending:pending.length,bytes,from:env.RESEND_FROM});
 for(const [prefix,payload] of [['email',clientPayload],['email_admin',adminPayload]]){
   if(f[prefix+'_id'])continue;
   // Le corps est figé avant l'appel : même clé = exactement la même requête.
   if(!f[prefix+'_premier_essai']){
     await checked(sb.from('documents_paiement_test').update({[prefix+'_payload']:payload,[prefix+'_premier_essai']:new Date(now()).toISOString()}).eq('id',f.id).is(prefix+'_premier_essai',null));
   }
   f=await checked(sb.from('documents_paiement_test').select('*').eq('id',f.id).single());
   if(f[prefix+'_id'])continue;
   // Resend déduplique 24h. Après 23h, rapprochement manuel obligatoire.
   if(now()-Date.parse(f[prefix+'_premier_essai'])>=23*3600000)throw new Error('EMAIL_RECONCILIATION_REQUIRED');
   const response=await fetchFn('https://api.resend.com/emails',{method:'POST',headers:{Authorization:'Bearer '+env.RESEND_API_KEY,'Content-Type':'application/json','Idempotency-Key':'helixcar-test/'+f.id+'/'+prefix},body:JSON.stringify(f[prefix+'_payload'])});
   const result=await response.json();
   if(!response.ok||!result.id)throw new Error('EMAIL_RETRY_REQUIRED');
   await checked(sb.from('documents_paiement_test').update({[prefix+'_id']:result.id}).eq('id',f.id));
 }
 return {ok:true,numero:f.numero};
}
