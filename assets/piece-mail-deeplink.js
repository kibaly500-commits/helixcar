/* Le lien identifie une pièce, pas un droit d’accès. Le serveur vérifie rôle et propriétaire. */
(function(root){
'use strict';
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const roles=Object.freeze({client:'document_piece_client',partenaire:'document_piece_partenaire',admin:'document_piece_admin'});
function route(role,id){
 if(!Object.hasOwn(roles,role)||typeof id!=='string'||!UUID.test(id))return {present:true,valid:false};
 const query=roles[role]+'='+encodeURIComponent(id.toLowerCase());
 return Object.freeze({present:true,valid:true,role,id:id.toLowerCase(),dashboard:'dashboard.html?'+query,login:'index.html?connexion=1&'+query});
}
function parse(search,login=false){
 const p=new URLSearchParams(search||''),found=Object.entries(roles).flatMap(([role,key])=>p.getAll(key).map(id=>({role,key,id})));
 if(!found.length)return {present:false,valid:false};
 if(found.length!==1)return {present:true,valid:false};
 const {role,key,id}=found[0];
 if([...p.keys()].some(k=>k!==key&&!(login&&k==='connexion'))||login&&(p.getAll('connexion').length!==1||p.get('connexion')!=='1'))return {present:true,valid:false};
 return route(role,id);
}
function deniedError(e,status){return ['42501','PGRST301','PGRST302'].includes(String(e?.code))||[401,403].includes(Number(status));}
async function resolve({route:r,db,roles:granted,active}){
 if(!r?.valid||!Array.isArray(granted)||!granted.includes(r.role)||!active())return {kind:'denied'};
 try{
  const x=await db.rpc('hc_piece_mail_cible_v404',{p_piece:r.id,p_role:r.role});
  if(!active())return {kind:'stale'};if(x.error)return {kind:deniedError(x.error,x.status)?'denied':'technical'};
  if(!Array.isArray(x.data))return {kind:'technical'};
  const c=x.data[0];if(x.data.length!==1||c?.id!==r.id||c.role!==r.role||!UUID.test(c.client_id??'')||(c.mission_id!==null&&!UUID.test(c.mission_id??''))||typeof c.reference!=='string'||!c.reference||typeof c.closed!=='boolean'||typeof c.replaced!=='boolean'||typeof c.generic_revision!=='boolean'||typeof c.own!=='boolean'||r.role!=='admin'&&!c.own)return {kind:'denied'};
  const y=await db.from('pieces_mission').select('id,client_id,mission_id,nom,libelle,etat,commentaire,categorie,auteur_role,auteur,obligatoire,created_at').eq('id',r.id).limit(2);
  if(!active())return {kind:'stale'};if(y.error)return {kind:deniedError(y.error,y.status)?'denied':'technical'};
  if(!Array.isArray(y.data))return {kind:'technical'};
  const p=y.data[0];if(y.data.length!==1||p?.id!==c.id||p.client_id!==c.client_id||p.mission_id!==c.mission_id||!['recu','valide','a_corriger','remplace'].includes(p.etat))return {kind:'denied'};
  let titre=null;
  if(r.role==='client'&&c.own&&!c.closed&&!c.replaced&&!c.generic_revision&&p.etat==='a_corriger'&&p.mission_id===null){
   const z=await db.rpc('hc_titre_mail_cible_v406',{p_piece:p.id});if(!active())return {kind:'stale'};
   if(z.error||!Array.isArray(z.data))return {kind:z.error&&deniedError(z.error,z.status)?'denied':'technical'};
   if(z.data.length){const t=z.data[0];if(z.data.length!==1||t?.piece_id!==p.id||t.client_id!==p.client_id||!UUID.test(t.devis_id??'')||!UUID.test(t.vehicule_id??'')||!Number.isInteger(t.version)||t.version<1||!['aller','retour'].includes(t.lot)||typeof t.libelle!=='string'||!t.libelle)return {kind:'denied'};titre=t;}
  }
  return {kind:'found',context:c,piece:p,titre};
 }catch{return {kind:active()?'technical':'stale'};}
}
function actions(result,role,actor){
 const c=result?.context,p=result?.piece;if(result?.kind!=='found'||c?.role!==role||!p)return {consult:false,validate:false,correction:false,revision:false,mission:false};
 const writable=!c.closed&&!c.replaced&&p.etat!=='remplace';
 return Object.freeze({consult:true,validate:role==='admin'&&writable&&p.etat!=='valide',correction:role==='admin'&&writable,revision:role!=='admin'&&writable&&c.own===true&&p.auteur===actor&&p.etat==='a_corriger'&&(c.generic_revision===true||role==='client'&&result.titre?.piece_id===p.id),mission:role!=='admin'&&writable&&p.etat==='a_corriger'&&!c.generic_revision&&c.mission_id!==null});
}
const api=Object.freeze({route,parse,resolve,actions});
if(typeof module==='object'&&module.exports){module.exports=api;return;}
if(!root.HCPieceMailDeepLink)root.HCPieceMailDeepLink=api;
})(typeof window==='object'?window:globalThis);
