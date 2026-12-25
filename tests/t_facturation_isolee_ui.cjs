const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),acorn=require('acorn'),{chromium}=require('playwright');
const qa=require('./facturation-isolee-fixture.cjs');
const {mid,nextmid,pid}=qa.ids;
const html=fs.readFileSync('dashboard.html','utf8');
const names=new Set(['escapeHtml','referenceMission','missionSurPlace','_dvDate','ajouterJoursOuvres','compterJoursOuvresEntre','remunerationFacturable','loadFacturationConvoyeur','loadFacturationAdmin','recalculerTotalFactureConvoyeur','genererFactureConvoyeur','accepterFactureConvoyeur','marquerFacturePayee','_lienRibAdmin','actionHtml','_hcExecuterAction','_ribEstCheminPrive','urlSure']);
let code='';
for(const block of html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/g)){
 const src=block[1];
 for(const n of acorn.parse(src,{ecmaVersion:'latest',sourceType:'script'}).body){
  if(n.type==='FunctionDeclaration'&&names.has(n.id.name)||n.type==='VariableDeclaration'&&n.declarations.some(d=>d.id.name==='FACTURE_STATUT_BADGE'||d.id.name==='HC_ACTIONS'))code+=src.slice(n.start,n.end)+'\n';
 }
}
for(const name of names)assert(code.includes('function '+name+'('),name);
const css=[...html.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(m=>m[1]).join('\n');
const partner=html.slice(html.indexOf('<div class="page" id="page-convoyeur-facturation">'),html.indexOf('<!-- LOT X01 — « Signaler une panne »'));
const admin=html.slice(html.indexOf('<div class="page" id="page-admin-facturation">'),html.indexOf('<!-- LOT X01 — les pages « Challenge mensuel »'));
const docs=fs.readFileSync('assets/suivi-final.js','utf8'),facts=fs.readFileSync('assets/mission-faits.js','utf8');
const runUi=async()=>{
 await qa.setup();await qa.seedJourney();
 const browser=await chromium.launch({headless:true,args:['--no-sandbox']});
 fs.mkdirSync('/tmp/helixcar-facturation-recette',{recursive:true});
 try {
  async function make(role){
   const context=await browser.newContext({viewport:{width:1350,height:910},timezoneId:'Europe/Paris'});
   const page=await context.newPage();let calls=[];
   await page.route('**/*',route=>route.request().url()==='http://localhost/qa'?route.fulfill({contentType:'text/html',body:'<!doctype html><meta charset="utf-8"><style>'+css+'\n.page{display:block!important}body{display:block!important;background:#f6f7f8!important;margin:24px!important}.qa-banner{background:#562629;color:white;padding:12px 20px;margin-bottom:20px;font:700 15px sans-serif;border-radius:8px}main{max-width:1280px;margin:auto!important}</style><main><div class="qa-banner">HELIXCAR • BASE LOCALE DE RECETTE — AUCUN PAIEMENT RÉEL • '+role.toUpperCase()+'</div>'+(role==='conv'?partner:admin)+'</main>'}):route.abort());
   await page.exposeFunction('qaDb',async(p,opts)=>{calls.push({p,opts});try{const rows=await qa.dbApi(role,p,opts);return {data:JSON.parse(JSON.stringify(rows,(_k,v)=>v)),error:null};}catch(e){return {data:null,error:e.message};}});
   page.on('dialog',async d=>{if(d.type()==='prompt')await d.accept('TEST : merci de vérifier le détail de la mission.');else await d.accept();});
   page.on('pageerror',e=>console.error('UI '+role+': '+e.message));
   await page.goto('http://localhost/qa');
   await page.addScriptTag({content:`
    var currentRole=${JSON.stringify(role)}, _currentConvoyeur=${JSON.stringify(role==='conv'?{id:pid}:null)};
    async function sbFetchToutePage(p){const r=await qaDb(p);if(r.error)throw Error(r.error);return r.data.map(x=>{for(const k of ['montant_total','remuneration_prevue','prix_ttc'])if(x[k]!=null)x[k]=Number(x[k]);return x;});}
    async function sbFetch(p,opts){const r=await qaDb(p,opts);if(r.error)throw Error(r.error);return r.data;}
    var sbAuth={from:table=>({update:body=>({eq:async(k,id)=>{const r=await qaDb(table+'?'+k+'=eq.'+id,{method:'PATCH',body});return {data:r.data,error:r.error?{message:r.error}:null}}})})};
    `+facts+'\n'+code+'\n'+
    `HC_ACTIONS.accepterFactureConvoyeur=accepterFactureConvoyeur;HC_ACTIONS.marquerFacturePayee=marquerFacturePayee;
      document.addEventListener('click',ev=>{const el=ev.target.closest('[data-hc-action]');if(el&&el.tagName!=='INPUT')_hcExecuterAction(el,ev);});`+'\n'+docs});
   await page.evaluate(role=>role==='conv'?loadFacturationConvoyeur():loadFacturationAdmin(),role);
   return {page,calls,reload:()=>page.evaluate(role=>role==='conv'?loadFacturationConvoyeur():loadFacturationAdmin(),role)};
  }
  const conv=await make('conv'),adm=await make('admin');
  const screenshot=async(p,name)=>p.screenshot({path:'/tmp/helixcar-facturation-recette/'+name+'.png',fullPage:true});
  await conv.page.getByText('HC-QA-0001',{exact:true}).waitFor();
  assert.equal(await conv.page.locator('.fc-conv-check').count(),1);
  assert.match(await conv.page.locator('#fc-conv-total').innerText(),/40/);
  assert.match(await conv.page.locator('#fc-conv-missions-list').innerText(),/Livraison constatée le/);
  await screenshot(conv.page,'01-convoyeur-40-euros');
  await conv.page.getByRole('button',{name:'Générer la facture'}).click();
  await conv.page.locator('#fc-conv-historique').getByText(/FAC-/).waitFor();
  const inv=await qa.one('select * from factures_convoyeur');const fid=inv.id;
  assert.equal(Number(inv.montant_total),40);assert.equal(inv.statut,'en_attente');assert.deepEqual(inv.mission_ids,[mid]);
  assert.equal(await conv.page.locator('.fc-conv-check').count(),0);
  assert.match(await conv.page.locator('#fc-conv-historique').innerText(),/En attente/);
  await adm.reload();await adm.page.locator('#fc-admin-attente').getByText(inv.reference,{exact:true}).waitFor();
  assert.match(await adm.page.locator('#fc-admin-attente').innerText(),/40 €.*|40\s*€/);
  assert.equal(await adm.page.locator('#fc-admin-stat-attente').innerText(),'1');
  await screenshot(adm.page,'02-admin-reception');
  qa.pass('clic Générer la facture : ligne SQL réelle 40 €, reçue côté admin ; mission retirée de la sélection');
  await qa.testGuards(fid);
  await adm.page.locator('#fc-admin-attente').getByRole('button',{name:'À corriger'}).click();
  await adm.page.getByText('Correction demandée',{exact:true}).waitFor();
  assert.equal((await qa.one('select statut from factures_convoyeur where id=$1',[fid])).statut,'a_corriger');
  await conv.reload();await conv.page.getByRole('button',{name:'Soumettre à nouveau'}).waitFor();
  assert.match(await conv.page.locator('#fc-conv-historique').innerText(),/merci de vérifier/);
  await screenshot(conv.page,'03-convoyeur-correction');
  await conv.page.getByRole('button',{name:'Soumettre à nouveau'}).click();
  await conv.page.getByRole('button',{name:'Soumettre à nouveau'}).waitFor({state:'detached'});
  assert.equal((await qa.one('select statut from factures_convoyeur where id=$1',[fid])).statut,'en_attente');
  assert.equal((await qa.one('select count(*)::int n from factures_convoyeur')).n,1);
  qa.pass('correction admin → commentaire visible → nouvelle soumission sans doublon');
  await adm.reload();await adm.page.locator('#fc-admin-attente').getByRole('button',{name:'Valider',exact:true}).click();
  await adm.page.locator('#fc-admin-a-payer').getByText(inv.reference,{exact:true}).waitFor();
  const validated=await qa.one('select * from factures_convoyeur where id=$1',[fid]);assert.equal(validated.statut,'validee');assert(validated.date_validation&&validated.date_paiement_prevue);
  const due=new Date(validated.date_validation);let n=0;while(n<9){due.setUTCDate(due.getUTCDate()+1);if(due.getUTCDay()!==0&&due.getUTCDay()!==6)n++;}
  assert.equal(new Date(validated.date_paiement_prevue).getTime(),due.getTime());
  await conv.reload();await conv.page.getByText('En attente de règlement',{exact:true}).waitFor();
  assert.equal(await adm.page.locator('#fc-admin-stat-a-payer').innerText(),'1');
  await screenshot(adm.page,'04-admin-echeance');
  qa.pass('validation admin, échéance serveur +9 jours ouvrés, statut convoyeur en attente de règlement');
  await adm.page.locator('#fc-admin-a-payer').getByRole('button',{name:'Marquer payée'}).click();
  await adm.page.locator('#fc-admin-payees').getByText(inv.reference,{exact:true}).waitFor();
  await conv.reload();await conv.page.locator('#fc-conv-historique').getByText('Payée',{exact:false}).waitFor();
  const settled=await qa.one('select * from factures_convoyeur where id=$1',[fid]);assert.equal(settled.statut,'payee');assert(settled.date_paiement);
  assert.equal(await adm.page.locator('#fc-admin-stat-a-payer').innerText(),'0');assert.match(await adm.page.locator('#fc-admin-stat-paye').innerText(),/40/);
  assert.equal((await qa.one('select count(*)::int n from factures_convoyeur')).n,1);
  await qa.rejected('admin',"update factures_convoyeur set statut='en_attente' where id=$1",[fid],/non autorisée/);
  await screenshot(adm.page,'05-admin-payee-fictive');
  await screenshot(conv.page,'06-convoyeur-payee-fictive');
  qa.pass('règlement SIMULÉ, historiques admin/convoyeur cohérents, compteur mensuel 40 €, réouverture interdite');
  console.log('RECETTE ISOLÉE TERMINÉE : 1 facture fictive, 0 opération bancaire, 0 connexion externe.');
 }finally{await browser.close();await qa.db.close();}
};
runUi().catch(e=>{console.error(e);process.exitCode=1;});
