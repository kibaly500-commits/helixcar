import {createClient} from 'npm:@supabase/supabase-js@2.57.4';
import {handleWebhook} from './handler.mjs';
Deno.serve(async req => handleWebhook(req,{
 secret:Deno.env.get('HC_RESEND_RECETTE_WEBHOOK_SECRET'),
 record:async (args:Record<string,string>)=>{
  const sb=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false}});
  const {error}=await sb.rpc('hc_record_email_recette_webhook_event',args);
  if(error)throw Error('WEBHOOK_DB_ERROR');
 }
}));
