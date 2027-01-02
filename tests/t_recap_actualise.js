// Fiche écrite uniquement, serveur simulé et réseau externe bloqué par env.js.
const assert=require('assert');
const {lancerNavigateur,urlFichier}=require('./env.js');
(async()=>{
 const browser=await lancerNavigateur();
 try {
  const p=await browser.newPage();
  await p.addInitScript(()=>{window.supabase={createClient:()=>({auth:{onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}}),getSession:async()=>({data:{session:null}})},from(){return{}},rpc:async()=>({data:[],error:null})})}});
  await p.goto(urlFichier('dashboard.html'));
  await p.evaluate(()=>{
   window.__client={id:'11111111-0000-4000-8000-000000000001',prenom:'TEST',nom:'Récapitulatif',type_service:'convoyage',type_client:'part',nb_vehicules:2,trajet_commun:false};
   window.__vehicles=[1,2].map(i=>({id:'22222222-0000-4000-8000-'+String(i).padStart(12,'0'),dossier_id:__client.id,position:i,marque_modele:'Modèle '+i,immatriculation:'QA-'+i,vin:'VIN-'+i,date_prise_en_charge:'2026-10-01',date_livraison:'2026-10-02',pc_contact_nom:'Départ '+i,pc_contact_tel:'061000000'+i,liv_contact_nom:'Livraison '+i,liv_contact_tel:'062000000'+i,restitution_concernee:true,restit_contact_nom:'Retour '+i,restit_contact_tel:'063000000'+i,restit_vin:'RETOUR-VIN-'+i,restit_immatriculation:'RETOUR-'+i}));
   window.__infos=[];window.__erreur=false;window.__delay=0;
   _demandesDevisListe=[{...__client,_vehicules:[]}];_devisParClient={};
   currentRole='admin';window._dernierAuthUserTraite='33333333-0000-4000-8000-000000000001';
   Object.assign(sbAuth,{from(n){let champ,val;const q={select(){return q;},eq(k,v){champ=k;val=v;return q;},order(){return q;},limit(){return q;},range(){return q;},then(resolve,reject){return new Promise(r=>setTimeout(r,__delay)).then(()=>{if(__erreur)return{error:{message:'Interruption de recette'},status:503};const rows=n==='clients'?[__client]:n==='vehicules'?__vehicles:[];return {data:JSON.parse(JSON.stringify(rows.filter(x=>x[champ]===val))),error:null};}).then(resolve,reject)}};return q;},rpc:async(n,args)=>({data:args.p_client_id===__client.id?__infos:[],error:null})});
   _marquerDemandeVue=()=>{};rendreInfosDemandeAdmin=async()=>{};_afficherJournalEnvois=()=>{};
  });
  await p.evaluate(()=>ouvrirFicheDemande('11111111-0000-4000-8000-000000000001'));
  let contenu=await p.locator('#fiche-demande-corps').textContent();
  for(const i of [1,2])for(const prefix of ['061000000','062000000','063000000','VIN-','RETOUR-VIN-'])assert(contenu.includes(prefix+i),'Information absente : '+prefix+i);
  console.log('PASS contacts, téléphones et VIN de chaque véhicule dans la fiche');
  await p.evaluate(async()=>{
   deciderInformation=async()=>{__vehicles[0].pc_contact_tel='0699999999';__infos=[{cle:'stockage_ville',libelle:'Ville de stockage',valeur:'Ville validée',statut:'validee'}];return true;};
   await changerDecisionInformation('11111111-0000-4000-8000-000000000001','vehicule_1_contact_pc_tel','validee');
  });
  contenu=await p.locator('#fiche-demande-corps').textContent();
  assert(contenu.includes('0699999999')&&!contenu.includes('0610000001'));
  assert(contenu.includes('Ville validée'));
  assert(await p.evaluate(()=>_demandesDevisListe[0]._vehicules.length===0),'La source des PDF a été modifiée');
  console.log('PASS validation actualisée sans modifier la source des PDF');
  await p.evaluate(async()=>{__erreur=true;await ouvrirFicheDemande('11111111-0000-4000-8000-000000000001');});
  assert((await p.locator('#fiche-demande-corps').textContent()).includes('Le récapitulatif est momentanément indisponible.'));
  assert(!(await p.locator('#fiche-demande-corps').textContent()).includes('0699999999'));
  assert(await p.getByRole('button',{name:'Réessayer cette demande',exact:true}).isVisible());
  console.log('PASS échec de relecture sans récapitulatif ancien présenté comme actualisé');
  await p.evaluate(async()=>{__erreur=false;__delay=80;const attente=ouvrirFicheDemande('11111111-0000-4000-8000-000000000001');closeModal('fiche-demande');await attente;});
  assert(!await p.locator('#modal-fiche-demande').evaluate(el=>el.classList.contains('open')));
  console.log('PASS fermeture pendant le chargement respectée');
 } finally {await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
