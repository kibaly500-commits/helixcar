const ORIGIN='https://helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
const QUOTE='17c3037c-c5e4-4c0e-880c-26dd193bffb8';
export async function handle(sb,req){
 const origin=req.headers.get('origin'),allowed=origin===ORIGIN;
 const headers={'Content-Type':'application/json','Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Vary':'Origin'};
 if(allowed)headers['Access-Control-Allow-Origin']=ORIGIN;
 const json=(data,status=200)=>new Response(JSON.stringify(data),{status,headers});
 if(req.method==='OPTIONS')return new Response(null,{status:allowed?204:403,headers});
 if(!allowed||req.method!=='POST')return json({ok:false,code:'QA_ONLY',message:'Recette ciblée uniquement.'},403);
 let body;try{body=await req.json()}catch{return json({ok:false,code:'BAD_REQUEST',message:'Demande invalide.'},400)}
 if(!body||Object.keys(body).some(k=>!['devis_id','scenario'].includes(k))||body.devis_id!==QUOTE||body.scenario!=='success')return json({ok:false,code:'QA_ONLY',message:'Dossier de recette non autorisé.'},403);
 const jwt=(req.headers.get('authorization')||'').replace(/^Bearer\s+/i,'').trim();
 if(!jwt)return json({ok:false,code:'UNAUTHORIZED',message:'Reconnectez-vous.'},401);
 const {data,error}=await sb.auth.getUser(jwt);
 if(error||data?.user?.id!=='76f98d6f-ac1a-4781-b8af-9972a319c8df'||String(data?.user?.email??'').toLowerCase()!=='helixcarpro+qa-v123-v196-default-url@gmail.com')return json({ok:false,code:'UNAUTHORIZED',message:'Dossier de recette non autorisé.'},401);
 const response=await sb.rpc('hc_paiement_stockage_qa_v206',{p_uid:data.user.id,p_devis_id:QUOTE});
 if(response.error||response.data?.ok!==true||response.data?.paiement_statut!=='paye'||!['PAYE','DEJA_PAYE'].includes(response.data?.code))return json({ok:false,code:'QA_REFUS',message:'La simulation n’a pas été confirmée.'},409);
 return json({ok:true,simulation:true,code:response.data.code,paiement_statut:'paye',message:'Paiement de recette confirmé. Aucun débit réel.'});
}

