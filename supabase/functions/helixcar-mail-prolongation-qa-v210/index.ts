import {createClient} from 'npm:@supabase/supabase-js@2.57.4';
import {processConfirmation} from './worker.mjs';
const HOST='https://helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
const headers={'Access-Control-Allow-Origin':HOST,'Access-Control-Allow-Headers':'authorization, apikey, x-client-info, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Content-Type':'application/json'};
const answer=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers});
Deno.serve(async req=>{
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
 if(req.method!=='POST'||req.headers.get('origin')!==HOST)return answer({ok:false},405);
 const auth=req.headers.get('authorization')||'';if(!auth.startsWith('Bearer '))return answer({ok:false},401);
 const url=Deno.env.get('SUPABASE_URL')!, key=Deno.env.get('SUPABASE_ANON_KEY')!;
 const user=createClient(url,key,{global:{headers:{Authorization:auth}},auth:{persistSession:false}});
 const {data,error}=await user.auth.getUser(auth.slice(7));if(error||!data?.user?.id)return answer({ok:false},401);
 const role=await user.rpc('est_admin');if(role.error||role.data!==true)return answer({ok:false},403);
 try{
 const body=await req.json();if(!body||Object.keys(body).some(k=>k!=='prolongation_id'))return answer({ok:false},400);
 const db=createClient(url,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false}});
 return answer(await processConfirmation({db,id:body.prolongation_id,admin:data.user.id,apiKey:Deno.env.get('RESEND_API_KEY')!}));
 }catch{return answer({ok:false},503);}
});
