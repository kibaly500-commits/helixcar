const ORIGIN='https://helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app',MID='f82da59b-bf39-4d38-81c4-df25ba31ad32',BUCKET='penalites-recette-v188',MAX=10*1024*1024;
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const pdf=b=>b?.length>=8&&b[0]===37&&b[1]===80&&b[2]===68&&b[3]===70&&b[4]===45;
const digest=async b=>[...new Uint8Array(await crypto.subtle.digest('SHA-256',b))].map(x=>x.toString(16).padStart(2,'0')).join('');
function decode(s){if(typeof s!=='string'||s.length>Math.ceil(MAX/3)*4+4||!/^[A-Za-z0-9+/]+={0,2}$/.test(s))throw Error('INVALID_PDF');return Uint8Array.from(atob(s),x=>x.charCodeAt(0));}
export async function handle(sb,req){
 const origin=req.headers.get('origin'),allowed=origin===ORIGIN;
 const headers={'Content-Type':'application/json','Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'apikey, authorization, content-type, x-client-info','Vary':'Origin'};if(allowed)headers['Access-Control-Allow-Origin']=ORIGIN;
 const reply=(v,status=200)=>new Response(JSON.stringify(v),{status,headers});
 if(req.method==='OPTIONS')return new Response(null,{status:allowed?204:403,headers});if(!allowed||req.method!=='POST')return reply({ok:false,code:'QA_ONLY'},403);
 const token=req.headers.get('authorization')?.match(/^Bearer (\S+)$/i)?.[1];if(!token)return reply({ok:false,code:'AUTH'},401);
 let actor;try{const u=await sb.auth.getUser(token);if(u.error||!UUID.test(u.data?.user?.id??''))throw Error('AUTH');actor=u.data.user.id;}catch{return reply({ok:false,code:'AUTH'},401);}
 let body;try{if(Number(req.headers.get('content-length'))>Math.ceil(MAX/3)*4+4096)throw Error('LIMIT');body=await req.json();}catch{return reply({ok:false,code:'INVALID'},400);}
 if(!body||body.mission!==MID)return reply({ok:false,code:'QA_ONLY'},403);
 async function rpc(name,args){let r=await sb.rpc(name,args);if(r.error)throw Error('PERSISTENCE');return r.data;}
 try{
  if(body.action==='upload'){
   if(Object.keys(body).some(k=>!['action','mission','proof_id','base64'].includes(k))||!UUID.test(body.proof_id??''))return reply({ok:false,code:'INVALID'},400);
   if(await rpc('hc_penalite_preuve_perimetre_qa_v188',{p_uid:actor,p_role:'partenaire'})!==true)return reply({ok:false,code:'QA_ONLY'},403);
   let data;try{data=decode(body.base64);if(!pdf(data)||data.length>MAX)throw Error('INVALID_PDF');}catch{return reply({ok:false,code:'INVALID_PDF'},400);}
   const hash=await digest(data),path=MID+'/'+body.proof_id+'.pdf';const bucket=sb.storage.from(BUCKET);const up=await bucket.upload(path,data,{contentType:'application/pdf',upsert:false});
   if(up.error){const existing=await bucket.download(path);if(existing.error||!existing.data||await digest(new Uint8Array(await existing.data.arrayBuffer()))!==hash)return reply({ok:false,code:'UPLOAD_NOT_CONFIRMED'},409);}
   const confirmed=await rpc('hc_penalite_preuve_inscrire_qa_v188',{p_uid:actor,p_id:body.proof_id,p_sha:hash,p_size:data.length});if(!confirmed?.ok)return reply({ok:false,code:'UPLOAD_NOT_CONFIRMED'},409);return reply({ok:true,id:confirmed.id});
  }
  if(body.action==='view'){
   if(Object.keys(body).some(k=>!['action','mission','dossier_id'].includes(k))||!UUID.test(body.dossier_id??''))return reply({ok:false,code:'INVALID'},400);
   const path=await rpc('hc_penalite_preuve_chemin_qa_v188',{p_uid:actor,p_dossier:body.dossier_id});if(typeof path!=='string'||!path.startsWith(MID+'/')||!UUID.test(path.slice(MID.length+1,-4))||!path.endsWith('.pdf'))return reply({ok:false,code:'QA_ONLY'},403);
   const r=await sb.storage.from(BUCKET).createSignedUrl(path,120);if(r.error||!r.data?.signedUrl)throw Error('NO_LINK');return reply({ok:true,url:r.data.signedUrl});
  }
  return reply({ok:false,code:'INVALID'},400);
 }catch{return reply({ok:false,code:'UNAVAILABLE'},503);}
}
