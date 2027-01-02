'use strict';
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict');
const api=require('../assets/request-deeplink-v362.js');
const REF='HC-2027-7821', ID='227daef4-866a-4b46-b3e1-d74b50f3d2ce', HOST='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
let checks=0;const eq=(a,b)=>{assert.deepEqual(a,b);checks++};const yes=(x,m)=>{assert.ok(x,m);checks++};
const html=(file)=>fs.readFileSync(path.join(__dirname,'..',file),'utf8');
const index=html('index.html'),dash=html('dashboard.html'),moduleCode=html('assets/request-deeplink-v362.js');
for(const file of [index,dash]){yes(file.includes(moduleCode.trim()));yes(file.includes('src="assets/request-deeplink-v362.js"'));}
const pick=(source,start,end)=>{let a=source.indexOf(start),b=source.indexOf(end,a+start.length);yes(a>=0&&b>a);return source.slice(a,b);};
const loginRoute=pick(index,'function _hcDestinationApresConnexion()','// Un lien de parrainage');
for(const role of ['client','admin']){
 const r=api.route(role,REF);
 eq(r.valid,true);eq(r.role,role);eq(r.ref,REF);eq(r.dashboard,'dashboard.html?demande_'+role+'='+REF);eq(r.login,'index.html?connexion=1&demande_'+role+'='+REF);
 eq(api.parse('?demande_'+role+'='+REF),r);eq(api.parse('?connexion=1&demande_'+role+'='+REF,true),r);
 const c={URLSearchParams,window:{HCAdminSourceMailDeepLink:require('../assets/admin-source-mail-deeplink.js'),location:{search:'?connexion=1&demande_'+role+'='+REF,hash:''},HCRequestDeepLink:api,HCAccountMailDeepLink:require('../assets/account-mail-deeplink.js'),HCReturnDocMailDeepLink:require('../assets/return-doc-mail-deeplink.js'),HCPieceMailDeepLink:require('../assets/piece-mail-deeplink.js'),HCDocumentMailDeepLink:require('../assets/document-mail-deeplink.js'),HCInvoiceMailDeepLink:require('../assets/invoice-mail-deeplink.js'),HCMissionMailDeepLink:require('../assets/mission-mail-deeplink.js'),HCStockageLotRoute:{parse:()=>({present:false})}}};vm.createContext(c);vm.runInContext(loginRoute,c);eq(c._hcDestinationApresConnexion(),r.dashboard);
}
for(const search of ['?demande_client=','?demande_client=HC-2027-1','?demande_client=HC-2027-123456789','?demande_client=HC-2027-7821&demande_admin=HC-2027-7821','?demande_client=HC-2027-7821&demande_client=HC-2027-7821','?demande_admin=https://example.com','?demande_client=HC-2027-7821&stockage_devis=DEV-2027-0001','?demande_client=HC-2027-7821&next=https%3A%2F%2Fexample.com','?demande_admin=HC-2027-7821&connexion=1','?demande_client=HC-2027-7821%0A','?demande_client=HC-2027-7821%27']){eq(api.parse(search).present,true);eq(api.parse(search).valid,false);}
for(const search of ['?demande_client=HC-2027-7821','?connexion=0&demande_client=HC-2027-7821','?connexion=1&connexion=1&demande_client=HC-2027-7821','?connexion=1&demande_admin=HC-2027-7821&devis_id=foo'])eq(api.parse(search,true).valid,false);
eq(api.parse('?stockage_devis=DEV-2027-0001').present,false);
const mockDB=(reply,log)=>({from(table){log.push(['from',table]);return{select(s){log.push(['select',s]);return this;},eq(k,v){log.push(['eq',k,v]);return this;},limit(n){log.push(['limit',n]);return typeof reply==='function'?reply():Promise.resolve(reply);}}}});
(async()=>{
 for(const role of ['client','admin']){
  const r=api.route(role,REF), good={data:[{id:ID,numero_client:REF}],error:null};
  let log=[];eq(await api.resolve({route:r,db:mockDB(good,log),roles:[role],active:()=>true}),{kind:'found',id:ID});
  eq(log,[['from',role==='client'?'v_mes_demandes':'clients'],['select','id,numero_client'],['eq','numero_client',REF],['limit',2]]);
  log=[];eq(await api.resolve({route:r,db:mockDB(good,log),roles:[role==='client'?'admin':'client'],active:()=>true}),{kind:'denied'});eq(log.length,0);
  log=[];eq(await api.resolve({route:r,db:mockDB(good,log),roles:[role],active:()=>false}),{kind:'denied'});eq(log.length,0);
  for(const rows of [[],[{id:ID,numero_client:'HC-2027-9999'}],[{id:'bad',numero_client:REF}],[{id:ID,numero_client:REF},{id:ID,numero_client:REF}]])eq(await api.resolve({route:r,db:mockDB({data:rows},[]),roles:[role],active:()=>true}),{kind:'denied'});
  for(const [code,status,expected] of [['42501',403,'denied'],['PGRST301',401,'denied'],['NETWORK',503,'technical']])eq(await api.resolve({route:r,db:mockDB({error:{code},status},[]),roles:[role],active:()=>true}),{kind:expected});
  let active=true;eq(await api.resolve({route:r,db:mockDB(()=>{active=false;return Promise.resolve(good)},[]),roles:[role],active:()=>active}),{kind:'stale'});
 }
 const client=api.route('client',REF),admin=api.route('admin',REF);
 const routeBlock=pick(dash,'function _hcLienDemandeIndisponible(r,technical)','function _hcLienMissionMailIndisponible(r,technical)');
 async function scenario(r,roles,rows,expected){
  const events=[], q={window:{_dernierAuthUserTraite:'qa-user',HCRequestDeepLink:api},currentRole:'',_hcAuthGeneration:3,sbAuth:mockDB({data:rows,error:null},events),document:{querySelector:()=>({})},_hcLireRolesLienStockage:async()=>({kind:'roles',roles}),_hcEcranAttente:()=>events.push(['denied']),_hcOuvrirEspace:async role=>{events.push(['espace',role]);q.currentRole=role;return true},_hcRendreSelecteurRoles:()=>{},showPage:(...a)=>events.push(['page',...a]),ouvrirFicheDemande:async(id,active)=>{yes(active());events.push(['fiche',id])}};
  vm.createContext(q);vm.runInContext(routeBlock,q);await q._hcOuvrirLienDemande(r,'qa@example.invalid','qa-user');
  const actual=events.filter(e=>['espace','page','fiche','denied'].includes(e[0]));eq(JSON.parse(JSON.stringify(actual)),expected);return events;
 }
 const found=[{id:ID,numero_client:REF}];await scenario(client,['client','admin'],found,[['espace','client'],['page','client-dashboard',{cibleDemande:ID}]]);await scenario(admin,['client','admin'],found,[['espace','admin'],['page','admin-devis',{cibleDemandeAdmin:ID}],['fiche',ID]]);await scenario(client,['admin'],found,[['denied']]);await scenario(admin,['client'],found,[['denied']]);await scenario(client,['client'],[],[['denied']]);
 yes(dash.indexOf('if(routeDemande.present){await _hcOuvrirLienDemande')<dash.indexOf('await _hcRattacherPartenaireApresConfirmation();'));yes(dash.includes("!window.HCRequestDeepLink.parse(location.search||'').present && !window.HCStockageLotRoute"));
 yes(dash.includes("ouvrirFicheDemande(result.id,active,r.ref)"));yes(dash.includes("currentRole!=='admin'||!_sbAuthPret()||(typeof routeActive==='function'&&!routeActive())"));
 const {renderClientRequestQA,renderAdminRequestQA}=await import('../supabase/functions/helixcar-mail-qa-v77/worker.mjs');
 const d={reference:REF,numero_client:'CLI-ABCDE',prenom:'Camille'};
 for(const [role,result] of [['client',renderClientRequestQA(d)],['admin',renderAdminRequestQA(d,'stockage')]]){
  const url='https://'+HOST+'/'+api.route(role,REF).login;
  yes(result.html.includes(url.replaceAll('&','&amp;')));yes(result.html.includes(role==='client'?'Suivre ma demande':'Nouvelle demande'));eq(result.to,['helixcarpro+qa-mail-v44-2031@gmail.com']);yes(!result.html.includes('demande_'+(role==='client'?'admin':'client')+'='));
 }
 for(const ref of ['https://evil.invalid','HC-2027-9999\n','HC-2027-9','HC-2027-123456789']){assert.throws(()=>renderClientRequestQA({...d,reference:ref}));checks++;assert.throws(()=>renderAdminRequestQA({...d,reference:ref},'stockage'));checks++;}
 console.log(checks+' PASS / 0 FAIL');
})().catch(e=>{console.error(e);process.exit(1)});
