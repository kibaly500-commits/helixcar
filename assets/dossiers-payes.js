/* File prioritaire : dossier payé ≠ dossier validé. L'autorisation reste serveur. */
(function(root){
 'use strict';
 function estPaye(d){return !!(d&&d.statut==='accepte'&&d.paiement_statut==='paye'&&!d.annule_le&&!d.expire_le&&!(d.version!=null&&d.version_acceptee!=null&&String(d.version)!==String(d.version_acceptee)));}
 function aTraiter(d,transmis){return estPaye(d)&&!transmis;}
 function libelle(code){return ({INFORMATIONS_A_TRAITER:'Informations à compléter / vérifier',A_VALIDER:'Validation administrateur attendue',VALIDE:'Dossier validé',PAIEMENT_NON_CONFIRME:'Paiement non confirmé',INDISPONIBLE:'Vérification indisponible',CHARGEMENT:'Vérification en cours'})[code]||'À vérifier';}
 const api={estPaye,aTraiter,libelle};
 if(typeof module==='object'&&module.exports){module.exports=api;return;}
 const el=id=>document.getElementById(id),esc=v=>escapeHtml(String(v??''));
 let queue=null,activeValidation=0;
 function ouvrirFile(){
   if(typeof afficherToutesDemandesAdmin==='function')afficherToutesDemandesAdmin();
   const search=el('recherche-devis'),select=el('hm-devis-suivi'),infos=el('filtre-informations-devis'),statut=el('filtre-statut-devis');
   if(search)search.value='';if(infos)infos.value='';if(statut)statut.value='';if(select)select.value='payes_a_verifier';
   showPage('admin-devis');filtrerDemandesDevis('');
 }
 function installer(){
   const page=el('page-admin-devis');if(!page)return;
   const banner=document.createElement('section');banner.id='hc-payes-banner';banner.className='hc-paid-banner';
   banner.innerHTML='<div><span class="hc-paid-kicker">PRIORITÉ · PAIEMENTS CONFIRMÉS</span><h2>Payés à vérifier <strong data-hc-paid-count>—</strong></h2><p>Les clients ont payé. Complétez et validez leurs dossiers avant de préparer leurs missions.</p></div><button type="button" class="btn btn-primary" data-hc-paid-open>Voir les dossiers payés</button>';
   page.insertBefore(banner,page.querySelector('.card'));
   const cards=document.createElement('div');cards.id='hc-paid-cards';cards.className='hc-paid-cards';cards.hidden=true;
   const table=el('table-demandes-devis');table.parentElement.after(cards);table.parentElement.id='hc-demandes-table-wrap';
   document.addEventListener('click',e=>{if(e.target.closest('[data-hc-paid-open]'))ouvrirFile();});
 }
 function renderPriority(rows){
   queue=rows;const n=queue===null?'—':queue.length;
   document.querySelectorAll('[data-hc-paid-count]').forEach(x=>x.textContent=String(n));
   let box=el('hc-paid-dashboard');if(!box){box=document.createElement('section');box.id='hc-paid-dashboard';box.className='hc-paid-banner hc-paid-home';el('page-admin-dashboard').prepend(box);}
   box.innerHTML='<div><span class="hc-paid-kicker">À TRAITER EN PRIORITÉ</span><h2>Dossiers payés à traiter <strong data-hc-paid-count>'+esc(n)+'</strong></h2><p>À compléter ou à valider avant préparation.</p></div><button type="button" class="btn btn-primary" data-hc-paid-open>Ouvrir la file</button>';
 }
 function renderCards(rows,active){
   const host=el('hc-paid-cards'),wrap=el('hc-demandes-table-wrap');if(!host||!wrap)return false;
   host.hidden=!active;wrap.hidden=active;
   if(!active)return false;
   const notes=queue===null?'<p class="hc-paid-loading">Vérification des dossiers en cours…</p>':'';
   if(!rows.length){host.innerHTML=notes+'<div class="hm-empty">Aucun dossier payé à vérifier avec ces filtres.</div>';return true;}
   host.innerHTML=notes+'<div class="hc-paid-grid">'+rows.map(c=>{
     const d=_devisParClient[String(c.id)];const code=window.HCMissions?.validationStatus(c.id)||'CHARGEMENT';
     const status=libelle(code);const ton=code==='A_VALIDER'?'review':code==='INFORMATIONS_A_TRAITER'?'missing':'unknown';
     const date=_dvDate(_dateSouhaiteeListe(c));const montant=Number(d.prix).toLocaleString('fr-FR',{style:'currency',currency:'EUR'});
     return '<article class="hc-paid-card"><div class="hc-paid-card-head"><strong>'+esc(c.numero_client||d.reference)+'</strong><span class="hc-paid-money">'+esc(montant)+' · PAYÉ</span></div><h3>'+esc(_hcIdentiteClient(c))+'</h3><div class="hc-paid-service">'+esc(_libelleService(c))+' · '+esc(date)+'</div><p class="hc-paid-state '+ton+'">'+esc(status)+'</p><div class="hc-paid-detail">'+_badgesInfosDemande(c.id)+'</div><button class="btn btn-primary" '+actionHtml('ouvrirFicheDemande',[c.id])+'>Vérifier le dossier</button></article>';
   }).join('')+'</div>';return true;
 }
 async function renderValidation(c,d,zone){
   if(!c||!zone||currentRole!=='admin')return;
   const token=++activeValidation;
   const box=document.createElement('section');box.className='hc-validation-box';box.setAttribute('aria-label','Validation du dossier');
   zone.prepend(box);
   function show(title,message,ton='unknown',button=null){
     if(token!==activeValidation||!box.isConnected||currentRole!=='admin')return;
     box.replaceChildren();box.className='hc-validation-box '+ton;
     const t=document.createElement('strong');t.textContent=title;const p=document.createElement('p');p.textContent=message;box.append(t,p);
     if(button){box.append(button);}
   }
   if(!estPaye(d)){show('Paiement non confirmé','La mission ne sera pas préparée tant que le paiement n’est pas confirmé.');return;}
   show('Paiement confirmé','Vérification du dossier…');
   try{
     const r=await sbAuth.rpc('etat_validation_dossier_admin',{p_client_id:c.id});
     if(r.error||!r.data)throw Error('État non disponible');
     if(token!==activeValidation||!box.isConnected)return;
     const s=r.data;
     if(s.code==='VALIDE'){
       const b=document.createElement('button');b.type='button';b.className='btn btn-primary';b.textContent='Voir dans Missions · À préparer';b.onclick=()=>{closeModal('fiche-demande');window.HCMissions?.open(c.id);};
       show('Dossier validé','Paiement confirmé et validation HelixCar enregistrée. La publication reste manuelle.','done',b);
     }else if(s.code==='A_VALIDER'&&s.empreinte){
       const b=document.createElement('button');b.type='button';b.className='btn btn-primary';b.textContent='Valider le dossier';
       b.onclick=async()=>{
         b.disabled=true;b.textContent='Validation en cours…';
         try{
           const v=await sbAuth.rpc('valider_dossier_pour_preparation',{p_client_id:c.id,p_empreinte:s.empreinte});
           if(v.error||v.data?.code!=='VALIDE')throw Error(v.data?.code==='DOSSIER_MODIFIE'?'Le dossier a changé. Rouvrez-le pour vérifier les informations actualisées.':'Validation non confirmée.');
           await chargerMissionsUnifiees();
           if(token===activeValidation&&currentRole==='admin'&&box.isConnected)await ouvrirFicheDemande(c.id);
         }catch(e){if(token===activeValidation&&box.isConnected){show('Validation non enregistrée',e.message||'Actualisez puis réessayez.','missing');}}
       };
       show('Payé · À valider','Toutes les informations requises sont renseignées. Vérifiez le dossier, puis validez-le pour le transférer à Missions → À préparer.','review',b);
     }else if(s.code==='INFORMATIONS_A_TRAITER')show('Payé · Informations à traiter','Il reste des informations manquantes, corrigées ou à vérifier ci-dessous.','missing');
     else show('Dossier non transféré','Le paiement ou les informations ne permettent pas encore de préparer une mission.','unknown');
   }catch(e){show('Validation serveur indisponible','Le dossier reste dans les dossiers payés à vérifier. Il ne peut pas être transféré automatiquement.','missing');}
 }
 function reset(){queue=null;activeValidation++;el('hc-paid-dashboard')?.remove();document.querySelectorAll('[data-hc-paid-count]').forEach(x=>x.textContent='—');}
 root.HCDossiersPayes={...api,renderPriority,renderCards,renderValidation,ouvrirFile,reset};
 installer();window.addEventListener('hc-session-fermee',reset);
})(typeof window!=='undefined'?window:globalThis);
