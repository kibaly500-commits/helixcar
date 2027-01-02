import {createClient} from 'npm:@supabase/supabase-js@2.57.4';
import {handle} from './handler.mjs';
Deno.serve(async req=>{
 const u=Deno.env.get('SUPABASE_URL'), k=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
 if(!u||!k)return new Response(null,{status:503});
 try{return await handle(createClient(u,k,{auth:{persistSession:false}}),req);}
 catch{return new Response(null,{status:503});}
});