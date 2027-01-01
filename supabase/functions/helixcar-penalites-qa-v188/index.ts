import { createClient } from 'npm:@supabase/supabase-js@2';
import { handle } from './handler.mjs';
const url=Deno.env.get('SUPABASE_URL'), key=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
if(!url||!key)throw Error('Configuration indisponible');
const client=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false}});
Deno.serve(req=>handle(client,req));
