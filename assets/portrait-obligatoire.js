/* Contrôle de présentation du partenaire, sans réutiliser son selfie d'état des lieux. */
(function(){
 'use strict';
 const el=id=>document.getElementById(id);
 let contexte=null, fichier=null, aperçu=null, generation=0;
 function actif(){return !!contexte;}
 function courant(c){return contexte===c&&c.generation===generation;}
 function nettoyerAperçu(){if(aperçu)URL.revokeObjectURL(aperçu);aperçu=null;fichier=null;}
 function message(t,erreur=false){const m=el('hc-gate-message');if(m){m.textContent=t;m.dataset.erreur=String(erreur);}}
 function fermer(){generation++;contexte=null;nettoyerAperçu();const g=el('hc-portrait-gate');if(g)g.hidden=true;document.body.classList.remove('hc-portrait-bloque');const app=el('app');if(app)app.inert=false;}
 async function sessionValide(c){const r=await sbAuth.auth.getSession();if(r.error||!r.data?.session?.user||r.data.session.user.id!==c.uid||!courant(c))throw Error('SESSION');return r.data.session.user;}
 async function verifier(conv,uid){
  if(!conv?.photo_profil_chemin||!uid||conv.auth_user_id!==uid)return false;
  try{const v=await sbAuth.rpc('hc_portrait_profil_valide');if(v.error||v.data!==true)return false;const r=await sbAuth.storage.from('portraits-partenaires').createSignedUrl(conv.photo_profil_chemin,300);if(r.error||!r.data?.signedUrl)return false;conv._hcPortraitSignedUrl=r.data.signedUrl;return true;}catch{return false;}
 }
 async function imageValide(f){
  if(!f||!['image/jpeg','image/png'].includes(f.type)||!f.size||f.size>5242880)throw Error('Choisissez une photo JPG ou PNG de 5 Mo maximum.');
  let largeur,hauteur;
  if(typeof createImageBitmap==='function'){const b=await createImageBitmap(f);largeur=b.width;hauteur=b.height;b.close();}
  else{const url=URL.createObjectURL(f);try{const i=new Image();i.src=url;await i.decode();largeur=i.naturalWidth;hauteur=i.naturalHeight;}finally{URL.revokeObjectURL(url);}}
  if(largeur<100||hauteur<100)throw Error('Choisissez une photo nette, de taille suffisante.');
 }
 async function choisir(e){
  const c=contexte;if(!c||c.busy)return;const seq=++c.choix;nettoyerAperçu();const img=el('hc-gate-preview');img.hidden=true;img.removeAttribute('src');el('hc-gate-placeholder').hidden=false;el('hc-gate-save').disabled=true;
  const f=e.target.files?.[0];if(!f){message('');return;}
  try{await imageValide(f);if(!courant(c)||seq!==c.choix)return;fichier=f;aperçu=URL.createObjectURL(f);img.src=aperçu;img.hidden=false;el('hc-gate-placeholder').hidden=true;el('hc-gate-save').disabled=false;message('Photo sélectionnée. Enregistrez-la pour accéder à votre espace.');}
  catch(e){if(courant(c)&&seq===c.choix)message(e.message||'Cette image ne peut pas être ouverte. Choisissez une autre photo.',true);}
 }
 async function enregistrer(){
  const c=contexte,f=fichier;if(!c||!f||c.busy)return;c.busy=true;
  const btn=el('hc-gate-save'),input=el('hc-gate-file');btn.disabled=true;input.disabled=true;btn.textContent='Enregistrement…';message('Vérification et enregistrement de votre photo…');
  try{
   await imageValide(f);await sessionValide(c);
   if(c.conv.auth_user_id!==c.uid)throw Error('PROFIL');
   const path=c.uid+'/'+crypto.randomUUID()+'.'+(f.type==='image/png'?'png':'jpg');
   const up=await sbAuth.storage.from('portraits-partenaires').upload(path,f,{contentType:f.type,upsert:false});
   if(up.error)throw up.error;
   await sessionValide(c);
   const save=await sbAuth.rpc('enregistrer_portrait',{p_chemin:path});
   if(save.error)throw save.error;
   await sessionValide(c);
   const r=await sbAuth.from('convoyeurs').select('id,auth_user_id,statut,bloque,photo_profil_chemin').eq('id',c.conv.id).maybeSingle();
   if(r.error||r.data?.auth_user_id!==c.uid||r.data?.photo_profil_chemin!==path||r.data?.statut!=='actif'||r.data?.bloque)throw Error('CONFIRMATION');
   if(!await verifier(r.data,c.uid))throw Error('CONFIRMATION');
   if(!courant(c))return;
   message('Photo enregistrée. Ouverture de votre espace…');
   const ouvert=await c.ouvrirEspace();
   if(ouvert===false&&courant(c))throw Error('OUVERTURE');
  }catch(e){if(courant(c))message(e.message==='SESSION'?'Votre session a expiré. Reconnectez-vous.':e.message==='PROFIL'?'Votre compte ne permet pas encore le dépôt de photo. Contactez HelixCar.':'La photo n’a pas pu être confirmée. Réessayez ou choisissez une autre image.',true);}
  finally{if(courant(c)){c.busy=false;btn.disabled=!fichier;input.disabled=false;btn.textContent='Enregistrer et accéder à mon espace';}}
 }
 function ouvrir(conv,uid,ouvrirEspace,autresEspaces=[]){
  fermer();
  const c={conv,uid,ouvrirEspace,generation,choix:0,busy:false};contexte=c;
  const app=el('app');if(app){app.classList.remove('visible');app.inert=true;}
  if(el('login-screen'))el('login-screen').style.display='none';
  document.body.classList.add('hc-portrait-bloque');if(el('mobile-bottom-nav'))el('mobile-bottom-nav').style.display='none';
  el('hc-portrait-gate').hidden=false;el('hc-gate-prenom').textContent=conv.prenom?'Bonjour '+conv.prenom+',':'Bonjour,';
  el('hc-gate-file').value='';el('hc-gate-file').disabled=false;el('hc-gate-file').onchange=choisir;
  const img=el('hc-gate-preview');img.hidden=true;img.removeAttribute('src');el('hc-gate-placeholder').hidden=false;
  el('hc-gate-save').disabled=true;el('hc-gate-save').textContent='Enregistrer et accéder à mon espace';el('hc-gate-save').onclick=enregistrer;
  message(conv.photo_profil_chemin?'Votre photo actuelle n’a pas pu être vérifiée. Vous pouvez réessayer ou la remplacer.':'');
  const retry=el('hc-gate-retry');retry.hidden=!conv.photo_profil_chemin;retry.onclick=async()=>{if(!courant(c)||c.busy)return;c.busy=true;retry.disabled=true;try{await sessionValide(c);if(await verifier(conv,uid)&&courant(c))await ouvrirEspace();else if(courant(c))message('Vérification impossible. Réessayez ou choisissez une nouvelle photo.',true);}catch{if(courant(c))message('Vérification impossible. Reconnectez-vous ou réessayez.',true);}finally{if(courant(c)){c.busy=false;retry.disabled=false;}}};
  const roles=el('hc-gate-autres');roles.replaceChildren();
  autresEspaces.forEach(a=>{const b=document.createElement('button');b.type='button';b.className='btn btn-outline';b.textContent=a.label;b.onclick=async()=>{if(c.busy||!courant(c))return;try{await a.ouvrir();}catch{if(courant(c))message('Cet espace est momentanément indisponible.',true);}};roles.append(b);});
  el('hc-gate-logout').onclick=()=>doLogout();el('hc-gate-titre').focus({preventScroll:true});
  window.scrollTo(0,0);
 }
 window.addEventListener('hc-session-fermee',fermer);
 window.HCPortraitGate={ouvrir,fermer,verifier,actif,imageValide};
})();
