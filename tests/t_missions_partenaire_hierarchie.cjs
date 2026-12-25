const assert=require('node:assert/strict');
const h=require('../assets/missions-partenaire');
const {lancerNavigateur,urlFichier}=require('./env');
const now=new Date('2026-12-25T17:20:00Z');
const p='p-test';
const base={convoyeur_id:p,type_mission:'convoyage',statut:'acceptee',date_prise_en_charge:'2027-01-22T14:30:00',date_livraison:'2027-01-23T14:30:00'};
const m=(id,change={})=>({...base,id,...change});
const rows=[m('jan'),m('july',{statut:'en_cours',date_livraison:'2026-07-24T20:00:00'}),m('today',{date_prise_en_charge:'2026-12-25T15:00:00',date_livraison:'2026-12-25T19:00:00'}),m('active',{statut:'en_cours',date_livraison:'2026-12-25T19:00:00'}),m('signed',{statut:'edl_termine',date_livraison:'2026-12-01T10:00:00'}),m('done',{statut:'terminee'}),m('cancel',{statut:'annulee'}),m('other',{convoyeur_id:'other'}),m('collective',{convoyeur_id:null,partenaire_retenu:true,statut:'en_attente'}),m('unassigned',{convoyeur_id:null,statut:'en_attente'}),m('confirmed',{statut:'fini',date_livraison:'2027-01-12T10:00:00'})];
const grouped=h.partition(rows,p,now);
assert.deepEqual(grouped.a_venir.map(x=>x.m.id),['today','jan','collective']);
assert.deepEqual(grouped.en_cours.map(x=>x.m.id),['active']);
assert.equal(grouped.regul,2);
assert.equal(grouped.actives,4);
assert.deepEqual(grouped.historique.map(x=>x.m.id),['signed','july','done','cancel','confirmed']);
assert.equal(h.classement(m('return',{restitution:true,date_livraison:'2026-12-25T16:00:00',date_restitution_depart:'2026-12-26T08:00:00',date_restitution_arrivee:'2026-12-26T14:00:00'}),now).rubrique,'a_venir');
assert.equal(h.classement(m('night',{type_mission:'nettoyage',date_intervention:'2026-12-24',heure_debut_intervention:'22:00',heure_fin_intervention:'02:00'}),new Date('2026-12-24T23:30:00Z')).rubrique,'en_cours');
assert.equal(h.classement(m('night',{type_mission:'nettoyage',date_intervention:'2026-12-24',heure_debut_intervention:'22:00',heure_fin_intervention:'02:00'}),new Date('2026-12-25T01:01:00Z')).rubrique,'historique');
assert.equal(h.classement(m('f',{date_livraison:'2026-12-25T18:20:00'}),now).rubrique,'a_venir');
assert.equal(h.classement(m('f',{date_livraison:'2026-12-25T18:19:59'}),now).rubrique,'historique');
assert.equal(h.classement(m('missing',{date_livraison:null,date_prise_en_charge:null}),now).texte,'Date à préciser');
console.log('PASS classement : échéances de Paris, restitution, nuit, missions retenues, clôture distincte d’une archive et aucun changement de statut.');
(async()=>{
 const browser=await lancerNavigateur();
 try {
  const page=await browser.newPage({viewport:{width:1280,height:950}});
  const erreurs=[];page.on('pageerror',e=>erreurs.push(e.message));
  await page.addInitScript(()=>{
    window.__missions=[];
    window.__journal=[];
    const vide=()=>({data:[],error:null});
    window.supabase={createClient:()=>({
      auth:{getSession:async()=>({data:{session:null}}),onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}}),signOut:async()=>({})},
      rpc:async(name)=>{window.__journal.push(name);if(name==='missions_du_partenaire')return{data:window.__missions,error:null};return vide();},
      from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,single:async()=>({data:null,error:null}),then:(fn,err)=>Promise.resolve(vide()).then(fn,err)};return q;}
    })};
  });
  await page.goto(urlFichier('dashboard.html'),{waitUntil:'load'});
  await page.evaluate(()=>{
    document.getElementById('login-screen').style.display='none';
    document.getElementById('app').classList.add('visible');
    window.HCSync=null;window.HCRetards=null;
    currentRole='convoyeur';window._currentConvoyeur={id:'p-test',prenom:'Camille',km_total:4277};
    buildNav('convoyeur');
    document.querySelectorAll('.page').forEach(x=>x.classList.remove('active'));
    document.getElementById('page-convoyeur-dashboard').classList.add('active');
    document.getElementById('topbar-title').textContent='Tableau de bord';
    document.getElementById('topbar-sub').textContent='Bienvenue Camille';
    document.getElementById('sb-avatar').textContent='C';document.getElementById('sb-name').textContent='Camille Test';
    document.getElementById('sb-role').textContent='Professionnel';document.getElementById('sb-role').className='user-role role-convoyeur';
    document.getElementById('mbn-missions').innerHTML='<span class="mbn-icon">🚗</span>Mes missions';
    document.getElementById('mbn-history').innerHTML='<span class="mbn-icon">📁</span>Opportunités';
    const d1=new Date(Date.now()+28*86400000),d2=new Date(Date.now()+29*86400000);
    const prochain=HCPartenaireMissions.paris(d1).slice(0,10)+'T14:30:00',livraison=HCPartenaireMissions.paris(d2).slice(0,10)+'T14:30:00';
    window.__dateProchaine=HCPartenaireMissions.format(prochain);
    const b={convoyeur_id:'p-test',type_mission:'convoyage',statut:'acceptee',ville_depart:'Paris',ville_arrivee:'Lyon',marque_modele:'Berline de test',immatriculation:'ZZ-999-ZZ',date_prise_en_charge:prochain,date_livraison:livraison,remuneration_prevue:240,prix_ttc:999};
    const make=(id,x={})=>({...b,id,reference_courte:'HC-TEST-'+id,...x});
    // Un départ autorisé aujourd'hui, une livraison future, et de très vieilles missions.
    window.__missions=[
      make('avenir'),make('active',{statut:'en_cours',ville_depart:'Noisy-le-Grand',ville_arrivee:'Meaux',date_prise_en_charge:HCPartenaireMissions.paris(new Date(Date.now()-3600000))}),
      make('juillet',{statut:'en_cours',ville_depart:'Villetaneuse',ville_arrivee:'Noisiel',date_prise_en_charge:'2020-07-22T11:00:00',date_livraison:'2020-07-24T20:00:00',remuneration_prevue:null}),
      make('ancien',{ville_depart:'Villemomble',ville_arrivee:'Lyon',date_prise_en_charge:'2020-07-24T11:00:00',date_livraison:'2020-07-28T20:00:00'}),
      make('lettre',{statut:'edl_termine',date_prise_en_charge:'2020-08-01T08:00:00',date_livraison:'2020-08-01T17:00:00'}),
      make('terminee',{statut:'terminee',date_prise_en_charge:'2020-06-01T08:00:00',date_livraison:'2020-06-01T17:00:00',validee_paiement:true,lettre_voiture_signee_url:'pieces-missions/c1/p1/lettre.pdf'}),
      make('intrus',{convoyeur_id:'autre',ville_depart:'SECRET'}),make('libre',{convoyeur_id:null,ville_depart:'NON-ATTRIBUÉE'})
    ];
    remplirStatsAccueilConvoyeur(window._currentConvoyeur);
  });
  await page.evaluate(()=>loadDashboardMissionsPreview());
  assert.equal(await page.locator('#conv-stat-avenir').textContent(),'1');
  assert.equal(await page.locator('#conv-stat-encours').textContent(),'1');
  assert.equal(await page.locator('#conv-stat-regul').textContent(),'3');
  assert.equal(await page.locator('#badge-convoyeur-missions').textContent(),'2');
  const accueil=page.locator('#conv-dashboard-missions-preview');
  assert.equal(await accueil.locator('article').count(),3);
  assert.match(await accueil.innerText(),/Documents de fin de mission|Mission effectuée/);
  assert.doesNotMatch(await accueil.textContent(),/HC-TEST-juillet|HC-TEST-ancien|SECRET|NON-ATTRIBUÉE|999 €/);
  assert.match(await accueil.innerText(),/État des lieux arrivée/);
  const proof=process.env.HC_PARTENAIRE_CAPTURES;
  if(proof)await page.screenshot({path:proof+'/partenaire-accueil.png'});
  await page.evaluate(async()=>{
    document.querySelectorAll('.page').forEach(p=>p.classList.remove('active'));
    document.getElementById('page-convoyeur-missions').classList.add('active');document.getElementById('topbar-title').textContent='Mes missions';
    await choisirPeriodeMissionsPartenaire('a_venir');
  });
  const liste=page.locator('#conv-missions-table');
  assert.equal(await liste.locator('article').count(),1);
  assert.equal(await liste.getByRole('button',{name:'État des lieux départ verrouillé'}).isEnabled(),false);
  assert.ok((await liste.innerText()).includes('disponible le '+await page.evaluate(()=>__dateProchaine)));
  assert.match(await liste.innerText(),/240 €/);
  assert.doesNotMatch(await liste.innerText(),/999 €|Arrivée au/);
  assert.equal(await liste.locator('details').evaluate(x=>x.open),false);
  if(proof)await page.screenshot({path:proof+'/partenaire-avenir.png'});
  await page.locator('#conv-missions-en_cours').click();
  await liste.getByRole('button',{name:'État des lieux arrivée'}).waitFor();
  assert.equal(await liste.locator('article').count(),1);
  await page.locator('#conv-missions-historique').click();
  await liste.locator('[data-mission-partenaire=juillet]').waitFor();
  assert.equal(await liste.locator('article').count(),4);
  assert.equal(await liste.getByText('À régulariser',{exact:true}).count(),2);
  assert.match(await liste.innerText(),/Échéance passée · En cours/);
  assert.match(await liste.innerText(),/Mission effectuée/);
  assert.match(await liste.innerText(),/Départ à replanifier/);
  assert.equal(await liste.getByRole('button',{name:'Départ à replanifier'}).isEnabled(),false);
  assert.equal(await liste.locator('[data-mission-partenaire=juillet]').getByRole('button',{name:'État des lieux arrivée'}).isEnabled(),true);
  assert.equal(await liste.locator('[data-mission-partenaire=lettre]').getByRole('button',{name:'Envoyer la lettre signée'}).isEnabled(),true);
  await liste.locator('[data-mission-partenaire=terminee] summary').click();
  assert.equal(await liste.locator('[data-mission-partenaire=terminee]').getByRole('button',{name:'Lettre signée reçue'}).isVisible(),true);
  assert.equal(await liste.locator('[data-mission-partenaire=terminee]').getByRole('button',{name:'Consulter les documents'}).isVisible(),true);
  await liste.locator('[data-mission-partenaire=terminee] summary').click();
  assert.equal(await page.evaluate(()=>__missions.find(m=>m.id==='juillet').statut),'en_cours');
  assert.equal(await page.evaluate(()=>__missions.find(m=>m.id==='ancien').statut),'acceptee');
  assert.equal(await page.evaluate(()=>__journal.every(name=>['missions_du_partenaire'].includes(name)||name==='challenge_trimestriel')),true);
  if(proof)await page.screenshot({path:proof+'/partenaire-historique.png'});
  await page.setViewportSize({width:390,height:844});
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+2),true);
  assert.equal(await liste.evaluate(x=>x.scrollWidth<=x.clientWidth+1),true);
  if(proof)await page.screenshot({path:proof+'/partenaire-historique-mobile.png'});
  await page.locator('#conv-missions-a_venir').click();
  await liste.getByRole('button',{name:'État des lieux départ verrouillé'}).waitFor();
  if(proof)await page.screenshot({path:proof+'/partenaire-avenir-mobile.png'});
  // Une mission collective consultable ; une intervention sur place ne reçoit pas de bouton de convoyage.
  await page.evaluate(async()=>{
    __missions=[{...__missions[0],id:'collective',convoyeur_id:null,partenaire_retenu:true,statut:'proposee'},{...__missions[0],id:'surplace',type_mission:'nettoyage',prestation:'Nettoyage flotte',adresse_intervention:'12 rue du Test',ville_intervention:'Noisy',date_intervention:'2099-02-01',heure_intervention:'08:30 – 17:30',consignes:'Contrôler la flotte'}];
    await loadMissionsConvoyeur();
  });
  assert.equal(await liste.locator('article').count(),2);
  assert.equal(await liste.locator('[data-mission-partenaire=collective]').getByRole('button',{name:'Consulter la mission'}).isVisible(),true);
  assert.doesNotMatch(await liste.locator('[data-mission-partenaire=surplace]').innerText(),/État des lieux|Lettre de voiture|Contrôler la flotte/);
  await liste.locator('[data-mission-partenaire=surplace] summary').click();
  assert.match(await liste.locator('[data-mission-partenaire=surplace]').innerText(),/Contrôler la flotte/);
  assert.deepEqual(erreurs,[]);
  console.log('PASS navigateur réel avec contrat Supabase simulé : compteurs cohérents, 3 rubriques, date verrouillée, arrivée/lettre en retard possibles, documents, accès collectif, mobile et données intactes.');
 }finally{await browser.close();}
})().catch(err=>{console.error(err);process.exitCode=1;});
