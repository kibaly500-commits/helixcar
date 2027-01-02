/* Liens des confirmations de demande : une référence opaque, un rôle explicite. */
(function(root){
'use strict';
const REF=/^HC-\d{4}-\d{4,8}$/;
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const FIELDS=Object.freeze({client:'demande_client',admin:'demande_admin'});
function route(role,ref){
 if(!Object.hasOwn(FIELDS,role)||typeof ref!=='string'||!REF.test(ref))return {present:true,valid:false};
 const query=FIELDS[role]+'='+encodeURIComponent(ref);
 return Object.freeze({present:true,valid:true,role,ref,dashboard:'dashboard.html?'+query,login:'index.html?connexion=1&'+query});
}
function parse(search,login=false){
 const p=new URLSearchParams(search||''),client=p.getAll(FIELDS.client),admin=p.getAll(FIELDS.admin);
 if(!client.length&&!admin.length)return {present:false,valid:false};
 const role=client.length===1&&!admin.length?'client':admin.length===1&&!client.length?'admin':null;
 const invalid={present:true,valid:false};
 if(!role||[...p.keys()].some(k=>k!==FIELDS[role]&&!(login&&k==='connexion')))return invalid;
 if(login&&(p.getAll('connexion').length!==1||p.get('connexion')!=='1'))return invalid;
 return route(role,p.get(FIELDS[role]));
}
async function resolve({route:r,db,roles,active}){
 if(!r?.valid||!Array.isArray(roles)||!roles.includes(r.role)||!active())return {kind:'denied'};
 try{
  const table=r.role==='client'?'v_mes_demandes':'clients';
  const reply=await db.from(table).select('id,numero_client').eq('numero_client',r.ref).limit(2);
  if(!active())return {kind:'stale'};
  if(reply.error)return {kind:['42501','PGRST301','PGRST302'].includes(String(reply.error.code))||[401,403].includes(Number(reply.status))?'denied':'technical'};
  if(!Array.isArray(reply.data))return {kind:'technical'};
  if(reply.data.length!==1||reply.data[0]?.numero_client!==r.ref||!UUID.test(String(reply.data[0]?.id||'')))return {kind:'denied'};
  return {kind:'found',id:reply.data[0].id};
 }catch(_){return {kind:active()?'technical':'stale'};}
}
// Read exactly one authorised dossier; no full-list dependency or anonymous fallback.
async function adminRecap({id,ref=null,db,active,wait=(ms)=>new Promise(resolve=>setTimeout(resolve,ms))}){
 if(!UUID.test(String(id||''))||(ref!==null&&!REF.test(ref))||!active())return {kind:'denied'};
 const stale=()=>{if(!active())throw new Error('STALE');};
 let stage='client';
 const retryable=e=>['StorageUnknownError','AbortError','TypeError'].includes(e?.name)||[408,429,500,502,503,504].includes(Number(e?.status??e?.statusCode))||/failed to fetch|network|load failed|timeout|fetch failed/i.test(e?.message||'');
 async function read(fn){
  for(let n=0;n<3;n++){stale();let reply;try{reply=await fn();}catch(e){reply={error:e};}stale();
   if(reply&&!reply.error&&Array.isArray(reply.data))return reply.data;
   const e=reply?.error||new Error('INVALID_RESPONSE');if(!(retryable(e)||[408,429,500,502,503,504].includes(Number(reply?.status)))||n===2)throw e;await wait([300,750][n]);}
 }
 try{
  const c=await read(()=>db.from('clients').select('*').eq('id',id).limit(2));
  if(c.length!==1||c[0]?.id!==id||(ref!==null&&c[0]?.numero_client!==ref))return {kind:'denied'};
  stage='vehicules';let vehicles=[],vehIds=new Set();for(let off=0;off<10000;off+=100){const p=await read(()=>db.from('vehicules').select('*').eq('dossier_id',id).order('position',{ascending:true}).order('id',{ascending:true}).range(off,off+99));for(const v of p){if(v?.dossier_id!==id||!UUID.test(String(v?.id||''))||vehIds.has(v.id))return {kind:'denied'};vehIds.add(v.id);}vehicles.push(...p);if(p.length<100)break;if(off===9900)throw Error('TOO_MANY_VEHICLES');}
  stage='devis';const devis=await read(()=>db.from('devis').select('*').eq('client_id',id).order('date_generation',{ascending:false}).order('id',{ascending:false}).limit(1));
  if(devis.length>1||devis.some(d=>d?.client_id!==id))return {kind:'denied'};
  stage='informations';const infos=await read(()=>db.rpc('informations_demande',{p_client_id:id}));
  stale();return {kind:'found',client:c[0],vehicles,devis:devis[0]||null,infos};
 }catch(e){return active()?{kind:'technical',stage}:{kind:'stale'};}
}
const api=Object.freeze({parse,route,resolve,adminRecap});
if(typeof module==='object'&&module.exports){module.exports=api;return;}
if(!root.HCRequestDeepLink)root.HCRequestDeepLink=api;
})(typeof window==='object'?window:globalThis);
