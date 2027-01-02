/* Le lien contient seulement un identifiant opaque et le rôle visé, pas un droit d'accès. */
(function(root){
'use strict';
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const ROLES=Object.freeze({client:'mission_client',partenaire:'mission_partenaire',admin:'mission_admin'});
function route(role,id){
 if(!Object.hasOwn(ROLES,role)||typeof id!=='string'||!UUID.test(id))return {present:true,valid:false};
 const query=ROLES[role]+'='+encodeURIComponent(id.toLowerCase());
 return Object.freeze({present:true,valid:true,role,id:id.toLowerCase(),dashboard:'dashboard.html?'+query,login:'index.html?connexion=1&'+query});
}
function parse(search,login=false){
 const p=new URLSearchParams(search||''),found=Object.entries(ROLES).flatMap(([role,key])=>p.getAll(key).map(id=>({role,key,id})));
 if(!found.length)return {present:false,valid:false};
 if(found.length!==1)return {present:true,valid:false};
 const {role,key,id}=found[0];
 if([...p.keys()].some(k=>k!==key&&!(login&&k==='connexion'))||login&&(p.getAll('connexion').length!==1||p.get('connexion')!=='1'))return {present:true,valid:false};
 return route(role,id);
}
async function resolve({route:r,db,roles,active}){
 if(!r?.valid||!Array.isArray(roles)||!roles.includes(r.role)||!active())return {kind:'denied'};
 try{
  const result=r.role==='partenaire'?await db.rpc('hc_mission_lien_cible_v390',{p_mission:r.id,p_role:'partenaire'}):await db.from(r.role==='client'?'v_mes_missions':'missions').select('id,type_mission').eq('id',r.id).limit(2);
  if(!active())return {kind:'stale'};
  if(result.error)return {kind:['42501','PGRST301','PGRST302'].includes(String(result.error.code))||[401,403].includes(Number(result.status))?'denied':'technical'};
  if(r.role==='partenaire'){
   const d=result.data;if(!d||typeof d.code!=='string')return {kind:'technical'};
   if(d.code!=='OK')return {kind:['ACCES_REFUSE','ABSENT'].includes(d.code)?'denied':'technical'};
   if(d.role!=='partenaire'||d.id!==r.id||d.mission?.id!==r.id||!UUID.test(String(d.partenaire_id||''))||d.mission.partenaire_retenu!==true)return {kind:'denied'};
   return {kind:'found',id:r.id,type:d.mission.type_mission,mission:d.mission,partenaire_id:d.partenaire_id};
  }
  if(!Array.isArray(result.data))return {kind:'technical'};
  if(result.data.length!==1||String(result.data[0]?.id||'').toLowerCase()!==r.id)return {kind:'denied'};
  const m=result.data[0];return {kind:'found',id:r.id,type:m.type_mission||'convoyage'};
 }catch(_){return {kind:active()?'technical':'stale'};}
}
const api=Object.freeze({parse,route,resolve});
if(typeof module==='object'&&module.exports){module.exports=api;return;}
if(!root.HCMissionMailDeepLink)root.HCMissionMailDeepLink=api;
})(typeof window==='object'?window:globalThis);
