const {lancerNavigateur,urlFichier}=require('./env');
const assert=require('node:assert/strict'),fs=require('node:fs');
(async()=>{
 const b=await lancerNavigateur();
 try{
  const c=await b.newContext({viewport:{width:390,height:844},timezoneId:'Europe/Paris'});
  const p=await c.newPage();const errors=[];p.on('pageerror',e=>errors.push(e.message));
  await p.addInitScript(()=>{window.supabase={createClient:()=>({auth:{
    getSession:async()=>({data:{session:null}}),onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}}),getUser:async()=>({data:{user:{id:'qa'}}})},rpc:async()=>({data:[]})})};});
  await p.goto(urlFichier('dashboard.html'));
  await p.evaluate(()=>{
   document.getElementById('login-screen').style.display='none';document.getElementById('app').classList.add('visible');
   window.HCSync=null;window.HCParcours=null;verifierAccesPartenaireEnCours=()=>{};
   currentRole='convoyeur';window._currentConvoyeur={id:'p1'};
   const ctx=[{mission_id:'m1',client_id:'c1',reference:'HC-TEST-01',type_mission:'convoyage'},{mission_id:'m2',client_id:'c2',reference:'HC-TEST-02',type_mission:'convoyage'},{mission_id:'m3',client_id:'c3',reference:'HC-TEST-03',type_mission:'nettoyage'}];
   const missions=[
     {id:'m1',ville_depart:'Paris',ville_arrivee:'Noisy-le-Grand',marque_modele:'Peugeot 308',date_prise_en_charge:'2026-12-25T22:21:00',date_livraison:'2026-12-26T14:30:00',statut:'fini'},
     {id:'m2',ville_depart:'Paris',ville_arrivee:'Lyon',marque_modele:'Renault Clio V',date_prise_en_charge:'2027-01-22T14:30:00'},
     {id:'m3',ville_intervention:'Créteil',prestation:'Nettoyage intérieur',date_intervention:'2026-12-28'}
   ];
   window.qaDocs=[];window.qaUploads=0;window.qaFail=false;
   lireMissionsPartenaire=async()=>missions;
   chargerMissionsClient=async()=>missions;
   sbAuth.rpc=async(name)=>name==='contextes_documents'?{data:ctx,error:null}:{data:[],error:null};
   sbFetchToutePage=async(path)=>path.startsWith('pieces_mission?')?qaDocs.filter(d=>path.includes('mission_id=eq.'+d.mission_id)):[];
   sbAuth.from=(table)=>{
     if(table==='missions')return {select(){return this},in:async()=>({data:missions,error:null})};
     if(table==='pieces_mission')return {insert:async d=>{qaDocs.push({...d,id:'piece-'+(qaDocs.length+1),created_at:new Date().toISOString(),etat:'recu',auteur_role:currentRole==='convoyeur'?'Partenaire':'HelixCar'});return {error:null};}};
     return {select(){return this},eq(){return this},then(fn){return Promise.resolve({data:[],error:null}).then(fn)}};
   };
   sbAuth.storage={from:()=>({upload:async()=>{qaUploads++;return {error:qaFail?{message:'Échec test'}:null}},remove:async()=>({error:null})})};
   buildNav('convoyeur');document.querySelectorAll('.page').forEach(e=>e.classList.toggle('active',e.id==='page-convoyeur-dashboard'));
   document.getElementById('topbar-sub').textContent='Compte démonstration';
  });
  await p.evaluate(()=>HCSuivi.documents(null,null));
  const d=p.locator('dialog.hc-suivi');const select=d.locator('#hc-doc-context');const recap=d.locator('#hc-doc-context-recap');
  await p.waitForSelector('#hc-doc-context-recap strong');
  const choices=await select.locator('option').allTextContents();
  assert.match(choices[0],/Paris → Noisy-le-Grand · Peugeot 308 · 25\/12\/2026/);
  assert.match(choices[1],/Paris → Lyon · Renault Clio V/);assert.match(choices[2],/Nettoyage intérieur · Créteil/);
  assert.match(await recap.innerText(),/Peugeot 308/);
  await select.selectOption('1');await p.waitForFunction(()=>document.getElementById('hc-doc-context-recap').textContent.includes('Renault Clio V'));
  await d.locator('select[name="category"]').waitFor();await select.selectOption('0');
  await p.waitForFunction(()=>document.getElementById('hc-doc-context-recap').textContent.includes('Peugeot 308'));
  const category=d.locator('select[name="category"]'),libelle=d.locator('input[name="libelle"]'),file=d.locator('input[type="file"]');
  await category.waitFor();assert.equal(await libelle.isVisible(),false);
  await category.selectOption('autre');assert.equal(await libelle.isVisible(),true);assert.equal(await libelle.getAttribute('required'),'');
  await libelle.fill('Justificatif de péage');
  fs.mkdirSync('/tmp/hc-docs-proof',{recursive:true});await p.screenshot({path:'/tmp/hc-docs-proof/autre-document-mobile.png'});
  await file.setInputFiles({name:'ticket.pdf',mimeType:'application/pdf',buffer:Buffer.from('%PDF-1.4 test')});
  await libelle.fill('    ');await d.getByRole('button',{name:'Envoyer',exact:true}).click();
  await p.waitForFunction(()=>document.querySelector('.hc-doc-upload [role=status]').textContent.includes('libellé'));
  assert.equal(await p.evaluate(()=>qaUploads),0);
  await libelle.fill('Justificatif de péage');
  await d.getByRole('button',{name:'Envoyer',exact:true}).click();
  await d.locator('.hc-doc-list article').waitFor();
  assert.match(await d.locator('.hc-doc-list').innerText(),/Justificatif de péage · ticket.pdf/);
  assert.deepEqual(await p.evaluate(()=>qaDocs.map(d=>[d.mission_id,d.categorie,d.nom])),[['m1','document','Justificatif de péage · ticket.pdf']]);
  await category.selectOption('lettre_signee');assert.equal(await libelle.isVisible(),false);
  await file.setInputFiles({name:'lettre.pdf',mimeType:'application/pdf',buffer:Buffer.from('%PDF-1.4 test')});
  await d.getByRole('button',{name:'Envoyer',exact:true}).click();await p.waitForFunction(()=>qaDocs.length===2);
  assert.deepEqual(await p.evaluate(()=>qaDocs[1].categorie),'lettre_signee');
  await d.getByRole('button',{name:'Fermer',exact:true}).click();
  await p.evaluate(()=>{currentRole='admin';return HCSuivi.documents('m1','c1');});
  await p.locator('.hc-doc-list article').first().waitFor();
  assert.match(await d.locator('.hc-doc-list').innerText(),/Justificatif de péage · ticket.pdf/);
  await d.locator('.hc-doc-list').scrollIntoViewIfNeeded();
  await p.screenshot({path:'/tmp/hc-docs-proof/admin-document-libelle-mobile.png'});
  assert.equal(errors.length,0,errors.join('; '));console.log('PASS dossier identifiable, choix du bon trajet/voiture, libellé obligatoire avant upload, stockage titre+fichier, catégorie lettre préservée et visibilité admin (mobile).');
 }finally{await b.close();}
})().catch(e=>{console.error(e);process.exit(1)});
