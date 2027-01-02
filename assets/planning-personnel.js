/* Planning en lecture seule : les mêmes sources authentifiées que Mes missions. */
(function(root){
  'use strict';
  const DAYS=['Lun','Mar','Mer','Jeu','Ven','Sam','Dim'];
  const PLANIFIEES=new Set(['acceptee','en_cours','restitution_requise','restitution_en_cours','edl_termine','fini','terminee','annulee','annule']);
  const pad=n=>String(n).padStart(2,'0');
  const dateCivil=d=>d.getUTCFullYear()+'-'+pad(d.getUTCMonth()+1)+'-'+pad(d.getUTCDate());
  const parisFormatter=new Intl.DateTimeFormat('fr-FR',{timeZone:'Europe/Paris',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'});
  function civil(value){
    const s=String(value||'').trim();
    if(/(?:Z|[+-]\d\d:\d\d)$/i.test(s)){
      const d=new Date(s);if(!Number.isFinite(d.getTime()))return null;
      const p=Object.fromEntries(parisFormatter.formatToParts(d).map(v=>[v.type,v.value]));
      return {day:p.year+'-'+p.month+'-'+p.day,time:p.hour+':'+p.minute};
    }
    const m=s.match(/^(\d{4}-\d{2}-\d{2})(?:[T ](\d{2}:\d{2})(?::\d{2}(?:\.\d+)?)?)?$/);
    if(!m)return null;const d=new Date(m[1]+'T00:00:00Z');
    return Number.isFinite(d.getTime())&&dateCivil(d)===m[1]?{day:m[1],time:m[2]||''}:null;
  }
  const today=(d=new Date())=>civil(d.toISOString()).day;
  function grid(month){
    const start=new Date(month+'-01T00:00:00Z');if(!Number.isFinite(start.getTime()))return [];
    const offset=(start.getUTCDay()+6)%7,days=new Date(Date.UTC(start.getUTCFullYear(),start.getUTCMonth()+1,0)).getUTCDate();
    return Array.from({length:Math.ceil((offset+days)/7)*7},(_,i)=>i<offset||i>=offset+days?null:dateCivil(new Date(Date.UTC(start.getUTCFullYear(),start.getUTCMonth(),i-offset+1))));
  }
  function shift(month,delta){const d=new Date(month+'-01T00:00:00Z');d.setUTCMonth(d.getUTCMonth()+delta);return dateCivil(d).slice(0,7);}
  function state(m){
    if(['annule','annulee'].includes(m.statut))return 'annule';
    if(m.statut==='terminee')return 'termine';
    if(['en_cours','restitution_requise','restitution_en_cours','edl_termine','fini'].includes(m.statut))return 'encours';
    return 'prevu';
  }
  const onsite=m=>['nettoyage','professionnel'].includes(m.type_mission);
  const passage=m=>m.type_mission==='stockage_rdv';
  function storageEntries(list){return (list||[]).filter(r=>r.event_id&&['depot','retrait'].includes(r.etape)&&['acceptee','en_cours','terminee','annulee','annule'].includes(r.statut)&&civil(r.jour+'T'+r.heure)).map(r=>({m:{id:r.event_id,reference:r.dossier_reference,type_mission:'stockage_rdv',statut:r.statut,jour:r.jour,heure:r.heure,etape:r.etape,marque_modele:r.marque_modele,immatriculation:r.immatriculation}}));}
  function events(m,day){
    if(!m||!m.id||!PLANIFIEES.has(m.statut))return [];
    const result=[];
    const add=(value,label)=>{const x=civil(value);if(x?.day===day)result.push({label,time:x.time});};
    if(passage(m)){
      add(m.jour+'T'+m.heure,state(m)==='annule'?(m.etape==='depot'?'Dépôt annulé':'Récupération annulée'):m.etape==='depot'?(m.statut==='terminee'?'Véhicule déposé':'Dépôt du véhicule prévu'):(m.statut==='terminee'?'Véhicule récupéré':'Récupération du véhicule prévue'));
    }else if(onsite(m)){
      const a=civil(m.date_intervention),b=civil(m.date_fin_intervention||m.date_intervention);
      if(a&&b&&day>=a.day&&day<=b.day){
        const raw=String(m.heure_debut_intervention||m.heure_intervention||'').match(/\d{2}:\d{2}/)?.[0]||a.time;
        result.push({label:'Intervention prévue',time:raw});
      }
    }else{
      add(m.date_prise_en_charge,'Prise en charge prévue');add(m.date_livraison,'Livraison prévue');
      if(m.restitution){add(m.date_restitution_depart,'Restitution · départ prévu');add(m.date_restitution_arrivee,'Restitution · arrivée prévue');}
      const start=civil(m.date_prise_en_charge),end=civil(m.date_livraison);
      if(!result.length&&start&&end&&day>start.day&&day<end.day)result.push({label:'Mission programmée sur cette période',time:''});
      const rd=m.restitution&&civil(m.date_restitution_depart),ra=m.restitution&&civil(m.date_restitution_arrivee);
      if(!result.length&&rd&&ra&&day>rd.day&&day<ra.day)result.push({label:'Restitution programmée sur cette période',time:''});
    }
    return result.sort((a,b)=>(a.time||'99').localeCompare(b.time||'99'));
  }
  const terminalRank=m=>['termine','annule'].includes(state(m))?1:0;
  function dayMissions(rows,day){return rows.map(x=>({...x,events:events(x.m,day)})).filter(x=>x.events.length).sort((a,b)=>terminalRank(a.m)-terminalRank(b.m)||(a.events[0].time||'99').localeCompare(b.events[0].time||'99'));}
  function dayState(items){
    const keys=items.map(x=>state(x.m)).filter(k=>k!=='annule');
    if(!keys.length)return items.length?'annule':null;
    if(keys.every(k=>k==='termine'))return 'termine';
    if(keys.some(k=>k==='encours'||k==='termine'))return 'encours';
    return 'prevu';
  }
  function markers(items){
    const key=dayState(items);
    if(!key)return [];
    return items.length<3?items.map(()=>({state:key,count:0})):[{state:key,count:items.length}];
  }
  function monthIndex(rows,month){return new Map(grid(month).filter(Boolean).map(d=>[d,dayMissions(rows,d)]));}
  const api={civil,today,grid,shift,state,events,dayMissions,storageEntries,dayState,markers,monthIndex,PLANIFIEES};
  if(typeof module==='object'&&module.exports){module.exports=api;return;}
  const data={client:null,convoyeur:null};let version=0;
  const esc=v=>escapeHtml(String(v??''));
  const longDay=day=>new Intl.DateTimeFormat('fr-FR',{weekday:'long',day:'numeric',month:'long',year:'numeric',timeZone:'UTC'}).format(new Date(day+'T00:00:00Z'));
  const monthLabel=month=>new Intl.DateTimeFormat('fr-FR',{month:'long',year:'numeric',timeZone:'UTC'}).format(new Date(month+'-01T00:00:00Z'));
  const container=role=>document.getElementById('hc-planning-'+role);
  function owner(role){return role==='client'?window._currentClient?.authUserId:window._currentConvoyeur?.id;}
  function active(role){return currentRole===role&&document.getElementById('page-'+role+'-planning')?.classList.contains('active');}
  function render(role){
    const el=container(role),s=data[role];if(!el||!s||!active(role)||s.owner!==owner(role))return;
    if(s.indexRows!==s.rows||s.indexMonth!==s.month){s.indexRows=s.rows;s.indexMonth=s.month;s.index=monthIndex(s.rows,s.month);}
    const days=grid(s.month),chosen=s.index.get(s.day)||[],now=today();
    const incomplete=(!s.missionsReady&&s.missionsPending)||(role==='client'&&!s.storageReady&&s.storagePending),unknown=(!s.missionsReady&&!s.missionsPending)||(role==='client'&&!s.storageReady&&!s.storagePending);
    const statusLabels={prevu:'Planifiée',encours:'En cours / finalisation',termine:'Terminée',annule:'Annulée'};
    el.innerHTML='<div class="hcp-shell"><section class="hcp-calendar card"><div class="hcp-head"><div><p class="hcp-kicker">VOTRE CALENDRIER</p><h2>'+esc(monthLabel(s.month))+'</h2></div><div class="hcp-controls"><button type="button" data-hcp-shift="-1" aria-label="Mois précédent">‹</button><button type="button" data-hcp-today>Ce jour</button><button type="button" data-hcp-shift="1" aria-label="Mois suivant">›</button></div></div><div class="hcp-grid" aria-label="Calendrier '+esc(monthLabel(s.month))+'">'+DAYS.map(x=>'<span class="hcp-week">'+x+'</span>').join('')+days.map(d=>{
      if(!d)return '<span class="hcp-empty" aria-hidden="true"></span>';
      const items=s.index.get(d)||[],types=markers(items);
      return '<button type="button" class="hcp-day'+(d===s.day?' selected':'')+(d===now?' today':'')+'" data-hcp-day="'+d+'" aria-pressed="'+(d===s.day)+'" '+(d===now?'aria-current="date" ':'')+'aria-label="'+esc(longDay(d)+' · '+(incomplete&&!items.length?'Chargement des prestations':unknown&&!items.length?'Données à vérifier':items.length+(role==='client'?' prestation(s) ou rendez-vous':' prestation(s)'))+(items.length?' · '+statusLabels[dayState(items)]:'' ))+'"><strong>'+Number(d.slice(8))+'</strong><span class="hcp-dots" aria-hidden="true">'+types.map(k=>k.count?'<span class="hcp-count" data-state="'+k.state+'">'+k.count+' P</span>':'<i data-state="'+k.state+'"></i>').join('')+'</span></button>';
    }).join('')+'</div><div class="hcp-legend">'+Object.entries(statusLabels).map(([k,v])=>'<span><i data-state="'+k+'"></i>'+v+'</span>').join('')+'</div></section><section class="hcp-list card"><div class="hcp-day-head"><p class="hcp-kicker">'+(role==='client'?'VOS MISSIONS ET RENDEZ-VOUS':'VOS MISSIONS')+'</p><h2>'+esc(longDay(s.day))+'</h2><p>'+(incomplete&&!chosen.length?'Chargement des événements…':unknown&&!chosen.length?'Données à vérifier':chosen.length+(role==='client'?' événement'+(chosen.length===1?'':'s'):' mission'+(chosen.length===1?'':'s'))+(incomplete?' · chargement du reste…':unknown?' · suivi partiel':''))+'</p></div><div class="hcp-events" aria-live="polite">'+(chosen.length?chosen.map(x=>{
      const m=x.m,k=state(m),title=passage(m)?(m.etape==='depot'?'Stockage · Dépôt du véhicule':'Stockage · Récupération du véhicule'):onsite(m)?(m.prestation||(_missionPrestationClient(m))) : [m.ville_depart,m.ville_arrivee].filter(Boolean).join(' → ')||'Trajet à préciser';
      const subtitle=onsite(m)?m.ville_intervention:[m.marque_modele,m.immatriculation].filter(Boolean).join(' · ');
      const statut=k==='annule'?'Annulé':passage(m)?(k==='termine'?'Effectué':k==='encours'?'En cours':'Prévu'):role==='client'?_phaseMissionClient(m):x.etat?.texte||statusLabels[k];
      return '<article class="hcp-event"><div class="hcp-event-top"><small>'+esc(referenceMission(m)||'Mission')+'</small><span class="hcp-status" data-state="'+k+'">'+esc(statut)+'</span></div><h3>'+esc(title)+'</h3>'+(subtitle?'<p>'+esc(subtitle)+'</p>':'')+'<ul>'+x.events.map(e=>'<li><strong>'+esc(e.time||'Heure à préciser')+'</strong> <span>'+esc(e.label)+'</span></li>').join('')+'</ul><button class="btn btn-outline" type="button" data-hcp-open="'+esc(m.id)+'">'+(passage(m)?'Voir la prestation':'Voir la mission')+'</button>'+(role==='client'&&passage(m)&&!s.codesLoading?(window.HCPassageStockageCodeV348?.clientActionForEvent?.(m.id)||((m.statut==='terminee')?(window.HCPassageStockageCodeV348?.clientHistoryAction?.(m.id)||''):'')):'')+'</article>';
    }).join(''):'<div class="hcp-zero"><span aria-hidden="true">🗓</span><strong>'+(incomplete?'Chargement en cours…':unknown?'Certaines données sont momentanément indisponibles':role==='client'?'Aucune mission ni rendez-vous prévu ce jour':'Aucune mission prévue ce jour')+'</strong><p>'+(incomplete?'Vos rendez-vous apparaîtront dès leur chargement.':unknown?'Utilisez Actualiser dans quelques instants.':'Choisissez une autre date ou changez de mois.')+'</p></div>')+'</div></section></div>'+(s.storageUnavailable||s.missionsUnavailable?'<p role="status">Actualisation temporairement indisponible. '+(s.storageReady||s.missionsReady?'Derniers éléments connus affichés. ':'')+'Réessayez dans quelques instants.</p>':'')+(role==='client'&&s.codesUnavailable?'<p role="status">Le contrôle du code est momentanément indisponible.</p>':'')+(role==='client'&&!s.codesLoading?(window.HCRemiseStockageCode?.clientPanel()||'')+(window.HCPassageStockageCodeV348?.clientPanel()||''):'');
    el.onclick=async ev=>{
      if(!active(role)||owner(role)!==s.owner)return;
      const b=ev.target.closest('button');if(!b)return;
      if(role==='client'&&b.dataset.hcPassageHistoryV371){const x=s.rows.find(v=>v.m.id===b.dataset.hcPassageHistoryV371);if(x)window.HCPassageStockageCodeV348?.openHistory(x.m.id,{modele:x.m.marque_modele,plaque:x.m.immatriculation,date:longDay(x.m.jour)+' · '+x.m.heure});return;}
      if(role==='client'&&b.dataset.hcPassageClientV348){await window.HCPassageStockageCodeV348?.openClient(b.dataset.hcPassageClientV348);return;}
      if(role==='client'&&b.dataset.hcRemiseClient){await window.HCRemiseStockageCode?.openClient(b.dataset.hcRemiseClient);return;}
      if(b.hasAttribute('data-hcp-shift')){s.month=shift(s.month,Number(b.dataset.hcpShift));s.day=s.month+'-01';}
      else if(b.hasAttribute('data-hcp-today')){s.day=today();s.month=s.day.slice(0,7);}
      else if(b.dataset.hcpDay){s.day=b.dataset.hcpDay;}
      else if(b.dataset.hcpOpen){
        const x=s.rows.find(v=>v.m.id===b.dataset.hcpOpen);if(!x)return;
        if(role==='client'){if(passage(x.m)){const dossier=x.m.id.split(':')[1];if(!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(dossier))return;showPage('client-dashboard');const zone=document.getElementById('client-demandes-liste'),actor=owner('client');if(zone){const seek=()=>{if(currentRole!=='client'||owner('client')!==actor||!document.getElementById('page-client-dashboard')?.classList.contains('active'))return true;const target=Array.from(zone.querySelectorAll('article[data-demande]')).find(el=>el.dataset.demande===dossier);if(!target)return false;const group=target.closest('details');if(group)group.open=true;const details=target.querySelector('.hc-demande-details');if(details)details.open=true;target.scrollIntoView({block:'center',behavior:'smooth'});return true;};if(!seek()){const watch=new MutationObserver(()=>{if(seek())watch.disconnect();});watch.observe(zone,{childList:true,subtree:true});setTimeout(()=>watch.disconnect(),5000);}}return;}ouvrirRecapMissionClient(x.m.id);return;}
        selectionMissionsPartenaire(x.etat.rubrique);showPage('convoyeur-missions');await chargerMissionsAttribuees();
        if(currentRole!=='convoyeur'||owner(role)!==s.owner)return;
        const card=[...document.querySelectorAll('#conv-missions-table [data-mission-partenaire]')].find(v=>v.dataset.missionPartenaire===x.m.id);
        if(card){const details=card.querySelector('details');if(details)details.open=true;card.scrollIntoView({block:'start'});}
        return;
      }else return;
      render(role);
      const f=el.querySelector('[data-hcp-day="'+s.day+'"]');if(f)f.focus({preventScroll:true});
    };
  }
  async function load(role){
    const el=container(role),id=owner(role);if(!el||!active(role)||!id)return;
    const generation=version;
    let s=data[role];
    if(!s||s.owner!==id){s=data[role]={owner:id,day:today(),month:today().slice(0,7),rows:[],missionRows:[],storageRows:[],missionsReady:false,storageReady:false};}
    if(s.job){render(role);return s.job;}
    const same=()=>generation===version&&data[role]===s&&owner(role)===id&&currentRole===role;
    const display=()=>{if(same()&&active(role))render(role);};
    const combine=()=>{s.rows=[...s.missionRows,...s.storageRows];display();};
    s.missionsPending=true;s.storagePending=role==='client';s.codesLoading=role==='client'&&!s.codesReady;
    if(!s.missionsReady&&!s.storageReady)display();
    const updateMissions=async()=>{try{
      const data=role==='client'?await chargerMissionsClient():HCPartenaireMissions.partition(await lireMissionsPartenaireBrutes(window._currentConvoyeur),id);
      if(!same())return;
      if(role==='client'){if(!Array.isArray(data))throw Error('Lecture indisponible');s.missionRows=data.filter(m=>PLANIFIEES.has(m.statut)).map(m=>({m}));}
      else{s.missionRows=[...data.a_venir,...data.en_cours,...data.historique].filter(x=>PLANIFIEES.has(x.m.statut));}
      s.missionsReady=true;s.missionsUnavailable=false;
    }catch{if(same())s.missionsUnavailable=true;}finally{if(same()){s.missionsPending=false;combine();}}};
    const updateStorage=async()=>{try{
      let passages=await sbAuth.rpc('hc_mes_passages_stockage_v226');
      if(!same())return;
      if(passages.error||!Array.isArray(passages.data))throw Error('Lecture indisponible');
      s.storageRows=storageEntries(passages.data);s.storageReady=true;s.storageUnavailable=false;
    }catch{if(same())s.storageUnavailable=true;}finally{if(same()){s.storagePending=false;combine();}}};
    const updateCodes=async()=>{try{const results=await Promise.allSettled([window.HCRemiseStockageCode,window.HCPassageStockageCodeV348].filter(Boolean).map(m=>Promise.resolve().then(()=>m.loadClient())));
      if(same()){s.codesUnavailable=results.some(r=>r.status==='rejected'||r.value===false)||!window.HCPassageStockageCodeV348;s.codesReady=!s.codesUnavailable;}
    }catch{if(same()){s.codesUnavailable=true;s.codesReady=false;}}finally{if(same()){s.codesLoading=false;display();}}};
    const job=Promise.allSettled(role==='client'?[updateMissions(),updateStorage(),updateCodes()]:[updateMissions()]);s.job=job;
    await job;if(s.job===job)s.job=null;if(same())combine();
  }
  window.addEventListener('hc-session-fermee',()=>{version++;for(const role of Object.keys(data)){data[role]=null;const el=container(role);if(el){el.replaceChildren();el.onclick=null;}}});
  root.HCPlanningPersonnel={...api,load};
  root.chargerPlanningClient=()=>load('client');
  root.chargerPlanningConvoyeur=()=>load('convoyeur');
})(typeof window==='object'?window:globalThis);
