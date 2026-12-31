const assert=require('node:assert/strict');
const {lancerNavigateur,urlFichier}=require('./env');
(async()=>{const browser=await lancerNavigateur();try{
 for(const width of [390,1280]){
  const page=await browser.newPage({viewport:{width,height:900}});
  await page.goto(urlFichier('index.html'));
  await page.evaluate(()=>{
   window.__parrWrites=[];window.__parrMails=[];window.__parrRefuse=true;
   _hcParrainageEnregistrer=async (data)=>{__parrWrites.push(data);return __parrRefuse?{ok:false,code:'SERVICE_INDISPONIBLE'}:{ok:true,code_parrainage:'HC0420',parrain_prenom:'Parrain test',parrain_email:'parrain@example.invalid',filleul_email:'filleul@example.invalid'};};
   window.emailjs={send:async(service,template,payload)=>{__parrMails.push(payload);if(payload.email.startsWith('filleul'))throw Error('refus fictif');return {status:200};}};
   openModal('parrainage');
  });
  for(const [id,value] of Object.entries({'parr-prenom':'Parrain test','parr-email':'parrain@example.invalid','parr-nom':'Fictif','parr-tel':'0600000000','parr-filleul-prenom':'Filleul test','parr-filleul-nom':'Fictif','parr-filleul-email':'filleul@example.invalid','parr-num-client':'HC-2026-1234'}))await page.locator('#'+id).fill(value);
  await page.locator('#parrainage-submit').click();
  await page.waitForFunction(()=>document.getElementById('parr-message').textContent.includes('n’a pas été confirmé'));
  assert.equal(await page.locator('#parr-message').evaluate(e=>{const r=e.getBoundingClientRect();return r.top>=0 && r.bottom<=innerHeight;}),true);
  assert.equal(await page.locator('#parrainage-form').isVisible(),true);assert.equal(await page.locator('#parrainage-success').isVisible(),false);assert.equal(await page.evaluate(()=>__parrMails.length),0);
  if(process.env.HC_PARR_SCREENSHOTS)await page.screenshot({path:process.env.HC_PARR_SCREENSHOTS+'/parrainage-refuse-'+width+'.png'});
  await page.evaluate(()=>__parrRefuse=false);
  await page.locator('#parrainage-submit').click();
  await page.waitForFunction(()=>document.getElementById('parr-mail-resultat')?.textContent.includes('envoi au filleul non confirmé'));
  assert.equal(await page.locator('#parrainage-success').isVisible(),true);assert.equal(await page.locator('#parrainage-form').isVisible(),false);assert.equal(await page.locator('#parr-code-affiche').innerText(),'HC0420');assert.equal(await page.evaluate(()=>__parrMails.length),2);
  if(process.env.HC_PARR_SCREENSHOTS)await page.screenshot({path:process.env.HC_PARR_SCREENSHOTS+'/parrainage-enregistre-'+width+'.png'});
  console.log('PASS - '+width+'px : refus serveur puis sauvegarde confirmée, échec e-mail partiel indiqué');await page.close();
 }
}finally{await browser.close()}})().catch(e=>{console.error(e);process.exitCode=1;});

