// Candidate-only entrypoint logic for a single authorized QA notification.
// This must be deployed only in an explicitly authorized test environment with JWT verification enabled.
import {processInitialQa} from './stockage-rdv-initial-worker-candidat.mjs';
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
export function createInitialQaHandler({db,apiKey,fetchFn,now}){
 return async function(req){
  if(req.method!=='POST')return new Response(null,{status:405});
  const token=req.headers.get('x-stockage-worker')||'';
  if(!/^[a-f0-9]{64}$/.test(token))return new Response(null,{status:401});
  try{
   const verified=await db.rpc('verifier_stockage_worker',{p_token:token});
   if(verified.error||verified.data!==true)return new Response(null,{status:403});
  }catch{return new Response(null,{status:403});}
  let body;try{body=await req.json()}catch{return new Response(null,{status:400});}
  if(!body||Object.keys(body).length!==1||!UUID.test(body.p_notification??''))return new Response(null,{status:400});
  try{
   const result=await processInitialQa({db,id:body.p_notification,apiKey,fetchFn,now});
   return Response.json(result,{status:result.ok?200:result.state==='not_claimed'?409:422});
  }catch{return Response.json({ok:false,state:'persistence'},{status:503});}
 };
}
