import {createClient} from 'npm:@supabase/supabase-js@2.57.4';
import {PDFDocument,StandardFonts,rgb} from 'npm:pdf-lib@1.17.1';
import {processAvenantMail,HOST} from './worker.mjs';
import {generateAvenantPdf} from './pdf.mjs';
import {processConfirmation} from './confirmation.mjs';
import {processConfirmation as processEarly} from './early-worker.mjs';
import {processConfirmation as processLotEarly} from './lot-early-worker.mjs';
const headers={'Access-Control-Allow-Origin':HOST,'Access-Control-Allow-Headers':'authorization, apikey, x-client-info, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Content-Type':'application/json'};
const answer=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers});
Deno.serve(async req=>{
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
 if(req.method!=='POST')return answer({ok:false},405);
 const workerToken=req.headers.get('x-hc-email-worker')||'';
 if(workerToken){
  if(!/^[a-f0-9]{64}$/.test(workerToken))return answer({ok:false},401);
  try{
   const db=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false}});
   const allowed=await db.rpc('hc_verifier_email_recette_worker',{p_token:workerToken});
   if(allowed.error||allowed.data!==true)return answer({ok:false},403);
   const body=await req.json();if(!body||Object.keys(body).some(k=>!['prolongation_id','event','actor'].includes(k))||!['quote_available','payment_received','planning_confirmed','early_decision','lot_early_decision'].includes(body.event))return answer({ok:false},400);
   if(body.event==='lot_early_decision')return answer(await processLotEarly({db,id:body.prolongation_id,admin:body.actor,apiKey:Deno.env.get('RESEND_API_KEY')!}));
   if(body.event==='early_decision')return answer(await processEarly({db,id:body.prolongation_id,admin:body.actor,apiKey:Deno.env.get('RESEND_API_KEY')!}));
   if(body.event==='planning_confirmed')return answer(await processConfirmation({db,id:body.prolongation_id,admin:body.actor,apiKey:Deno.env.get('RESEND_API_KEY')!}));
   return answer(await processAvenantMail({db,id:body.prolongation_id,event:body.event,actor:body.actor,apiKey:Deno.env.get('RESEND_API_KEY')!,createPdf:async(s)=>{const doc=await generateAvenantPdf(s,{PDFDocument,StandardFonts,rgb});return doc.saveAsBase64();}}));
  }catch{return answer({ok:false},503);}
 }
 if(req.headers.get('origin')!==HOST)return answer({ok:false},405);
 const authorization=req.headers.get('authorization')||'';if(!authorization.startsWith('Bearer '))return answer({ok:false},401);
 const url=Deno.env.get('SUPABASE_URL')!, key=Deno.env.get('SUPABASE_ANON_KEY')!;
 const user=createClient(url,key,{global:{headers:{Authorization:authorization}},auth:{persistSession:false}});
 const {data,error}=await user.auth.getUser(authorization.slice(7));if(error||!data?.user?.id)return answer({ok:false},401);
 try{
 const body=await req.json();if(!body||Object.keys(body).some(k=>!['prolongation_id','event'].includes(k))||!['quote_available','payment_received','download'].includes(body.event))return answer({ok:false},400);
 if(body.event==='download'){
   const q=await user.rpc('hc_stockage_avenant_lire_v215',{p_id:body.prolongation_id});
   if(q.error||q.data?.code!=='OK')return answer({ok:false},403);
   const doc=await generateAvenantPdf({...q.data.snapshot,empreinte:q.data.empreinte},{PDFDocument,StandardFonts,rgb});
   return answer({ok:true,filename:q.data.snapshot.reference+'-SPECIMEN.pdf',pdf:await doc.saveAsBase64()});
 }
 if(body.event==='quote_available'){const role=await user.rpc('est_admin');if(role.error||role.data!==true)return answer({ok:false},403);}
 const db=createClient(url,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false}});
 return answer(await processAvenantMail({db,id:body.prolongation_id,event:body.event,actor:data.user.id,apiKey:Deno.env.get('RESEND_API_KEY')!,createPdf:async(s)=>{const doc=await generateAvenantPdf(s,{PDFDocument,StandardFonts,rgb});return doc.saveAsBase64();}}));
 }catch{return answer({ok:false},503);}
});

