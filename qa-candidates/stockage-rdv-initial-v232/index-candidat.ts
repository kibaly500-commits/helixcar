// CANDIDAT QA, non déployé. Gateway : verify_jwt=true obligatoire.
import {createClient} from 'npm:@supabase/supabase-js@2.57.4';
import {createInitialQaHandler} from './_shared/stockage-rdv-initial-handler-candidat.mjs';
const db=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
Deno.serve(createInitialQaHandler({db,apiKey:Deno.env.get('RESEND_API_KEY')}));
