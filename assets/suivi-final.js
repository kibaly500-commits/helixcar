/* Documents privés et contrôle final : une seule validation ouvre la facturation. */
(function(){
 'use strict';
 if(window.HCSuivi?.documents)return;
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
 function exempleDocument(c,destinations=[]){
  const type=c?.type_mission==='demande'?String(c.reference||'').split(' · ')[1]:c?.type_mission;
  if(['stockage','convoyage_stockage'].includes(type))return 'Ex. Justificatif d’assurance';
  if(type==='convoyage')return 'Ex. Copie de la carte grise';
  if(['professionnel','nettoyage'].includes(type)||destinations.some(x=>['professionnel','nettoyage'].includes(x.destination)))return 'Ex. Consignes d’intervention';
  return 'Ex. Document complémentaire';
 }
 function controlesTypeDocument(c,fin,missing,direct,titres=[],destinations=[]){
  const cats=currentRole==='client'?[]:categoriesFin(c);
  return '<label>Type de document<select name="category" required>'+(direct?'':destinations.length?'<option value="" disabled selected>Choisir la mission ou un document privé</option><option value="document">Document privé · HelixCar uniquement</option>':'<option value="document">Document complémentaire</option>')+destinations.map((x,i)=>'<option value="partage:'+i+'">Document · '+esc(x.libelle)+(String(x.destination||'').endsWith(':restitution')?' (facultatif)':'')+'</option>').join('')+titres.map((t,i)=>'<option value="titre:'+i+'">'+esc(t.libelle)+'</option>').join('')+cats.map(cat=>'<option value="'+cat+'" '+(!fin||!missing.includes(cat)?'disabled':'')+'>'+esc(libelleFin(c,cat))+'</option>').join('')+(direct?'':'<option value="autre">Autre document</option>')+'</select></label><label data-hc-libelle-doc hidden>Libellé du document <span aria-hidden="true">*</span><input type="text" name="libelle" maxlength="100" placeholder="'+esc(exempleDocument(c,destinations))+'" disabled><small>Indiquez à quoi correspond le document.</small></label>';
 }
 function nomDocument(f,form){
  if(currentRole==='client'||form.elements.category?.value!=='autre')return f.name.slice(0,180);
  const libelle=(form.elements.libelle?.value||'').trim();
  if(!libelle||libelle.length>100)throw Error('Indiquez le libellé du document (100 caractères maximum).');
  // Le champ nom existant reste le titre lu par l’administration ; on
  // conserve aussi le nom du fichier, sans modifier la catégorie serveur.
  return libelle+' · '+f.name.slice(0,177-libelle.length);
 }
 // Le serveur projette uniquement les versions de fin publiées par le contrôle final.
 // Les pièces historiques partagées manuellement conservent leurs droits et leur liste.
 const docsFinClient=async mid=>{
  const r=await sbAuth.rpc('hc_documents_fin_client',{mid:mid||null});
  if(r.error){
   if(r.error.code==='PGRST202'||r.error.code==='42883')return {rows:[],indisponible:false};
   return {rows:[],indisponible:true};
  }
  return {rows:(r.data||[]).filter(p=>['pieces-missions','demandes-documents-mission'].includes(p.bucket)&&p.document_id&&p.chemin),indisponible:false};
 };
 const cleDocumentFinal=p=>p.bucket+':'+p.document_id;
 function sansDoublonDocuments(rows,fin){
  const ids=new Set(fin.filter(p=>p.bucket==='pieces-missions').map(p=>p.document_id));
  return rows.filter(p=>!ids.has(p.id));
 }
 let countVersion=0;
 async function refreshCounts(){
  if(currentRole!=='client')return;
  const ticket=++countVersion;
  try{
   const [pieces,fin]=await Promise.all([sbFetchToutePage('pieces_mission?select=id,client_id,mission_id'),docsFinClient(null).catch(()=>({rows:[],indisponible:true}))]);
   const rows=[...sansDoublonDocuments(pieces,fin.rows),...fin.rows];
   if(ticket!==countVersion||currentRole!=='client')return;
   document.querySelectorAll('[data-client-doc-count]').forEach(b=>{
    const n=rows.filter(p=>b.dataset.suiviDocs?p.mission_id===b.dataset.suiviDocs:p.client_id===b.dataset.suiviClient).length;
    const clos=b.hasAttribute('data-client-doc-closed');b.textContent=n?'Documents ('+n+')':clos?'Consulter les documents':b.dataset.suiviDocs?'Documents':'Ajouter un document';
    b.title=clos?'Consulter les documents de la prestation':n?'Consulter les documents ou en ajouter un':b.dataset.suiviDocs?'Consulter les documents de la prestation':'Envoyer un document à HelixCar';
   });
  }catch(e){/* Garder un accès utilisable si le compteur est indisponible. */}
 }
 async function openDocuments(mid,cid,mount=null,options={}){
  const roleAuDepart=currentRole,lettreDirecte=!!options.lettre&&roleAuDepart==='convoyeur',attestationDirecte=!!options.attestation&&roleAuDepart==='convoyeur';
  const mailRoute=options.mailRoute||null;
  const mailGuard=()=>!mailRoute||(typeof options.mailGuard==='function'&&options.mailGuard()&&roleAuDepart==='client'&&currentRole==='client'&&window._currentClient?.authUserId===options.mailActor);
  let contextMail=null;
  if(mailRoute){
   if(mid||mount||cid!==mailRoute.id||!mailGuard())return {kind:'denied'};
   // Ne jamais accepter un contexte injecté par l'appelant : nouvelle lecture propriétaire/RLS.
   const r=await window.HCDocumentMailDeepLink.resolve({route:mailRoute,db:sbAuth,roles:['client'],active:mailGuard});
   if(!mailGuard()||r.kind!=='found')return {kind:mailGuard()?r.kind:'stale'};
   contextMail=r.context;
  }
  const d=create(lettreDirecte?'Lettre de voiture':attestationDirecte?'Attestation de prestation':roleAuDepart==='client'&&!mid?'Mes documents':'Documents de la mission',mount),body=d.querySelector('.hc-suivi-content');
  if(roleAuDepart==='client'){d.classList.add('hc-suivi-client');d.setAttribute('aria-label',mid?'Documents de la mission':'Mes documents');}
  const live=()=>d.open&&currentRole===roleAuDepart&&mailGuard();
  if(mailRoute){
   const roleChange=()=>{if(!live())d.close();};window.addEventListener('hc:role-ready',roleChange);
   d.addEventListener('close',()=>window.removeEventListener('hc:role-ready',roleChange),{once:true});
  }
  async function piecesExact(c){
   if(!mailRoute)return pieces(c);
   if(!live()||c.client_id!==mailRoute.id||c.mission_id!==null)throw Error('Dossier indisponible');
   const all=[],seen=new Set();for(let start=0;start<10000;start+=100){
    const res=await sbAuth.from('pieces_mission').select('*').eq('client_id',c.client_id).is('mission_id',null).order('created_at',{ascending:false}).order('id',{ascending:false}).range(start,start+99);
    if(!live()||res.error||!Array.isArray(res.data))throw Error('Documents indisponibles. Réessayez.');
    for(const p of res.data){if(p.client_id!==c.client_id||p.mission_id!==null||!p.id||seen.has(p.id))throw Error('Document indisponible');seen.add(p.id);all.push(p);}
    if(res.data.length<100)return all;
   }throw Error('Trop de documents à lire en une fois. Réessayez.');
  }
  try{
   let contexts=contextMail?[contextMail]:await rpc('contextes_documents');if(!live())return;

   const filtreDirect=!!mailRoute||!!mid&&roleAuDepart!=='admin';
   if(mailRoute){/* Le contexte unique a été vérifié côté serveur. */}
   else if(mount&&(mid||cid))contexts=contexts.filter(c=>mid?c.mission_id===mid||(!c.mission_id&&cid&&c.client_id===cid):c.client_id===cid);
   else if(filtreDirect||(roleAuDepart==='client'&&cid))contexts=contexts.filter(c=>mid?c.mission_id===mid:c.client_id===cid);
   if(!contexts.length){body.textContent='Ce dossier n’est pas accessible depuis votre espace.';return;}
   if(!mailRoute)contexts=await enrichirContextes(contexts,roleAuDepart);if(!live())return;
   const uid=(await sbAuth.auth.getUser()).data?.user?.id;if(!live()||mailRoute&&uid!==options.mailActor){d.close();return {kind:'stale'};}
   let idx=contexts.findIndex(c=>mid?c.mission_id===mid:cid?c.client_id===cid&&!c.mission_id:false);if(idx<0)idx=0;
   body.innerHTML='<label '+(filtreDirect?'hidden':'')+'>Dossier ou mission<select id="hc-doc-context">'+contexts.map((c,i)=>'<option value="'+i+'">'+esc(nomContexte(c))+'</option>').join('')+'</select></label><div class="hc-doc-context-recap" id="hc-doc-context-recap" aria-live="polite"></div><div id="hc-doc-zone"></div>';
   const select=body.querySelector('select'),recap=body.querySelector('#hc-doc-context-recap');
   function recapAffiche(c){recapContexte(c,recap);if(filtreDirect&&recap.hidden){recap.hidden=false;recap.innerHTML='<strong>'+esc(c.reference)+'</strong><span>'+(mailRoute?'Dossier sélectionné':'Mission sélectionnée')+'</span>';}}
   select.value=idx;select.onchange=()=>{const c=contexts[Number(select.value)];recapAffiche(c);paint(c);};
   recapAffiche(contexts[idx]);const painted=await paint(contexts[idx],options.pieceId);
   async function optionsExact(name,args){
    if(!mailRoute)return Promise.resolve(sbAuth.rpc(name,args)).catch(()=>({data:[]}));
    if(!live())throw Error('Dossier indisponible');
    const r=await sbAuth.rpc(name,args);if(!live()||r.error||!Array.isArray(r.data))throw Error('Documents momentanément indisponibles. Réessayez.');return r;
   }
   async function paint(c,ouvrirPiece=null){
    const ticket=++version,zone=body.querySelector('#hc-doc-zone');zone.textContent='Chargement des pièces…';
    try{
     const [piecesHistoriques,controls,finClient,titresResult,destinationsResult,autoPartageResult,destinationsEtatResult]=await Promise.all([piecesExact(c),c.mission_id&&roleAuDepart!=='client'?sbFetchToutePage('controles_fin_mission?mission_id=eq.'+c.mission_id+'&order=created_at.desc&limit=1'):[],roleAuDepart==='client'&&c.mission_id?docsFinClient(c.mission_id).catch(()=>({rows:[],indisponible:true})):Promise.resolve({rows:[],indisponible:false}),['client','admin'].includes(roleAuDepart)&&!c.mission_id?optionsExact('hc_documents_client_titres_v168',{p_client_id:c.client_id}):Promise.resolve({data:[]}),roleAuDepart==='client'&&!c.mission_id?optionsExact('hc_documents_client_options_v169',{p_client_id:c.client_id}):Promise.resolve({data:[]}),roleAuDepart==='convoyeur'&&c.mission_id?Promise.resolve(sbAuth.rpc('hc_documents_mission_auto_v169',{p_mission_id:c.mission_id})).catch(()=>({data:[]})):Promise.resolve({data:[]}),['client','admin'].includes(roleAuDepart)?optionsExact('hc_documents_client_partage_etat_v172',{p_client_id:c.client_id}):Promise.resolve({data:[]})]);
     const destinations=Array.isArray(destinationsResult?.data)?destinationsResult.data.filter(x=>x.destination&&x.libelle):[];
     const autoPartage=Array.isArray(autoPartageResult?.data)?autoPartageResult.data.filter(x=>x.id&&x.mission_id===c.mission_id&&x.auto_partage===true):[];
     const titres=Array.isArray(titresResult?.data)?titresResult.data.filter(t=>t.vehicule_id&&['aller','retour'].includes(t.lot)):[];
     const finDocs=finClient.rows;
     const destinationsEtat=new Map((Array.isArray(destinationsEtatResult?.data)?destinationsEtatResult.data:[]).map(x=>[x.piece_id,x.destination_libelle]));
     const docs=(roleAuDepart==='client'?sansDoublonDocuments(piecesHistoriques,finDocs):[...piecesHistoriques,...autoPartage.filter(x=>!piecesHistoriques.some(p=>p.id===x.id))]).map(p=>destinationsEtat.has(p.id)?{...p,destination_libelle:destinationsEtat.get(p.id)}:p);
     if(ticket!==version||!live())return;
     const remplacées=new Set(docs.map(p=>p.remplace_piece_id).filter(Boolean));
     if(!ouvrirPiece&&options.correction&&roleAuDepart==='convoyeur')ouvrirPiece=docs.find(p=>p.auteur===uid&&p.etat==='a_corriger'&&!remplacées.has(p.id))?.id||null;
     const liees=contexts.filter(x=>x.mission_id&&x.client_id===c.client_id);
     const lectureSeule=mailRoute?c.lecture_seule:c.mission_id?(!c.apercu||missionPartenaireLectureSeule(c.apercu)):(liees.length>0&&liees.every(x=>x.apercu&&missionPartenaireLectureSeule(x.apercu)));
     const categories=categoriesFin(c),fin=finDisponible(c);
     const direct=roleAuDepart==='convoyeur'&&!lectureSeule&&categories.length>0&&(lettreDirecte||attestationDirecte||ouvrirPiece&&docs.some(p=>p.id===ouvrirPiece&&categories.includes(p.categorie)));
     const courante=cat=>docs.find(p=>p.categorie===cat&&!remplacées.has(p.id)&&p.etat!=='remplace');
     const missing=categories.filter(cat=>!courante(cat)&&(cat!=='lettre_signee'||!c.apercu?.lettre_voiture_signee_url));
     const transport=c.type_mission==='convoyage',double=transport&&categories.length===2;
     let correction=null;
     const blocLettre=direct?'<section class="hc-lettre-directe"><h3>'+esc(transport?(double?'Deux lettres de voiture':'Lettre de voiture'):'Attestation de prestation')+'</h3><p>'+esc(transport?'Imprimez avant le départ et faites signer à la main avec le client.': 'Imprimez avant la prestation. Faites signer le prestataire et le responsable sur place à la fin de l’intervention.')+'</p>'+categories.map(cat=>{const p=courante(cat),imprimer=cat==='attestation_prestation'?'Imprimer l’attestation':double?(cat==='lettre_signee'?'Imprimer la lettre · livraison':'Imprimer la lettre · restitution'):'Ouvrir / imprimer la lettre';return '<div class="hc-doc-fin-ligne">'+button(esc(imprimer),'data-imprimer-fin="'+cat+'"')+(fin||p?'<span class="hc-doc-fin-etat">'+esc(libelleFin(c,cat))+' : '+esc(p?(etats[p.etat]||p.etat):missing.includes(cat)?'À transmettre':'Reçu')+'</span>':'')+'</div>';}).join('')+(fin?'<p>'+esc(missing.length?(transport?'Mission effectuée : transmettez maintenant '+(double?'les deux lettres signées.':'la lettre signée.'):'Confirmez la fin de la prestation en envoyant l’attestation signée.'):'Tous les documents attendus ont été transmis.')+'</p>':['terminee','annulee','annule'].includes(c.apercu?.statut)?'<p>Documents de la mission consultables.</p>':'<p class="hc-lettre-attente">'+esc(transport?(double?'Les deux lettres signées seront à envoyer seulement après le dernier état des lieux de restitution.':'L’envoi sera disponible seulement après l’état des lieux d’arrivée.'):'L’envoi de l’attestation signée sera disponible à la fin de la prestation.')+'</p>')+'</section>':'';
     function carte(p){
      const remplacée=remplacées.has(p.id)||p.etat==='remplace',propre=p.auteur===uid;
      const meta=esc(p.auteur_role)+' · '+esc(new Date(p.created_at).toLocaleString('fr-FR'))+' · '+(remplacée?'Version remplacée':etats[p.etat]||esc(p.etat))+(p.obligatoire&&!remplacée&&p.etat==='recu'?' · À contrôler':'');
      const actions=[button(p.auto_partage?'Consulter / imprimer':'Consulter','data-piece-open="'+esc(p.id)+'"')];
      if(roleAuDepart==='admin'&&!lectureSeule&&!remplacée&&!c.apercu?.validee_paiement){
       if(p.etat!=='valide')actions.push(button('Valider','data-piece-state="valide" data-piece-id="'+esc(p.id)+'"'));
       actions.push(button(p.etat==='a_corriger'?'Modifier la demande de correction':'Demander une correction','data-piece-state="a_corriger" data-piece-id="'+esc(p.id)+'"'));
       if(!c.mission_id)actions.push(button('Rattacher à une mission','data-piece-link="'+esc(p.id)+'"'));
      }
      if(roleAuDepart==='convoyeur'&&!lectureSeule&&propre&&p.etat==='a_corriger'&&!remplacée)actions.push('<button type="button" class="btn btn-primary" data-piece-renvoyer="'+esc(p.id)+'">Renvoyer le document corrigé</button>');
      const clientTransmis=roleAuDepart==='admin'&&p.auteur_role==='Client'&&p.partage_partenaire;
      const clientTransmissible=roleAuDepart==='admin'&&p.auteur_role==='Client'&&['recu','valide'].includes(p.etat)&&!lectureSeule&&p.mission_id&&c.apercu?.convoyeur_id&&!c.apercu?.validee_paiement&&!['terminee','annule','annulee'].includes(c.apercu?.statut)&&!p.partage_partenaire&&!remplacée;
      if(clientTransmissible)actions.push(button('Transmettre au partenaire','data-piece-transfer="'+esc(p.id)+'"'));
      const optionsPartage=(roleAuDepart==='admin'&&!lectureSeule&&p.auteur_role==='HelixCar'?'<details class="hc-doc-partage"><summary>Options de partage (facultatif)</summary><div class="hc-suivi-actions">'+button(p.partage_partenaire?'Retirer le partage partenaire':'Partager au partenaire','data-piece-share="'+esc(p.id)+'"')+button(p.partage_client?'Retirer le partage client':'Partager au client','data-piece-client="'+esc(p.id)+'"')+'</div></details>':'');
      return '<article data-piece-card="'+esc(p.id)+'"><strong>'+esc(p.libelle|| (libellesFin[p.categorie]&&!String(p.nom||'').startsWith(libelleFin(c,p.categorie))?libelleFin(c,p.categorie)+' · '+p.nom:p.nom))+'</strong><p>'+meta+'</p>'+(clientTransmis?'<p class="hc-doc-version">Transmis au partenaire</p>':p.auto_partage?'<p class="hc-doc-version">Document transmis par le client pour cette mission'+(p.destination_libelle?' · '+esc(p.destination_libelle):'')+'</p>':'')+(!p.auto_partage&&p.destination_libelle?'<p class="hc-doc-version">Mission : '+esc(p.destination_libelle)+'</p>':'')+(p.commentaire?'<p class="hc-correction">'+esc(p.commentaire)+'</p>':'')+(p.remplace_piece_id?'<p class="hc-doc-version">Nouvelle version corrigée</p>':'')+'<div class="hc-suivi-actions">'+actions.join('')+'</div>'+optionsPartage+'<div data-piece-correction-form></div></article>';
     }
     const projection=c.apercu&&c.mission_id&&roleAuDepart!=='client'&&window.HCFinMission?HCFinMission.classer({...c.apercu,type_mission:c.type_mission,convoyeur_id:c.apercu.convoyeur_id,documents_fin_actifs:c.documents_fin_actifs},docs,HCPartenaireMissions.classement):null;
     zone.innerHTML=(roleAuDepart==='admin'&&c.mission_id?button('Retour au suivi','data-back-control'):'')+(projection?HCFinMission.html(projection,roleAuDepart,esc):'')+blocLettre+(controls[0]?.decision==='a_corriger'?'<p class="hc-correction"><strong>Correction demandée par HelixCar</strong><br>'+esc(controls[0].commentaire)+'</p>':'')+(lectureSeule?'<p class="hc-lettre-attente" role="status">Dossier en lecture seule. Vous pouvez consulter les documents enregistrés ; aucun nouvel envoi ni document vierge.</p>':'<p>PDF, JPG, PNG ou WebP · 10 Mo maximum. Chaque envoi conserve son auteur et sa date.</p>')+'<form class="hc-doc-upload" '+(lectureSeule||direct&&(!fin||!missing.length)?'hidden':'')+'><div class="hc-doc-revision-info" data-revision-info hidden></div>'+controlesTypeDocument(c,fin,missing,direct,roleAuDepart==='client'?titres:[],destinations)+(destinations.length?'<p>Les documents liés à une mission seront accessibles au prestataire affecté dès son acceptation. Choisissez « Document privé » pour un justificatif confidentiel, notamment d’assurance.</p>'+(roleAuDepart==='client'&&titres.length?'<p>Documents facultatifs : bon de livraison, autorisation de récupération, consignes particulières.</p>':'')+(destinations.some(x=>String(x.destination||'').endsWith(':restitution'))?'<p>Les documents de restitution sont facultatifs. Le titre de circulation est remis au convoyeur lors de la récupération du véhicule.</p>':''):'')+'<label>Ajouter un document<input type="file" accept="application/pdf,image/jpeg,image/png,image/webp" required></label>'+(roleAuDepart==='admin'?'<details class="hc-doc-partage"><summary>Options de partage (facultatif)</summary><label><input type="checkbox" name="partner"> Partager avec le partenaire affecté à cette mission</label><label><input type="checkbox" name="client"> Partager avec le client</label><label><input type="checkbox" name="required"> Document à contrôler avant validation finale</label></details>':'<p data-hc-doc-note-envoi>Le document sera transmis à HelixCar lorsque vous appuierez sur Envoyer.</p>')+'<button class="btn btn-primary" type="submit">Envoyer</button><p role="status"></p></form><div class="hc-doc-list">'+(docs.length?docs.map(carte).join(''):'<p>Aucun document ajouté.</p>')+'</div>';
     const clientLectureSeule=roleAuDepart==='client'&&lectureSeule;
     let etatTitres=null;if(titres.length){etatTitres=document.createElement('section');etatTitres.className='hc-client-doc-section';etatTitres.innerHTML='<div class="hc-client-doc-heading"><h3>Titre de circulation obligatoire · livraison</h3></div>'+(roleAuDepart==='client'?'<p>Carte grise ou titre de circulation correspondant au trajet. Une copie est imprimable lorsque sa présentation est autorisée.</p>':'')+titres.map(t=>'<p>'+esc(t.libelle)+' · '+esc(({a_transmettre:'À transmettre',recu_a_verifier:'Reçu, à vérifier par HelixCar',valide:'Validé',a_corriger:'À corriger'})[t.etat]||'À vérifier')+'</p>').join('');if(roleAuDepart==='admin')zone.prepend(etatTitres);}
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
      formulaire.querySelector('[data-hc-doc-note-envoi]')?.remove();
      const sectionFin=document.createElement('section');sectionFin.className='hc-client-doc-section hc-client-doc-available hc-client-final-docs';
      if(finDocs.length){
       sectionFin.innerHTML='<div class="hc-client-doc-heading"><h3>Documents de fin de mission</h3><span>'+finDocs.length+'</span></div><p>Documents validés par HelixCar à la clôture de la mission.</p><div class="hc-doc-list">'+finDocs.map(p=>'<article><strong>'+esc(p.titre)+'</strong><p><span class="badge badge-done">Validé</span></p><div class="hc-suivi-actions">'+button('Consulter','data-doc-fin-open="'+esc(cleDocumentFinal(p))+'"')+'</div></article>').join('')+'</div><p role="status" data-doc-fin-status></p>';
       sectionFin.querySelectorAll('[data-doc-fin-open]').forEach(b=>b.onclick=async()=>{
        if(ticket!==version||!live()||currentRole!=='client')return;
        const p=finDocs.find(x=>cleDocumentFinal(x)===b.dataset.docFinOpen);if(!p)return;
        b.disabled=true;const statut=sectionFin.querySelector('[data-doc-fin-status]');statut.textContent='Préparation du lien sécurisé…';
        try{
         const r=await sbAuth.storage.from(p.bucket).createSignedUrl(p.chemin,120);
         if(r.error||!r.data?.signedUrl)throw Error('Document indisponible');
         if(ticket!==version||!live()||currentRole!=='client')return;
         const a=document.createElement('a');a.href=r.data.signedUrl;a.target='_blank';a.rel='noopener noreferrer';a.textContent='Ouvrir le document';a.className='btn btn-outline';
         // Lien temporaire uniquement : le client choisit d'ouvrir si le navigateur bloque une ouverture après await.
         statut.replaceChildren(a);a.click();
        }catch(e){if(ticket===version&&live()&&currentRole==='client')statut.textContent='Le document est momentanément indisponible. Réessayez.';}
        finally{b.disabled=false;}
       });
      }else if(finClient.indisponible)sectionFin.innerHTML='<h3>Documents de fin de mission</h3><p role="status">Le suivi des documents validés est momentanément indisponible. Réessayez.</p>';
      const sections=[...(finDocs.length||finClient.indisponible?[sectionFin]:[]),...(etatTitres?[etatTitres]:[])];
      if(finDocs.length){if(!docs.length){disponibles.hidden=true;disponibles.style.display='none';}else disponibles.querySelector('h3').textContent='Autres documents';}
      if(clientLectureSeule){transmettre.hidden=true;const infoCloture=document.createElement('p');infoCloture.className='hc-client-doc-empty';infoCloture.textContent=(c.apercu?.statut==='terminee'||c.apercu?.validee_paiement===true?'Mission validée':'Mission clôturée')+' : les documents restent consultables.';zone.replaceChildren(...sections,disponibles,infoCloture,transmettre);}
      else zone.replaceChildren(...sections,disponibles,transmettre);
     }
     zone.querySelector('[data-back-control]')?.addEventListener('click',()=>control(c.mission_id,mount));
     zone.querySelectorAll('[data-imprimer-fin]').forEach(b=>b.onclick=()=>b.dataset.imprimerFin==='attestation_prestation'?window.HCAuthSession.openDocument('attestation-prestation.html?mission='+encodeURIComponent(c.reference),sbAuth):ouvrirLettreVoiture(c.reference,b.dataset.imprimerFin==='lettre_restitution'?'restitution':'aller'));
     const form=zone.querySelector('form'),type=form.elements.category,libelle=form.elements.libelle,champ=form.querySelector('[data-hc-libelle-doc]'),info=form.querySelector('[data-revision-info]');
     type.onchange=()=>{const requis=(roleAuDepart==='client'&&!type.value.startsWith('titre:'))||(type.value==='autre'&&!correction);champ.hidden=!requis;libelle.disabled=!requis;libelle.required=requis;if(requis&&roleAuDepart!=='client')libelle.focus();};
     if(roleAuDepart==='client')type.onchange();
     if(lectureSeule){form.querySelectorAll('input,select,button,textarea').forEach(el=>el.disabled=true);}
     if(direct&&fin&&missing.length){type.value=missing[0];type.onchange();}
     const annulerRevision=()=>{correction=null;info.hidden=true;info.replaceChildren();type.disabled=false;type.onchange();form.querySelector('[type=submit]').textContent='Envoyer';form.querySelector('[type=file]').value='';form.hidden=lectureSeule||direct&&(!fin||!missing.length);if(direct&&missing.length)type.value=missing[0];};
     function préparerRevision(p){
      if(roleAuDepart!=='convoyeur'||lectureSeule||p.auteur!==uid||p.etat!=='a_corriger'||remplacées.has(p.id))return;
      correction=p;form.hidden=false;info.hidden=false;
      info.innerHTML='<strong>Renvoyer la version corrigée</strong><p>'+esc(p.nom)+'</p>'+(p.commentaire?'<p class="hc-correction">'+esc(p.commentaire)+'</p>':'')+button('Annuler','data-revision-annuler');
      info.querySelector('[data-revision-annuler]').onclick=annulerRevision;
      type.value=libellesFin[p.categorie]?p.categorie:'document';type.disabled=true;type.onchange();
      form.querySelector('[type=submit]').textContent='Envoyer la correction';form.scrollIntoView({block:'start',behavior:'smooth'});
     }
     form.onsubmit=async e=>{e.preventDefault();const submit=form.querySelector('[type=submit]'),status=form.querySelector('[role=status]');submit.disabled=true;select.disabled=true;
      let path,stored=false;
      try{
       if(lectureSeule)throw Error('Mission clôturée : consultation uniquement.');
       const choixTitre=roleAuDepart==='client'&&type.value.startsWith('titre:')?titres[Number(type.value.slice(6))]:null;
       const choixDestination=roleAuDepart==='client'&&type.value.startsWith('partage:')?destinations[Number(type.value.slice(8))]:null;
       if(roleAuDepart==='client'&&destinations.length&&!type.value)throw Error('Choisissez la mission concernée ou Document privé.');
       const libelleClient=roleAuDepart==='client'?(choixTitre?.libelle||(libelle.value||'').trim()):null;
       if(roleAuDepart==='client'&&(!libelleClient||libelleClient.length>100))throw Error('Indiquez le libellé du document (100 caractères maximum).');
       if(!live())throw Error('Rouvrez le dossier depuis votre espace.');
       if(mailRoute){const relu=await window.HCDocumentMailDeepLink.resolve({route:mailRoute,db:sbAuth,roles:['client'],active:live});if(!live()||relu.kind!=='found'||relu.context.lecture_seule)throw Error('Dossier clôturé ou indisponible : envoi non autorisé.');}
       if(roleAuDepart==='convoyeur'&&c.mission_id){
        if(lectureSeule)throw Error('Dossier en lecture seule.');
        // Relire la mission au clic : la clôture peut avoir eu lieu dans un autre espace.
        const lignes=await lireMissionsPartenaire(window._currentConvoyeur),mission=lignes.find(m=>m.id===c.mission_id);
        if(!mission||missionPartenaireLectureSeule(mission))throw Error('Dossier clôturé ou indisponible : envoi non autorisé.');
       }
       const f=form.querySelector('[type=file]').files[0];if(!f||f.size>10485760||!['application/pdf','image/jpeg','image/png','image/webp'].includes(f.type))throw Error('Choisissez un PDF ou une image de 10 Mo maximum.');
       const versionSource=correction;
       const categorie=versionSource?.categorie||(libellesFin[type.value]?type.value:'document');
       if(libellesFin[categorie]&&(!fin||(!versionSource&&!missing.includes(categorie))))throw Error('Le document obligatoire est disponible uniquement à la fin de la mission et ne peut pas être envoyé deux fois.');
       const prefixe=libellesFin[categorie]?libelleFin(c,categorie):versionSource?(versionSource.nom||'Document corrigé').split(' · ')[0].slice(0,100):null;
       const titre=prefixe?prefixe+' · '+f.name.slice(0,177-prefixe.length):nomDocument(f,form);
       const auteur=(await sbAuth.auth.getUser()).data.user?.id;if(!auteur||auteur!==uid||!live())throw Error('Session expirée');
       path=c.client_id+'/'+auteur+'/'+crypto.randomUUID()+'.'+({'application/pdf':'pdf','image/jpeg':'jpg','image/png':'png','image/webp':'webp'}[f.type]);
       const upload=await sbAuth.storage.from('pieces-missions').upload(path,f,{upsert:false,contentType:f.type});if(upload.error)throw upload.error;stored=true;
       const payload={client_id:c.client_id,mission_id:c.mission_id,nom:titre,chemin:path,auteur_role:roleAuDepart,categorie,partage_partenaire:!!form.elements.partner?.checked,partage_client:!!form.elements.client?.checked,obligatoire:!!form.elements.required?.checked};
       if(roleAuDepart==='client')payload.libelle=libelleClient;
       if(versionSource)payload.remplace_piece_id=versionSource.id;
       const r=choixTitre?await sbAuth.rpc('hc_documents_client_deposer_v168',{p_client_id:c.client_id,p_vehicule_id:choixTitre.vehicule_id,p_lot:choixTitre.lot,p_nom:titre,p_chemin:path}):choixDestination?await sbAuth.rpc('hc_documents_client_partager_v169',{p_client_id:c.client_id,p_destination:choixDestination.destination,p_nom:titre,p_libelle:libelleClient,p_chemin:path}):await sbAuth.from('pieces_mission').insert(payload);if(r.error)throw r.error;stored=false;select.disabled=false;if(libellesFin[categorie]){const relu=(await enrichirContextes([c],roleAuDepart))[0];Object.assign(c,relu);if(roleAuDepart==='convoyeur'){window.loadDashboardMissionsPreview?.();window.loadMissionsConvoyeur?.();}}await paint(c);refreshCounts();window.HCNotifications?.refresh();
      }catch(err){if(stored)await sbAuth.storage.from('pieces-missions').remove([path]);status.textContent=err.message||'Envoi impossible';submit.disabled=false;select.disabled=false;}
     };
     (roleAuDepart==='client'?zone.querySelector('.hc-client-doc-available:not(.hc-client-final-docs) .hc-doc-list'):zone.querySelector('.hc-doc-list')).onclick=async e=>{
      const b=e.target.closest('button');if(!b||!live())return;
      const id=b.dataset.pieceOpen||b.dataset.pieceShare||b.dataset.pieceClient||b.dataset.pieceTransfer||b.dataset.pieceId||b.dataset.pieceLink||b.dataset.pieceRenvoyer,p=docs.find(x=>x.id===id);if(!p)return;
      if(lectureSeule&&!b.dataset.pieceOpen)return;
      if(b.dataset.pieceRenvoyer){préparerRevision(p);return;}
      if(b.dataset.pieceTransfer){
       if(roleAuDepart!=='admin'||lectureSeule||p.auteur_role!=='Client'||p.partage_partenaire||!['recu','valide'].includes(p.etat))return;
       b.disabled=true;const old=b.textContent;b.textContent='Transmission…';
       try{await rpc('hc_transmettre_piece_client',{piece_id:p.id});await paint(c);window.HCNotifications?.refresh();window.chargerMissionsUnifiees?.();}
       catch(err){b.disabled=false;b.textContent=old;const note=b.closest('article').querySelector('[data-piece-correction-form]');if(note){note.textContent=err.message||'Transmission indisponible. Réessayez.';note.setAttribute('role','status');}}
       return;
      }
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
       if(b.dataset.pieceOpen){const r=await sbAuth.storage.from('pieces-missions').createSignedUrl(p.chemin,120);if(r.error)throw r.error;if(!live())return;const a=document.createElement('a');a.href=r.data.signedUrl;a.target='_blank';a.rel='noopener noreferrer';a.textContent='Ouvrir le document';b.after(a);b.remove();return;}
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
     return true;
    }catch(err){if(live())zone.textContent=mailRoute?'Documents momentanément indisponibles. Réessayez.':err.message;return false;}
   }
   if(mailRoute){if(!live()){d.close();return {kind:'stale'};}if(!painted){d.close();return {kind:'technical'};}return {kind:'found'};}
  }catch(err){if(mailRoute){d.close();return {kind:live()?'technical':mailGuard()?'technical':'stale'};}body.textContent=err.message;}
 }
 async function control(mid,mount=null){
  const d=create('Contrôle de la mission',mount),body=d.querySelector('.hc-suivi-content');
  try{
   const [mr,edl,history,docs,invoices,contextes,publicationAuto]=await Promise.all([sbAuth.from('missions').select('*').eq('id',mid).single(),sbFetchToutePage('etats_des_lieux?mission_id=eq.'+mid+'&order=created_at'),sbFetchToutePage('controles_fin_mission?mission_id=eq.'+mid+'&order=created_at.desc'),sbFetchToutePage('pieces_mission?mission_id=eq.'+mid),sbFetchToutePage('factures_convoyeur?mission_ids=cs.'+encodeURIComponent(JSON.stringify([mid]))),rpc('contextes_documents'),rpc('hc_documents_fin_publication_active',{mid}).catch(()=>false) ]);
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
   body.innerHTML='<p>'+esc([m.marque_modele,m.immatriculation].filter(Boolean).join(' · '))+'</p>'+(suivi?HCFinMission.html(suivi,'admin',esc):'')+'<div class="hc-suivi-etapes">'+required.map(p=>{const done=edl.find(e=>e.phase===p);return '<article class="'+(done?'done':'')+'"><strong>'+phases[p]+'</strong><p>'+(done?'État des lieux reçu':'En attente')+'</p>'+(done?'<small>'+esc(new Date(done.created_at).toLocaleString('fr-FR'))+'</small>':'')+'</article>';}).join('')+'</div>'+(window.HCKm?.detail(mid)||'')+'<section><h3>Documents et états des lieux</h3><div class="hc-suivi-actions">'+(transport?button('États des lieux','data-edl')+(_lienLettreSignee(m)||(can?'<span class="badge badge-pending">Lettre de voiture à fournir</span>':'<span>Lettre à remettre en fin de mission</span>')):'')+button('Documents ('+docs.length+')','data-docs')+button(missionPartenaireLectureSeule(m)?'Consulter les documents personnalisés':'Documents à faire compléter','data-hc-doc-mission="'+esc(mid)+'"')+'</div></section><section><h3>Validation finale</h3><p>'+(m.validee_paiement?'Mission validée · '+(invoices.length?'Facturation '+esc(invoices[0].reference):'Disponible à facturer'):can?'Réalisation reçue · contrôle HelixCar attendu':suivi?.cle==='attente'?'Documents de fin attendus. La mission ne sera pas validée avant leur réception et contrôle.':'Réalisation en attente. Les documents restent consultables.')+'</p>'+ (can?blockers.map(t=>'<p class="hc-correction">'+esc(t)+'</p>').join(''):'')+(can?'<form id="hc-control-form"><label><input type="checkbox" required> J’ai contrôlé les documents, les états des lieux et les éventuelles anomalies.</label><label>Commentaire<textarea name="comment" placeholder="Observation ou correction attendue"></textarea></label><div class="hc-suivi-actions"><button type="submit" class="btn btn-primary" '+(blockers.length?'disabled':'')+'>Valider la mission</button>'+button('Demander une correction','data-correction')+'</div><p>La validation permet au partenaire de sélectionner cette mission dans sa facturation. Aucun paiement n’est déclenché.</p>'+(publicationAuto===true?'<p class="hc-suivi-publication-note">Les documents de fin de mission validés seront mis à disposition du client.</p>':'')+'<p role="status"></p></form>':'')+(invoices.length?button('Voir la facture','data-invoice="'+invoices[0].id+'"'):'')+'</section><section><h3>Historique des contrôles</h3>'+(history.length?history.map(h=>'<p><strong>'+ (h.decision==='validee'?'Validée':'Correction demandée')+'</strong> · '+esc(new Date(h.created_at).toLocaleString('fr-FR'))+'<br>'+esc(h.commentaire||'')+'</p>').join(''):'<p>Aucun contrôle final enregistré.</p>')+'</section>';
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
