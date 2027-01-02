import {createClient} from 'npm:@supabase/supabase-js@2.57.4';
import {processEmailBatch} from './worker.mjs';
Deno.serve(async req=>{
  if(req.method!=='POST')return new Response(null,{status:405});
  const token=req.headers.get('x-hc-email-worker')||'';
  if(!/^[a-f0-9]{64}$/.test(token))return new Response(null,{status:401});
  const sb=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false}});
  const {data,error}=await sb.rpc('hc_verifier_email_recette_worker',{p_token:token});
  if(error||data!==true)return new Response(null,{status:403});
  try {return Response.json(await processEmailBatch({sb,apiKey:Deno.env.get('RESEND_API_KEY')!}));}
  catch {return Response.json({ok:false},{status:503});}
});
