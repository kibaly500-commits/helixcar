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
const api=Object.freeze({parse,route,resolve});
if(typeof module==='object'&&module.exports){module.exports=api;return;}
if(!root.HCRequestDeepLink)root.HCRequestDeepLink=api;
})(typeof window==='object'?window:globalThis);
