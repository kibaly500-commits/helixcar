/* Dossier professionnel manquant : espace ouvert pour régularisation, sans droits métier implicites. */
(function(){
'use strict';
const el=id=>document.getElementById(id);
let generation=0,adminGeneration=0,lecture=null,envoi=false;
const EXTS={'application/pdf':'pdf','image/jpeg':'jpg','image/png':'png'};
const VIDEOS=['video/mp4','video/quicktime','video/webm'];
function noeud(tag,texte,classe){const n=document.createElement(tag);if(texte!=null)n.textContent=texte;if(classe)n.className=classe;return n;}
function bouton(t,fn,classe='btn btn-outline'){const b=noeud('button',t,classe);b.type='button';b.onclick=fn;return b;}
function meme(session){return currentRole==='convoyeur'&&window._currentConvoyeur?.id===session.id&&generation===session.generation;}
async function lire(adminId){const r=await sbAuth.rpc(adminId?'hc_dossier_partenaire_admin':'hc_dossier_partenaire',adminId?{p_partenaire:adminId,p_categorie:null}:{p_categorie:null});if(r.error||!r.data?.ok)throw Error('LECTURE');return r.data;}
function notice(z,d,profil=false){
 z.replaceChildren();if(d.dossier_complet){z.hidden=true;return;}z.hidden=false;
 const titres=(d.manquants||[]).map(x=>x.libelle);
 z.append(noeud('strong','Dossier professionnel à compléter'),noeud('p',titres.length?titres.join(' · '):'Vos justificatifs doivent être complétés.'));
 z.append(noeud('p','Votre compte reste accessible. Les nouvelles missions qui nécessitent les pièces manquantes ne sont pas disponibles ; vos missions et avis passés sont conservés.'));
 if(!profil)z.append(bouton('Compléter mon dossier',()=>{showPage('convoyeur-profil');setTimeout(()=>el('hc-dossier-partenaire')?.scrollIntoView({block:'start'}),150);},'btn btn-primary btn-sm'));
}
function zoneNotice(page){let z=page?.querySelector('[data-hc-dossier-notice]');if(!z&&page){z=noeud('div',null,'hc-dossier-alerte');z.dataset.hcDossierNotice='';z.hidden=true;page.prepend(z);}return z;}
async function utilisateur(session){const r=await sbAuth.auth.getSession();if(!meme(session)||r.error||r.data?.session?.user?.id!==session.uid)throw Error('Session expirée. Reconnectez-vous.');return r.data.session;}
async function verifierFichier(f){
 if(!f||!EXTS[f.type]||f.size<1||f.size>10485760)throw Error('Choisissez un PDF, JPG ou PNG de 10 Mo maximum.');
 const a=new Uint8Array(await f.slice(0,12).arrayBuffer());
 const bon=f.type==='application/pdf'?a.length>=5&&String.fromCharCode(...a.slice(0,5))==='%PDF-':f.type==='image/jpeg'?a[0]===255&&a[1]===216&&a[2]===255:a[0]===137&&a[1]===80&&a[2]===78&&a[3]===71;
 if(!bon)throw Error('Le contenu du fichier ne correspond pas au format annoncé.');
}
async function deposerDocument(session,p,f){
 await verifierFichier(f);await utilisateur(session);
 const chemin=session.id+'/dossier/'+p.code+'-'+crypto.randomUUID()+'.'+EXTS[f.type];
 const u=await sbAuth.storage.from('convoyeurs-documents').upload(chemin,f,{contentType:f.type,upsert:false});if(u.error)throw Error('Impossible de déposer ce fichier. Réessayez.');
 await utilisateur(session);
 const r=await sbAuth.rpc('hc_enregistrer_piece_partenaire',{p_code:p.code,p_chemin:chemin});if(r.error||r.data===false||r.data?.ok===false)throw Error('Le document n’a pas été enregistré. Réessayez.');
}
async function ouvrirPiece(p){
 if(!p.presente||!p.chemin)return;
 const onglet=window.open('','_blank');try{
   let url;
   if(p.format==='prive'){const r=await sbAuth.storage.from('convoyeurs-documents').createSignedUrl(p.chemin,300);if(r.error||!r.data?.signedUrl)throw Error('SIGNATURE');url=r.data.signedUrl;}
   else if(p.format==='historique'){
     const ref=String(p.chemin);if(/^https:\/\//.test(ref)){const u=new URL(ref);if(u.origin!==new URL(SUPABASE_URL).origin||!u.pathname.startsWith('/storage/v1/object/public/document/'))throw Error('URL');url=u.href;}
     else {const r=await sbAuth.storage.from('document').createSignedUrl(ref,300);if(r.error||!r.data?.signedUrl)throw Error('URL');url=r.data.signedUrl;}
   }else if(p.format==='video'){const r=await sbAuth.storage.from('candidatures-videos').createSignedUrl(p.chemin,300);if(r.error||!r.data?.signedUrl)throw Error('SIGNATURE');url=r.data.signedUrl;}
   else throw Error('FORMAT');
   if(onglet){onglet.opener=null;onglet.location=url;}else window.open(url,'_blank','noopener,noreferrer');
 }catch(e){if(onglet)onglet.close();alert('Impossible de consulter ce document pour le moment.');}
}
async function dureeVideo(f){
 if(!f||!VIDEOS.includes(f.type)||!f.size||f.size>314572800)throw Error('Choisissez une vidéo MP4, MOV ou WebM de 300 Mo maximum.');
 const url=URL.createObjectURL(f);try{return await new Promise((ok,non)=>{const v=document.createElement('video');let fini=false;const fin=(d)=>{if(fini)return;fini=true;clearTimeout(t);v.removeAttribute('src');v.load();if(Number.isFinite(d)&&d>0&&d<=120)ok(d);else non(Error('Vidéo illisible ou supérieure à 2 minutes.'));};const t=setTimeout(()=>fin(null),15000);v.preload='metadata';v.onloadedmetadata=()=>fin(v.duration);v.onerror=()=>fin(null);v.src=url;});}finally{URL.revokeObjectURL(url);}
}
async function video(session,f,msg){
 const duree=await dureeVideo(f);
 const api=async(action,corps={})=>{await utilisateur(session);const r=await sbAuth.functions.invoke('candidature-video',{body:{action,...corps}});return r.error||!r.data?.ok?{erreur:r.data?.message||'Vérification vidéo indisponible.'}:r.data;};
 msg.textContent='Préparation de votre vidéo…';
 const a=await api('autoriser',{mime:f.type,taille_octets:f.size,duree_secondes:duree});
 if(a.erreur)throw Error(a.erreur);
 if(a.deja_confirmee)throw Error('Une ancienne vidéo est déjà enregistrée. Contactez HelixCar pour la remplacer si elle est indisponible.');
 if(!a.chemin||!a.token||a.bucket!=='candidatures-videos')throw Error('Autorisation incomplète.');
 const up=window.HCEnvoyerVideoPartenaire?await HCEnvoyerVideoPartenaire(f,f.type,a,api,n=>{if(meme(session))msg.textContent='Envoi de la vidéo : '+n+' %';},()=>meme(session)):{indisponible:true};
 if(up.annule)throw Error('Envoi interrompu.');
 if(up.indisponible){await utilisateur(session);const r=await sbAuth.storage.from('candidatures-videos').uploadToSignedUrl(a.chemin,a.token,f,{contentType:f.type,upsert:false});if(r.error)throw Error('Envoi interrompu. Réessayez.');}else if(up.erreur||!up.ok)throw Error(up.erreur||'Envoi interrompu.');
 msg.textContent='Vérification serveur de la vidéo…';
 const c=await api('confirmer');if(c.erreur)throw Error(c.erreur);
}
function renduProfil(page,d,session){
 let card=el('hc-dossier-partenaire');if(!card){card=noeud('section',null,'card hc-dossier-partenaire');card.id='hc-dossier-partenaire';page.prepend(card);}
 card.replaceChildren(noeud('h3','Mon dossier professionnel'));
 const z=noeud('div',null,'hc-dossier-alerte');card.append(z);notice(z,d,true);
 if(d.dossier_complet)card.append(noeud('p','Toutes les pièces requises sont renseignées. Leur validité peut être contrôlée par HelixCar.','hc-dossier-muted'));
 for(const p of d.pieces||[]){
  const ligne=noeud('div',null,'hc-dossier-piece'),head=noeud('div',null,'hc-dossier-piece-head');head.append(noeud('strong',p.libelle),noeud('small',p.presente?'Fourni':p.obligatoire?'À transmettre':'Facultatif',p.presente?'hc-dossier-ok':p.obligatoire?'hc-dossier-attendu':'hc-dossier-muted'));ligne.append(head);
  const actions=noeud('div',null,'hc-dossier-piece-actions');ligne.append(actions);
  if(p.presente&&p.chemin)actions.append(bouton('Consulter',()=>ouvrirPiece(p),'btn btn-sm btn-outline'));
  if(p.video_reprise_admin===true){ligne.append(noeud('p','Votre vidéo nécessite une intervention HelixCar. Contactez-nous pour la régulariser.','hc-dossier-muted'));}
  else if(['identite','permis','kbis','rcpro','video'].includes(p.code)&&(!p.presente||p.code!=='video')){
   const input=noeud('input');input.type='file';input.accept=p.code==='video'?'video/mp4,video/quicktime,video/webm':'application/pdf,image/jpeg,image/png';input.hidden=true;input.setAttribute('aria-label','Déposer '+p.libelle);
   const msg=noeud('p',null,'hc-dossier-muted');msg.setAttribute('role','status');
   const b=bouton(p.presente?'Remplacer':'Déposer',()=>input.click(),'btn btn-sm btn-outline');actions.append(b,input);ligne.append(msg);
   input.onchange=async()=>{const f=input.files?.[0];if(!f||envoi||!meme(session))return;envoi=true;b.disabled=true;msg.textContent='Enregistrement…';try{if(p.code==='video')await video(session,f,msg);else await deposerDocument(session,p,f);await utilisateur(session);const courant=await lire();if(!meme(session))return;const conf=(courant.pieces||[]).find(x=>x.code===p.code);if(!conf?.presente)throw Error('Le fichier a été transmis, mais la réception n’est pas encore confirmée.');renduProfil(page,courant,session);}catch(e){if(meme(session))msg.textContent=e.message||'Enregistrement impossible.';}finally{envoi=false;b.disabled=false;input.value='';}};
  }
  card.append(ligne);
 }
 window.HCRenouvellementV59?.partner(card,session,()=>meme(session));
}
// V233 : habillage du sélecteur natif uniquement ; le handler d'envoi existant reste intact.
let portraitObserver=null, portraitPage=null;
function retirerHabillagePortrait(){portraitObserver?.disconnect();portraitObserver=null;portraitPage=null;}
function actualiserHabillagePortrait(page){
 const box=page?.querySelector('#hc-portrait'), input=box?.querySelector('input[type="file"]');
 if(!box||!input)return;
 const image=box.querySelector('img');
 let controle=box.querySelector('.hc-portrait-select-v233'), action=controle?.querySelector('button');
 if(!action){
  controle=noeud('div',null,'hc-portrait-select-v233');
  action=bouton('Choisir une photo',()=>{if(!input.disabled)input.click();},'btn btn-outline btn-sm');
  action.setAttribute('aria-label','Choisir une photo de profil professionnelle');
  controle.append(action);
  input.after(controle);
  input.hidden=true;
  box.classList.add('hc-portrait-ui-v233');
 }
 const texte=image&&!image.hidden?'Remplacer ma photo':'Choisir une photo';
 if(action.textContent!==texte){action.textContent=texte;action.setAttribute('aria-label',texte+' de profil professionnelle');}
 if(action.disabled!==input.disabled)action.disabled=input.disabled;
}
function suivreHabillagePortrait(page){
 if(portraitPage!==page){
  retirerHabillagePortrait();portraitPage=page;
  portraitObserver=new MutationObserver(()=>{if(portraitPage===page&&currentRole==='convoyeur')actualiserHabillagePortrait(page);});
  portraitObserver.observe(page,{childList:true,subtree:true,attributes:true,attributeFilter:['disabled','hidden']});
 }
 actualiserHabillagePortrait(page);
}
async function ouvrir(pageId){
 if(pageId!=='convoyeur-profil'||currentRole!=='convoyeur')retirerHabillagePortrait();
 if(currentRole!=='convoyeur'||!window._currentConvoyeur?.id)return;
 if(envoi)return;
 const page=el('page-'+pageId);if(!page)return;
 const isProfil=pageId==='convoyeur-profil',isCible=isProfil||['convoyeur-dashboard','convoyeur-opportunites','convoyeur-missions'].includes(pageId);if(!isCible)return;
 if(isProfil)suivreHabillagePortrait(page);
 const ticket={id:window._currentConvoyeur.id,uid:window._currentConvoyeur.auth_user_id,generation:++generation};
 try{const d=await lire();if(!meme(ticket))return;lecture=d;if(isProfil)renduProfil(page,d,ticket);else {notice(zoneNotice(page),d);window.HCRenouvellementV59?.notice(page,()=>meme(ticket),()=>showPage('convoyeur-profil'));}}
 catch(e){if(!meme(ticket))return;const z=zoneNotice(page);z.hidden=false;z.textContent='Impossible de vérifier vos justificatifs pour le moment. Réessayez en ouvrant Mon profil.';}
}
async function afficherAdmin(id,c){
 const ticket=++adminGeneration;
 const cible=el('hc-dossier-etat-admin');if(!cible)return;
 try{const d=await lire(id);if(ticket!==adminGeneration||currentRole!=='admin'||el('hc-dossier-etat-admin')!==cible||!cible.closest('.modal-overlay.open'))return;
  cible.replaceChildren();const z=noeud('div',null,'hc-dossier-alerte');cible.append(z);
  if(d.dossier_complet)z.hidden=true;else{z.append(noeud('strong','Pièces requises manquantes'),noeud('p',(d.manquants||[]).map(x=>x.libelle).join(' · ')),noeud('p','Le partenaire doit régulariser son dossier avant les nouvelles missions concernées.'));}
  for(const p of d.pieces||[]){const ligne=noeud('div',null,'hc-dossier-piece');ligne.append(noeud('strong',p.libelle));if(p.presente&&p.chemin)ligne.append(bouton('Consulter',()=>ouvrirPiece(p),'btn btn-sm btn-outline'));else ligne.append(noeud('span',p.obligatoire?'Pièce requise manquante':'Facultatif · non fourni',p.obligatoire?'hc-dossier-attendu':'hc-dossier-muted'));cible.append(ligne);}
  window.HCRenouvellementV59?.admin(cible,id,()=>ticket===adminGeneration&&currentRole==='admin'&&el('hc-dossier-etat-admin')===cible&&cible.closest('.modal-overlay.open'));
 }catch(e){if(el('hc-dossier-etat-admin')===cible)cible.textContent='Vérification des pièces indisponible. Réouvrez le profil.';}
}
window.addEventListener('hc-session-fermee',()=>{generation++;lecture=null;envoi=false;retirerHabillagePortrait();});
window.HCDossierPartenaire={ouvrir,afficherAdmin,ouvrirPiece};
})();
