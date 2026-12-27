/* Documents privés et contrôle final : une seule validation ouvre la facturation. */
(function(){
 'use strict';
 const esc=v=>escapeHtml(String(v??''));
 const phases={depart:'Départ',arrivee:'Arrivée',restitution_depart:'Restitution · départ',restitution_arrivee:'Restitution · arrivée'};
 const etats={recu:'Reçu',valide:'Validé',a_corriger:'À corriger',remplace:'Remplacé'};
 let active=null,version=0;
 async function rpc(name,args){const r=await sbAuth.rpc(name,args);if(r.error)throw Error(r.error.message);return r.data;}
 const button=(text,attr)=>'<button type="button" class="btn btn-outline" '+attr+'>'+text+'</button>';
 function create(title,mount){
  if(mount){
   const d=document.createElement('section');d.className='hc-suivi-inline';
   d.innerHTML='<header><h2>'+esc(title)+'</h2></header><div class="hc-suivi-content">Chargement…</div>';
   Object.defineProperty(d,'open',{get:()=>d.isConnected&&!!d.closest('.modal-overlay.open')});
   d.close=()=>{d.remove();closeModal('mission-gestion');};
   mount.replaceChildren(d);return d;
  }
  active?.close();const d=document.createElement('dialog');d.className='hc-suivi';d.innerHTML='<header><h2>'+esc(title)+'</h2>'+button('Fermer','data-suivi-close')+'</header><div class="hc-suivi-content">Chargement…</div>';
  document.body.append(d);d.querySelector('[data-suivi-close]').onclick=()=>d.close();d.addEventListener('close',()=>{d.remove();if(active===d)active=null;});d.showModal();active=d;return d;
 }
 async function pieces(context){
  const query=context.mission_id?'mission_id=eq.'+context.mission_id:'client_id=eq.'+context.client_id+'&mission_id=is.null';
  return sbFetchToutePage('pieces_mission?'+query+'&order=created_at.desc');
 }
 // Enrichissement en lecture via les chemins autorisés existants. La
 // liste contextes_documents reste la source des dossiers sélectionnables.
 function dateDocument(v){
  const m=String(v||'').match(/^(\d{4})-(\d{2})-(\d{2})/);
  return m?m[3]+'/'+m[2]+'/'+m[1]:'';
 }
 async function enrichirContextes(contexts,role){
  const ids=contexts.map(c=>c.mission_id).filter(Boolean);if(!ids.length)return contexts;
  try{
   let lignes=[];
   if(role==='convoyeur'&&window._currentConvoyeur)lignes=await lireMissionsPartenaire(window._currentConvoyeur);
   else if(role==='client')lignes=await chargerMissionsClient();
   else if(role==='admin'){
    for(let i=0;i<ids.length;i+=40){
     const result=await sbAuth.from('missions').select('id,convoyeur_id,ville_depart,ville_arrivee,marque_modele,date_prise_en_charge,date_livraison,ville_intervention,prestation,date_intervention,date_fin_intervention,heure_intervention,heure_debut_intervention,heure_fin_intervention,restitution,date_restitution_depart,date_restitution_arrivee,statut,validee_paiement,lettre_voiture_signee_url').in('id',ids.slice(i,i+40));
     if(result.error)throw result.error;lignes.push(...(result.data||[]));
    }
   }
   const parId=new Map((lignes||[]).map(m=>[m.id,m]));
   return contexts.map(c=>({...c,apercu:c.mission_id?parId.get(c.mission_id):null}));
  }catch{return contexts;} // Le choix reste possible si la lecture complémentaire échoue.
 }
 function detailContexte(c){
  const m=c.apercu;if(!m)return null;
  const trajet=[m.ville_depart,m.ville_arrivee].filter(Boolean).join(' → ')+(m.restitution?' · restitution':'');
  const titre=trajet||[m.prestation,m.ville_intervention].filter(Boolean).join(' · ');
  const vehicule=m.marque_modele||'';
  const date=dateDocument(m.date_prise_en_charge||m.date_intervention);
  const fin=dateDocument((m.restitution&&(m.date_restitution_arrivee||m.date_restitution_depart))||m.date_livraison||m.date_fin_intervention);
  return {titre:titre||vehicule||c.reference,vehicule:titre?vehicule:'',date:date&&fin&&fin!==date?date+' → '+fin:date};
 }
 function nomContexte(c){
  const d=detailContexte(c);
  if(!d)return c.reference+(c.type_mission==='demande'?' · Dossier client':' · '+(c.type_mission||'Mission'));
  const elements=[d.titre,d.vehicule,d.date,c.reference].filter(Boolean);
  return [...new Set(elements)].join(' · ');
 }
 function recapContexte(c,zone){
  const d=detailContexte(c);zone.hidden=!d;
  zone.innerHTML=d?'<strong>'+esc(d.titre)+'</strong><span>'+esc([d.vehicule,d.date,c.reference].filter(Boolean).join(' · '))+'</span>':'';
 }
 const libellesFin={lettre_signee:'Lettre de voiture signée',lettre_restitution:'Lettre de voiture signée · restitution',attestation_prestation:'Attestation de prestation signée'};
 function categoriesFin(c){return c.mission_id&&c.type_mission==='convoyage'?['lettre_signee',...(c.apercu?.restitution&&c.documents_fin_actifs!==false?['lettre_restitution']:[])]:c.mission_id&&c.documents_fin_actifs!==false&&['professionnel','nettoyage'].includes(c.type_mission)?['attestation_prestation']:[];}
 function libelleFin(c,cat){return cat==='lettre_signee'&&c.apercu?.restitution&&c.documents_fin_actifs!==false?'Lettre de voiture signée · livraison':libellesFin[cat];}
 function finDisponible(c){const m=c.apercu;if(!m||m.validee_paiement)return false;if(c.type_mission==='convoyage')return ['edl_termine','fini'].includes(m.statut);if(c.documents_fin_actifs===false||!['professionnel','nettoyage'].includes(c.type_mission))return false;if(m.statut==='fini')return true;return HCPartenaireMissions.classement(m).documentsFin===true;}
 function controlesTypeDocument(c,fin,missing,direct){
  const cats=currentRole==='client'?[]:categoriesFin(c);
  return '<label>Type de document<select name="category">'+(direct?'':'<option value="document">Document complémentaire</option>')+cats.map(cat=>'<option value="'+cat+'" '+(!fin||!missing.includes(cat)?'disabled':'')+'>'+esc(libelleFin(c,cat))+'</option>').join('')+(direct?'':'<option value="autre">Autre document</option>')+'</select></label><label data-hc-libelle-doc hidden>Libellé du document <span aria-hidden="true">*</span><input type="text" name="libelle" maxlength="100" placeholder="Ex. Justificatif de péage" disabled><small>Indiquez à quoi correspond le document.</small></label>';
 }
 function nomDocument(f,form){
  if(form.elements.category?.value!=='autre')return f.name.slice(0,180);
  const libelle=(form.elements.libelle?.value||'').trim();
  if(!libelle||libelle.length>100)throw Error('Indiquez le libellé du document (100 caractères maximum).');
  // Le champ nom existant reste le titre lu par l’administration ; on
  // conserve aussi le nom du fichier, sans modifier la catégorie serveur.
  return libelle+' · '+f.name.slice(0,177-libelle.length);
 }
 let countVersion=0;
 async function refreshCounts(){
  if(currentRole!=='client')return;
  const ticket=++countVersion;
  try{
   const rows=await sbFetchToutePage('pieces_mission?select=client_id,mission_id');
   if(ticket!==countVersion||currentRole!=='client')return;
   document.querySelectorAll('[data-client-doc-count]').forEach(b=>{
    const n=rows.filter(p=>b.dataset.suiviDocs?p.mission_id===b.dataset.suiviDocs:p.client_id===b.dataset.suiviClient).length;
    b.textContent=n?'Documents ('+n+')':'Ajouter un document';
    b.title=n?'Consulter les documents ou en ajouter un':'Envoyer un document à HelixCar';
   });
  }catch(e){/* Garder un accès utilisable si le compteur est indisponible. */}
 }
 async function openDocuments(mid,cid,mount=null,options={}){
  const roleAuDepart=currentRole,lettreDirecte=!!options.lettre&&roleAuDepart==='convoyeur',attestationDirecte=!!options.attestation&&roleAuDepart==='convoyeur';
  const d=create(lettreDirecte?'Lettre de voiture':attestationDirecte?'Attestation de prestation':roleAuDepart==='client'&&!mid?'Mes documents':'Documents de la mission',mount),body=d.querySelector('.hc-suivi-content');
  if(roleAuDepart==='client'){d.classList.add('hc-suivi-client');d.setAttribute('aria-label',mid?'Documents de la mission':'Mes documents');}
  try{
   let contexts=await rpc('contextes_documents');if(!d.open)return;
   const filtreDirect=!!mid&&roleAuDepart!=='admin';
   if(mount&&(mid||cid))contexts=contexts.filter(c=>mid?c.mission_id===mid||(!c.mission_id&&cid&&c.client_id===cid):c.client_id===cid);
   else if(filtreDirect||(roleAuDepart==='client'&&cid))contexts=contexts.filter(c=>mid?c.mission_id===mid:c.client_id===cid);
   if(!contexts.length){body.textContent='Ce dossier n’est pas accessible depuis votre espace.';return;}
   contexts=await enrichirContextes(contexts,roleAuDepart);if(!d.open||currentRole!==roleAuDepart)return;
   const uid=(await sbAuth.auth.getUser()).data?.user?.id;if(!d.open||currentRole!==roleAuDepart)return;
   let idx=contexts.findIndex(c=>mid?c.mission_id===mid:cid?c.client_id===cid&&!c.mission_id:false);if(idx<0)idx=0;
   body.innerHTML='<label '+(filtreDirect?'hidden':'')+'>Dossier ou mission<select id="hc-doc-context">'+contexts.map((c,i)=>'<option value="'+i+'">'+esc(nomContexte(c))+'</option>').join('')+'</select></label><div class="hc-doc-context-recap" id="hc-doc-context-recap" aria-live="polite"></div><div id="hc-doc-zone"></div>';
   const select=body.querySelector('select'),recap=body.querySelector('#hc-doc-context-recap');
   function recapAffiche(c){recapContexte(c,recap);if(filtreDirect&&recap.hidden){recap.hidden=false;recap.innerHTML='<strong>'+esc(c.reference)+'</strong><span>Mission sélectionnée</span>';}}
   select.value=idx;select.onchange=()=>{const c=contexts[Number(select.value)];recapAffiche(c);paint(c);};
   recapAffiche(contexts[idx]);await paint(contexts[idx],options.pieceId);
   async function paint(c,ouvrirPiece=null){
    const ticket=++version,zone=body.querySelector('#hc-doc-zone');zone.textContent='Chargement des pièces…';
    try{
     const [docs,controls]=await Promise.all([pieces(c),c.mission_id&&roleAuDepart!=='client'?sbFetchToutePage('controles_fin_mission?mission_id=eq.'+c.mission_id+'&order=created_at.desc&limit=1'):[]]);
     if(ticket!==version||!d.open||roleAuDepart!==currentRole)return;
     const remplacées=new Set(docs.map(p=>p.remplace_piece_id).filter(Boolean));
     if(!ouvrirPiece&&options.correction&&roleAuDepart==='convoyeur')ouvrirPiece=docs.find(p=>p.auteur===uid&&p.etat==='a_corriger'&&!remplacées.has(p.id))?.id||null;
     const categories=categoriesFin(c),fin=finDisponible(c);
     const direct=roleAuDepart==='convoyeur'&&categories.length>0&&(lettreDirecte||attestationDirecte||ouvrirPiece&&docs.some(p=>p.id===ouvrirPiece&&categories.includes(p.categorie)));
     const courante=cat=>docs.find(p=>p.categorie===cat&&!remplacées.has(p.id)&&p.etat!=='remplace');
     const missing=categories.filter(cat=>!courante(cat)&&(cat!=='lettre_signee'||!c.apercu?.lettre_voiture_signee_url));
     const transport=c.type_mission==='convoyage',double=transport&&categories.length===2;
     let correction=null;
     const blocLettre=direct?'<section class="hc-lettre-directe"><h3>'+esc(transport?(double?'Deux lettres de voiture':'Lettre de voiture'):'Attestation de prestation')+'</h3><p>'+esc(transport?'Imprimez avant le départ et faites signer à la main avec le client.': 'Imprimez avant la prestation. Faites signer le prestataire et le responsable sur place à la fin de l’intervention.')+'</p>'+categories.map(cat=>{const p=courante(cat),imprimer=cat==='attestation_prestation'?'Imprimer l’attestation':double?(cat==='lettre_signee'?'Imprimer la lettre · livraison':'Imprimer la lettre · restitution'):'Ouvrir / imprimer la lettre';return '<div class="hc-doc-fin-ligne">'+button(esc(imprimer),'data-imprimer-fin="'+cat+'"')+(fin||p?'<span class="hc-doc-fin-etat">'+esc(libelleFin(c,cat))+' : '+esc(p?(etats[p.etat]||p.etat):missing.includes(cat)?'À transmettre':'Reçu')+'</span>':'')+'</div>';}).join('')+(fin?'<p>'+esc(missing.length?(transport?'Mission effectuée : transmettez maintenant '+(double?'les deux lettres signées.':'la lettre signée.'):'Confirmez la fin de la prestation en envoyant l’attestation signée.'):'Tous les documents attendus ont été transmis.')+'</p>':['terminee','annulee','annule'].includes(c.apercu?.statut)?'<p>Documents de la mission consultables.</p>':'<p class="hc-lettre-attente">'+esc(transport?(double?'Les deux lettres signées seront à envoyer seulement après le dernier état des lieux de restitution.':'L’envoi sera disponible seulement après l’état des lieux d’arrivée.'):'L’envoi de l’attestation signée sera disponible à la fin de la prestation.')+'</p>')+'</section>':'';
     function carte(p){
      const remplacée=remplacées.has(p.id)||p.etat==='remplace',propre=p.auteur===uid;
      const meta=esc(p.auteur_role)+' · '+esc(new Date(p.created_at).toLocaleString('fr-FR'))+' · '+(remplacée?'Version remplacée':etats[p.etat]||esc(p.etat))+(p.obligatoire&&!remplacée&&p.etat==='recu'?' · À contrôler':'');
      const actions=[button('Consulter','data-piece-open="'+esc(p.id)+'"')];
      if(roleAuDepart==='admin'&&!remplacée&&!c.apercu?.validee_paiement){
       if(p.etat!=='valide')actions.push(button('Valider','data-piece-state="valide" data-piece-id="'+esc(p.id)+'"'));
       actions.push(button(p.etat==='a_corriger'?'Modifier la demande de correction':'Demander une correction','data-piece-state="a_corriger" data-piece-id="'+esc(p.id)+'"'));
       if(!c.mission_id)actions.push(button('Rattacher à une mission','data-piece-link="'+esc(p.id)+'"'));
      }
      if(roleAuDepart==='convoyeur'&&propre&&p.etat==='a_corriger'&&!remplacée)actions.push('<button type="button" class="btn btn-primary" data-piece-renvoyer="'+esc(p.id)+'">Renvoyer le document corrigé</button>');
      const optionsPartage=(roleAuDepart==='admin'&&p.auteur_role==='HelixCar'?'<details class="hc-doc-partage"><summary>Options de partage (facultatif)</summary><div class="hc-suivi-actions">'+button(p.partage_partenaire?'Retirer le partage partenaire':'Partager au partenaire','data-piece-share="'+esc(p.id)+'"')+button(p.partage_client?'Retirer le partage client':'Partager au client','data-piece-client="'+esc(p.id)+'"')+'</div></details>':'');
      return '<article data-piece-card="'+esc(p.id)+'"><strong>'+esc(libellesFin[p.categorie]&&!String(p.nom||'').startsWith(libelleFin(c,p.categorie))?libelleFin(c,p.categorie)+' · '+p.nom:p.nom)+'</strong><p>'+meta+'</p>'+(p.commentaire?'<p class="hc-correction">'+esc(p.commentaire)+'</p>':'')+(p.remplace_piece_id?'<p class="hc-doc-version">Nouvelle version corrigée</p>':'')+'<div class="hc-suivi-actions">'+actions.join('')+'</div>'+optionsPartage+'<div data-piece-correction-form></div></article>';
     }
     const projection=c.apercu&&c.mission_id&&roleAuDepart!=='client'&&window.HCFinMission?HCFinMission.classer({...c.apercu,type_mission:c.type_mission,convoyeur_id:c.apercu.convoyeur_id,documents_fin_actifs:c.documents_fin_actifs},docs,HCPartenaireMissions.classement):null;
     zone.innerHTML=(roleAuDepart==='admin'&&c.mission_id?button('Retour au suivi','data-back-control'):'')+(projection?HCFinMission.html(projection,roleAuDepart,esc):'')+blocLettre+(controls[0]?.decision==='a_corriger'?'<p class="hc-correction"><strong>Correction demandée par HelixCar</strong><br>'+esc(controls[0].commentaire)+'</p>':'')+'<p>PDF, JPG, PNG ou WebP · 10 Mo maximum. Chaque envoi conserve son auteur et sa date.</p><form class="hc-doc-upload" '+(direct&&(!fin||!missing.length)?'hidden':'')+'><div class="hc-doc-revision-info" data-revision-info hidden></div>'+controlesTypeDocument(c,fin,missing,direct)+'<label>Ajouter un document<input type="file" accept="application/pdf,image/jpeg,image/png,image/webp" required></label>'+(roleAuDepart==='admin'?'<details class="hc-doc-partage"><summary>Options de partage (facultatif)</summary><label><input type="checkbox" name="partner"> Partager avec le partenaire affecté à cette mission</label><label><input type="checkbox" name="client"> Partager avec le client</label><label><input type="checkbox" name="required"> Document à contrôler avant validation finale</label></details>':'<p>Le document sera transmis à HelixCar lorsque vous appuierez sur Envoyer.</p>')+'<button class="btn btn-primary" type="submit">Envoyer</button><p role="status"></p></form><div class="hc-doc-list">'+(docs.length?docs.map(carte).join(''):'<p>Aucun document ajouté.</p>')+'</div>';
     if(roleAuDepart==='client'){
      // Même liste et formulaire autorisés, présentation uniquement.
      const liste=zone.querySelector('.hc-doc-list'),formulaire=zone.querySelector('.hc-doc-upload');
      const disponibles=document.createElement('section');disponibles.className='hc-client-doc-section hc-client-doc-available';
      disponibles.innerHTML='<div class="hc-client-doc-heading"><h3>Documents disponibles</h3><span>'+docs.length+'</span></div><p>Vos documents et ceux partagés par HelixCar.</p>';
      disponibles.append(liste);if(!docs.length)liste.innerHTML='<div class="hc-client-doc-empty">Aucun document disponible pour le moment.</div>';
      const transmettre=document.createElement('section');transmettre.className='hc-client-doc-section hc-client-doc-send';
      transmettre.innerHTML='<h3>Transmettre un document</h3><p>Envoyez un PDF ou une image à HelixCar · 10 Mo maximum.</p>';
      transmettre.append(formulaire);
      const fichier=formulaire.querySelector('input[type=file]'),label=fichier.closest('label');
      label.className='hc-client-file-picker';label.replaceChildren();
      const boutonFichier=document.createElement('span');boutonFichier.className='hc-client-file-button';boutonFichier.textContent='Choisir un fichier';
      const nomFichier=document.createElement('span');nomFichier.className='hc-client-file-name';nomFichier.setAttribute('aria-live','polite');nomFichier.textContent='Aucun fichier sélectionné';
      fichier.setAttribute('aria-label','Choisir un fichier');label.append(boutonFichier,nomFichier,fichier);
      fichier.addEventListener('change',()=>{nomFichier.textContent=fichier.files[0]?.name||'Aucun fichier sélectionné';});
      // La note d'envoi est déjà au-dessus du formulaire. Supprimer le doublon, conserver l'état d'envoi.
      formulaire.querySelector('p:not([role=status])')?.remove();
      zone.replaceChildren(disponibles,transmettre);
     }
     zone.querySelector('[data-back-control]')?.addEventListener('click',()=>control(c.mission_id,mount));
     zone.querySelectorAll('[data-imprimer-fin]').forEach(b=>b.onclick=()=>b.dataset.imprimerFin==='attestation_prestation'?window.HCAuthSession.openDocument('attestation-prestation.html?mission='+encodeURIComponent(c.reference),sbAuth):ouvrirLettreVoiture(c.reference,b.dataset.imprimerFin==='lettre_restitution'?'restitution':'aller'));
     const form=zone.querySelector('form'),type=form.elements.category,libelle=form.elements.libelle,champ=form.querySelector('[data-hc-libelle-doc]'),info=form.querySelector('[data-revision-info]');
     type.onchange=()=>{const autre=type.value==='autre'&&!correction;champ.hidden=!autre;libelle.disabled=!autre;libelle.required=autre;if(autre)libelle.focus();};
     if(direct&&fin&&missing.length){type.value=missing[0];type.onchange();}
     const annulerRevision=()=>{correction=null;info.hidden=true;info.replaceChildren();type.disabled=false;type.onchange();form.querySelector('[type=submit]').textContent='Envoyer';form.querySelector('[type=file]').value='';form.hidden=direct&&(!fin||!missing.length);if(direct&&missing.length)type.value=missing[0];};
     function préparerRevision(p){
      if(roleAuDepart!=='convoyeur'||p.auteur!==uid||p.etat!=='a_corriger'||remplacées.has(p.id))return;
      correction=p;form.hidden=false;info.hidden=false;
      info.innerHTML='<strong>Renvoyer la version corrigée</strong><p>'+esc(p.nom)+'</p>'+(p.commentaire?'<p class="hc-correction">'+esc(p.commentaire)+'</p>':'')+button('Annuler','data-revision-annuler');
      info.querySelector('[data-revision-annuler]').onclick=annulerRevision;
      type.value=libellesFin[p.categorie]?p.categorie:'document';type.disabled=true;type.onchange();
      form.querySelector('[type=submit]').textContent='Envoyer la correction';form.scrollIntoView({block:'start',behavior:'smooth'});
     }
     form.onsubmit=async e=>{e.preventDefault();const submit=form.querySelector('[type=submit]'),status=form.querySelector('[role=status]');submit.disabled=true;select.disabled=true;
      let path,stored=false;
      try{
       if(currentRole!==roleAuDepart||!d.open)throw Error('Rouvrez le dossier depuis votre espace.');
       const f=form.querySelector('[type=file]').files[0];if(!f||f.size>10485760||!['application/pdf','image/jpeg','image/png','image/webp'].includes(f.type))throw Error('Choisissez un PDF ou une image de 10 Mo maximum.');
       const versionSource=correction;
       const categorie=versionSource?.categorie||(libellesFin[type.value]?type.value:'document');
       if(libellesFin[categorie]&&(!fin||(!versionSource&&!missing.includes(categorie))))throw Error('Le document obligatoire est disponible uniquement à la fin de la mission et ne peut pas être envoyé deux fois.');
       const prefixe=libellesFin[categorie]?libelleFin(c,categorie):versionSource?(versionSource.nom||'Document corrigé').split(' · ')[0].slice(0,100):null;
       const titre=prefixe?prefixe+' · '+f.name.slice(0,177-prefixe.length):nomDocument(f,form);
       const auteur=(await sbAuth.auth.getUser()).data.user?.id;if(!auteur||auteur!==uid||currentRole!==roleAuDepart||!d.open)throw Error('Session expirée');
       path=c.client_id+'/'+auteur+'/'+crypto.randomUUID()+'.'+({'application/pdf':'pdf','image/jpeg':'jpg','image/png':'png','image/webp':'webp'}[f.type]);
       const upload=await sbAuth.storage.from('pieces-missions').upload(path,f,{upsert:false,contentType:f.type});if(upload.error)throw upload.error;stored=true;
       const payload={client_id:c.client_id,mission_id:c.mission_id,nom:titre,chemin:path,auteur_role:roleAuDepart,categorie,partage_partenaire:!!form.elements.partner?.checked,partage_client:!!form.elements.client?.checked,obligatoire:!!form.elements.required?.checked};
       if(versionSource)payload.remplace_piece_id=versionSource.id;
       const r=await sbAuth.from('pieces_mission').insert(payload);if(r.error)throw r.error;stored=false;select.disabled=false;if(libellesFin[categorie]){const relu=(await enrichirContextes([c],roleAuDepart))[0];Object.assign(c,relu);if(roleAuDepart==='convoyeur'){window.loadDashboardMissionsPreview?.();window.loadMissionsConvoyeur?.();}}await paint(c);refreshCounts();window.HCNotifications?.refresh();
      }catch(err){if(stored)await sbAuth.storage.from('pieces-missions').remove([path]);status.textContent=err.message||'Envoi impossible';submit.disabled=false;select.disabled=false;}
     };
     zone.querySelector('.hc-doc-list').onclick=async e=>{
      const b=e.target.closest('button');if(!b)return;
      const id=b.dataset.pieceOpen||b.dataset.pieceShare||b.dataset.pieceClient||b.dataset.pieceId||b.dataset.pieceLink||b.dataset.pieceRenvoyer,p=docs.find(x=>x.id===id);if(!p)return;
      if(b.dataset.pieceRenvoyer){préparerRevision(p);return;}
      if(roleAuDepart==='admin'&&b.dataset.pieceState==='a_corriger'){
       const cible=b.closest('article').querySelector('[data-piece-correction-form]');
       cible.innerHTML='<div class="hc-doc-correction-form"><label>Correction demandée<textarea maxlength="500" rows="3" placeholder="Précisez le document à renvoyer et ce qui doit être corrigé"></textarea></label><div class="hc-suivi-actions"><button type="button" class="btn btn-primary" data-confirmer-correction>Envoyer la demande</button>'+button('Annuler','data-annuler-correction')+'</div><p role="status"></p></div>';
       const champ=cible.querySelector('textarea');champ.value=p.etat==='a_corriger'?p.commentaire||'':'';champ.focus();
       cible.querySelector('[data-annuler-correction]').onclick=()=>cible.replaceChildren();
       cible.querySelector('[data-confirmer-correction]').onclick=async()=>{const commentaire=champ.value.trim(),statut=cible.querySelector('[role=status]');if(commentaire.length<3){statut.textContent='Précisez la correction attendue.';return;}const confirmer=cible.querySelector('[data-confirmer-correction]');confirmer.disabled=true;
        try{const r=await sbAuth.from('pieces_mission').update({etat:'a_corriger',commentaire}).eq('id',p.id);if(r.error)throw r.error;await paint(c);window.HCNotifications?.refresh();window.chargerMissionsUnifiees?.();}catch(err){statut.textContent=err.message||'Action impossible';confirmer.disabled=false;}
       };return;
      }
      b.disabled=true;
      try{
       if(b.dataset.pieceOpen){const r=await sbAuth.storage.from('pieces-missions').createSignedUrl(p.chemin,120);if(r.error)throw r.error;const a=document.createElement('a');a.href=r.data.signedUrl;a.target='_blank';a.rel='noopener noreferrer';a.textContent='Ouvrir le document';b.after(a);b.remove();return;}
       let change;
       if(b.dataset.pieceShare){if(!p.mission_id)throw Error('Rattachez d’abord le document à une mission.');change={partage_partenaire:!p.partage_partenaire};}
       else if(b.dataset.pieceClient)change={partage_client:!p.partage_client};
       else if(b.dataset.pieceLink){const choices=contexts.filter(x=>x.mission_id&&x.client_id===c.client_id);if(!choices.length)throw Error('Aucune mission créée pour ce dossier.');const picker=document.createElement('select');choices.forEach(x=>picker.add(new Option(x.reference,x.mission_id)));b.after(picker);const ok=document.createElement('button');ok.className='btn btn-primary';ok.textContent='Rattacher';picker.after(ok);ok.onclick=async()=>{ok.disabled=true;try{const r=await sbAuth.from('pieces_mission').update({mission_id:picker.value}).eq('id',p.id);if(r.error)throw r.error;await paint(c);}catch(err){alert(err.message);ok.disabled=false;}};return;}
       else if(b.dataset.pieceState==='valide')change={etat:'valide',commentaire:null};
       else{b.disabled=false;return;}
       const r=await sbAuth.from('pieces_mission').update(change).eq('id',p.id);if(r.error)throw r.error;await paint(c);if(roleAuDepart==='admin')window.chargerMissionsUnifiees?.();
      }catch(err){alert(err.message);b.disabled=false;}
     };
     if(ouvrirPiece){const p=docs.find(x=>x.id===ouvrirPiece);if(p){if(p.auteur===uid&&p.etat==='a_corriger'&&!remplacées.has(p.id))préparerRevision(p);else [...zone.querySelectorAll('[data-piece-card]')].find(x=>x.dataset.pieceCard===p.id)?.scrollIntoView({block:'start'});}}
    }catch(err){zone.textContent=err.message;}
   }
  }catch(err){body.textContent=err.message;}
 }
 async function control(mid,mount=null){
  const d=create('Contrôle de la mission',mount),body=d.querySelector('.hc-suivi-content');
  try{
   const [mr,edl,history,docs,invoices,contextes]=await Promise.all([sbAuth.from('missions').select('*').eq('id',mid).single(),sbFetchToutePage('etats_des_lieux?mission_id=eq.'+mid+'&order=created_at'),sbFetchToutePage('controles_fin_mission?mission_id=eq.'+mid+'&order=created_at.desc'),sbFetchToutePage('pieces_mission?mission_id=eq.'+mid),sbFetchToutePage('factures_convoyeur?mission_ids=cs.'+encodeURIComponent(JSON.stringify([mid]))),rpc('contextes_documents') ]);
   if(mr.error)throw mr.error;if(!d.open)return;const m=mr.data,transport=(m.type_mission||'convoyage')==='convoyage';
   const nouveau=contextes.find(c=>c.mission_id===mid)?.documents_fin_actifs===true;
   if(window.HCDocsSignes)await HCDocsSignes.charger([m]);
   const custom=window.HCDocsSignes?.blockers(m._docsPerso)||[];
   const suivi=window.HCFinMission&&HCFinMission.classer({...m,documents_fin_actifs:nouveau,_includeCustomFin:true},docs,HCPartenaireMissions.classement);
   const required=transport?(m.restitution?Object.keys(phases):['depart','arrivee']):[];
   const missing=required.filter(p=>!edl.some(e=>e.phase===p&&e.signature_url));
   const can=['edl_termine','fini','terminee'].includes(m.statut)&&!!m.convoyeur_id&&!m.validee_paiement;
   const blockers=[...custom.map(d=>'Document personnalisé obligatoire : '+d.titre+' · '+HCDocsSignes.status(d)),...missing.map(p=>'État des lieux '+phases[p]+' manquant'),...(transport&&!m.lettre_voiture_signee_url?['Lettre de voiture signée (livraison) manquante']:[]),...(nouveau&&transport&&m.restitution&&m.statut!=='terminee'&&!docs.some(x=>x.categorie==='lettre_restitution'&&x.etat!=='remplace'&&!docs.some(v=>v.remplace_piece_id===x.id))?['Lettre de voiture signée (restitution) manquante']:[]),...(nouveau&&!transport&&m.statut!=='terminee'&&['nettoyage','professionnel'].includes(m.type_mission)&&!docs.some(x=>x.categorie==='attestation_prestation'&&x.etat!=='remplace'&&!docs.some(v=>v.remplace_piece_id===x.id))?['Attestation de prestation signée manquante']:[]),...docs.filter(x=>!docs.some(v=>v.remplace_piece_id===x.id)&&(x.obligatoire||libellesFin[x.categorie])&&x.etat==='a_corriger'&&(x.categorie!=='lettre_signee'||'pieces-missions/'+x.chemin===m.lettre_voiture_signee_url)).map(x=>'Document à corriger : '+x.nom),...(!(Number(m.remuneration_prevue)>0)?['Rémunération à vérifier']:[])];
   d.querySelector('h2').textContent=referenceMission(m)+' · Suivi';
   body.innerHTML='<p>'+esc([m.marque_modele,m.immatriculation].filter(Boolean).join(' · '))+'</p>'+(suivi?HCFinMission.html(suivi,'admin',esc):'')+'<div class="hc-suivi-etapes">'+required.map(p=>{const done=edl.find(e=>e.phase===p);return '<article class="'+(done?'done':'')+'"><strong>'+phases[p]+'</strong><p>'+(done?'État des lieux reçu':'En attente')+'</p>'+(done?'<small>'+esc(new Date(done.created_at).toLocaleString('fr-FR'))+'</small>':'')+'</article>';}).join('')+'</div>'+(window.HCKm?.detail(mid)||'')+'<section><h3>Documents et états des lieux</h3><div class="hc-suivi-actions">'+(transport?button('États des lieux','data-edl')+(_lienLettreSignee(m)||(can?'<span class="badge badge-pending">Lettre de voiture à fournir</span>':'<span>Lettre à remettre en fin de mission</span>')):'')+button('Documents ('+docs.length+')','data-docs')+button('Documents à faire compléter','data-hc-doc-mission="'+esc(mid)+'"')+'</div></section><section><h3>Validation finale</h3><p>'+(m.validee_paiement?'Mission validée · '+(invoices.length?'Facturation '+esc(invoices[0].reference):'Disponible à facturer'):can?'Réalisation reçue · contrôle HelixCar attendu':suivi?.cle==='attente'?'Documents de fin attendus. La mission ne sera pas validée avant leur réception et contrôle.':'Réalisation en attente. Les documents restent consultables.')+'</p>'+ (can?blockers.map(t=>'<p class="hc-correction">'+esc(t)+'</p>').join(''):'')+(can?'<form id="hc-control-form"><label><input type="checkbox" required> J’ai contrôlé les documents, les états des lieux et les éventuelles anomalies.</label><label>Commentaire<textarea name="comment" placeholder="Observation ou correction attendue"></textarea></label><div class="hc-suivi-actions"><button type="submit" class="btn btn-primary" '+(blockers.length?'disabled':'')+'>Valider la mission</button>'+button('Demander une correction','data-correction')+'</div><p>La validation permet au partenaire de sélectionner cette mission dans sa facturation. Aucun paiement n’est déclenché.</p><p role="status"></p></form>':'')+(invoices.length?button('Voir la facture','data-invoice="'+invoices[0].id+'"'):'')+'</section><section><h3>Historique des contrôles</h3>'+(history.length?history.map(h=>'<p><strong>'+ (h.decision==='validee'?'Validée':'Correction demandée')+'</strong> · '+esc(new Date(h.created_at).toLocaleString('fr-FR'))+'<br>'+esc(h.commentaire||'')+'</p>').join(''):'<p>Aucun contrôle final enregistré.</p>')+'</section>';
   body.querySelector('[data-edl]')?.addEventListener('click',()=>voirEtatsDesLieuxTest(mid));
   body.querySelector('[data-docs]').onclick=()=>openDocuments(mid,m.client_id,mount);
   body.querySelector('[data-invoice]')?.addEventListener('click',()=>{d.close();showPage('admin-facturation');loadFacturationAdmin().then(()=>document.getElementById('facture-'+invoices[0].id)?.scrollIntoView({block:'center'}));});
   const f=body.querySelector('form');if(f){const decide=async decision=>{const status=f.querySelector('[role=status]'),comment=f.elements.comment.value;if(decision==='a_corriger'&&comment.trim().length<3){status.textContent='Précisez la correction attendue.';return;}
    f.querySelectorAll('button').forEach(b=>b.disabled=true);try{await rpc('controler_fin_mission',{mid,decision,commentaire:comment});await control(mid,mount);window.chargerMissionsUnifiees?.();}catch(err){status.textContent=err.message;f.querySelector('[data-correction]').disabled=false;f.querySelector('[type=submit]').disabled=!!blockers.length;}};
    f.onsubmit=e=>{e.preventDefault();decide('validee');};f.querySelector('[data-correction]').onclick=()=>decide('a_corriger');}
  }catch(err){body.textContent=err.message;}
 }
 async function invoiceCorrection(id){const c=prompt('Précisez ce que le partenaire doit corriger ou clarifier :');if(!c?.trim())return;const r=await sbAuth.from('factures_convoyeur').update({statut:'a_corriger',correction_commentaire:c}).eq('id',id);if(r.error)alert(r.error.message);else loadFacturationAdmin();}
 async function resubmit(id){if(!confirm('Soumettre à nouveau cette facturation après avoir traité la demande HelixCar ?'))return;const r=await sbAuth.from('factures_convoyeur').update({statut:'en_attente'}).eq('id',id);if(r.error)alert(r.error.message);else loadFacturationConvoyeur();}
 document.addEventListener('click',e=>{const b=e.target.closest('[data-suivi-mission],[data-suivi-docs],[data-facture-correction],[data-facture-resubmit],[data-private-letter]');if(!b)return;
  if(b.dataset.privateLetter){sbAuth.storage.from('pieces-missions').createSignedUrl(b.dataset.privateLetter,120).then(r=>{if(r.error){alert(r.error.message);return;}const a=document.createElement('a');a.href=r.data.signedUrl;a.target='_blank';a.rel='noopener noreferrer';a.textContent='Ouvrir la lettre signée';b.after(a);b.remove();});}
  if(b.hasAttribute('data-suivi-mission')){e.preventDefault();control(b.dataset.suiviMission);}
  if(b.hasAttribute('data-suivi-docs'))openDocuments(b.dataset.suiviDocs||null,b.dataset.suiviClient||null,null,{lettre:b.dataset.docMode==='lettre',attestation:b.dataset.docMode==='attestation',correction:b.hasAttribute('data-correction-direct')});
  if(b.dataset.factureCorrection)invoiceCorrection(b.dataset.factureCorrection);
  if(b.dataset.factureResubmit)resubmit(b.dataset.factureResubmit);
 });
 async function priorities(){
  if(currentRole!=='admin')return;const cycle=window.HCSync?.capture();
  try{const rows=await sbFetchToutePage('factures_convoyeur?select=statut');if(currentRole!=='admin'||cycle&&!window.HCSync.safe(cycle))return;
   let zone=document.getElementById('hc-finance-priorities');if(!zone){zone=document.createElement('div');zone.id='hc-finance-priorities';zone.className='card';document.getElementById('hm-priorites')?.after(zone);}
   zone.innerHTML='<h3>À traiter · Facturation</h3><div class="hc-suivi-actions">'+button('Facturations à vérifier · '+rows.filter(x=>x.statut==='en_attente').length,'data-finance-view="fc-admin-attente"')+button('Facturations à payer · '+rows.filter(x=>x.statut==='validee').length,'data-finance-view="fc-admin-a-payer"')+'</div>';
   zone.onclick=e=>{const b=e.target.closest('[data-finance-view]');if(b){showPage('admin-facturation');document.getElementById(b.dataset.financeView)?.scrollIntoView({block:'center'});}};
  }catch(e){console.warn('Compteurs de facturation indisponibles');}
 }
 window.HCSuivi={control,documents:openDocuments,priorities,refreshCounts};
 HC_ACTIONS.controlerMission=control;
 window.addEventListener('hc-session-fermee',()=>{version++;countVersion++;active?.close();document.getElementById('hc-finance-priorities')?.remove();});
 // Accès permanent pour les documents reçus avant la création d’une mission.
 for(const id of ['page-convoyeur-missions']){const page=document.getElementById(id);if(page){const bar=document.createElement('div');bar.className='hc-doc-entry';bar.innerHTML=button('Mes documents','data-suivi-docs=""');page.prepend(bar);}}
})();
