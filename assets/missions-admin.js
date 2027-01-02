/* Espace opérationnel unique. La file de préparation est une projection en lecture :
   aucun dossier, mission ou publication n'est créé lors de son affichage. */
(function(root){
 'use strict';
 function etape(m,o,archivee){
  if(['terminee','annule','annulee'].includes(m.statut))return 'historique';
  // Les dates dépassées priment sur un ancien statut opérationnel.
  if(archivee)return 'historique';
  if(['en_cours','fini','restitution_requise','restitution_en_cours','edl_termine'].includes(m.statut))return 'encours';
  if(m.statut==='acceptee'&&(m.convoyeur_id||Number(o?.nb_retenus)>0))return 'avenir';
  if(o?.publiee_le&&o.statut==='a_pourvoir'||m.statut==='proposee')return 'attribuer';
  return 'preparer';
 }
 // Un ancien enregistrement sans partenaire ni offre publiée reste un
 // brouillon interne, même quand sa date est dépassée ou son devis payé.
 function brouillonInterne(m,o){
  return !!m&&['brouillon','en_attente'].includes(m.statut)&&!m.convoyeur_id&&(!o||(!o.publiee_le&&o.statut==='brouillon'));
 }
 function masquerBrouillonDossier(m,o,aDevis){
  return brouillonInterne(m,o)&&!!(aDevis||m.devis_source_id||m.preparation_id);
 }
 function datesCiviles(m,fin){const copy={...m};for(const k of ['date_livraison','date_restitution_depart','date_restitution_arrivee','heure_intervention','heure_debut_intervention','heure_fin_intervention'])if(typeof copy[k]==='string')copy[k]=copy[k].replace(/(\d{2}:\d{2}:\d{2})\.\d+/g,'$1');if(!copy.date_livraison&&fin)copy.date_livraison=fin;return copy;}
 function typePrestation(m,c={}) {
  if(['convoyage','nettoyage','professionnel','stockage'].includes(m.type_mission))return m.type_mission;
  if(['nettoyage','professionnel'].includes(c.type_service))return c.type_service;
  if(m.ville_depart&&m.ville_arrivee)return 'convoyage';
  return 'inconnu';
 }
 function libelleType(type){return ({convoyage:'Convoyage',nettoyage:'Nettoyage',professionnel:'Renfort professionnel',stockage:'Stockage'})[type]||'Prestation à vérifier';}
 function debutDepasse(m,now=new Date(),fallback){
  let start=m.date_prise_en_charge||m.date_intervention||m.stockage_date_debut||fallback;
  if(!start)return false;
  start=String(start).replace(' ','T').replace(/(\d{2}:\d{2}:\d{2})\.\d+/g,'$1');
  const civil=new Intl.DateTimeFormat('sv-SE',{timeZone:'Europe/Paris',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'}).format(now).replace(' ','T');
  // Sans horaire renseigné, la journée en cours n'est pas considérée passée.
  if(start.length===10){const hour=String(m.heure_debut_intervention||m.heure_intervention||'').match(/\d{2}:\d{2}/)?.[0];start+='T'+(hour?hour+':00':'23:59:59');}
  if(/[zZ]$|[+-]\d{2}:\d{2}$/.test(start))return new Date(start).getTime()<now.getTime();
  return /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2})?$/.test(start)&&(start.length===16?start+':00':start)<civil;
 }
 function motifHistorique(m){
  const partner=m.convoyeur_id?'Avec partenaire':'Sans partenaire';
  if(m.statut==='terminee')return (m.validee_paiement?'Terminée et validée':'Terminée · contrôle final attendu')+' · '+partner;
  if(['annule','annulee'].includes(m.statut))return 'Annulée · '+partner;
  if(m.statut==='fini')return 'Réalisation déclarée · validation en attente · '+partner;
  return 'Date dépassée · '+partner+' · réalisation non validée';
 }

 function avisPartenaire(rows,id){
  if(!Array.isArray(rows))return {nombre:null,note:null};
  const notes=rows.filter(e=>String(e.convoyeur_id)===String(id)&&e.note_totale!=null&&String(e.note_totale).trim()!==''&&Number.isFinite(Number(e.note_totale))&&Number(e.note_totale)>=0&&Number(e.note_totale)<=20).map(e=>Number(e.note_totale));
  return {nombre:notes.length,note:notes.length?Math.round(notes.reduce((a,b)=>a+b,0)/notes.length*10)/10:null};
 }
 function libelleAvis(avis){
  if(avis?.nombre==null)return 'Avis indisponibles';
  if(!avis.nombre)return 'Aucun avis reçu';
  return Number(avis.note).toLocaleString('fr-FR')+' / 20 · '+avis.nombre+' avis';
 }
 function etatClair(x){
  const m=x.m||{},o=x.opp;
  if(x.step==='historique')return motifHistorique(m);
  if(x.virtual)return 'Paiement confirmé · dossier validé';
  if(m.statut==='fini'||m.statut==='edl_termine')return 'Réalisation déclarée par le partenaire · contrôle HelixCar attendu';
  if(x.step==='attribuer')return o?.publiee_le?'Offre publiée · '+Number(o.nb_a_etudier||0)+' candidature(s) à examiner':'Proposition au partenaire · réponse attendue';
  if(x.step==='preparer')return 'Préparation à finaliser';
  if(m.statut==='acceptee'&&(m.convoyeur_id||Number(o?.nb_retenus)>0))return o?.statut==='pourvue'?Number(o.nb_retenus)>1?o.nb_retenus+' partenaires retenus par HelixCar · mission à venir':'Partenaire retenu par HelixCar · mission à venir':'Partenaire attribué · mission à venir';
  if(m.statut==='en_cours')return 'Prestation en cours chez le partenaire';
  return ({restitution_requise:'Restitution à effectuer',restitution_en_cours:'Restitution en cours',terminee:'Réalisation validée par HelixCar',annulee:'Mission annulée',brouillon:'Brouillon interne',en_attente:'Attribution en attente'})[m.statut]||m.statut||'À vérifier';
 }
 function devisLie(m,prep,quotes,latest){
  const id=prep?.devis_id||m?.devis_source_id;
  if(id)return {devis:quotes.find(d=>String(d.id)===String(id))||null,exact:true};
  if(m?.preparation_id)return {devis:null,exact:true};
  return {devis:null,exact:false};
 }
 const api={etape,brouillonInterne,masquerBrouillonDossier,datesCiviles,typePrestation,libelleType,debutDepasse,motifHistorique,avisPartenaire,libelleAvis,etatClair,devisLie};
 if(typeof module==='object'&&module.exports){module.exports=api;return;}
 const esc=v=>escapeHtml(String(v??'')),el=id=>document.getElementById(id);
 const piecesRecues=m=>m._suiviFin?.lignes?.some(l=>l.etat==='recu');
 const piecesAttendues=m=>m._suiviFin?.lignes?.some(l=>['manquant','a_corriger'].includes(l.etat));
 const finMatch=(x,k)=>k==='tous'||(k==='pieces_recu'?piecesRecues(x.m):k==='pieces_attendues'?piecesAttendues(x.m):(x.m._suiviFin?.cle||'indisponible')===k);
 const needsReview=m=>!!m.convoyeur_id&&!m.validee_paiement&&(['edl_termine','fini','terminee'].includes(m.statut)||!!m._suiviFin);
 const steps=[['preparer','À préparer'],['attribuer','À attribuer'],['avenir','À venir'],['encours','En cours'],['valider','À valider'],['historique','Historique']];
 let items=[],sources=new Map(),validations=new Map(),generation=0,step='preparer',finFiltre='tous',client=null,reading=null,readingPage=null,detailItem=null,detailPanel='resume',detailGeneration=0;
 const page=document.createElement('div');page.id='page-admin-operations';page.className='page';
 page.innerHTML='<div class="hm-intro"><div><h2>Vos missions, étape par étape</h2><p>Préparez, publiez et suivez chaque prestation au même endroit.</p></div><button class="btn btn-outline" data-hm-create>Nouvelle demande</button></div><div class="hm-tabs" role="tablist" aria-label="Étapes des missions"></div><div class="hm-filters"><label>Prestation<select id="hm-type"><option value="">Toutes les prestations</option><option value="convoyage">Convoyage</option><option value="nettoyage">Nettoyage</option><option value="professionnel">Renfort professionnel</option><option value="stockage">Stockage</option></select></label><label>Rechercher<input type="search" id="hm-search" placeholder="Référence, client, partenaire…"></label><label id="hm-diffusion-label" hidden>Diffusion<select id="hm-diffusion"><option value="">Toutes</option><option value="publiee">Publiées</option><option value="directe">Propositions existantes</option></select></label><button class="btn btn-outline" id="hm-clear" hidden>Tout afficher</button></div><p id="hm-status" role="status"></p><div id="hm-fin-filters" class="hm-fin-filters" hidden></div><div id="hm-list"></div>';
 el('page-admin-missions').before(page);
 const detail=document.createElement('div');detail.id='modal-mission-gestion';detail.className='modal-overlay';detail.innerHTML='<div class="modal hm-modal"><div class="hm-intro"><h3 id="hm-detail-title">Mission</h3><button class="btn btn-outline" data-hm-close>Fermer</button></div><div id="hm-detail"></div></div>';document.body.append(detail);
 detail.querySelector('[data-hm-close]').onclick=()=>{detailGeneration++;detailItem=null;closeModal('mission-gestion');chargerMissionsUnifiees();};
 const name=c=>[c?.prenom,c?.nom].filter(Boolean).join(' ')||c?.societe||'—';
 const date=m=>m.date_prise_en_charge||m.date_intervention||'';
 const money=v=>v==null||String(v).trim()===''||!Number.isFinite(Number(v))?'Non renseigné':Number(v).toLocaleString('fr-FR',{style:'currency',currency:'EUR'});
 const paymentLabel=(d,x)=>d?HCDossiersPayes.estPaye(d)?'Paiement confirmé':({paye:'Paiement à vérifier',rembourse:'Remboursé',annule:'Annulé',en_attente:'Paiement en attente'})[d.paiement_statut]||'Paiement non confirmé':x?.quoteExact?'Devis introuvable · à vérifier':'Mission sans devis rattaché';
 const quoteTitle=x=>x.quoteExact?'Total du devis TTC':'Montant client';
 const paymentClass=d=>'hm-payment'+(HCDossiersPayes.estPaye(d)?'':' hm-payment-pending');
 const dates=x=>x.when?_dvHoraireMission(x.when)+(x.end&&String(x.end)!==String(x.when)?' → '+_dvHoraireMission(x.end):''):'À préciser';
 function render(){
  const q=el('hm-search').value.trim().toLocaleLowerCase('fr'),type=el('hm-type').value;
  const base=items.filter(x=>(!client||x.clientId===client)&&(!type||x.type===type)&&(!q||x.search.includes(q)));
  page.querySelector('.hm-tabs').innerHTML=steps.map(([k,t])=>'<button type="button" role="tab" aria-selected="'+(step===k)+'" data-hm-step="'+k+'" class="hm-tab hm-'+k+'">'+t+' <span>'+base.filter(x=>k==='valider'?needsReview(x.m):x.step===k).length+'</span></button>').join('');
  el('hm-diffusion-label').hidden=step!=='attribuer';el('hm-clear').hidden=!client;
  const diffusion=el('hm-diffusion').value;
  const finBox=el('hm-fin-filters'),review=base.filter(x=>needsReview(x.m));finBox.hidden=step!=='valider';if(step==='valider')finBox.innerHTML=[['tous','Toutes'],['pieces_recu','Pièces reçues'],['pieces_attendues','Pièces attendues'],['attente','Documents attendus'],['controler','À contrôler'],['corriger','À corriger'],['indisponible','À vérifier']].map(([k,t])=>'<button type="button" class="btn btn-sm btn-outline" data-hm-fin="'+k+'" aria-pressed="'+(finFiltre===k)+'">'+t+' '+review.filter(x=>finMatch(x,k)).length+'</button>').join('');
  const selected=base.filter(x=>(step==='valider'?needsReview(x.m)&&finMatch(x,finFiltre):x.step===step)&&(step!=='attribuer'||!diffusion||(diffusion==='publiee'?!!x.opp?.publiee_le:!x.opp?.publiee_le)));
  el('hm-list').innerHTML=selected.length?'<div class="hm-grid">'+selected.map(x=>{
   const state=etatClair(x),final=window.HCFinMission?.html(x.m._suiviFin,'admin',esc)||'',action=step==='valider'?'Suivre les documents':x.virtual?(x.step==='historique'||x.stockage?'Consulter le dossier':'Préparer la mission'):'Ouvrir la mission';
   const clientPrice=x.quote?money(x.quote.prix):'Non renseigné',partnerPrice=money(x.amount);
   const edl=!x.virtual&&x.type==='convoyage'&&(!!x.m.convoyeur_id||x.step==='historique')?'<button type="button" class="btn btn-outline" data-hm-edl="'+esc(x.key)+'">États des lieux</button>':'';
   return '<article class="hm-card hm-'+x.step+'"><div class="hm-card-head"><strong>'+esc(x.ref)+'</strong><span class="hm-chip">'+esc(x.label)+'</span></div><h3>'+esc(x.title)+'</h3>'+(x.vehicle?'<p class="hm-vehicle">'+esc(x.vehicle)+'</p>':'')+(final||'<p class="hm-state">'+esc(state)+'</p>')+'<dl><div><dt>Quand</dt><dd>'+esc(dates(x))+'</dd></div><div><dt>Client</dt><dd>'+esc(x.customer)+'</dd></div><div><dt>Partenaire</dt><dd>'+esc(x.partner||(x.step==='historique'?'Sans partenaire':'À attribuer'))+'</dd></div><div><dt>Rémunération partenaire</dt><dd>'+esc(partnerPrice)+'</dd></div></dl><div class="hm-card-finance"><span>'+esc(quoteTitle(x))+' <strong>'+esc(clientPrice)+'</strong></span><span class="'+paymentClass(x.quote)+'">'+esc(paymentLabel(x.quote,x))+'</span></div><div class="hm-card-actions"><button class="btn btn-primary" data-hm-open="'+esc(x.key)+'">'+action+'</button>'+edl+'</div></article>';

  }).join('')+'</div>':'<div class="hm-empty">Aucune mission dans cette rubrique'+(q||type||client?' avec ces filtres':'')+'.</div>';
 }
 function missionItem(m,o,c,p,prep,quotes,evaluations){
    const type=typePrestation(m,c);
    m={...m,type_mission:type};const linked=devisLie(m,prep,quotes,null);
    return {key:m.id,quote:linked.devis,quoteExact:linked.exact,plan:prep?.plan,partnerData:p,avis:avisPartenaire(evaluations,m.convoyeur_id),m,opp:o,step:etape(m,o,debutDepasse(m)||missionArchivee(datesCiviles(m))),type,clientId:m.client_id,ref:referenceMission(m),vehicle:[m.marque_modele,m.immatriculation].filter(Boolean).join(' · '),label:libelleType(type),title:missionSurPlace(m)?m.prestation||m.ville_intervention||'Intervention':[m.ville_depart,m.ville_arrivee].filter(Boolean).join(' → '),when:date(m),end:m.date_fin_intervention||m.date_livraison,customer:name(c),partner:p?name(p):Number(o?.nb_retenus)>0?o.nb_retenus+' partenaire(s) retenu(s)':'',amount:m.remuneration_prevue,search:[referenceMission(m),c?.numero_client,name(c),name(p),m.marque_modele,m.immatriculation,m.ville_depart,m.ville_arrivee].join(' ').toLocaleLowerCase('fr')};
 }
 async function ouvrirMissionExacte(id,guard=null){
  if(currentRole!=='admin'||!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(id||''))return false;
  const uid=window._dernierAuthUserTraite,generationAuth=_hcAuthGeneration,ticket=++detailGeneration;
  const contextValide=()=>!!uid&&window._dernierAuthUserTraite===uid&&_hcAuthGeneration===generationAuth&&currentRole==='admin'&&(!guard||guard());
  if(!contextValide())return false;
  detailItem=null;detailPanel='resume';openModal('mission-gestion');el('hm-detail-title').textContent='Mission';el('hm-detail').textContent='Chargement de cette mission…';
  const active=()=>contextValide()&&detailGeneration===ticket&&detail.classList.contains('open');
  const erreur=(texte,retry)=>{if(!active())return false;const host=el('hm-detail');host.textContent=texte;if(retry){const button=document.createElement('button');button.type='button';button.className='btn btn-outline';button.textContent='Réessayer cette mission';button.onclick=()=>{if(active())ouvrirMissionExacte(id,guard);};host.append(button);}return false;};
  try{
   const r=await sbAuth.rpc('hc_mission_lien_cible_v390',{p_mission:id,p_role:'admin'});
   if(!active())return false;
   if(r.error||!r.data)return erreur('Cette mission est momentanément indisponible.',true);
   const d=r.data;
   if(d.code!=='OK')return erreur(['ACCES_REFUSE','ABSENT'].includes(d.code)?'Cette mission ne peut pas être ouverte avec ce compte.':'Les informations de cette mission doivent être vérifiées.',d.code==='DOSSIER_A_REVALIDER');
   if(d.role!=='admin'||d.id!==id||d.mission?.id!==id||d.opportunite&&d.opportunite.mission_id!==id||d.client&&d.client.id!==d.mission.client_id||d.partenaire&&d.partenaire.id!==d.mission.convoyeur_id||d.devis&&d.devis.client_id!==d.mission.client_id)return erreur('Mission non vérifiable.',false);
   const m={...d.mission,_includeCustomFin:true};const quotes=d.devis?[d.devis]:[];
   if(masquerBrouillonDossier(m,d.opportunite,d.a_devis))return erreur('Ce brouillon relève de la demande à préparer.',false);
   if(window.HCDocsSignes)await HCDocsSignes.charger([m]);
   if(window.HCFinMission&&window.HCPartenaireMissions)await HCFinMission.charger([m],sbFetchToutePage,HCPartenaireMissions.classement);
   if(!active())return false;
   const item=missionItem(m,d.opportunite,d.client,d.partenaire,d.preparation,quotes,d.avis);
   await manage(item);return contextValide();
  }catch(e){return erreur('Cette mission est momentanément indisponible.',true);}
 }
 async function read(){
  if(currentRole!=='admin')return;
  window.HCKm?.load();
  const ticket=++generation,cycle=window.HCSync?.capture(),uid=window._dernierAuthUserTraite||null;
  el('hm-status').textContent='Actualisation du suivi…';
  const valid=()=>ticket===generation&&currentRole==='admin'&&(window._dernierAuthUserTraite||null)===uid&&(!cycle||window.HCSync.safe(cycle));
  try{
   const [missions,opps,customers,partners,quotes,preparations,evaluations,docContexts]=await Promise.all([
    sbFetchToutePage('missions?order=created_at.desc'),sbFetchToutePage('v_opportunites_admin?order=created_at.desc'),sbFetchToutePage('clients?order=created_at.desc'),sbFetchToutePage('convoyeurs?select=id,prenom,nom,numero_partenaire,nb_missions,note'),sbAuthListeDevisTriee(),sbFetchToutePage('preparations_missions?select=id,devis_id,plan').catch(()=>[]),sbFetchToutePage('evaluations?select=convoyeur_id,note_totale').catch(()=>null),sbAuth.rpc('contextes_documents').then(r=>r.error?null:r.data).catch(()=>null)
   ]);
   if(!valid())return;
   const flags=new Map((docContexts||[]).filter(c=>c.mission_id).map(c=>[c.mission_id,c.documents_fin_actifs]));
   for(const m of missions){m.documents_fin_actifs=flags.get(m.id);m._includeCustomFin=true;}
   if(window.HCDocsSignes)await window.HCDocsSignes.charger(missions);
   if(window.HCFinMission&&window.HCPartenaireMissions)await window.HCFinMission.charger(missions,sbFetchToutePage,HCPartenaireMissions.classement);
   if(!valid())return;
   const cm=new Map(customers.map(c=>[c.id,c])),pm=new Map(partners.map(p=>[p.id,p])),om=new Map(),pr=new Map(preparations.map(p=>[p.id,p]));
   for(const o of opps)if(!om.has(o.mission_id))om.set(o.mission_id,o);
   const latest=new Map();for(const d of quotes)if(!latest.has(d.client_id)||String(d.date_generation)>String(latest.get(d.client_id).date_generation))latest.set(d.client_id,d);
   const result=missions.filter(m=>!masquerBrouillonDossier(m,om.get(m.id),latest.has(m.client_id))).map(m=>missionItem(m,om.get(m.id),cm.get(m.client_id),pm.get(m.convoyeur_id),pr.get(m.preparation_id),quotes,evaluations));
   const paid=customers.filter(c=>HCDossiersPayes.estPaye(latest.get(c.id)));
   const nextSources=new Map(),nextValidation=new Map();let unavailable=0;
   for(let i=0;i<paid.length;i+=4){
    await Promise.all(paid.slice(i,i+4).map(async c=>{
     const v=await sbAuth.rpc('etat_validation_dossier_admin',{p_client_id:c.id});
     if(v.error||!v.data?.code){nextValidation.set(c.id,'INDISPONIBLE');unavailable++;return;}
     nextValidation.set(c.id,v.data.code);if(v.data.code!=='VALIDE')return;
     const r=await sbAuth.rpc('source_preparation_missions',{p_client_id:c.id});
     if(r.error){if(!/Dossier incomplet|informations|date.*dépass|paiement confirmé/i.test(r.error.message||''))unavailable++;return;}
     if(!r.data?.client)return;
     const source=r.data,saved=source.brouillons||[],exceptions={};saved.forEach(s=>{if(s.plan?.organisation)exceptions[s.plan.vehicule_id||'principal']=s.plan.organisation;});
     const plans=HCPreparation.preservePublished(HCPreparation.build(source.client,source.vehicules,source.point_remise,exceptions),saved);
     // Les anciens dossiers déjà transformés sans plan conservent leurs missions.
     const legacy=result.some(x=>x.clientId===c.id&&!x.m.preparation_id&&!['annule','annulee'].includes(x.m.statut));
     nextSources.set(c.id,{source,plans});
     if(legacy)return;
     if(!plans.length&&source.client.type_service==='stockage'){
      const m={type_mission:'stockage',date_livraison:source.client.stockage_date_fin};
      result.push({quote:latest.get(c.id),quoteExact:true,key:'stockage:'+c.id,virtual:true,stockage:true,m,step:debutDepasse(m,new Date(),source.client.stockage_date_debut)||missionArchivee(m)?'historique':'preparer',clientId:c.id,type:'stockage',ref:c.numero_client||source.reference,label:'Stockage',title:'Stockage sans transport · suivi interne',when:source.client.stockage_date_debut,customer:name(c),partner:'Gestion HelixCar',amount:null,search:[c.numero_client,name(c),'stockage'].join(' ').toLocaleLowerCase('fr')});
     }
     for(const p of plans){
      if(saved.some(s=>s.cle===p.key&&s.mission_id))continue;
      const existing=saved.find(s=>s.cle===p.key),m=p.mission||{},expired=debutDepasse(m,new Date(),p.date_debut)||missionArchivee(datesCiviles(m,p.date_fin));
      const type=typePrestation(m,source.client);
      result.push({quote:latest.get(c.id),quoteExact:true,key:'plan:'+c.id+':'+p.key,virtual:true,m,step:expired?'historique':'preparer',clientId:c.id,type,ref:(c.numero_client||source.reference)+(p.position?' · Véhicule '+p.position:''),vehicle:[m.marque_modele,m.immatriculation].filter(Boolean).join(' · '),label:libelleType(type),title:p.zone||p.title,when:p.date_debut,end:p.date_fin,customer:name(c),partner:'',amount:existing?.plan?.remuneration,search:[c.numero_client,source.reference,name(c),p.title,p.zone,m.marque_modele,m.immatriculation].join(' ').toLocaleLowerCase('fr')});
     }
    }));
    if(!valid())return;
   }
   items=result.filter(x=>x.step!=='preparer'||nextSources.has(x.clientId)||x.opp?.publiee_le||x.m.convoyeur_id).sort((a,b)=>String(a.when||'9999').localeCompare(String(b.when||'9999')));sources=nextSources;validations=nextValidation;
   HCDossiersPayes.renderPriority(paid.filter(c=>!window.HCMissions.link(c.id)));
   el('hm-status').textContent=unavailable?unavailable+' dossier(s) n’ont pas pu être vérifiés. Actualisez pour réessayer.':'';
   if(client&&!items.some(x=>x.clientId===client&&x.step===step))step=items.find(x=>x.clientId===client)?.step||'preparer';
   render();afficherCompteurMenu('admin-operations',items.filter(x=>x.step!=='historique').length,'missions à suivre');
   if(typeof filtrerDemandesDevis==='function')filtrerDemandesDevis(el('recherche-devis')?.value||'');
   priorities();window.HCSuivi?.priorities();
  }catch(e){if(valid())el('hm-status').textContent='Chargement incomplet. Les dernières données restent affichées. Utilisez Actualiser.';}
 }
 window.chargerMissionsUnifiees=function(){const active=document.querySelector('.page.active')?.id;if(reading)return active===readingPage?reading:reading.then(()=>chargerMissionsUnifiees());readingPage=active;reading=read().finally(()=>reading=null);return reading;};
 function priorities(){
  if(currentRole!=='admin')return;
  let box=el('hm-priorites');if(!box){box=document.createElement('div');box.id='hm-priorites';box.className='card';el('page-admin-dashboard').prepend(box);}
  // Le conteneur et les boutons restent en place, même quand les compteurs évoluent.
  if(!box.querySelector('#hc-signal-priority'))box.innerHTML='<div class="card-header"><h3>À traiter · Missions</h3></div><div class="hm-priorites">'+[['preparer','À préparer'],['attribuer','À attribuer'],['valider','Missions à valider']].map(([k,t])=>'<button class="btn btn-outline" data-hm-priority="'+k+'">'+t+' <strong></strong></button>').join('')+'</div><div class="hm-priorites" style="margin-top:10px"><span id="hc-signal-priority"></span>'+[['pieces_recu','Documents à vérifier'],['pieces_attendues','Documents attendus']].map(([k,t])=>'<button class="btn btn-outline" data-hm-priority="valider" data-hm-fin-priority="'+k+'">'+t+' <strong></strong></button>').join('')+'</div>';
  for(const button of box.querySelectorAll('[data-hm-priority]')){const k=button.dataset.hmPriority,fin=button.dataset.hmFinPriority;
   const count=items.filter(x=>fin?needsReview(x.m)&&(fin==='pieces_recu'?piecesRecues(x.m):piecesAttendues(x.m)):k==='valider'?needsReview(x.m):x.step===k).length,strong=button.querySelector('strong');
   if(strong&&strong.textContent!==String(count))strong.textContent=String(count);
  }
  window.HCSignalements?.priority(el('hc-signal-priority'));
 }
 async function dossier(id){
  if(currentRole==='admin'){showPage('admin-devis',{cibleDemandeAdmin:String(id)});await ouvrirFicheDemande(id);}
 }
 function fact(label,value){return '<div><dt>'+esc(label)+'</dt><dd>'+esc(value||'—')+'</dd></div>';}
 function detailResume(x){
  const m=x.m||{},p=x.partnerData||{},q=x.quote,fee=x.plan?.calcul_interne?.referenceFees??x.plan?.calcul_interne?.fees;
  const deliver=x.type==='convoyage', active=!['terminee','annulee','annule'].includes(m.statut);
  const custom=(!x.virtual&&['convoyage','nettoyage','professionnel'].includes(x.type))?'<div class="hm-detail-section"><h3>Documents personnalisés</h3>'+(window.HCDocsSignes?.compact(m,'admin')||'<button class="btn btn-outline" data-hc-doc-mission="'+esc(m.id)+'">'+(missionPartenaireLectureSeule(m)?'Consulter les documents personnalisés':'Documents à faire compléter')+'</button>')+'</div>':'';
  const partner=x.partner?'<strong>'+esc(x.partner)+'</strong><div class="hm-muted">'+esc(x.partnerData?[p.numero_partenaire,p.nb_missions!=null?p.nb_missions+' missions terminées':'',libelleAvis(x.avis)].filter(Boolean).join(' · '):'Consulter les candidats retenus')+'</div>':'<strong>Pas encore attribué</strong>';
  return '<div class="hm-hero"><div><span class="hm-chip">'+esc(x.label)+'</span><h2>'+esc(x.title)+'</h2><p>'+esc(x.vehicle||'')+'</p></div><span class="'+paymentClass(q)+'">'+esc(paymentLabel(q,x))+'</span></div>'+(window.HCFinMission?.html(x.m._suiviFin,'admin',esc)||'<p class="hm-state">'+esc(etatClair(x))+'</p>')+
   '<div class="hm-money-grid"><div><span>'+esc(quoteTitle(x))+'</span><strong>'+esc(money(q?.prix))+'</strong><small>'+esc(q?.reference||(x.quoteExact?'Rattachement à vérifier':'Aucun devis lié'))+'</small></div><div><span>Rémunération partenaire</span><strong>'+esc(money(x.amount))+'</strong><small>'+esc(fee==null?'Montant prévu pour cette mission':'Dont frais estimés : '+money(fee))+'</small></div></div>'+
   '<div class="hm-detail-section"><h3>Organisation</h3><dl class="hm-facts">'+fact('Quand',dates(x))+fact('Client',x.customer)+(deliver?fact('Distance',m.distance_km!=null?m.distance_km+' km':'À préciser')+fact('Transport',m.plateau?'Sur plateau':'Par la route')+fact('Restitution',m.restitution?'Prévue':'Non prévue'):fact('Lieu d’intervention',m.ville_intervention||'À préciser')+fact('Horaires',typeof horairesIntervention==='function'?horairesIntervention(m):'À préciser'))+'</dl><div class="hm-partner"><div class="hm-muted">Partenaire</div>'+partner+'</div></div>'+custom+
   '<details class="hm-extra"><summary>Coordonnées et informations complémentaires</summary><dl class="hm-facts">'+(deliver?fact('Adresse de départ',m.adresse_depart)+fact('Contact départ',[m.contact_depart_nom,m.contact_depart_tel].filter(Boolean).join(' · '))+fact('Adresse de livraison',m.adresse_arrivee)+fact('Contact livraison',[m.contact_arrivee_nom,m.contact_arrivee_tel].filter(Boolean).join(' · '))+fact('VIN',m.vin)+fact('Motorisation',m.motorisation):fact('Adresse',m.adresse_intervention)+fact('Contact',[m.contact_nom,m.contact_tel].filter(Boolean).join(' · ')))+fact('Consignes',m.consignes)+'</dl><div class="hm-extra-actions"><button class="btn btn-outline" data-hm-detail-action="dossier">Consulter le dossier client</button>'+(active?'<button class="btn btn-outline hm-danger" data-hm-detail-action="annuler">Annuler la mission</button>':'')+'</div></details>';
 }
 function renderDetailNav(){
  const x=detailItem;if(!x)return;
  const tabs=[['resume','Résumé'],['suivi','Suivi & documents'],...(x.opp?[['partenaires',x.m.convoyeur_id?'Partenaire':'Candidatures']]:[])];
  el('hm-detail').innerHTML='<div class="hm-detail-nav" role="tablist" aria-label="Fiche mission">'+tabs.map(([k,label])=>'<button type="button" class="hm-detail-tab" role="tab" data-hm-detail-tab="'+k+'" aria-selected="'+(detailPanel===k)+'">'+label+'</button>').join('')+'</div>'+(!x.virtual?'<section class="hm-detail-section" data-hc-signal-mission-admin="'+esc(x.m.id)+'"><button type="button" class="btn btn-outline" data-hc-signal-admin="'+esc(x.m.id)+'">Signalements</button></section>':'')+'<div id="hm-detail-panel"></div>';
  window.HCSignalements?.mountAdmin(el('hm-detail'));
 }
 async function afficherDetailPanel(panel){
  const x=detailItem;if(!x||currentRole!=='admin')return;
  detailPanel=panel;const ticket=++detailGeneration;renderDetailNav();
  const host=el('hm-detail-panel');
  if(panel==='resume'){host.innerHTML=detailResume(x);return;}
  if(panel==='suivi'){await window.HCSuivi?.control(x.m.id,host);return;}
  host.textContent='Chargement des candidatures…';
  try{
   const d=await _oppChargerDetail(x.opp.id);
   if(ticket!==detailGeneration||!host.isConnected||!detail.classList.contains('open'))return;
   _oppCourante=d;
   host.innerHTML='<div class="hm-detail-section"><h3>Attribution du partenaire</h3><p class="hm-muted">'+esc(d.o.publiee_le?'Offre publiée le '+_dvDateHeure(d.o.publiee_le):'Offre non publiée')+(d.o.cloturee_le?' · sélection clôturée le '+esc(_dvDateHeure(d.o.cloturee_le)):'')+'</p>'+_oppCandidaturesHtml(d)+(Number(d.o.nb_notifications_a_envoyer)>0?'<p class="hm-muted">'+esc(String(d.o.nb_notifications_a_envoyer))+' intentions de notification · e-mails non envoyés</p>':'')+'</div><details class="hm-extra"><summary>Voir l’annonce transmise aux partenaires</summary>'+_oppCarteHtml(d.o,{apercu:true})+'</details><p id="hm-candidature-message" role="status"></p>';
  }catch(e){if(ticket===detailGeneration&&host.isConnected)host.textContent='Candidatures momentanément indisponibles.';}
 }
 async function manage(x,panel){
  detailItem=x;detailPanel=panel||(x.step==='attribuer'&&x.opp?'partenaires':'resume');
  openModal('mission-gestion');el('hm-detail-title').textContent=x.ref;await afficherDetailPanel(detailPanel);
 }
 el('hm-detail').addEventListener('click',async e=>{
  const b=e.target.closest('button');if(!b||!detailItem)return;
  if(b.dataset.hmDetailTab){await afficherDetailPanel(b.dataset.hmDetailTab);return;}
  const x=detailItem;
  if(b.dataset.hmDetailAction==='dossier'){closeModal('mission-gestion');await dossier(x.clientId);}
  if(b.dataset.hmDetailAction==='annuler'){closeModal('mission-gestion');annulerMission(x.m.id);}
 });
 page.addEventListener('click',async e=>{
  const b=e.target.closest('button');if(!b)return;
  if(b.dataset.hmStep){step=b.dataset.hmStep;finFiltre='tous';render();return;}
  if(b.dataset.hmFin){finFiltre=b.dataset.hmFin;render();return;}
  if(b.hasAttribute('data-hm-create')){openNewMission();return;}
  if(b.dataset.hmEdl){const x=items.find(x=>x.key===b.dataset.hmEdl);if(currentRole==='admin'&&x&&!x.virtual&&x.type==='convoyage')await voirEtatsDesLieuxTest(x.m.id);return;}
  if(b.id==='hm-clear'){client=null;render();return;}
  if(b.dataset.hmDossier){await dossier(b.dataset.hmDossier);return;}
  const x=items.find(x=>x.key===b.dataset.hmOpen);if(!x)return;
  if(x.virtual){if(x.step==='historique'||x.stockage)await dossier(x.clientId);else await ouvrirPreparationDemande(x.clientId);}
  else await manage(x,step==='valider'?'suivi':null);
 });
 ['hm-type','hm-diffusion'].forEach(id=>el(id).addEventListener('change',render));el('hm-search').addEventListener('input',render);
 document.addEventListener('click',e=>{const b=e.target.closest('[data-hm-priority]');if(b){step=b.dataset.hmPriority;finFiltre=b.dataset.hmFinPriority||'tous';client=null;showPage('admin-operations');}});
 window.HCMissions={...api,async refreshCandidatures(id,message,ok){if(!detail.classList.contains('open')||detailPanel!=='partenaires'||detailItem?.opp?.id!==id)return false;const key=detailItem.key;await chargerMissionsUnifiees();if(!detail.classList.contains('open')||detailItem?.key!==key)return false;detailItem=items.find(x=>x.key===key)||detailItem;await afficherDetailPanel('partenaires');const zone=el('hm-candidature-message');if(zone){zone.textContent=message;zone.className=ok?'hm-success':'hm-error';}return true;},async openMission(id,guard=null){return ouvrirMissionExacte(id,guard);},validationStatus(id){return validations.get(String(id))||'CHARGEMENT';},link(id){return sources.has(String(id))||items.some(x=>x.clientId===String(id)&&(x.virtual||x.opp?.publiee_le||x.m.convoyeur_id||!['brouillon','en_attente'].includes(x.m.statut)));},open(id){client=id||null;step='preparer';el('hm-search').value='';el('hm-type').value='';el('hm-diffusion').value='';showPage('admin-operations');},badge(id){return this.link(id)?'<span class="hm-transfer">Transmis aux missions</span><button class="btn btn-sm btn-outline" '+actionHtml('voirMissionsDemande',[id])+'>Voir les missions</button>':'';}};
 HC_ACTIONS.voirMissionsDemande=id=>window.HCMissions.open(id);
 window.addEventListener('hc-session-fermee',()=>{generation++;detailGeneration++;detailItem=null;items=[];sources.clear();validations.clear();client=null;step='preparer';el('hm-list').replaceChildren();el('hm-detail').replaceChildren();el('hm-priorites')?.remove();});
 const suivi=document.createElement('select');suivi.id='hm-devis-suivi';suivi.setAttribute('aria-label','Suivi des dossiers');suivi.innerHTML='<option value="a_traiter">À traiter</option><option value="payes_a_verifier">Payés à vérifier</option><option value="transmis">Transmis aux missions</option><option value="">Tous les dossiers</option>';el('recherche-devis').after(suivi);suivi.addEventListener('change',()=>filtrerDemandesDevis(el('recherche-devis').value));
 for(const id of ['admin-missions','admin-autres-missions','admin-opportunites']){const back=document.createElement('button');back.className='btn btn-outline hm-return';back.textContent='← Missions';back.onclick=()=>showPage('admin-operations');el('page-'+id).prepend(back);}
 render();
})(typeof window!=='undefined'?window:globalThis);

