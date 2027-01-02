/* Identifiant de demande ou retour signé, jamais droit d'accès. */
(function(root){
'use strict';
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const fields=Object.freeze({document_demande_partenaire:{role:'partenaire',kind:'demande'},document_retour_admin:{role:'admin',kind:'retour'},document_retour_partenaire:{role:'partenaire',kind:'retour'}});
function route(key,id){
 if(!Object.hasOwn(fields,key)||typeof id!=='string'||!UUID.test(id))return {present:true,valid:false};
 const query=key+'='+encodeURIComponent(id.toLowerCase());
 return Object.freeze({present:true,valid:true,...fields[key],key,id:id.toLowerCase(),dashboard:'dashboard.html?'+query,login:'index.html?connexion=1&'+query});
}
function parse(search,login=false){
 const p=new URLSearchParams(search||''),found=Object.keys(fields).flatMap(key=>p.getAll(key).map(id=>({key,id})));
 if(!found.length)return {present:false,valid:false};
 if(found.length!==1)return {present:true,valid:false};
 const {key,id}=found[0];if([...p.keys()].some(k=>k!==key&&!(login&&k==='connexion'))||login&&(p.getAll('connexion').length!==1||p.get('connexion')!=='1'))return {present:true,valid:false};
 return route(key,id);
}
async function resolve({route:r,db,roles,active}){
 if(!r?.valid||!Array.isArray(roles)||!roles.includes(r.role)||!active())return {kind:'denied'};
 try{
  const x=await db.rpc('hc_doc_mail_cible_v405',{p_id:r.id,p_role:r.role,p_kind:r.kind});
  if(!active())return {kind:'stale'};if(x.error)return {kind:['42501','PGRST301','PGRST302'].includes(String(x.error.code))||[401,403].includes(Number(x.status))?'denied':'technical'};
  if(!Array.isArray(x.data))return {kind:'technical'};
  const c=x.data[0];if(x.data.length!==1||c?.id!==r.id||c.role!==r.role||c.kind!==r.kind||!UUID.test(c.demande_id??'')||!UUID.test(c.mission_id??'')||typeof c.reference!=='string'||!c.reference||typeof c.closed!=='boolean'||typeof c.historical!=='boolean'||(r.kind==='demande'?(c.demande_id!==r.id||c.retour_id!==null):c.retour_id!==r.id))return {kind:'denied'};
  return {kind:'found',context:c};
 }catch{return {kind:active()?'technical':'stale'};}
}
const api=Object.freeze({route,parse,resolve});if(typeof module==='object'&&module.exports){module.exports=api;return;}if(!root.HCReturnDocMailDeepLink)root.HCReturnDocMailDeepLink=api;
})(typeof window==='object'?window:globalThis);
