/* Boîte privée : lecture utilisateur et événement métier sont séparés. */
(function(){
  'use strict';
  const root=document.getElementById('hc-notifs');
  if(!root)return;
  const bell=document.getElementById('hc-notifs-toggle'), badge=document.getElementById('hc-notifs-badge'),
    panel=document.getElementById('hc-notifs-panel'), list=document.getElementById('hc-notifs-list'),
    countText=document.getElementById('hc-notifs-count'), clear=document.getElementById('hc-notifs-clear'),
    status=document.getElementById('hc-notifs-status'), more=document.getElementById('hc-notifs-more');
  const labels={
    newsletter_recue:['📢','Nouvelle newsletter','Une information ou une consigne de HelixCar est disponible.'],
    bienvenue:['✦','Bienvenue chez HelixCar','Votre espace est prêt. Retrouvez toutes vos informations depuis votre profil.'],
    document_client_recu:['📄','Document reçu du client','Un document est disponible pour vérification et transmission.'],
    document_client_transmis:['📄','Nouveau document de mission','HelixCar vous a transmis un document.'],
    mission_en_retard:['!','Mission en attente de démarrage','Le créneau prévu est dépassé sans démarrage confirmé.'],
    document_a_corriger:['✎','Document à corriger','HelixCar vous demande de renvoyer une version corrigée.'],
    document_a_signer:['📄','Document à compléter','Un document à remplir ou signer a été ajouté à votre mission.'],
    signalement_mission:['!','Signalement de mission','Un partenaire demande votre attention.'],
    signalement_reponse:['✓','Réponse au signalement','HelixCar a répondu à votre signalement.'],
    piece_obligatoire_recue:['📄','Pièce obligatoire reçue','Un document de fin de mission est disponible pour vérification.'],
    document_signe_recu:['✓','Document signé reçu','Un partenaire a renvoyé un document à vérifier.'],
    document_signe_a_corriger:['✎','Document signé à corriger','HelixCar vous demande de corriger un document personnalisé.'],
    candidature_recue:['👤','Nouvelle candidature','Un professionnel a postulé à une mission.'],
    mission_attribuee:['🚗','Mission attribuée','Une mission vous a été attribuée. Retrouvez les détails dans votre espace.'],
    mission_planifiee:['📅','Mission planifiée','HelixCar a confirmé l’attribution de votre prestation.'],
    mission_demarrage:['🚗','Mission en cours','Votre prestation a commencé.'],
    mission_a_valider:['✓','Mission à vérifier','Une prestation terminée attend votre vérification.'],
    mission_terminee:['✓','Mission terminée','La prestation a été validée par HelixCar.'],
    devis_envoye:['📄','Nouveau devis','Votre devis est disponible dans votre espace.'],
    paiement_confirme:['€','Paiement confirmé','Un dossier payé est à consulter dans les demandes de devis.'],
    stockage_conditions_a_confirmer:['📄','Stockage : conditions à confirmer','Une garde chez HelixCar est prévue. Complétez la déclaration et son justificatif dans votre dossier avant la prise en charge.']
  };
  const espaces={
    client:{aide:'Les nouveaux devis, le suivi de vos prestations et les informations importantes apparaîtront ici.',page:'client-missions',cta:'Voir mes prestations',bienvenue:'Votre compte client a été créé. Vous pouvez désormais suivre vos devis et vos prestations.'},
    convoyeur:{aide:'Retrouvez ici les nouvelles de vos missions et les informations de HelixCar.',page:'convoyeur-missions',cta:'Voir mes missions',bienvenue:'Votre espace professionnel est prêt. Bienvenue dans le réseau HelixCar !'},
    admin:{aide:'Les nouvelles candidatures, les paiements et les missions à vérifier apparaîtront ici.',page:'admin-operations',cta:'Voir les missions'}
  };
  const PAGE=25;
  let generation=0, context=null, rows=[], limit=PAGE, busy=false, timer=null, count=null, countKnown=false, listeChargee=false, error=false, refreshToken=0;
  function role(){return typeof currentRole==='string'?currentRole:'';}
  function visible(){return document.getElementById('app')?.classList.contains('visible')&&!document.hidden;}
  function valid(c){return c&&context===c&&c.generation===generation&&role()===c.role&&visible();}
  function open(){return !panel.hidden;}
  function statusText(msg){status.textContent=msg||'';status.hidden=!msg;}
  function updateCount(){
    badge.hidden=!countKnown||!count;badge.textContent=count>99?'99+':String(count||0);
    bell.setAttribute('aria-label',countKnown?'Notifications'+(count?' · '+count+' non lue'+(count>1?'s':''):' · aucune non lue'):'Notifications');
    countText.textContent=error?'Actualisation indisponible':countKnown?(count?count+' notification'+(count>1?'s':'')+' non lue'+(count>1?'s':''):'Vous êtes à jour'):'Consultez les nouvelles de votre espace';
    clear.disabled=busy||!countKnown||!count;
  }
  function el(tag,cls,text){const e=document.createElement(tag);if(cls)e.className=cls;if(text!=null)e.textContent=text;return e;}
  function formatDate(v){const d=new Date(v);return Number.isNaN(d.getTime())?'':new Intl.DateTimeFormat('fr-FR',{dateStyle:'short',timeStyle:'short',timeZone:'Europe/Paris'}).format(d);}
  function render(){
    const focused=document.activeElement?.dataset?.notificationId;
    list.replaceChildren();
    if(!rows.length){
      if(error||!listeChargee)list.append(el('p','hc-notifs-empty',error?'Notifications indisponibles pour le moment.':'Chargement…'));
      else{
        const r=espaces[role()];const box=el('div','hc-notifs-empty-card');
        const icon=el('div','hc-notifs-empty-icon','✓');icon.setAttribute('aria-hidden','true');
        box.append(icon,el('h3','','Vous êtes à jour !'),el('p','','Vous n’avez aucune notification pour le moment.'),el('p','hc-notifs-empty-aide',r?.aide||'Les nouvelles informations apparaîtront ici automatiquement.'));
        if(r){const b=el('button','hc-notifs-empty-action',r.cta+' →');b.type='button';b.addEventListener('click',()=>{if(valid(context)){closePanel();showPage(r.page);}});box.append(b);}
        list.append(box);
      }
    }
    rows.forEach(n=>{
      const l=labels[n.evenement];if(!l)return;
      const b=el('button','hc-notifs-item');b.type='button';b.dataset.notificationId=n.id;b.dataset.unread=String(!n.lu_le);b.disabled=busy;
      b.setAttribute('aria-label',l[1]+(!n.lu_le?' — non lue':' — lue'));const icon=el('span','hc-notifs-icon',l[0]);icon.setAttribute('aria-hidden','true');
      const copy=el('span','hc-notifs-copy');copy.append(el('strong','',l[1]),el('span','',n.evenement==='bienvenue'?(espaces[role()]?.bienvenue||l[2]):l[2]));
      if(n.libelle_document)copy.append(el('span','',n.libelle_document));
      if(n.reference_mission)copy.append(el('span','',n.reference_mission));
      const time=el('time','',n.evenement==='newsletter_recue'?new Date(n.cree_le).toLocaleDateString('fr-FR',{timeZone:'Europe/Paris'}):formatDate(n.cree_le));time.dateTime=n.cree_le;copy.append(time);b.append(icon,copy);
      if(!n.lu_le){const dot=el('span','hc-notifs-unread');dot.setAttribute('aria-hidden','true');b.append(dot);}
      b.addEventListener('click',()=>selectNotification(n));list.append(b);
      if(focused===n.id)b.focus({preventScroll:true});
    });
    more.hidden=rows.length!==limit;more.disabled=busy;
  }
  async function load(withList=open()){
    const c=context;if(!valid(c))return;
    const token=++refreshToken;
    try{
      // V17 fonctionne tant que la migration de recette n'est pas activée.
      if(c.lifecycleReady===undefined){
        try{const p=await sbAuth.from('notifications_espaces').select('id,reference_mission').eq('espace',c.role).limit(1);
          if(!valid(c)||token!==refreshToken)return;
          c.lifecycleReady=!p.error;
        }catch(_){if(!valid(c)||token!==refreshToken)return;c.lifecycleReady=false;}
      }
      if(c.role==='admin'&&c.lifecycleReady&&Date.now()-(c.lastRetardCheck||0)>60000){
        c.lastRetardCheck=Date.now();
        try{await sbAuth.rpc('hc_actualiser_retards');}catch(_){}
        if(!valid(c)||token!==refreshToken)return;
      }
      const base=()=>sbAuth.from('notifications_espaces').select('id',{count:'exact',head:true}).eq('espace',c.role).is('lu_le',null);
      const requests=[base()];
      if(withList)requests.push(sbAuth.from('notifications_espaces').select('id,evenement,mission_id,devis_id,piece_id,cle,cree_le,lu_le'+(c.lifecycleReady?',libelle_document,reference_mission':'')).eq('espace',c.role).order('cree_le',{ascending:false}).order('id',{ascending:false}).range(0,limit-1));
      const [a,b]=await Promise.all(requests);
      if(!valid(c)||token!==refreshToken)return;
      if(a.error||(b&&b.error)||typeof a.count!=='number')throw Error('lecture');
      count=a.count;countKnown=true;error=false;
      if(b){rows=b.data||[];listeChargee=true;}
      updateCount();if(open()&&b)render();
      if(open()&&!busy)statusText('');
    }catch(e){if(!valid(c)||token!==refreshToken)return;error=true;updateCount();if(open()){statusText('Impossible de charger les notifications.');render();}}
  }
  function positionPanel(){
    if(!open())return;
    const mobile=window.innerWidth<=768,bar=root.closest('.topbar');
    if(mobile&&bar){
      // Sur téléphone, le panneau occupe sa vraie place sous la barre,
      // pour ne pas recouvrir ou toucher la rubrique suivante.
      panel.classList.add('hc-notifs-inline');
      if(panel.previousElementSibling!==bar)bar.insertAdjacentElement('afterend',panel);
    }else{
      panel.classList.remove('hc-notifs-inline');
      if(panel.parentElement!==root)root.appendChild(panel);
    }
  }
  function showPanel(){panel.hidden=false;bell.setAttribute('aria-expanded','true');positionPanel();}
  function closePanel(){
    panel.hidden=true;bell.setAttribute('aria-expanded','false');panel.classList.remove('hc-notifs-inline');
    // Le bandeau fermé ne contient que les commandes réellement visibles.
    // Le panneau est rangé à côté du bandeau, et replacé à l'ouverture.
    const bar=root.closest('.topbar');
    if(bar&&panel.previousElementSibling!==bar)bar.insertAdjacentElement('afterend',panel);
  }
  function reset(){
    generation++;refreshToken++;context=null;rows=[];limit=PAGE;busy=false;count=null;countKnown=false;listeChargee=false;error=false;
    clearTimeout(timer);timer=null;closePanel();statusText('');updateCount();render();
  }
  function plan(){clearTimeout(timer);if(valid(context))timer=setTimeout(async()=>{if(!busy)await load();plan();},15000);}
  async function connect(){
    reset();const g=generation,r=role();
    if(!['client','admin','convoyeur'].includes(r)||!visible()||typeof sbAuth==='undefined'||!sbAuth)return;
    try{const a=await sbAuth.auth.getSession();if(g!==generation||role()!==r||!visible()||!a.data?.session?.user?.id)return;
      context={generation:g,role:r,uid:a.data.session.user.id};await load(false);plan();
    }catch(e){}
  }
  async function mark(c,id){
    let q=sbAuth.from('notifications_espaces').update({lu_le:new Date().toISOString()}).eq('espace',c.role).is('lu_le',null);
    if(id)q=q.eq('id',id);
    const r=await q;if(r.error)throw Error('marquage');
  }
  async function navigate(c,n){
    if(!valid(c))return false;
    if(n.evenement==='newsletter_recue'){
      const id=/^newsletter:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/i.exec(n.cle||'')?.[1];
      if(c.role!=='convoyeur'||!id||!window.HCCommunications?.openById)return false;
      showPage('convoyeur-communications');return await window.HCCommunications.openById(id);
    }
    if(n.evenement==='bienvenue'&&['client','convoyeur'].includes(c.role)){showPage(c.role+'-profil');return true;}
    if(n.mission_id){
      const id=n.mission_id;
      if(['signalement_mission','signalement_reponse'].includes(n.evenement)&&window.HCSignalements&&['admin','convoyeur'].includes(c.role)){await HCSignalements.open(id);return true;}
      if(['document_a_signer','document_signe_recu','document_signe_a_corriger'].includes(n.evenement)&&window.HCDocsSignes&&['admin','convoyeur'].includes(c.role)){await HCDocsSignes.open({missionId:id});return true;}
      if(c.role==='admin'){
        const r=await sbAuth.from('missions').select('id').eq('id',id).maybeSingle();
        if(!valid(c)||r.error||!r.data)return false;
        showPage('admin-operations');
        if(['piece_obligatoire_recue','document_client_recu'].includes(n.evenement)&&window.HCSuivi?.documents){
          const piece=n.evenement==='document_client_recu'?n.piece_id:/^piece-recue:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/i.exec(n.cle||'')?.[1];
          if(piece){
            // Vérifier l'appartenance de la pièce à cette mission avant de l'ouvrir.
            const doc=await sbAuth.from('pieces_mission').select('id').eq('id',piece).eq('mission_id',id).maybeSingle();
            if(!valid(c))return false;
            if(!doc.error&&doc.data){await window.HCSuivi.documents(id,null,null,{pieceId:piece});return true;}
          }
        }
        await window.HCMissions?.openMission(id);return true;
      }
      if(c.role==='client'){
        const r=await sbAuth.from('v_mes_missions').select('id').eq('id',id).maybeSingle();
        if(!valid(c)||r.error||!r.data)return false;
        showPage('client-missions');await ouvrirRecapMissionClient(id);return true;
      }
      if(c.role==='convoyeur'){
        const conv=window._currentConvoyeur;
        const missions=await lireMissionsPartenaire(conv);
        if(!valid(c)||!conv||window._currentConvoyeur!==conv)return false;
        const groupes=HCPartenaireMissions.partition(missions,conv.id);
        const rubrique=['a_venir','en_cours','historique'].find(r=>groupes[r].some(x=>x.m.id===id));
        if(!rubrique)return false;
        selectionMissionsPartenaire(rubrique);showPage('convoyeur-missions');await chargerMissionsAttribuees();
        if(['document_a_corriger','document_client_transmis'].includes(n.evenement)&&n.piece_id&&valid(c)){
          const doc=await sbAuth.from('pieces_mission').select('id').eq('id',n.piece_id).eq('mission_id',id).maybeSingle();
          if(!valid(c))return false;
          if(!doc.error&&doc.data&&window.HCSuivi?.documents){await window.HCSuivi.documents(id,null,null,{pieceId:n.piece_id});return true;}
        }
        if(!valid(c))return false;
        const card=Array.from(document.querySelectorAll('[data-mission-partenaire]')).find(e=>e.dataset.missionPartenaire===id);
        if(card){card.classList.add('hc-notifs-highlight');card.scrollIntoView({block:'center',behavior:'smooth'});setTimeout(()=>card.classList.remove('hc-notifs-highlight'),3000);}
        return true;
      }
    }else if(n.devis_id){
      if(c.role==='admin'){
        const r=await sbAuth.from('devis').select('client_id').eq('id',n.devis_id).maybeSingle();
        if(!valid(c)||r.error||!r.data)return false;
        showPage('admin-devis');await ouvrirFicheDemande(r.data.client_id);return true;
      }
      if(c.role==='client'&&n.evenement==='stockage_conditions_a_confirmer'){
        const r=await sbAuth.from('v_mes_devis').select('id,client_id').eq('id',n.devis_id).maybeSingle();
        if(!valid(c)||r.error||!r.data?.client_id)return false;
        showPage('client-dashboard');if(typeof loadDemandesClient==='function')await loadDemandesClient();
        if(!valid(c))return false;
        const card=Array.from(document.querySelectorAll('#client-demandes-liste article[data-demande]')).find(e=>e.dataset.demande===r.data.client_id);
        if(!card)return false;const group=card.closest('details.hc-demandes-accordeon');if(group)group.open=true;
        card.classList.add('hc-notifs-highlight');card.scrollIntoView({block:'center',behavior:'smooth'});setTimeout(()=>card.classList.remove('hc-notifs-highlight'),3000);return true;
      }
      if(c.role==='client'){
        const r=await sbAuth.from('v_mes_devis').select('id').eq('id',n.devis_id).maybeSingle();
        if(!valid(c)||r.error||!r.data)return false;
        showPage('client-devis');return true;
      }
    }
    return false;
  }
  async function selectNotification(n){
    const c=context;if(busy||!valid(c))return;busy=true;updateCount();render();statusText('');let message='';
    try{
      if(!n.lu_le)await mark(c,n.id);
      if(!valid(c))return;
      closePanel();
      if(!await navigate(c,n)&&valid(c)){showPanel();message='Ce dossier n’est plus accessible depuis votre espace.';}
    }catch(e){if(valid(c)){showPanel();message='Action indisponible. Réessayez.';}}
    finally{if(valid(c)){busy=false;updateCount();render();await load(open());if(valid(c)&&message)statusText(message);}}
  }
  bell.addEventListener('click',async()=>{
    if(open()){closePanel();return;}
    showPanel();render();
    if(!valid(context)){
      const g=generation,r=role();statusText('Chargement…');
      try{const a=await sbAuth.auth.getSession();if(g===generation&&role()===r&&visible()&&a.data?.session?.user?.id)context={generation:g,role:r,uid:a.data.session.user.id};}catch(e){}
    }
    if(valid(context)){await load(true);plan();}else statusText('Reconnectez-vous pour consulter vos notifications.');
  });
  clear.addEventListener('click',async()=>{
    const c=context;if(!valid(c)||busy)return;busy=true;updateCount();let echec=false;
    try{await mark(c,null);}catch(e){echec=true;}
    finally{if(valid(c)){busy=false;await load(true);if(echec&&valid(c))statusText('Marquage impossible. Réessayez.');}}
  });
  more.addEventListener('click',async()=>{if(!busy&&valid(context)){limit+=PAGE;await load(true);}});
  document.getElementById('hc-notifs-close').addEventListener('click',()=>{closePanel();bell.focus();});
  window.addEventListener('resize',positionPanel);
  window.addEventListener('scroll',positionPanel,{passive:true});
  document.addEventListener('keydown',e=>{if(e.key==='Escape'&&open()){closePanel();bell.focus();}});
  document.addEventListener('click',e=>{if(open()&&!root.contains(e.target)&&!panel.contains(e.target))closePanel();});
  window.addEventListener('hc:role-ready',connect);
  window.addEventListener('hc-session-fermee',reset);
  window.addEventListener('hc:page',closePanel);
  window.addEventListener('online',()=>{if(valid(context))load();else if(visible())connect();});
  document.addEventListener('visibilitychange',()=>{if(document.hidden){clearTimeout(timer);timer=null;}else if(valid(context)){load();plan();}else if(visible())connect();});
  window.HCNotifications={refresh:()=>load(),reset,connect};
  closePanel();
  if(visible())connect();
})();

