const assert=require('node:assert/strict'),fs=require('node:fs'),{randomUUID}=require('node:crypto'),qa=require('./facturation-isolee-fixture.cjs');
const mid=qa.ids.mid, slots=['vin','avant','arriere','gauche','droit','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre'];
(async()=>{
 try{
 await qa.setup();
 await qa.db.exec("update missions set reference='TEST-M-EDL-IPHONE-LOCAL-V3',client_id=null,restitution=true where id='"+mid+"'");
 const mig=fs.readFileSync('supabase/migrations/20261225192800_edl_selfie_prive.sql','utf8');
 await qa.db.exec(mig);await qa.db.exec(mig);
 assert.equal((await qa.as('conv',()=>qa.one('select public.edl_identite_active($1) actif',[mid]))).actif,true);
 assert.equal((await qa.as('conv',()=>qa.one('select public.edl_identite_active() actif'))).actif,false);
 assert.equal((await qa.as('client',()=>qa.one('select public.edl_identite_active($1) actif',[mid]))).actif,false);
 assert.equal((await qa.as('autre',()=>qa.one('select public.edl_identite_active($1) actif',[mid]))).actif,false);
 for(const [phase,km,target] of [['depart',48250,'en_cours'],['arrivee',48272,'restitution_requise'],['restitution_depart',48272,'restitution_en_cours'],['restitution_arrivee',48300,'edl_termine']]){
  const sid=randomUUID(),folder=mid+'/'+phase+'/'+sid,photos={};
  for(const slot of [...slots,'signature','cles']){const path=folder+'/'+slot+'.png';await qa.db.query('insert into storage.objects values($1,$2)',['edl-test',path]);photos[slot]='edl-test/'+path;}
  const signature=photos.signature,cles=photos.cles;delete photos.signature;delete photos.cles;
  const payload={km,carburant:'Essence',couleur:'Gris',etat_general:'bon',signature_url:signature,photos,observations:'Inventaire\nNombre de clés : 2'};
  const call=()=>qa.as('conv',async()=> (await qa.one('select public.enregistrer_edl_test($1,$2,$3,$4) r',[mid,phase,sid,payload])).r);
  assert.equal((await call()).code,'CLES_MANQUANTES');photos.cles=cles;payload.nombre_cles=2;
  assert.equal((await call()).code,'SELFIE_MANQUANT');
  const path=folder+'/visage-'+'b'.repeat(64)+'.jpg';
  await qa.rejected('client',"insert into storage.objects values('edl-identite',$1)",[path],/row-level security/);
  await qa.rejected('autre',"insert into storage.objects values('edl-identite',$1)",[path],/row-level security/);
  await qa.as('conv',()=>qa.db.query("insert into storage.objects values('edl-identite',$1)",[path]));
  payload.selfie_url='edl-identite/'+path.replace('bbbb','aaaa');
  assert.equal((await call()).code,'SELFIE_NON_ENREGISTRE');
  payload.selfie_url='edl-identite/'+path;
  assert.equal((await qa.as('conv',()=>qa.one('select public.edl_identite_depose($1) ok',[path]))).ok,true);
  assert.equal((await call()).statut,target);assert.equal((await call()).code,'DEJA_ENREGISTRE');
  const report=await qa.one('select id,photos,observations from etats_des_lieux where mission_id=$1 and phase=$2',[mid,phase]);
  assert.equal(Object.keys(report.photos).length,20);assert.equal(JSON.stringify(report.photos).includes('visage'),false);
  assert.match(report.observations,/Nombre de clés : 2/);
  assert.equal((await qa.as('admin',()=>qa.one('select chemin from edl_identite where edl_id=$1',[report.id]))).chemin,path);
  for(const role of ['conv','client','autre']){
   assert.equal((await qa.as(role,()=>qa.rows('select * from edl_identite where edl_id=$1',[report.id]))).length,0);
   assert.equal((await qa.as(role,()=>qa.rows("select * from storage.objects where bucket_id='edl-identite' and name=$1",[path]))).length,0);
  }
  assert.equal((await qa.as('admin',()=>qa.rows("select * from storage.objects where bucket_id='edl-identite' and name=$1",[path]))).length,1);
  console.log('PASS '+phase+' : clés et selfie exigés, stockage privé, 20 photos rapport + selfie séparé, idempotence.');
 }
 // Non-QA mission still follows historical contract: no keys/photo selfie requirement or access to identity bucket.
 const legacy=randomUUID();await qa.db.query("insert into missions(id,convoyeur_id,client_id,type_mission,statut,date_prise_en_charge,date_livraison,remuneration_prevue,prix_ttc,reference,reference_courte,ville_depart,ville_arrivee) select $1,convoyeur_id,client_id,'convoyage','acceptee',(now() at time zone 'Europe/Paris')-interval '2 hours',(now() at time zone 'Europe/Paris')+interval '1 day',40,120,'ACTUAL-LEGACY','HC-LOCAL-LEGACY','Paris','Lyon' from missions where id=$2",[legacy,mid]);
 const sid=randomUUID(),folder=legacy+'/depart/'+sid,photos={};for(const slot of [...slots,'signature']){const path=folder+'/'+slot+'.png';await qa.db.query('insert into storage.objects values($1,$2)',['edl-test',path]);photos[slot]='edl-test/'+path;}
 const sig=photos.signature;delete photos.signature;assert.equal((await qa.as('conv',()=>qa.one('select public.edl_identite_active($1) actif',[legacy]))).actif,false);
 await qa.rejected('conv',"insert into storage.objects values('edl-identite',$1)",[folder+'/visage-'+'b'.repeat(64)+'.jpg'],/row-level security/);
 assert.equal((await qa.as('conv',()=>qa.one('select public.enregistrer_edl_test($1,$2,$3,$4) r',[legacy,'depart',sid,{km:42,carburant:'Essence',etat_general:'bon',signature_url:sig,photos}]))).r.statut,'en_cours');
 assert.equal((await qa.one('select count(*)::int n from edl_identite')).n,4);
 console.log('PASS historique non QA : pas de selfie, pas de clés imposées, stockage interdit, ancien enregistrement inchangé.');
 }finally{await qa.db.close();}
})().catch(e=>{console.error(e.message,e.code,e.query?.slice(0,200));process.exit(1)});
