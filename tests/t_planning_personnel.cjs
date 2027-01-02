const assert=require('node:assert/strict'),fs=require('fs'),{lancerNavigateur,urlFichier}=require('./env'),planner=require('../assets/planning-personnel');
(async()=>{
 assert.deepEqual(planner.civil('2027-01-19T23:30:00Z'),{day:'2027-01-20',time:'00:30'});
 assert.deepEqual(planner.civil('2027-01-19T23:30:00'),{day:'2027-01-19',time:'23:30'});
 assert.equal(planner.civil('2027-02-31'),null);
 assert.equal(planner.shift('2026-12',1),'2027-01');assert.equal(planner.shift('2027-01',-1),'2026-12');assert.equal(planner.grid('2027-02').filter(Boolean).length,28);
 const m={id:'m',statut:'acceptee',type_mission:'convoyage',date_prise_en_charge:'2027-01-19T09:00:00',date_livraison:'2027-01-19T17:00:00'};
 assert.equal(planner.events(m,'2027-01-19').length,2);assert.equal(planner.events({...m,statut:'brouillon'},'2027-01-19').length,0);
 assert.equal(planner.events({...m,restitution:true,date_restitution_depart:'2027-01-20T08:00:00',date_restitution_arrivee:'2027-01-20T10:00:00'},'2027-01-20').length,2);
 assert.equal(planner.events({id:'i',statut:'acceptee',type_mission:'professionnel',date_intervention:'2027-01-19',date_fin_intervention:'2027-01-22',heure_debut_intervention:'09:00'},'2027-01-21')[0].time,'09:00');
 const b=await lancerNavigateur();
 try{
  const c=await b.newContext({viewport:{width:390,height:844},timezoneId:'America/New_York'});
  const p=await c.newPage();const errors=[];p.on('pageerror',e=>errors.push(e.message));
  await p.addInitScript(()=>{window.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session:null}}),onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}})},rpc:async()=>({data:[]})})};});
  await p.goto(urlFichier('dashboard.html'));
  await p.evaluate(async()=>{
    document.getElementById('login-screen').style.display='none';document.getElementById('app').classList.add('visible');
    window.HCSync=null;verifierAccesPartenaireEnCours=()=>{};window.HCParcours=null;
    const month=HCPlanningPersonnel.today().slice(0,7);
    window.qaMonth=month;
    window.qaRows=[{id:'m1',reference_courte:'HC-TEST-001',convoyeur_id:'p1',statut:'acceptee',type_mission:'convoyage',ville_depart:'Paris',ville_arrivee:'Lyon',date_prise_en_charge:month+'-19T09:00:00',date_livraison:month+'-19T17:00:00'},
    {id:'m2',reference_courte:'HC-TEST-002',convoyeur_id:'p1',statut:'terminee',type_mission:'convoyage',ville_depart:'Noisy-le-Grand',ville_arrivee:'Créteil',date_prise_en_charge:month+'-19T08:00:00',date_livraison:month+'-19T09:00:00'},
    {id:'m3',reference_courte:'HC-TEST-003',convoyeur_id:'p1',statut:'acceptee',type_mission:'professionnel',prestation:'Accueil',ville_intervention:'Paris',date_intervention:month+'-20',date_fin_intervention:month+'-22',heure_debut_intervention:'10:00'},
    {id:'m4',reference_courte:'NE-PAS-AFFICHER',convoyeur_id:'p2',statut:'acceptee',type_mission:'convoyage',ville_depart:'Autre compte',date_prise_en_charge:month+'-19T09:00:00'},
    {id:'m5',reference_courte:'BROUILLON-PRIVE',convoyeur_id:'p1',statut:'brouillon',date_prise_en_charge:month+'-19T09:00:00'}];
    chargerMissionsClient=async()=>qaRows.filter(m=>m.id!=='m4');lireMissionsPartenaire=async()=>qaRows;
    ouvrirRecapMissionClient=id=>window.qaOpened=id;
    currentRole='client';window._currentClient={authUserId:'c1'};buildNav('client');showPage('client-planning');await chargerPlanningClient();
  });
  const month=await p.evaluate(()=>qaMonth);
  await p.locator('#hc-planning-client [data-hcp-day="'+month+'-19"]').click();
  assert.equal(await p.locator('#hc-planning-client .hcp-event').count(),2);
  assert.match(await p.locator('#hc-planning-client .hcp-events').innerText(),/Prise en charge prévue/);
  assert.match(await p.locator('#hc-planning-client .hcp-events').innerText(),/Livraison prévue/);
  assert.doesNotMatch(await p.locator('#hc-planning-client').innerText(),/BROUILLON-PRIVE|NE-PAS-AFFICHER/);
  await p.locator('#hc-planning-client [data-hcp-open="m1"]').click();assert.equal(await p.evaluate(()=>qaOpened),'m1');
  assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+2));
  fs.mkdirSync('/tmp/hc-planning-proof',{recursive:true});await p.screenshot({path:'/tmp/hc-planning-proof/client-mobile.png',fullPage:true});
  await p.locator('#hc-planning-client [data-hcp-day="'+month+'-21"]').click();assert.match(await p.locator('#hc-planning-client .hcp-events').innerText(),/Accueil/);
  await p.locator('#hc-planning-client [data-hcp-shift="1"]').click();assert.match(await p.locator('#hc-planning-client .hcp-events').innerText(),/Aucune mission/);
  await p.locator('#hc-planning-client [data-hcp-today]').click();
  await p.evaluate(async()=>{currentRole='convoyeur';window._currentConvoyeur={id:'p1'};buildNav('convoyeur');showPage('convoyeur-planning');await chargerPlanningConvoyeur();});
  await p.locator('#hc-planning-convoyeur [data-hcp-day="'+month+'-19"]').click();assert.equal(await p.locator('#hc-planning-convoyeur .hcp-event').count(),2);
  assert.doesNotMatch(await p.locator('#hc-planning-convoyeur').innerText(),/NE-PAS-AFFICHER|Autre compte/);
  await p.setViewportSize({width:1280,height:900});await p.screenshot({path:'/tmp/hc-planning-proof/convoyeur-desktop.png',fullPage:true});
  await p.evaluate(async()=>{window._currentConvoyeur={id:'p2'};await chargerPlanningConvoyeur();});
  await p.locator('#hc-planning-convoyeur [data-hcp-day="'+month+'-19"]').click();assert.equal(await p.locator('#hc-planning-convoyeur .hcp-event').count(),1);assert.doesNotMatch(await p.locator('#hc-planning-convoyeur').innerText(),/HC-TEST-001|HC-TEST-002/);
  await p.evaluate(()=>window.dispatchEvent(new Event('hc-session-fermee')));assert.equal(await p.locator('#hc-planning-convoyeur .hcp-event').count(),0);
  assert.equal(errors.length,0,errors.join('; '));
  console.log('PASS calendrier privé : dates Paris, ramifications aller/restitution, interventions multi-jours, 2 missions le 19, navigation mois, clic client, mobile/desktop et sessions distinctes');
  const g=await c.newPage();await g.setViewportSize({width:390,height:844});await g.goto(urlFichier('guide-exemples-edl.html'));
  const images=await g.locator('article img').count();assert.equal(images,19);
  assert.equal(await g.locator('article img').evaluateAll(imgs=>imgs.every(x=>x.complete&&x.naturalWidth>0)),true);
  assert(await g.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+2));await g.screenshot({path:'/tmp/hc-planning-proof/guide-photos-mobile.png',fullPage:true});
  const edl=fs.readFileSync('edl.html','utf8');assert.equal([...edl.matchAll(/id="sl-(?:vin|avant|arriere|gauche|droit|avg|avd|arg|ard|pag|pad|prg|prd|tenue|parebrise|hab-av|hab-ar|tableau|coffre)"/g)].length,19);
  console.log('PASS 19 modèles de photo, tous chargés, guide lisible mobile, 19 emplacements EDL inchangés');
 }finally{await b.close();}
})().catch(e=>{console.error(e);process.exit(1)});
