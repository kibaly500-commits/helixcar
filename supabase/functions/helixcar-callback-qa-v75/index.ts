// Candidate Deno endpoint; deliberately no schedule and no generic worker invocation.
import {createClient} from 'npm:@supabase/supabase-js@2.57.4';
import {runCallbackQA} from './worker.mjs';
Deno.serve(async req=>{
 if(req.method!=='POST')return new Response(null,{status:405});
 const token=req.headers.get('x-hc-email-worker')||'';
 if(!/^[a-f0-9]{64}$/.test(token))return new Response(null,{status:401});
 const sb=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false}});
 const {data,error}=await sb.rpc('hc_verifier_email_recette_worker',{p_token:token});
 if(error||data!==true)return new Response(null,{status:403});
 try{
  const body=await req.json();
  if(!body||Object.keys(body).some(k=>!['run_id','action'].includes(k)))return new Response(null,{status:400});
  return Response.json(await runCallbackQA({db:sb,apiKey:Deno.env.get('RESEND_API_KEY')!,runId:body.run_id,action:body.action}));
 }catch{return Response.json({ok:false},{status:503});}
});
