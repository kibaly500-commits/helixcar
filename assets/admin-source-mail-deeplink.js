/* Identifiants de destination, jamais des droits d'accès. Administration uniquement. */
(function(root){'use strict';
const PART=/^PART-\d{4,8}$/;
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i,REF=/^HC-\d{4}-\d{4,8}$/,QUOTE=/^DEV-\d{4}-\d{4,8}$/;
const keys=Object.freeze({recontact_admin:'recontact',candidature_admin:'candidature',devis_admin:'devis'});
const invalid=()=>({present:true,valid:false});
function route(key,id,version=null){if(!Object.hasOwn(keys,key)||typeof id!=='string')return invalid();const kind=keys[key];if(!UUID.test(id)&&!(kind==='candidature'&&PART.test(id)))return invalid();if(kind==='devis'?(!Number.isSafeInteger(version)||version<1||version>99999999):version!==null)return invalid();if(UUID.test(id))id=id.toLowerCase();const q=key+'='+encodeURIComponent(id)+(kind==='devis'?'&version_devis='+version:'');return Object.freeze({present:true,valid:true,role:'admin',kind,key,id,version,dashboard:'dashboard.html?'+q,login:'index.html?connexion=1&'+q});}
function parse(search,login=false){const p=new URLSearchParams(search||''),hits=Object.keys(keys).flatMap(key=>p.getAll(key).map(id=>({key,id})));if(!hits.length)return {present:false,valid:false};if(hits.length!==1)return invalid();const {key,id}=hits[0],quote=key==='devis_admin',versions=p.getAll('version_devis');if([...p.keys()].some(k=>k!==key&&!(quote&&k==='version_devis')&&!(login&&k==='connexion'))||login&&(p.getAll('connexion').length!==1||p.get('connexion')!=='1')||quote&&(versions.length!==1||!/^\d{1,8}$/.test(versions[0])||String(Number(versions[0]))!==versions[0]))return invalid();return route(key,id,quote?Number(versions[0]):null);}
const allowedStatus=new Set(['en_attente','liste_attente','refuse']);
const denied=(r)=>['42501','PGRST301','PGRST302'].includes(String(r?.error?.code))||[401,403].includes(Number(r?.status));
function quoteMatches(d,r){return !!d&&d.id===r.id&&d.version===r.version&&d.version_acceptee===r.version&&d.version_envoyee===r.version&&d.statut==='accepte'&&typeof d.date_acceptation==='string'&&d.date_acceptation.length>0&&d.annule_le===null&&QUOTE.test(d.reference??'')&&UUID.test(d.client_id??'')&&['en_attente','paye'].includes(d.paiement_statut)&&d.prix!==null&&d.prix!==''&&Number.isFinite(Number(d.prix))&&Number(d.prix)>=0;}
async function resolve({route:r,db,roles,active}){
 if(!r?.valid||!Array.isArray(roles)||!roles.includes('admin')||!active())return {kind:'denied'};
 try{
  const pick=r.kind==='recontact'?['recontacts','id,created_at,prenom,nom,telephone,email,profil,motif,message']:r.kind==='candidature'?['convoyeurs','*']:r.kind==='devis'?['devis','id,client_id,reference,version,version_acceptee,version_envoyee,statut,paiement_statut,prix,date_acceptation,annule_le']:null;if(!pick)return {kind:'denied'};
  const keyField=r.kind==='candidature'&&PART.test(r.id)?'numero_partenaire':'id';const x=await db.from(pick[0]).select(pick[1]).eq(keyField,r.id).limit(2);if(!active())return {kind:'stale'};if(x.error)return {kind:denied(x)?'denied':'technical'};if(!Array.isArray(x.data))return {kind:'technical'};if(x.data.length!==1||x.data[0]?.[keyField]!==r.id||!UUID.test(x.data[0]?.id??''))return {kind:'denied'};const row=x.data[0];
  if(r.kind==='recontact')return {kind:'found',row};if(r.kind==='candidature')return allowedStatus.has(row.statut)?{kind:'found',row}:{kind:'changed'};
  if(!quoteMatches(row,r))return {kind:'changed'};
  const c=await db.from('clients').select('id,numero_client').eq('id',row.client_id).limit(2);if(!active())return {kind:'stale'};if(c.error)return {kind:denied(c)?'denied':'technical'};if(!Array.isArray(c.data))return {kind:'technical'};if(c.data.length!==1||c.data[0]?.id!==row.client_id||!REF.test(c.data[0]?.numero_client??''))return {kind:'denied'};return {kind:'found',row,client:c.data[0]};
 }catch{return {kind:active()?'technical':'stale'};}
}
const api=Object.freeze({route,parse,resolve,quoteMatches});if(typeof module==='object'&&module.exports){module.exports=api;return;}if(!root.HCAdminSourceMailDeepLink)root.HCAdminSourceMailDeepLink=api;
})(typeof window==='object'?window:globalThis);
