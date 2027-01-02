/* Planning manuel privé : réceptions et remises de clés chez HelixCar. */
(function(){
'use strict';
const C=HCPlanningCalcul,esc=v=>escapeHtml(String(v??''));
let rows=[],records=new Map(),retourRecords=new Map(),ticket=0,busy=false,loading=false,readState='idle',rightsReady=false,hasSnapshot=false;
const panel=()=>document.getElementById('hc-planning-list');
const fmt=v=>v?String(v).replace(/(\d{4})-(\d{2})-(\d{2})T?(\d{2}:\d{2})?.*/,(_,y,m,d,h)=>`${d}/${m}/${y}${h?' à '+h:''}`):'À fixer';
const minute=v=>String(v||'').replace(' ','T').slice(0,16);
const hasTime=r=>/T\d{2}:\d{2}/.test(schedule(r.plan)||'');
const schedule=p=>p.kind==='retour_reception'?p.retour_reception:p.kind==='retour_remise'?p.retour_remise:p.kind==='avant_stockage'?p.mission.date_livraison:p.mission.date_prise_en_charge;
// Les horaires enregistrés sont des heures civiles du point HelixCar (Paris).
const parisClock=new Intl.DateTimeFormat('sv-SE',{timeZone:'Europe/Paris',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'});
const eventTime=r=>schedule(r.plan)||records.get(r.id)?.horaire_confirme||r.plan.date_debut||'';
function past(r){
 const value=minute(eventTime(r));
 if(!/^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2})?$/.test(value))return false;
 const parts=Object.fromEntries(parisClock.formatToParts(new Date()).map(p=>[p.type,p.value]));
 const now=parts.year+'-'+parts.month+'-'+parts.day+'T'+parts.hour+':'+parts.minute;
 return (value.length===10?value+'T23:59':value)<now;
}
const isArchived=r=>(records.get(r.id)?.cles_reponse!=null)||!!records.get(r.id)?.cles_effectuees_le||past(r);
function archiveKeys(r){
 const s=records.get(r.id)||{},answer=s.cles_reponse??(s.cles_effectuees_le?true:null);
 const incoming=['avant_stockage','retour_reception'].includes(r.plan.kind);
 return '<div class="hc-planning-cles"><span>'+(incoming?'Clés reçues ?':'Clés remises ?')+'</span>'+[true,false].map(value=>'<button type="button" class="btn '+(answer===value?'btn-primary':'btn-outline')+'" data-planning-action="'+(value?'archive_oui':'archive_non')+'" aria-pressed="'+(answer===value)+'">'+(value?'Oui':'Non')+'</button>').join('')+'</div>';
}
async function action(id,kind){
 const event=rows.find(x=>x.id===id);
 if(event&&isArchived(event))throw Error('Rendez-vous archivé : consultation uniquement.');
 if(event?.returnEvent){
  const response=await sbAuth.rpc('action_restitution_helixcar',{p_preparation_id:event.baseId,p_action:kind,p_revision:retourRecords.get(event.baseId)?.revision||0});
  if(response.error)throw Error(response.error.message);
  retourRecords.set(event.baseId,response.data);syncRetourStates();return response.data;
 }
 const r=records.get(id),response=await sbAuth.rpc('action_planning_helixcar',{p_preparation_id:id,p_action:kind,p_revision:r?.revision||0});
 if(response.error)throw Error(response.error.message);records.set(id,response.data);return response.data;
}
function syncRetourStates(){
 for(const row of rows.filter(r=>r.returnEvent)){
  const r=retourRecords.get(row.baseId)||{},incoming=row.plan.kind==='retour_reception';
  records.set(row.id,{cles_reponse:incoming?r.reception_reponse:r.remise_reponse,horaire_confirme:incoming?r.reception_confirmee:r.remise_confirmee,cles_effectuees_le:incoming?r.reception_effectuee_le:r.remise_effectuee_le});
 }
}
function returnRows(data){
 return data.filter(r=>r.plan?.retour_helixcar&&r.plan?.mission?.restitution&&!['annule','annulee'].includes(r.missions?.statut)).flatMap(r=>(r.plan.retour_helixcar.transfert?['retour_reception']:['retour_reception','retour_remise']).map(kind=>({...r,id:r.id+':'+kind,baseId:r.id,returnEvent:true,plan:{...r.plan,kind}})));
}
function returnCard(r){
 const p=r.plan,incoming=p.kind==='retour_reception',state=retourRecords.get(r.baseId)||{},s=records.get(r.id)||{},time=schedule(p);
 const confirmed=s.horaire_confirme&&minute(s.horaire_confirme)===minute(time);
 const who=r.missions?.convoyeurs,d=p.retour_helixcar.demande||{};
 const person=incoming?(who?[who.prenom,who.nom].filter(Boolean).join(' '):'Convoyeur à attribuer'):(d.contact||'Client');
 const status=p.retour_helixcar.transfert?(state.reception_effectuee_le?'Chez HelixCar — prochaine livraison dans une mission séparée':'En attente du retour à Noisy'):state.remise_effectuee_le?'Véhicule remis au client':state.reception_effectuee_le?'Chez HelixCar — en attente de récupération client':'En attente de réception du convoyeur';
 const other=rows.find(x=>x.baseId===r.baseId&&x.id!==r.id);
 const conflict=!!time&&!isArchived(r)&&rows.some(x=>{
  const otherState=records.get(x.id);if(x.id===r.id||!eventTime(x)||otherState?.cles_effectuees_le)return false;
  try{return C.overlap(C.slot(p.kind,time.slice(0,16)),C.slot(x.plan.kind,eventTime(x).slice(0,16)));}catch{return false;}
 });
 return '<article class="card hc-planning-card" data-planning-id="'+esc(r.id)+'"><div class="card-header"><div><span class="badge">'+esc((isArchived(r)?'Archivé · ':past(r)?'À régulariser · ':'')+(incoming?'Réception — convoyeur → HelixCar':'Remise — HelixCar → client'))+'</span><h3>'+esc(p.mission.restit_marque_modele||'Véhicule récupéré')+' · '+esc(p.mission.restit_immatriculation||'Immatriculation à compléter')+'</h3><p>'+esc(r.clients?.numero_client||'Dossier')+' · '+esc(person)+'</p></div><strong>'+esc(fmt(time))+'</strong></div><p>'+esc(C.POINT)+'</p><p><strong>'+esc(status)+'</strong></p><p>'+esc(incoming?'Vous réceptionnez le véhicule et les clés du convoyeur.':'Vous remettez le véhicule et les clés au client.')+'</p><p>'+esc(p.retour_helixcar.transfert?'Départ du prochain convoyeur : ':incoming?'Récupération client prévue : ':'Réception du convoyeur prévue : ')+esc(fmt(p.retour_helixcar.transfert?p.retour_remise:other&&schedule(other.plan)))+'</p>'
 +(conflict?'<p class="hc-planning-warning">Un autre rendez-vous chevauche ces 20 minutes de remise.</p>':'')
 +(!incoming?'<p>Rendez-vous souhaité : '+esc(C.retourDemande(p).replace(/(\d{4})-(\d{2})-(\d{2})/g,'$3/$2/$1'))+' · '+esc(d.telephone||'Téléphone à compléter')+'</p>':'')
 +'<p>'+(s.cles_effectuees_le?'Effectué le '+esc(_dvDateHeure(s.cles_effectuees_le)):confirmed?'Horaire confirmé':'Horaire à confirmer')+'</p><div class="hc-prep-toolbar"><button type="button" class="btn btn-outline" data-planning-action="ouvrir">Consulter la mission</button>'
 +(!isArchived(r)?'<button type="button" class="btn btn-primary" data-planning-action="'+(incoming?'confirmer_reception':'confirmer_remise')+'"'+(!time||(!incoming&&!state.reception_confirmee)?' disabled':'')+'>'+(confirmed?'Horaire confirmé':'Confirmer cet horaire')+'</button><button type="button" class="btn btn-outline" data-planning-action="modifier">Modifier l’horaire</button><div class="hc-planning-cles"><span>'+(incoming?'Clés reçues ?':'Clés remises ?')+'</span><button type="button" class="btn btn-outline" data-planning-action="'+(incoming?'recevoir':'remettre')+'">Oui</button><button type="button" class="btn btn-outline" data-planning-action="non" aria-pressed="true">Non</button></div>':'')
 +'</div>'+(isArchived(r)?archiveKeys(r):'')+(window.HCEdlStockage?.button(r)||'')+(window.HCRemiseStockageCode?.adminButton(r)||'')+'<p class="hc-planning-feedback" role="status"></p></article>';
}
// Les passages clients proviennent de la demande, sans mission artificielle.
function clientRows(clients){
 const result=[];
 for(const c of clients){
  if(c.type_service!=='stockage'||['annule','annulee'].includes(c.statut)||!(c.devis||[]).some(d=>d.paiement_statut==='paye'&&!['annule','annulee','refuse'].includes(d.statut)))continue;
  const vehicles=c.vehicules?.length?c.vehicules:[{id:'principal',marque_modele:c.marque_modele,immatriculation:c.immatriculation}];
  const multi=Number(c.nb_vehicules||c.stockage_nb_vehicules||vehicles.length)>1;
  for(const v of vehicles){
   const inbound=['depot_client','client'].includes(c.stockage_acheminement);
   const outbound=v.livraison_apres_stockage===false||(v.livraison_apres_stockage!==true&&['recuperation_client','client'].includes(c.stockage_sortie));
   const rdv=v.stockage_rdv_retrait;
   const exact=rdv&&/^\d{4}-\d{2}-\d{2}$/.test(rdv.date||'')&&/^([01]\d|2[0-3]):[0-5]\d$/.test(rdv.heure||'');
   for(const [kind,active,date,hour] of [
    ['avant_stockage',inbound,c.stockage_date_debut,c.stockage_heure_entree],
    ['apres_stockage',outbound,exact?rdv.date:c.stockage_date_fin,exact?rdv.heure:multi?(String(v.heure_recuperation_client||'').trim()||(['recuperation_client','client'].includes(c.stockage_sortie)?c.stockage_heure_sortie:null)):c.stockage_heure_sortie]
   ]){
    if(!active)continue;
    const incoming=kind==='avant_stockage',time=date?(date+(hour?'T'+hour.slice(0,5):'')):null;
    result.push({id:'client:'+c.id+':'+v.id+':'+kind,client_id:c.id,clientPassage:true,phone:c.telephone,person:[c.prenom,c.nom].filter(Boolean).join(' ')||c.societe||'Client',clients:{numero_client:c.numero_client},plan:{kind,date_debut:date,mission:{marque_modele:v.marque_modele,immatriculation:v.immatriculation,date_livraison:incoming?time:null,date_prise_en_charge:incoming?null:time,adresse_depart:incoming?'Client':C.POINT,adresse_arrivee:incoming?C.POINT:'Client'}}});
   }
  }
 }
 return result;
}
async function snapshotWithRetry(current){let result;for(let i=0;i<2;i++){if(current!==ticket||_hcNavigationRole!=='admin')return null;try{result=await sbAuth.rpc('hc_planning_snapshot_v226');if(!result?.error&&result?.data)return result;}catch(e){result={error:e};}}return result;}
async function load(){
 if(busy||loading)return;
 loading=true;
 const cycle=window.HCSync?window.HCSync.capture():null;
 const current=++ticket;
 if(!panel().hasChildNodes())panel().textContent='Chargement du planning…';
 try{
  if(_hcNavigationRole!=='admin')return;
  const optionalReads=Promise.allSettled([
    window.HCRetards&&window.HCRetards.loadAdmin(),
    window.HCStockageProlongation&&window.HCStockageProlongation.planningLoad()
  ]);
  const [response,permissionReads]=await Promise.all([
    snapshotWithRetry(current),
    Promise.all([
      window.HCEdlStockage&&window.HCEdlStockage.load(),
      window.HCRemiseStockageCode&&window.HCRemiseStockageCode.loadAdmin(),
      window.HCPassageStockageCodeV348&&window.HCPassageStockageCodeV348.loadAdmin()
    ])
  ]);
  if(current!==ticket||_hcNavigationRole!=='admin')return;
  if(!response||response.error)throw Error('Lecture indisponible');
  rightsReady=permissionReads[0]===true&&permissionReads[2]===true;
  const snapshot=response.data;
  if(!snapshot||!['preparations','states','clients','returns','passages','checks'].every(k=>Array.isArray(snapshot[k])))throw Error('Réponse de vérification indisponible.');
  const {preparations:data,states,clients,returns,passages:passageStates,checks}=snapshot;
  if(current!==ticket||_hcNavigationRole!=='admin')return;
  const candidates=data.filter(r=>['avant_stockage','apres_stockage'].includes(r.plan?.kind)&&!['annule','annulee'].includes(r.missions?.statut));
  const passages=clientRows(clients),retours=returnRows(data),ids=[...new Set([...candidates,...passages,...retours].map(r=>r.client_id))],ready=new Set(),currentKeys=new Map();
  // La liste et les contrôles canoniques viennent d'un seul instantané authentifié.
  const checksById=new Map();
  for(const result of checks){
   if(!result||typeof result.client_id!=='string'||typeof result.ready!=='boolean'||checksById.has(result.client_id))throw Error('Réponse de vérification indisponible.');
   checksById.set(result.client_id,result);
  }
  for(const id of ids){
   const result=checksById.get(id);
   if(!result)throw Error('Réponse de vérification indisponible.');
   if(!result.ready)continue;
   const source=result.source;
   if(!source?.client||!Array.isArray(source.vehicules))throw Error('Réponse de vérification indisponible.');
   const plans=HCPreparation.preservePublished(HCPreparation.build(source.client,source.vehicules,source.point_remise),source.brouillons||[]);
   if(plans.some(p=>p.missing?.length))continue;
   currentKeys.set(id,new Set(plans.map(p=>p.key)));
   ready.add(id);
  }
  if(current!==ticket||_hcNavigationRole!=='admin')return;
  if(window.HCSync&&!window.HCSync.safe(cycle))return;
  rows=[...candidates,...passages,...retours].filter(r=>ready.has(r.client_id)&&(r.returnEvent||hasTime(r))&&(r.clientPassage||r.mission_id||currentKeys.get(r.client_id)?.has(r.cle||r.plan.key)));records=new Map(states.map(r=>[r.preparation_id,r]));retourRecords=new Map(returns.map(r=>[r.preparation_id,r]));passageStates.forEach(r=>records.set(r.evenement,r));syncRetourStates();hasSnapshot=true;readState='ready';render();
  void optionalReads.then(()=>{if(current===ticket&&_hcNavigationRole==='admin'&&readState==='ready'&&!busy)render();});
 }catch(e){if(current===ticket&&_hcNavigationRole==='admin'){rightsReady=false;readState='stale';if(hasSnapshot){render();}else{panel().textContent='Le planning est momentanément indisponible. Réessayez dans quelques instants.';delete panel().dataset.contenu;}}}finally{loading=false;}
}
function setContent(html){const notice=readState==='stale'?'<p class="hc-planning-warning" role="status">Actualisation temporairement indisponible. Derniers rendez-vous connus ; les actions sont suspendues.</p>':readState==='ready'&&!rightsReady?'<p class="hc-planning-warning" role="status">Les rendez-vous sont affichés. La vérification des passages est momentanément indisponible.</p>':'';html=notice+html;if(panel().dataset.contenu!==html){panel().innerHTML=html;panel().dataset.contenu=html;}if(readState==='stale')panel().querySelectorAll('button[data-planning-action]').forEach(b=>b.disabled=true);}
function render(){
 const day=document.getElementById('hc-planning-day').value;
 const kind=document.getElementById('hc-planning-kind').value;
 const archived=document.getElementById('hc-planning-state').value==='archives';
 const list=rows.filter(r=>isArchived(r)===archived&&(!day||eventTime(r).slice(0,10)===day)&&(!kind||r.plan.kind===kind||(kind==='avant_stockage'&&r.plan.kind==='retour_reception')||(kind==='apres_stockage'&&r.plan.kind==='retour_remise')));
 list.sort((a,b)=>(archived?-1:1)*String(eventTime(a)).localeCompare(String(eventTime(b))));
 if(!list.length){setContent(archived?'<div class="card">Aucun rendez-vous archivé pour cette sélection.</div>':'<div class="card">Aucun rendez-vous à venir pour cette sélection. Les rendez-vous clôturés ou dont la date est dépassée sont disponibles dans Archives.</div>');return;}
 setContent(list.map(r=>{
  if(r.returnEvent)return returnCard(r);
  const p=r.plan,s=records.get(r.id),inbound=p.kind==='avant_stockage',time=schedule(p);
  const knownEdl=!!(r.clientPassage&&window.HCEdlStockage?.canOpen?.(r)),knownCode=!!(r.clientPassage&&window.HCPassageStockageCodeV348?.hasAdmin?.(r));
  const legacyCodeButton=rightsReady&&!knownCode?(window.HCRemiseStockageCode?.adminButton(r)||''):'',legacyCodeKnown=!!legacyCodeButton;
  const integratedPassage=rightsReady&&knownEdl&&knownCode,legacyPassage=rightsReady&&!knownCode&&(!knownEdl||legacyCodeKnown)&&readState==='ready';
 if(r.clientPassage)return '<article class="card hc-planning-card" data-planning-id="'+esc(r.id)+'"><div class="card-header"><div><span class="badge">'+(s?.cles_effectuees_le?'Archivé · Clés confirmées':isArchived(r)?'Archivé · Clés non confirmées':past(r)?'À régulariser · Rendez-vous client passé':(inbound?'À réceptionner · Client':'À remettre · Client'))+'</span><h3>'+esc(p.mission.marque_modele||'Véhicule à préciser')+' · '+esc(p.mission.immatriculation||'Immatriculation à compléter')+'</h3><p>'+esc(r.clients.numero_client||'Dossier')+' · '+esc(r.person)+'</p></div><strong>'+esc(fmt(time))+(time&&!time.includes('T')?' · Heure à préciser':'')+'</strong></div><p>'+esc(C.POINT)+'</p><p><strong>'+(inbound?'Le client vous apporte le véhicule.':'Le client vient récupérer le véhicule auprès de vous.')+'</strong></p><p>Horaire communiqué par le client.</p><details class="hc-prep-private"><summary>Coordonnées du client</summary><p>'+esc(r.person)+' · '+esc(r.phone||'Téléphone non renseigné')+'</p></details>'+(legacyPassage&&!isArchived(r)?'<div class="hc-prep-toolbar"><span>'+(inbound?'Clés reçues ?':'Clés remises ?')+'</span><button class="btn btn-outline" data-planning-action="cles_client">Oui</button><button class="btn btn-outline" data-planning-action="non">Non</button></div>':'')+(legacyPassage&&isArchived(r)?archiveKeys(r):'')+(!legacyPassage&&!integratedPassage?'<p class="hc-planning-warning">Vérification du passage à reprendre. Aucune confirmation des clés n’est proposée.</p>':'')+(readState==='ready'&&knownEdl?(window.HCEdlStockage?.button(r)||''):'')+(legacyPassage?legacyCodeButton:'')+(rightsReady&&readState==='ready'?(window.HCPassageStockageCodeV348?.adminButton(r)||''):'')+(window.HCStockageProlongation?.planningBadge(r)||'')+'<p class="hc-planning-feedback" role="status"></p></article>';
  const stale=s?.horaire_confirme&&(s.empreinte_confirmee!==r.empreinte||minute(s.horaire_confirme)!==minute(time));
  const collisions=!!time&&!isArchived(r)&&rows.some(other=>{
   const o=records.get(other.id);if(other.id===r.id||!eventTime(other)||o?.cles_effectuees_le)return false;
   try{return C.overlap(C.slot(p.kind,time.slice(0,16)),C.slot(other.plan.kind,eventTime(other).slice(0,16)));}catch{return false;}
  });
  const guide=C.guidance(p);
  const who=r.missions?.convoyeurs,partner=who?[who.prenom,who.nom].filter(Boolean).join(' '):'Partenaire à attribuer';
  return '<article class="card hc-planning-card" data-planning-id="'+esc(r.id)+'"><div class="card-header"><div><span class="badge">'+(s?.cles_effectuees_le?(inbound?'Archivé · Clés reçues':'Archivé · Clés remises'):isArchived(r)?'Archivé · Clés non confirmées':past(r)?'À régulariser · Clés non confirmées':(inbound?'À réceptionner':'À remettre'))+'</span><h3>'+esc(p.mission.marque_modele||'Véhicule')+' · '+esc(p.mission.immatriculation||'Immatriculation à compléter')+'</h3><p>'+esc(r.missions?.reference_courte||r.missions?.reference||r.clients?.numero_client||'Dossier')+' · '+esc(partner)+'</p></div><strong>'+esc(fmt(s?.horaire_confirme||time))+'</strong></div>'
  +'<div class="hc-planning-estimate"><p><strong>'+esc(guide.label)+' :</strong> '+esc(guide.when.replace(/(\d{4})-(\d{2})-(\d{2})/g,'$3/$2/$1'))+'</p><p>'+esc(guide.address)+'</p><p><strong>'+esc(guide.target)+' :</strong> '+esc(fmt(time))+'</p><p>'+esc(C.POINT)+'</p><p><strong>Prévoir 45 minutes de battement.</strong> '+esc(guide.rule)+'</p></div>'
  +'<p>'+(past(r)&&!s?.cles_effectuees_le?'Rendez-vous passé · remise des clés non confirmée':s?.cles_effectuees_le?'Clés '+(inbound?'reçues':'remises')+' le '+esc(_dvDateHeure(s.cles_effectuees_le)):s?.horaire_confirme?'Horaire confirmé':time?'Horaire à confirmer':inbound?'Votre heure de réception reste à fixer':'Votre heure de remise au convoyeur reste à fixer')+'</p>'
  +(stale&&!isArchived(r)?'<p class="hc-planning-warning">La préparation a changé depuis la confirmation. Vérifiez le rendez-vous.</p>':'')
  +(collisions?'<p class="hc-planning-warning">Un autre rendez-vous chevauche ces 20 minutes de remise.</p>':'')
  +'<p><strong>'+ (inbound?'Votre intervention : réceptionner le véhicule au point HelixCar.':'Votre intervention : remettre le véhicule au convoyeur au point HelixCar.')+'</strong></p>'
  +'<div class="hc-prep-toolbar"><button type="button" class="btn btn-outline" data-planning-action="ouvrir">Consulter la mission</button>'
  +(!isArchived(r)?'<button type="button" class="btn btn-primary" data-planning-action="confirmer"'+(!time?' disabled':'')+'>'+(s?.horaire_confirme&&!stale?'Horaire confirmé':'Confirmer cet horaire')+'</button><button type="button" class="btn btn-outline" data-planning-action="modifier">Modifier l’horaire</button><div class="hc-planning-cles"><span>'+(inbound?'Clés reçues ?':'Clés remises ?')+'</span><button type="button" class="btn btn-outline" data-planning-action="cles">Oui</button><button type="button" class="btn btn-outline" data-planning-action="non" aria-pressed="true">Non</button></div>':'')+'</div>'+(isArchived(r)?archiveKeys(r):'')+(window.HCEdlStockage?.button(r)||'')+(window.HCRemiseStockageCode?.adminButton(r)||'')+'<p class="hc-planning-feedback" role="status"></p></article>';
 }).join(''));
}
// The existing storage keys action routes an explicitly scoped recipe to
// its server-side proof. No fallback on an error or closed recipe.
async function traiterPassageRecette(r,answer,out){
 const scope=await sbAuth.rpc('hc_stockage_recette_eligibilite_v97',{p_client_id:r.client_id});
 if(scope.error)throw Error('Vérification du circuit de stockage indisponible. Actualisez le planning.');
 const c=scope.data||{};
 if(c.code==='NON_CIBLE')return false;
 if(c.code==='RECETTE_CLOTUREE')throw Error('Cette recette est clôturée. Les passages validés restent consultables.');
 if(c.code!=='RECETTE'||!c.devis_id)throw Error('Le circuit de recette doit être vérifié avant de confirmer les clés.');
 if(!answer){out.textContent='Passage non confirmé. Aucune récompense déclenchée.';return true;}
 const result=await sbAuth.rpc('hc_confirmer_stockage_recette_v97',{p_devis_id:c.devis_id,p_evenement:r.id});
 if(result.error){const detail=String(result.error.message||'');if(detail.includes('PASSAGE_CODE_OBLIGATOIRE'))throw Error('Vérifiez le code présenté et l’identité avant de confirmer les clés.');if(detail.includes('PASSAGE_ASSURANCE_A_VERIFIER'))throw Error('Vérifiez la couverture du véhicule avant sa réception.');if(detail.includes('PASSAGE_CODE_NON_AUTORISE')||detail.includes('PASSAGE_CLOTURE_NON_AUTORISEE'))throw Error('Le circuit de contrôle du passage doit être activé et vérifié.');throw Error('Confirmation du passage indisponible. Actualisez le planning.');}
 const code=result.data?.code;
 const messages={EDL_SCOPE_NON_ACTIF:'Ouvrez et scellez le constat de ce passage avant de continuer.',CODE_PASSAGE_NON_ACTIF:'La vérification du code doit être activée pour ce véhicule et ce rendez-vous.',ASSURANCE_SCOPE_NON_ACTIF:'La couverture d’assurance du véhicule doit être vérifiée avant sa réception.',PASSAGE_FUTUR:'Ce rendez-vous n’a pas encore eu lieu. Aucune clé ni récompense enregistrée.',DEPOT_NON_CONFIRME:'Confirmez d’abord la réception du véhicule.',DOSSIER_NON_VALIDE:'Le dossier doit être validé à nouveau.',PASSAGE_EXISTANT_A_RECONTROLER:'Une ancienne remise doit être contrôlée avant de poursuivre.',PREUVE_A_RECONTROLER:'Le justificatif de ce passage doit être contrôlé.'};
 if(!['PASSAGE_CONFIRME','STOCKAGE_TERMINE','DEJA_CONFIRME'].includes(code))throw Error(messages[code]||'Le passage n’a pas été confirmé par le serveur.');
 const state=await sbAuth.from('planning_passages_clients').select('*').eq('evenement',r.id).eq('client_id',r.client_id).single();
 if(state.error||!state.data)throw Error('Passage enregistré. Actualisez pour voir son nouvel état.');
 records.set(r.id,state.data);render();
 return true;
}
const section=document.getElementById('page-admin-planning');
section.addEventListener('change',e=>{if(e.target.matches('#hc-planning-day,#hc-planning-kind,#hc-planning-state'))render();});
section.addEventListener('click',async e=>{
 const b=e.target.closest('button');if(!b)return;if(b.id==='hc-planning-refresh'){await load();return;}
 const card=b.closest('[data-planning-id]'),r=rows.find(x=>x.id===card?.dataset.planningId);if(!r)return;
 if(busy)return;busy=true;++ticket;
 const out=card.querySelector('.hc-planning-feedback');b.disabled=true;if(b.dataset.planningAction!=='enregistrer')out.textContent='';
 try{
  const kind=b.dataset.planningAction;
  if(readState!=='ready')throw Error('Actualisez le planning avant toute confirmation.');
  if(r.clientPassage&&['cles_client','non','archive_oui','archive_non'].includes(kind)&&(!rightsReady||(window.HCEdlStockage?.canOpen?.(r)&&!window.HCRemiseStockageCode?.adminButton(r))||window.HCPassageStockageCodeV348?.hasAdmin?.(r)))throw Error('Le contrôle du passage doit être effectué dans l’état des lieux, code et clés.');
  if(kind==='code_stockage_v348'){if(!window.HCPassageStockageCodeV348)throw Error('Vérification momentanément indisponible.');await window.HCPassageStockageCodeV348.openAdmin(r);return;}
  if(kind==='code_stockage'){if(!window.HCRemiseStockageCode)throw Error('Code de remise momentanément indisponible.');await window.HCRemiseStockageCode.openAdmin(r);return;}
  if(kind==='edl_stockage'){if(!window.HCEdlStockage)throw Error('État des lieux momentanément indisponible.');await window.HCEdlStockage.open(r);return;}
  if(kind==='ouvrir'){
   if(r.mission_id)await HC_ACTIONS.ouvrirDetailsPreparation(r.mission_id);
   else{
    const dialog=document.getElementById('modal-preparation-detail');dialog.querySelector('.hc-prep-detail-body').innerHTML=hcPreparationCarteOpportunite({preparation_annonce:HCPreparation.publicData(r.plan)},{detailsOnly:true});openModal('preparation-detail');
   }
   return;
  }
  if(kind==='archive_oui'||kind==='archive_non'){
   if(!isArchived(r))throw Error('Actualisez le planning avant de continuer.');
   const answer=kind==='archive_oui';
   if(!confirm('Enregistrer « '+(answer?'Oui':'Non')+' » pour les clés ?'))return;
   if(r.clientPassage){
    if(await traiterPassageRecette(r,answer,out))return;
    const response=await sbAuth.from('planning_passages_clients').upsert({evenement:r.id,client_id:r.client_id,cles_reponse:answer,cles_effectuees_le:answer?new Date().toISOString():null,cles_effectuees_par:(await sbAuth.auth.getSession()).data.session.user.id}).select().single();
    if(response.error)throw Error(response.error.message);records.set(r.id,response.data);
   }else{
    const response=await sbAuth.rpc('repondre_cles_archive',{p_preparation_id:r.baseId||r.id,p_etape:r.plan.kind,p_reponse:answer,p_revision:(r.returnEvent?retourRecords.get(r.baseId):records.get(r.id))?.revision||0});
    if(response.error)throw Error(response.error.message);
    if(r.returnEvent){retourRecords.set(r.baseId,response.data);syncRetourStates();}else records.set(r.id,response.data);
   }
   render();return;
  }
  if(isArchived(r)){out.textContent='Rendez-vous archivé : consultation uniquement.';return;}
  if(kind==='modifier'){
   out.innerHTML='<label>Nouvel horaire <input type="time" data-planning-hour value="'+esc(minute(schedule(r.plan)).slice(11))+'"></label> <button type="button" class="btn btn-primary" data-planning-action="enregistrer">Enregistrer</button>';return;
  }
  if(kind==='enregistrer'){
   const hour=card.querySelector('[data-planning-hour]')?.value;
   if(!/^\d{2}:\d{2}$/.test(hour||''))throw Error('Renseignez un horaire.');
   const response=await sbAuth.rpc('modifier_horaire_helixcar',{p_preparation_id:r.baseId||r.id,p_etape:r.plan.kind,p_horaire:minute(schedule(r.plan)).slice(0,10)+'T'+hour,p_ancien:minute(schedule(r.plan))});
   if(response.error)throw Error(response.error.message);
   busy=false;await load();return;
  }
  if(kind==='cles_client'){
   if(!confirm('Confirmer que la remise physique des clés a eu lieu ?'))return;
   if(await traiterPassageRecette(r,true,out))return;
   const response=await sbAuth.from('planning_passages_clients').insert({evenement:r.id,client_id:r.client_id}).select().single();
   if(response.error)throw Error(response.error.message);records.set(r.id,response.data);render();return;
  }
  if(kind==='non'){out.textContent='Rendez-vous conservé à venir : les clés ne sont pas encore '+(r.plan.kind.includes('reception')||r.plan.kind==='avant_stockage'?'reçues.':'remises.');return;}
  if(['cles','recevoir','remettre'].includes(kind)){
   const s=records.get(r.id),time=schedule(r.plan);
   if(!s?.horaire_confirme||minute(s.horaire_confirme)!==minute(time)||(!r.returnEvent&&s.empreinte_confirmee!==r.empreinte)){out.textContent='Confirmez d’abord l’horaire actuel, puis indiquez Oui pour les clés.';return;}
  }
  if(!confirm(['cles','recevoir','remettre'].includes(kind)?'Confirmer que la remise physique des clés a eu lieu ?':'Confirmer ce rendez-vous HelixCar ?'))return;
  await action(r.id,kind);render();
 }catch(err){out.textContent=err.message;}finally{b.disabled=false;busy=false;}
});
window.HCPlanning={load,action};
window.chargerPlanningHelixCar=load;
window.addEventListener('hc-session-fermee',()=>{++ticket;rows=[];records.clear();retourRecords.clear();readState='idle';rightsReady=false;hasSnapshot=false;panel().textContent='';delete panel().dataset.contenu;});
})();
