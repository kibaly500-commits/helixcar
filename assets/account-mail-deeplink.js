/* Liens de mails vers des rubriques personnelles déjà existantes. Aucun identifiant personnel dans l'URL. */
(function(root){'use strict';
const TARGETS=Object.freeze({fidelite:{role:'client',page:'client-fidelite',section:'client-fidelite-page'},parrainage:{role:'client',page:'client-fidelite',section:'hc-referral-card'},renouvellement:{role:'partenaire',page:'convoyeur-profil',section:'hc-renouvellement-partenaire-v59'}});
function route(target){if(!Object.hasOwn(TARGETS,target))return{present:true,valid:false};const q='espace_mail='+target;return Object.freeze({present:true,valid:true,target,...TARGETS[target],dashboard:'dashboard.html?'+q,login:'index.html?connexion=1&'+q});}
function parse(search,login=false){const p=new URLSearchParams(search||''),items=p.getAll('espace_mail');if(!items.length)return{present:false,valid:false};if(items.length!==1||[...p.keys()].some(k=>k!=='espace_mail'&&!(login&&k==='connexion'))||login&&(p.getAll('connexion').length!==1||p.get('connexion')!=='1'))return {present:true,valid:false};return route(items[0]);}
function permits(r,roles,active){return r?.valid===true&&Array.isArray(roles)&&roles.includes(r.role)&&active()===true;}
const api=Object.freeze({route,parse,permits});if(typeof module==='object'&&module.exports){module.exports=api;return;}if(!root.HCAccountMailDeepLink)root.HCAccountMailDeepLink=api;
})(typeof window==='object'?window:globalThis);
