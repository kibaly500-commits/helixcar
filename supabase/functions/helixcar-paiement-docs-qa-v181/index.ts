import {createClient} from 'npm:@supabase/supabase-js@2.57.4';
import {handle} from './handler.mjs';
Deno.serve(async req=>{
 try {return await handle(createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false}}),req);}
 catch{return Response.json({ok:false,code:'UNAVAILABLE'},{status:503});}
});
