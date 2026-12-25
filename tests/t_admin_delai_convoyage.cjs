const assert=require('assert'),L=require('./lib');const{lancerNavigateur,RACINE}=require('./env');const http=require('http'),fs=require('fs'),path=require('path');const server=http.createServer((req,res)=>{const p=path.join(RACINE,new URL(req.url,'http://localhost').pathname);fs.readFile(p,(e,data)=>{res.writeHead(e?404:200,{'Content-Type':p.endsWith('.js')?'text/javascript':p.endsWith('.css')?'text/css':'text/html'});res.end(e?'':data);});});
(async()=>{await new Promise(r=>server.listen(0,'127.0.0.1',r));const url='http://127.0.0.1:'+server.address().port;const browser=await lancerNavigateur();try{
for(const [width,height] of [[390,844],[1280,900]]){
 const page=await browser.newPage({viewport:{width,height}});const errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.addInitScript(()=>{window.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session:{access_token:'test',user:{id:'admin-test',email:'admin@example.test'}}}}),onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}})},rpc:async(name,args)=>{if(name==='creer_demande_admin'){window.top.__depot=args;return {data:{id:args.p_demande.id,numero_client:args.p_demande.numero_client,rattachee:true}};}if(name==='rechercher_compte_client_admin')return args.p_numero==='CLI-AAAAA'?{error:{message:'Numéro client introuvable.'}}:{data:{numero:'CLI-A7K9P',profil:{prenom:'Alice',nom:'Client',email:'client@example.test',telephone:'0600000000',type_client:'particulier',societe:'Entreprise QA',siret:'90006868500012',source_acquisition:'google'}}};return {data:null};},from:()=>{const chain={select:()=>chain,order:()=>chain,limit:async()=>({data:[]}),eq:()=>chain,maybeSingle:async()=>({data:{numero:'CLI-A7K9P'}})};return chain;}})};});
 await page.goto(url+'/dashboard.html');await page.evaluate(()=>{document.getElementById('login-screen').style.display='none';document.getElementById('app').style.display='flex';currentRole='admin';openNewMission();});
 await page.locator('#admin-numero-client').fill('CLI-AAAAA');await page.locator('#admin-client-chercher').click();await page.waitForFunction(()=>document.getElementById('admin-client-message').textContent.includes('introuvable'));
 assert.equal(await page.locator('#admin-demande-cadre').isVisible(),false);
 await page.locator('#admin-numero-client').fill('cli-a7k9p');await page.locator('#admin-client-chercher').click();await page.waitForSelector('#admin-client-identite:not([hidden])');
 assert.match(await page.locator('#admin-client-identite').innerText(),/Alice Client/);
 const frame=page.frameLocator('#admin-demande-cadre');await frame.locator('#modal-client.open').waitFor();
 assert.equal(await frame.locator('#client-email').inputValue(),'client@example.test');
 assert.equal(await frame.locator('#client-password').inputValue(),'');
 assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);


 const form=page.frames().find(f=>f.url().includes('admin-client='));
 form.waitForTimeout=page.waitForTimeout.bind(page);
 await L.chooseService(form,'convoyage');
 await form.locator('input[name="trajet-type"]').first().check();
 await form.click('#client-step-next-btn');

 await form.evaluate(()=>{
 const parts=Object.fromEntries(new Intl.DateTimeFormat('fr-FR',{timeZone:'Europe/Paris',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date()).map(x=>[x.type,x.value]));
 const today=parts.year+'-'+parts.month+'-'+parts.day, tomorrow=new Date(Date.parse(today+'T12:00:00Z')+86400000).toISOString().slice(0,10);
 const fixed=Date.parse(today+'T10:00:00Z');window.__qaNow=fixed;Date.now=()=>window.__qaNow;
 const vals={type:'berline',marque:'TEST-QA Jour J Peugeot 308',immat:'ZZ-250-QA',vin:'VF1QA123456789012',motorisation:'Essence','pc-rue':'1 place de l’Hôtel de Ville','pc-cp':'75004','pc-ville':'Paris','pc-contact':'TEST QA JOUR J','pc-tel':'0600000000','pc-date':today,'pc-heure':'','liv-rue':'1 place de la République','liv-cp':'93160','liv-ville':'Noisy-le-Grand','liv-contact':'TEST QA ARRIVEE','liv-tel':'0600000000','liv-date':tomorrow,'liv-heure':'14:30'};
 for(const [suffix,v] of Object.entries(vals)){const e=document.getElementById('veh-0-'+suffix);e.value=v;e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}));}
 for(const [name,v] of [['veh-0-restit-active','non'],['veh-0-mode','standard'],['delai','standard']]){const e=document.querySelector('input[name="'+name+'"][value="'+v+'"]');e.checked=true;e.dispatchEvent(new Event('change',{bubbles:true}));}
 const min=_hcMinimumHoraireMission('veh-0-pc-heure');
 const input=document.getElementById('veh-0-pc-heure');input.value=String(Math.floor(min/60)).padStart(2,'0')+':'+String(min%60).padStart(2,'0');
 input.dispatchEvent(new Event('change',{bubbles:true}));
 _majProgressionVehicules();validerVehicule(0);
 });
 assert.equal(await form.evaluate(()=>_vehiculeComplet(0)),true);
 assert.match(await form.locator('#veh-progression').innerText(),/1 \/ 1/);
 // Le choix était correct, mais cinq minutes se sont écoulées pendant la saisie.
 await form.evaluate(()=>{window.__qaNow+=5*60000;});
 await form.click('#client-step-next-btn');await page.waitForTimeout(200);
 assert.equal(await form.evaluate(()=>_etapeClientVisible()),4);
 assert.equal(await form.evaluate(()=>_vehiculeComplet(0)),false);
 assert.match(await form.locator('#veh-progression').innerText(),/0 \/ 1/);
 assert.equal(await form.locator('#veh-contenu-0').isVisible(),true);
 assert.equal(await form.locator('#veh-0-pc-heure-err').isVisible(),true);
 assert.match(await form.locator('#veh-0-pc-heure-err').innerText(),/au moins 30 minutes/);
 assert.match(await form.locator('#hc-delai-message').innerText(),/horaire possible/);
 assert.equal(await page.evaluate(()=>!!window.__depot),false);
 await page.screenshot({path:'/tmp/helixcar-admin-delai-visible-'+width+'.png'});
 // Correction explicite: nouvelle heure autorisée. Ni règle affaiblie, ni envoi anticipé.
 await form.evaluate(()=>{
  const min=_hcMinimumHoraireMission('veh-0-pc-heure')+15;
  const e=document.getElementById('veh-0-pc-heure');
  e.value=String(Math.floor(min/60)).padStart(2,'0')+':'+String(min%60).padStart(2,'0');
  e.dispatchEvent(new Event('change',{bubbles:true}));validerVehicule(0);
 });
 assert.equal(await form.evaluate(()=>_vehiculeComplet(0)),true);
 assert.match(await form.locator('#veh-progression').innerText(),/1 \/ 1/);
 await form.click('#client-step-next-btn');
 await form.locator('#client-submit-btn').waitFor({state:'visible'});
 assert.equal(await form.evaluate(()=>_etapeClientVisible()),5);
 assert.match(await form.locator('#recap-demande').innerText(),/TEST-QA Jour J Peugeot 308/);
 await form.click('#client-submit-btn');
 await page.waitForFunction(()=>!!window.__depot,null,{timeout:8000});
 const depot=await page.evaluate(()=>window.__depot);
 assert.equal(depot.p_numero,'CLI-A7K9P');assert.equal(depot.p_demande.type_service,'convoyage');
 assert.deepEqual(errors,[]);
 console.log('PASS admin '+width+' : expiration du créneau expliquée, compteur corrigé, vraie soumission simulée au RPC');
 await page.close();
 }
 }finally{await browser.close();server.close()}})().catch(e=>{console.error(e);process.exit(1)});
