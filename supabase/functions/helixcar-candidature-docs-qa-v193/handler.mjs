const ORIGIN='https://helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
const QA='helixcarpro+qa-private-candidature-v193@gmail.com',BUCKET='convoyeurs-documents',MAX=10*1024*1024;
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i,HEX=/^[0-9a-f]{64}$/;
export function detectedMime(b){
 if(b.length>=5&&b[0]===37&&b[1]===80&&b[2]===68&&b[3]===70&&b[4]===45)return 'application/pdf';
 if(b.length>=8&&[137,80,78,71,13,10,26,10].every((v,i)=>b[i]===v))return 'image/png';
 if(b.length>=3&&b[0]===255&&b[1]===216&&b[2]===255)return 'image/jpeg';
 return null;
}
async function sha(b){return [...new Uint8Array(await crypto.subtle.digest('SHA-256',b))].map(x=>x.toString(16).padStart(2,'0')).join('');}
const bytes64=s=>{if(typeof s!=='string'||s.length>Math.ceil(MAX/3)*4+4||!/^[A-Za-z0-9+/]+={0,2}$/.test(s))throw Error('INVALID_FILE');const v=atob(s);return Uint8Array.from(v,x=>x.charCodeAt(0));};
export async function handle(sb,req){
 const origin=req.headers.get('origin'),allowed=origin===ORIGIN;
 const headers={'Content-Type':'application/json','Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'apikey, authorization, content-type, x-client-info','Vary':'Origin'};
 if(allowed)headers['Access-Control-Allow-Origin']=ORIGIN;
 const reply=(data,status=200)=>new Response(JSON.stringify(data),{status,headers});
 if(req.method==='OPTIONS')return new Response(null,{status:allowed?204:403,headers});
 if(!allowed||req.method!=='POST')return reply({ok:false,code:'QA_ONLY'},403);
 let body;try{body=await req.json()}catch{return reply({ok:false,code:'INVALID'},400);}
 if(!body||typeof body.id!=='string'||!UUID.test(body.id)||typeof body.secret!=='string'||!HEX.test(body.secret)||body.email!==QA)return reply({ok:false,code:'QA_ONLY'},403);
 const hash=await sha(new TextEncoder().encode(body.secret));
 const common={p_id:body.id,p_hash:hash};
 async function call(name,args){let r=await sb.rpc(name,args);if(r.error)throw Error('PERSISTENCE');return r.data;}
 try{
  if(body.action==='reserve'){
   if(Object.keys(body).some(k=>!['action','id','secret','email'].includes(k)))return reply({ok:false,code:'INVALID'},400);
   const v=await call('hc_candidature_privee_reserver_qa_v193',{...common,p_email:QA});return reply(v||{ok:false,code:'REFUS'},v?.ok?200:409);
  }
  if(body.action==='upload'){
   if(Object.keys(body).some(k=>!['action','id','secret','email','code','mime','base64'].includes(k))||!['identite','permis','kbis','rcpro'].includes(body.code))return reply({ok:false,code:'INVALID'},400);
   let data;try{data=bytes64(body.base64)}catch{return reply({ok:false,code:'INVALID_FILE'},400);}
   const mime=detectedMime(data);if(data.length<1||data.length>MAX||!mime||mime!==body.mime)return reply({ok:false,code:'INVALID_FILE'},400);
   const digest=await sha(data);
   const p=await call('hc_candidature_privee_preparer_piece_qa_v193',{...common,p_code:body.code,p_digest:digest,p_mime:mime,p_size:data.length});
   if(!p?.ok)return reply(p||{ok:false,code:'REFUS'},409);
   const exact=new RegExp('^'+body.id+'/dossier/'+body.code+'-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\\.(pdf|jpg|png)$');
   if(typeof p.chemin!=='string'||!exact.test(p.chemin))throw Error('UNSAFE_PATH');
   if(!p.confirmed){const bucket=sb.storage.from(BUCKET);const up=await bucket.upload(p.chemin,data,{contentType:mime,upsert:false});
    if(up.error){const existing=await bucket.download(p.chemin);if(existing.error||!existing.data||await sha(new Uint8Array(await existing.data.arrayBuffer()))!==digest)return reply({ok:false,code:'UPLOAD_NOT_CONFIRMED'},409);}
   }
   const v=await call('hc_candidature_privee_confirmer_piece_qa_v193',{...common,p_code:body.code,p_digest:digest});
   return reply(v||{ok:false,code:'REFUS'},v?.ok?200:409);
  }
  if(body.action==='finalize'){
   if(Object.keys(body).some(k=>!['action','id','secret','email','videoHash','profile'].includes(k))||!HEX.test(body.videoHash??'')||!body.profile||Object.keys(body.profile).some(k=>!['prenom','nom','civilite','email','telephone','experience','activites','metiers'].includes(k)))return reply({ok:false,code:'INVALID'},400);
   const v=await call('hc_candidature_privee_finaliser_qa_v193',{...common,p_video_hash:body.videoHash,p_profile:body.profile});
   return reply(v||{ok:false,code:'REFUS'},v?.ok?200:409);
  }
  return reply({ok:false,code:'INVALID'},400);
 }catch{return reply({ok:false,code:'UNAVAILABLE'},503);}
}

