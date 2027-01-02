/* Le dossier est opaque : authentification et propriété restent côté serveur. */
(function(root){
'use strict';
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
function route(id){
 if(typeof id!=='string'||!UUID.test(id))return {present:true,valid:false};
 const query='documents_dossier='+encodeURIComponent(id.toLowerCase());
 return Object.freeze({present:true,valid:true,role:'client',id:id.toLowerCase(),dashboard:'dashboard.html?'+query,login:'index.html?connexion=1&'+query});
}
function parse(search,login=false){
 const p=new URLSearchParams(search||''),ids=p.getAll('documents_dossier');
 if(!ids.length)return {present:false,valid:false};
 if(ids.length!==1||[...p.keys()].some(k=>k!=='documents_dossier'&&!(login&&k==='connexion'))||login&&(p.getAll('connexion').length!==1||p.get('connexion')!=='1'))return {present:true,valid:false};
 return route(ids[0]);
}
async function resolve({route:r,db,roles,active}){
 if(!r?.valid||!Array.isArray(roles)||!roles.includes('client')||!active())return {kind:'denied'};
 try{
  const result=await db.rpc('hc_documents_dossier_cible_v401',{p_client_id:r.id});
  if(!active())return {kind:'stale'};
  if(result.error)return {kind:['42501','PGRST301','PGRST302'].includes(String(result.error.code))||[401,403].includes(Number(result.status))?'denied':'technical'};
  if(!Array.isArray(result.data))return {kind:'technical'};
  const c=result.data[0];if(result.data.length!==1||c?.client_id!==r.id||c.mission_id!==null||c.type_mission!=='demande'||typeof c.reference!=='string'||!c.reference||typeof c.lecture_seule!=='boolean')return {kind:'denied'};
  return {kind:'found',context:c};
 }catch{return {kind:active()?'technical':'stale'};}
}
const api=Object.freeze({parse,route,resolve});
if(typeof module==='object'&&module.exports){module.exports=api;return;}
if(!root.HCDocumentMailDeepLink)root.HCDocumentMailDeepLink=api;
})(typeof window==='object'?window:globalThis);
