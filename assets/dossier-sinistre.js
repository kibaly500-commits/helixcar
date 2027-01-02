/* Export local d'un seul dossier, sans mutation ni selfie d'identité. */
(function(root){
 'use strict';
 const PHASES={depart:'Départ livraison',arrivee:'Arrivée livraison',restitution_depart:'Départ restitution',restitution_arrivee:'Arrivée restitution'};
 const FOLDERS={depart:'01-Depart-livraison',arrivee:'02-Arrivee-livraison',restitution_depart:'03-Depart-restitution',restitution_arrivee:'04-Arrivee-restitution'};
 const DEMI_PROFILS=['gauche_av','gauche_ar','droit_av','droit_ar'];
 const MODERN_KEYS=['vin','avant','arriere',...DEMI_PROFILS,'avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre','cles'];
 const PIECES={lettre_signee:'Lettre de voiture livraison',lettre_restitution:'Lettre de voiture restitution'};
 const ETATS={recu:'reçue, en attente de validation',valide:'validée',a_corriger:'à corriger',remplace:'remplacée',historique:'historique, validation non renseignée'};
 const safe=v=>String(v||'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/[^a-zA-Z0-9_-]+/g,'-').replace(/^-+|-+$/g,'').slice(0,100)||'element';
 const date=v=>v?new Date(v).toLocaleString('fr-FR',{timeZone:'Europe/Paris'}):'Non renseignée';
 const privateIdentity=(k,p)=>/(?:^|[_/-])(visage|selfie|identite)(?:[_./-]|$)/i.test(String(k))||String(p||'').includes('edl-identite/')||/(?:^|[/_-])(visage|selfie|identite)(?:[/_.-]|$)/i.test(String(p||''));
 function etat(v){return ETATS[v]||'statut non renseigné';}
 function mode(m){return m.restitution?Object.keys(PHASES):['depart','arrivee'];}
 function extension(path){return (String(path||'').split('?')[0].match(/\.(pdf|jpe?g|png|webp)$/i)||[])[1]?.toLowerCase()||'bin';}
 function pdfRapport(PDF,m,report,fichiers,missing,libelle,incertitudes=[]){
  const pdf=new PDF({unit:'mm',format:'a4'});let y=17;
  const line=(v,size=10,bold=false)=>{pdf.setFont('helvetica',bold?'bold':'normal');pdf.setFontSize(size);const wrapped=pdf.splitTextToSize(String(v??''),176);for(const l of wrapped){if(y>278){pdf.addPage();y=17;}pdf.text(l,17,y);y+=size*.45+2;}};
  const d=report.constat_detail||{},v=d.vehicule||{};
  pdf.setTextColor(165,66,73);line('HELIXCAR  |  ÉTAT DES LIEUX',16,true);pdf.setTextColor(25,30,35);
  line((m.reference_courte||m.reference)+'  ·  '+(PHASES[report.phase]||report.phase),13,true);
  line('Extrait du rapport enregistré. Signature et preuves originales jointes séparément.');y+=3;
  line('Mission : '+[m.ville_depart,m.ville_arrivee].filter(Boolean).join(' vers '));
  line('Date du rapport : '+date(report.created_at)+' (Europe/Paris)');
  line('Véhicule constaté : '+([v.marque,v.modele,v.immatriculation].filter(Boolean).join(' · ')||[m.marque_modele,m.immatriculation].filter(Boolean).join(' · ')||'Non renseigné'));
  if(v.lieu)line('Lieu constaté : '+v.lieu);
  line('Kilométrage : '+(report.km??'Non renseigné')+' km');line('Motorisation : '+(report.carburant||'Non renseignée'));line('Couleur : '+(report.couleur||'Non renseignée'));line('État général : '+(report.etat_general||'Non renseigné'));
  if(d.niveau_carburant)line('Carburant : '+d.niveau_carburant);
  if(d.charge_batterie!=null)line('Charge batterie : '+d.charge_batterie+' %');
  if(d.nombre_cles!=null)line('Nombre de clés : '+d.nombre_cles);
  if(report.latitude!=null&&report.longitude!=null)line('Localisation constatée : '+report.latitude+', '+report.longitude);
  line('Observations et inventaire',12,true);line(report.observations||'Non renseignés');
  if(d.precisions)line('Précisions : '+d.precisions);
  line('Dommages et anomalies',12,true);line(String(report.dommages||'Aucun signalé').replace(/([a-z_-]+) #([0-9]+):/gi,(m,k,i)=>(libelle?libelle(k):k)+' · constat '+i+' :'));
  if(Array.isArray(d.constats))for(const c of d.constats)line((libelle?libelle(c.slot||'Vue'):c.slot||'Vue')+' : '+(c.type||'Constat')+' — repère '+c.x+' % / '+c.y+' % ; gros plan '+(c.photo_key||''));
  line('Pièces du rapport jointes',12,true);for(const f of fichiers)line(f.label+' : '+f.file.split('/').pop());
  if(missing.length){line('Pièces indisponibles',12,true);for(const f of missing)line(f.label+' : '+f.status);}
  if(incertitudes.length){line('Vérification de l’exhaustivité',12,true);for(const f of incertitudes)line(f.label+' : '+f.status);}
  const pageCount=pdf.getNumberOfPages();for(let i=1;i<=pageCount;i++){pdf.setPage(i);pdf.setFontSize(8);pdf.setTextColor(98,107,117);pdf.text('HelixCar · Extrait de consultation · '+i+'/'+pageCount,17,290);}
  return pdf.output('arraybuffer');
 }
 async function construire({mission,reports,pieces,JSZip,PDF,fetchFile,ordre,libelle,onProgress,digest,scope='complet'}){
  if(!mission?.id||!JSZip||!PDF||typeof fetchFile!=='function')throw Error('Le téléchargement est momentanément indisponible.');
  const zip=new JSZip(),ref=mission.reference_courte||mission.reference||mission.id;
  const phases=mode(mission);if(scope!=='complet'&&scope!=='documents'&&!phases.includes(scope))throw Error('Étape non disponible pour cette mission.');
  const files=[],missing=[],incertitudes=[],controles=[],attendus=scope==='documents'?[]:scope==='complet'?phases:[scope];let totalBytes=0,done=0;
  const sorted=(reports||[]).filter(r=>r.mission_id===mission.id&&attendus.includes(r.phase)).sort((a,b)=>Object.keys(PHASES).indexOf(a.phase)-Object.keys(PHASES).indexOf(b.phase));
  const inclureLettres=scope==='complet'||scope==='documents';
  const allPieces=(inclureLettres?pieces||[]:[]).filter(p=>p.mission_id===mission.id&&Object.hasOwn(PIECES,p.categorie));
  const remplacees=new Set(allPieces.map(p=>p.remplace_piece_id).filter(Boolean));
  const currentPieces=allPieces.filter(p=>p.etat!=='remplace'&&!remplacees.has(p.id));
  const hasLegacyLetter=inclureLettres&&!currentPieces.some(p=>p.categorie==='lettre_signee')&&!!mission.lettre_voiture_signee_url;
  const jobs=sorted.flatMap(r=>(ordre?ordre(r.photos):Object.keys(r.photos||{})).filter(k=>!privateIdentity(k,r.photos?.[k])).map(k=>r.photos[k]).concat(r.signature_url?[r.signature_url]:[])).length+currentPieces.length+Number(hasLegacyLetter);
  async function file(path,label,dest,phase,status){
   if(!path||privateIdentity(label,path)){missing.push({label,phase,status:'non récupérée'});done++;onProgress?.(done,jobs);return false;}
   try{
    const blob=await fetchFile(path);if(!blob||!(blob.size>0))throw Error('Fichier vide ou indisponible');
    totalBytes+=blob.size;if(totalBytes>120*1024*1024)throw Error('DOSSIER_TROP_VOLUMINEUX');
    const bytes=await blob.arrayBuffer();let sha256=null;
    try{if(digest)sha256=await digest(bytes);else if(root.crypto?.subtle)sha256=Array.from(new Uint8Array(await root.crypto.subtle.digest('SHA-256',bytes))).map(x=>x.toString(16).padStart(2,'0')).join('');}catch{}
    const name=dest+'.'+extension(path);zip.file(name,bytes);files.push({file:name,label,phase,status:status||'original extrait du stockage',bytes:blob.size,sha256});return true;
   }catch(e){if(e?.message==='DOSSIER_TROP_VOLUMINEUX'){const err=Error('Dossier trop volumineux pour un ZIP unique (120 Mio). Téléchargez les étapes séparément.');err.code='DOSSIER_TROP_VOLUMINEUX';throw err;}missing.push({label,phase,status:'fichier non récupéré'});return false;}
   finally{done++;onProgress?.(done,jobs);}
  }
  for(const phase of attendus)if(!sorted.some(r=>r.phase===phase))missing.push({label:PHASES[phase]+' — rapport non enregistré',phase,status:'non disponible'});
  for(const r of sorted){
   const folder=FOLDERS[r.phase]+(sorted.filter(x=>x.phase===r.phase).length>1?'-'+safe(r.id):''),keys=(ordre?ordre(r.photos):Object.keys(r.photos||{})).filter(k=>!privateIdentity(k,r.photos?.[k]));
   const reference=String(mission.reference||'');
   const modern=!!r.constat_detail||r.edl_schema==='demi-profils-v1'||/TEST-M-EDL-IPHONE-.*-V3-V(?:5|6|7|8|9|10)(?:$|[-_])/.test(reference)||DEMI_PROFILS.some(k=>Object.hasOwn(r.photos||{},k));
   if(modern){for(const k of MODERN_KEYS)if(!Object.hasOwn(r.photos||{},k)||!r.photos[k])missing.push({label:(libelle?libelle(k):k)+' — vue obligatoire absente',phase:r.phase,status:'non référencée'});
    for(const c of Array.isArray(r.constat_detail?.constats)?r.constat_detail.constats:[])if(c?.photo_key&&!r.photos?.[c.photo_key])missing.push({label:(libelle?libelle(c.photo_key):c.photo_key)+' — gros plan du constat absent',phase:r.phase,status:'non référencé'});
   }else{incertitudes.push({label:PHASES[r.phase]+' — format historique',phase:r.phase,status:'exhaustivité des vues non vérifiée'});if(!keys.some(k=>k!=='signature'))missing.push({label:PHASES[r.phase]+' — aucune photo référencée',phase:r.phase,status:'non disponible'});}
   let i=0;
   for(const k of keys){i++;const label=libelle?libelle(k):k;await file(r.photos[k],label,folder+'/Photos/'+String(i).padStart(2,'0')+'-'+safe(k),r.phase);}
   if(r.signature_url)await file(r.signature_url,'Signature originale',folder+'/Signature-originale',r.phase);else missing.push({label:'Signature absente',phase:r.phase,status:'non disponible'});
   zip.file(folder+'/Rapport.pdf',pdfRapport(PDF,mission,r,files.filter(f=>f.file.startsWith(folder+'/')),missing.filter(f=>f.phase===r.phase),libelle,incertitudes.filter(f=>f.phase===r.phase)));
   // Métadonnées exactes, sans clés de stockage, URLs signées, ni photo du visage.
   zip.file(folder+'/Constat.json',JSON.stringify({phase:r.phase,enregistre_le:r.created_at,kilometrage:r.km,motorisation:r.carburant,couleur:r.couleur,etat_general:r.etat_general,observations:r.observations,dommages:r.dommages,detail:r.constat_detail?{vehicule:r.constat_detail.vehicule?{marque:r.constat_detail.vehicule.marque,modele:r.constat_detail.vehicule.modele,immatriculation:r.constat_detail.vehicule.immatriculation,lieu:r.constat_detail.vehicule.lieu}:null,niveau_carburant:r.constat_detail.niveau_carburant,charge_batterie:r.constat_detail.charge_batterie,nombre_cles:r.constat_detail.nombre_cles,equipements:r.constat_detail.equipements,precisions:r.constat_detail.precisions,constats:Array.isArray(r.constat_detail.constats)?r.constat_detail.constats.map(c=>({slot:c.slot,type:c.type,x:c.x,y:c.y,photo_key:c.photo_key})):[]}:null,latitude:r.latitude??null,longitude:r.longitude??null,fichiers:files.filter(f=>f.file.startsWith(folder+'/'))},null,2));
  }
  let n=0;
  for(const p of currentPieces){n++;if(p.etat!=='valide')controles.push({label:PIECES[p.categorie]+' — contrôle non finalisé',phase:'documents',status:etat(p.etat)});const path=String(p.chemin||'').startsWith('pieces-missions/')?p.chemin:'pieces-missions/'+(p.chemin||'');await file(path,PIECES[p.categorie]+' ('+etat(p.etat)+')','Lettres-de-voiture/'+String(n).padStart(2,'0')+'-'+safe(PIECES[p.categorie])+'-'+safe(p.etat),'documents',etat(p.etat));}
  const legacy=inclureLettres?mission.lettre_voiture_signee_url:null;
  if(!currentPieces.some(p=>p.categorie==='lettre_signee')&&legacy){controles.push({label:PIECES.lettre_signee+' — lettre historique',phase:'documents',status:'validation non renseignée'});await file(legacy,'Lettre de voiture livraison (historique)','Lettres-de-voiture/Lettre-livraison-historique','documents',etat('historique'));}
  if(inclureLettres&&!currentPieces.some(p=>p.categorie==='lettre_signee')&&!legacy)missing.push({label:'Lettre de voiture livraison non transmise',phase:'documents',status:'non disponible'});
  if(inclureLettres&&mission.restitution&&!currentPieces.some(p=>p.categorie==='lettre_restitution'))missing.push({label:'Lettre de voiture restitution non transmise',phase:'documents',status:'non disponible'});
  const exportDate=new Date().toISOString();
  const scopeLabel=scope==='complet'?'Dossier complet demandé':scope==='documents'?'Lettres de voiture uniquement':PHASES[scope];
  const summary={reference:ref,export_le:exportDate,perimetre:scope,statut:mission.statut,vehicule:{marque_modele:mission.marque_modele,immatriculation:mission.immatriculation},trajet:{depart:mission.ville_depart,arrivee:mission.ville_arrivee,restitution:!!mission.restitution},rapports:sorted.map(r=>({phase:r.phase,enregistre_le:r.created_at})),fichiers:files,manquants:missing,controle_lettres:controles,exhaustivite_non_verifiee:incertitudes,versions_anciennes_lettres_non_incluses:allPieces.length-currentPieces.length};
  zip.file('Inventaire.json',JSON.stringify(summary,null,2));
  zip.file('LIRE-MOI.txt',['HELIXCAR — DOSSIER DE MISSION / SINISTRE',ref,'Export du '+date(exportDate),'Périmètre : '+scopeLabel,'Statut mission : '+(mission.statut||'—'),'',sorted.length+' rapport(s) enregistré(s), '+files.length+' fichier(s) d’origine récupéré(s).','Le selfie de contrôle d’identité et les documents personnels ne sont pas inclus.','Les PDF sont des extraits de consultation des rapports enregistrés ; les preuves et signatures d’origine sont jointes séparément.','Les lettres actuellement transmises sont incluses et identifiées par statut. Les versions remplacées ne sont pas incluses.','L’export ne supprime et ne modifie aucun fichier.','',missing.length?'DOSSIER PARTIEL — ÉLÉMENTS ABSENTS OU NON RÉCUPÉRÉS':'Toutes les pièces référencées dans ce périmètre ont été récupérées.',...missing.map(x=>' - '+x.label+' ('+x.status+')'),...(incertitudes.length?['','EXHAUSTIVITÉ NON VÉRIFIÉE — FORMAT HISTORIQUE',...incertitudes.map(x=>' - '+x.label+' ('+x.status+')')]:[]),...(controles.length?['','CONTRÔLE DES LETTRES NON FINALISÉ',...controles.map(x=>' - '+x.label+' ('+x.status+')')]:[])].join('\n'));
  const blob=await zip.generateAsync({type:'blob',compression:'STORE'});return {blob,filename:'HelixCar-Dossier-sinistre-'+safe(ref)+(scope!=='complet'?'-'+safe(scope):'')+(missing.length?'-PARTIEL':incertitudes.length||controles.length?'-A-VERIFIER':'')+'.zip',files,missing,incertitudes,controles,reports:sorted.length,scope};
 }
 root.HCDossierSinistre={construire,PHASES};
 if(typeof module==='object')module.exports=root.HCDossierSinistre;
})(typeof window==='object'?window:globalThis);
