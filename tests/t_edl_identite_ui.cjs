const {lancerNavigateur,urlFichier}=require('./env.js');const assert=require('node:assert/strict');
(async()=>{const browser=await lancerNavigateur();try{
 const page=await browser.newPage({viewport:{width:390,height:844}});page.on('dialog',d=>d.dismiss());
 await page.addInitScript(()=>{
  window.__rpc=[];window.__uploads=[];
  const mission={id:'11111111-1111-4111-8111-111111111111',reference:'TEST-M-EDL-IPHONE-LOCAL-V3-V5',convoyeur_id:'c1',statut:'acceptee',date_prise_en_charge:'2020-01-01T10:00:00',marque_modele:'Véhicule TEST',ville_depart:'Paris',motorisation:'Essence'};
  const session={access_token:'SESSION-QA',user:{id:'qa-user',email:'qa@example.test'}};
  window.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session}})},storage:{from:bucket=>({upload:async(path)=>{window.__uploads.push({bucket,path});return{data:{path}};}})},rpc:async(name,payload)=>{window.__rpc.push({name,payload});if(name==='edl_identite_active')return{data:true};return{data:{ok:true}};}})};
  const nativeFetch=window.fetch.bind(window);
  window.fetch=async(url,opts)=>{if(String(url).startsWith('data:'))return nativeFetch(url,opts);return Response.json(String(url).includes('/convoyeurs?')?[{id:'c1',prenom:'TEST',nom:'QA'}]:[mission]);};
 });
 await page.goto(urlFichier('edl.html')+'?mission=TEST-M-EDL-IPHONE-LOCAL-V3-V5');await page.waitForSelector('#step-1',{state:'visible'});
 assert(await page.locator('#edl-identite').isVisible());assert.equal(await page.locator('#file-input-selfie').getAttribute('capture'),'user');
 await page.evaluate(()=>{
  const canvas=document.createElement('canvas');canvas.width=80;canvas.height=40;canvas.getContext('2d').fillRect(0,0,80,40);const png=canvas.toDataURL();window.qaPng=png;
  for(const slot of ['vin','avant','arriere','gauche_av','gauche_ar','droit_av','droit_ar','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre','cles']){photos[slot]=png;miniatures[slot]=png;dmgReviewed[slot]=true;}
  document.getElementById('v-km').value='0';document.getElementById('v-carb').value='Essence';actualiserEnergieEdl();document.getElementById('v-niveau-carburant').value='1/2';
  document.getElementById('v-nb-cles').value='2';document.querySelectorAll('select[id^="v-equip-"]').forEach(el=>el.value='Non concerné');etat='bon';sigHas=true;sx.fillRect(0,0,10,10);
 });
 assert.equal(await page.evaluate(()=>validate(1)),false);
 await page.locator('#psi-3').click();assert.equal(await page.locator('#step-3').isVisible(),true);await page.locator('#psi-5').click();assert.equal(await page.locator('#edl-signature-card').isVisible(),false);assert.equal(await page.locator('#next-btn').isDisabled(),true);await page.locator('#psi-1').click();assert.equal(await page.locator('#step-1').isVisible(),true);
 await page.evaluate(()=>updProg());assert.equal(await page.locator('#psi-1 .step-alert').innerText(),'1');
 assert.equal(await page.locator('#step-2 #v-km').count(),0);assert.equal(await page.locator('#step-3 #v-km').count(),1);
 const png=await page.evaluate(()=>qaPng.split(',')[1]);await page.locator('#file-input-selfie').setInputFiles({name:'specimen-selfie.png',mimeType:'image/png',buffer:Buffer.from(png,'base64')});await page.waitForFunction(()=>!!selfieEdlData);
 assert.equal(await page.evaluate(()=>[1,2,3,4].every(validate)),true);assert.equal(await page.evaluate(()=>sigHas),false);
 await page.evaluate(()=>sauvegarderBrouillonEdl());
 const saved=await page.evaluate(()=>operationBrouillonEdl('readonly',(s,k)=>s.get(k)));assert.equal(Object.keys(saved.photos).length,22);assert.ok(saved.selfie);assert.equal(saved.photos.visage,undefined);
 await page.evaluate(()=>{selfieEdlData=null;return restaurerBrouillonEdl();});assert.equal(await page.evaluate(()=>!!selfieEdlData),true);
 await page.evaluate(()=>{supprimerBrouillonEdl=async()=>{throw null}});await page.locator('#psi-5').click();await page.locator('#step-5').waitFor();await page.evaluate(()=>{sigHas=true;sx.fillRect(0,0,10,10);updProg();});await page.evaluate(()=>submit());await page.locator('#success-screen').waitFor();
 const uploads=await page.evaluate(()=>window.__uploads);assert.equal(uploads.filter(x=>x.bucket==='edl-identite').length,1);assert.equal(uploads.filter(x=>x.bucket==='edl-test').length,23);
 const call=(await page.evaluate(()=>window.__rpc)).find(x=>x.name==='enregistrer_edl_test');
 assert.equal(Object.keys(call.payload.p_payload.photos).length,22);assert.equal(call.payload.p_payload.photos.visage,undefined);assert.equal(call.payload.p_payload.nombre_cles,2);assert.match(call.payload.p_payload.selfie_url,/^edl-identite\/.+\/visage-/);
 assert.equal(await page.evaluate(()=>selfieEdlData),null);assert(await page.locator('#success-screen').isVisible());
 console.log('PASS UI : 22+1, selfie obligatoire en première étape et restauré, clés et énergie, dépôt privé séparé, rapport sans visage, succès serveur préservé même si erreur de nettoyage locale.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1)});
