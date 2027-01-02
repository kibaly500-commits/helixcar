const {lancerNavigateur,urlFichier}=require('./env');
const assert=require('node:assert/strict'),fs=require('node:fs');
(async()=>{
 const b=await lancerNavigateur();const out=process.env.HC_CORRECTION_VIDEO;let c,video;
 try{
  if(out)fs.mkdirSync(out,{recursive:true});
  c=await b.newContext({viewport:{width:390,height:844},timezoneId:'Europe/Paris',locale:'fr-FR',...(out?{recordVideo:{dir:out,size:{width:390,height:844}}}:{})});
  const p=await c.newPage();video=out?p.video():null;const errors=[];p.on('pageerror',e=>errors.push(e.message));
  await p.addInitScript(()=>{window.supabase={createClient:()=>({auth:{
    getSession:async()=>({data:{session:window.qaUser?{user:{id:window.qaUser}}:null}}),onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}}),getUser:async()=>({data:{user:{id:window.qaUser}}})},rpc:async()=>({data:[]})})};});
  await p.goto(urlFichier('dashboard.html'));
  await p.evaluate(async()=>{
   document.getElementById('login-screen').style.display='none';document.getElementById('app').classList.add('visible');
   window.HCSync=null;window.HCParcours=null;window.HCRetards=null;verifierAccesPartenaireEnCours=()=>{};
   window._currentConvoyeur={id:'p1',prenom:'Camille',km_total:310};
   const day=n=>HCPartenaireMissions.paris(new Date(Date.now()+n*86400000)).slice(0,10);
   const ctx=[{mission_id:'m1',client_id:'c1',reference:'HC-TEST-01',type_mission:'convoyage'},{mission_id:'m2',client_id:'c2',reference:'HC-TEST-02',type_mission:'convoyage'}];
   const missions=[
     {id:'m1',convoyeur_id:'p1',reference_courte:'HC-TEST-01',type_mission:'convoyage',ville_depart:'Paris',ville_arrivee:'Noisy-le-Grand',marque_modele:'Peugeot 308',immatriculation:'ZZ-101-QA',date_prise_en_charge:day(0)+'T10:00:00',date_livraison:day(1)+'T14:30:00',statut:'edl_termine',remuneration_prevue:40},
     {id:'m2',convoyeur_id:'p1',reference_courte:'HC-TEST-02',type_mission:'convoyage',ville_depart:'Paris',ville_arrivee:'Lyon',marque_modele:'Renault Clio V',date_prise_en_charge:day(3)+'T14:30:00',date_livraison:day(4)+'T14:30:00',statut:'acceptee',remuneration_prevue:120}
   ];
   window.qaDocs=[];window.qaNotifs=[];window.qaUploads=0;window.qaRole='convoyeur';window.qaUser='qa-conv';
   lireMissionsPartenaire=async()=>missions;chargerMissionsClient=async()=>missions;
   sbAuth.rpc=async(name)=>name==='contextes_documents'?{data:ctx,error:null}:name==='missions_du_partenaire'?{data:missions,error:null}:{data:[],error:null};
   sbFetchToutePage=async(path)=>path.startsWith('pieces_mission?')?qaDocs.filter(d=>path.includes('mission_id=eq.'+d.mission_id)&&(currentRole==='admin'||d.auteur===qaUser)).sort((a,b)=>a.created_at>b.created_at?-1:1):[];
   sbAuth.from=(table)=>{
     if(table==='missions')return {select(){return this},in:async()=>({data:missions,error:null}),eq(){return this},maybeSingle:async()=>({data:{id:'m1'},error:null})};
     if(table==='pieces_mission')return {
       insert:async d=>{const row={...d,id:'piece-'+(qaDocs.length+1),created_at:new Date().toISOString(),etat:'recu',auteur:qaUser,auteur_role:currentRole==='convoyeur'?'Partenaire':'HelixCar'};qaDocs.push(row);if(d.categorie==='lettre_signee'){const m=missions.find(x=>x.id===d.mission_id);m.statut='fini';m.lettre_voiture_signee_url='pieces-missions/'+d.chemin;}return {error:null};},
       update:change=>({eq:async(k,id)=>{const d=qaDocs.find(x=>x.id===id);Object.assign(d,change);if(change.etat==='a_corriger'&&!qaNotifs.some(n=>n.piece_id===id))qaNotifs.push({id:'notif-'+id,destinataire:d.auteur,espace:'convoyeur',evenement:'document_a_corriger',mission_id:d.mission_id,piece_id:d.id,cree_le:new Date().toISOString(),lu_le:null});return {error:null};}})
     };
     if(table==='notifications_espaces'){
      const u=qaUser;let filters=[],head=false,patch=null,range=null;
      const q={select(cols,o){head=!!o?.head;return this;},eq(k,v){filters.push(x=>x[k]===v);return this;},is(k,v){filters.push(x=>x[k]===v);return this;},order(){return this;},range(a,b){range=[a,b];return this;},update(d){patch=d;return this;},then(fn){let a=qaNotifs.filter(n=>n.destinataire===u&&filters.every(f=>f(n)));let r;if(patch){a.forEach(n=>Object.assign(n,patch));r={data:null,error:null};}else if(head)r={count:a.length,error:null};else r={data:a.map(x=>({...x})),error:null};return Promise.resolve(r).then(fn);}};return q;
     }
     return {select(){return this},eq(){return this},then(fn){return Promise.resolve({data:[],error:null}).then(fn)}};
   };
   sbAuth.storage={from:()=>({upload:async()=>{qaUploads++;return {error:null}},remove:async()=>({error:null})})};
   window.changeRoleDemo=async(r)=>{currentRole=r;qaUser=r==='admin'?'qa-admin':'qa-conv';buildNav(r);showPage(r+'-dashboard');document.getElementById('topbar-sub').textContent=r==='convoyeur'?'Convoyeur · données de démonstration':'Administration · données de démonstration';await HCNotifications.connect();};
   document.getElementById('mbn-missions').innerHTML='<span class="mbn-icon">🚗</span>Mes missions';document.getElementById('mobile-bottom-nav').style.display='flex';
   await changeRoleDemo('convoyeur');await loadDashboardMissionsPreview();
  });
  const slow=ms=>out?p.waitForTimeout(ms):Promise.resolve();
  const tap=async(sel)=>{await sel.scrollIntoViewIfNeeded();await slow(400);await sel.click();await slow(500);};
  const d=p.locator('dialog.hc-suivi');
  await p.locator('#conv-dashboard-missions-preview [data-mission-partenaire="m1"]').waitFor();await slow(1200);
  await tap(p.locator('#conv-dashboard-missions-preview [data-mission-partenaire="m1"]').getByRole('button',{name:'Envoyer la lettre signée',exact:true}));
  await d.getByRole('heading',{name:'Lettre de voiture',exact:true}).first().waitFor();
  assert.equal(await d.locator('#hc-doc-context option').count(),1);
  assert.equal(await d.locator('#hc-doc-context').isVisible(),false);
  assert.match(await d.locator('#hc-doc-context-recap').innerText(),/Peugeot 308/);
  assert.equal(await d.locator('select[name="category"]').inputValue(),'lettre_signee');await slow(1800);
  if(out)await p.screenshot({path:out+'/01-lettre-directe.png'});
  await d.locator('input[type="file"]').setInputFiles({name:'lettre-voiture.pdf',mimeType:'application/pdf',buffer:Buffer.from('%PDF-1.4 démo')});
  await slow(800);await tap(d.getByRole('button',{name:'Envoyer',exact:true}));await d.locator('.hc-doc-list article').waitFor();
  assert.equal(await p.evaluate(()=>qaDocs[0].mission_id),'m1');await slow(900);
  await d.getByRole('button',{name:'Fermer',exact:true}).click();
  await p.evaluate(async()=>{await changeRoleDemo('admin');await HCSuivi.documents('m1','c1');});
  await d.locator('.hc-doc-list article').waitFor();
  assert.equal(await d.locator('.hc-doc-list').getByRole('button',{name:'Partager au partenaire'}).count(),0);
  assert.equal(await d.locator('.hc-doc-list').getByRole('button',{name:'Partager au client'}).count(),0);
  await tap(d.locator('.hc-doc-list').getByRole('button',{name:'Demander une correction',exact:true}));
  const comment=d.locator('[data-piece-correction-form] textarea');await comment.waitFor();await comment.fill('La signature est illisible. Merci de scanner à nouveau la lettre.');
  if(out)await p.screenshot({path:out+'/02-commentaire-admin.png'});await slow(1200);
  await tap(d.getByRole('button',{name:'Envoyer la demande',exact:true}));
  await d.locator('.hc-doc-list').getByText('La signature est illisible. Merci de scanner à nouveau la lettre.',{exact:true}).waitFor();await slow(1000);
  await d.getByRole('button',{name:'Fermer',exact:true}).click();
  await p.evaluate(()=>changeRoleDemo('convoyeur'));
  await p.waitForFunction(()=>document.getElementById('hc-notifs-badge').textContent==='1'&&!document.getElementById('hc-notifs-badge').hidden);
  await tap(p.locator('#hc-notifs-toggle'));await p.locator('[data-notification-id="notif-piece-1"]').waitFor();
  if(out)await p.screenshot({path:out+'/03-notification.png'});await slow(1800);
  await tap(p.locator('[data-notification-id="notif-piece-1"]'));
  await d.getByRole('button',{name:'Envoyer la correction',exact:true}).waitFor();
  assert.match(await d.locator('[data-revision-info]').innerText(),/Signature|signature/);
  assert.equal(await d.locator('#hc-doc-context').isVisible(),false);
  if(out)await p.screenshot({path:out+'/04-correction-convoyeur.png'});await slow(1800);
  await d.locator('input[type="file"]').setInputFiles({name:'lettre-corrigee.pdf',mimeType:'application/pdf',buffer:Buffer.from('%PDF-1.4 correction')});
  await slow(800);await tap(d.getByRole('button',{name:'Envoyer la correction',exact:true}));
  await d.locator('.hc-doc-list').getByText('Nouvelle version corrigée',{exact:true}).waitFor();
  assert.deepEqual(await p.evaluate(()=>qaDocs.map(d=>[d.mission_id,d.categorie,d.remplace_piece_id||null])),[['m1','lettre_signee',null],['m1','lettre_signee','piece-1']]);
  assert.match(await d.locator('.hc-doc-list').innerText(),/Version remplacée/);
  await d.locator('.hc-doc-list').scrollIntoViewIfNeeded();if(out)await p.screenshot({path:out+'/05-correction-recue.png'});await slow(2300);
  await d.getByRole('button',{name:'Fermer',exact:true}).click();await p.evaluate(async()=>{await changeRoleDemo('admin');await HCSuivi.documents('m1','c1');});
  await d.locator('.hc-doc-list').getByText('Nouvelle version corrigée',{exact:true}).waitFor();await d.locator('.hc-doc-list').scrollIntoViewIfNeeded();await slow(1300);
  assert.deepEqual(errors,[]);
  console.log('PASS parcours réel du dashboard : lettre accessible depuis sa mission, correction admin sans menus de partage superflus, cloche privée, renvoi ciblé, versions et retour admin.');
 }finally{if(c)await c.close();if(video){const f=await video.path();fs.copyFileSync(f,out+'/correction-mission.webm');}await b.close();}
})().catch(e=>{console.error(e);process.exit(1)});
