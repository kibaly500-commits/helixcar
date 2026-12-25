const {lancerNavigateur,urlFichier}=require('./env.js');const assert=require('node:assert/strict');
(async()=>{const browser=await lancerNavigateur();try{
 const page=await browser.newPage({viewport:{width:390,height:844}});page.on('dialog',d=>d.dismiss());
 await page.addInitScript(()=>{
  window.__rpc=[];window.__uploads=[];
  const mission={id:'11111111-1111-4111-8111-111111111111',reference:'TEST-EDL',convoyeur_id:'c1',statut:'acceptee',date_prise_en_charge:'2020-01-01T10:00:00',marque_modele:'Véhicule TEST',ville_depart:'Paris',motorisation:'Essence'};
  const session={access_token:'SESSION-QA',user:{id:'qa-user',email:'qa@example.test'}};
  window.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session}})},storage:{from:bucket=>({upload:async(path)=>{window.__uploads.push({bucket,path});return{data:{path}};}})},rpc:async(name,payload)=>{window.__rpc.push({name,payload});if(name==='edl_identite_active')return{data:true};return{data:{ok:true}};}})};
  const nativeFetch=window.fetch.bind(window);
  window.fetch=async(url,opts)=>{if(String(url).startsWith('data:'))return nativeFetch(url,opts);return Response.json(String(url).includes('/convoyeurs?')?[{id:'c1',prenom:'TEST',nom:'QA'}]:[mission]);};
 });
 await page.goto(urlFichier('edl.html')+'?mission=TEST-EDL');await page.waitForSelector('#step-1',{state:'visible'});
 await page.evaluate(()=>{
  const canvas=document.createElement('canvas');canvas.width=4;canvas.height=4;canvas.getContext('2d').fillRect(0,0,4,4);const png=canvas.toDataURL();window.qaPng=png;
  for(const slot of ['vin','avant','arriere','gauche','droit','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre'])photos[slot]=png;
  document.getElementById('v-km').value='0';document.getElementById('v-carb').value='Essence';etat='bon';sigHas=true;sx.fillRect(0,0,10,10);
  document.getElementById('step-1').style.display='none';document.getElementById('step-4').style.display='block';
 });
 assert(await page.locator('#edl-identite').isVisible());
 assert.equal(await page.locator('#file-input-selfie').getAttribute('capture'),'user');
 assert.equal(await page.evaluate(()=>validate(4)),false);
 const png=await page.evaluate(()=>qaPng.split(',')[1]);await page.locator('#file-input-selfie').setInputFiles({name:'specimen-selfie.png',mimeType:'image/png',buffer:Buffer.from(png,'base64')});
 await page.waitForFunction(()=>!!selfieEdlData);
 assert.equal(await page.evaluate(()=>validate(4)),true);
 await page.screenshot({path:'/tmp/hc-planning-proof/selfie-prive-ui.png',fullPage:true});
 // Visage absent du brouillon local : une réouverture impose une nouvelle capture.
 await page.evaluate(()=>sauvegarderBrouillonEdl());
 const saved=await page.evaluate(()=>operationBrouillonEdl('readonly',(s,k)=>s.get(k)));assert.equal(Object.keys(saved.photos).length,19);assert.equal(saved.selfieEdlData,undefined);
 await page.evaluate(()=>submit());
 const uploads=await page.evaluate(()=>window.__uploads);assert.equal(uploads.filter(x=>x.bucket==='edl-identite').length,1);assert.equal(uploads.filter(x=>x.bucket==='edl-test').length,20); // 19 + signature
 const call=(await page.evaluate(()=>window.__rpc)).find(x=>x.name==='enregistrer_edl_test');
 assert.equal(Object.keys(call.payload.p_payload.photos).length,19);assert.match(call.payload.p_payload.selfie_url,/^edl-identite\/.+\/visage-/);
 assert.equal(await page.evaluate(()=>selfieEdlData),null);assert(await page.locator('#success-screen').isVisible());
 console.log('PASS UI : 19+1, selfie obligatoire avec caméra avant, dépôt dans le stockage privé séparé, rapport sans visage, mémoire effacée.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1)});
