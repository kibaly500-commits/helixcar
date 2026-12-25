const assert=require('node:assert/strict'),fs=require('node:fs'),{randomUUID}=require('node:crypto'),qa=require('./facturation-isolee-fixture.cjs');
const mid=qa.ids.mid, slots=['vin','avant','arriere','gauche','droit','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre'];
(async()=>{
 try{
 await qa.setup();
 const mig=fs.readFileSync('supabase/migrations/20261225192800_edl_selfie_prive.sql','utf8');
 await qa.db.exec(mig);await qa.db.exec(mig);
 assert.equal((await qa.as('conv',()=>qa.one('select public.edl_identite_active() actif'))).actif,true);
 for(const [phase,km,target] of [['depart',48250,'en_cours'],['arrivee',48272,'edl_termine']]){
  const sid=randomUUID(),folder=mid+'/'+phase+'/'+sid,photos={};
  for(const slot of [...slots,'signature']){const path=folder+'/'+slot+'.png';await qa.db.query('insert into storage.objects values($1,$2)',['edl-test',path]);photos[slot]='edl-test/'+path;}
  const signature=photos.signature;delete photos.signature;
  const payload={km,carburant:'Essence',couleur:'Gris',etat_general:'bon',signature_url:signature,photos};
  const call=()=>qa.as('conv',async()=> (await qa.one('select public.enregistrer_edl_test($1,$2,$3,$4) r',[mid,phase,sid,payload])).r);
  assert.equal((await call()).code,'SELFIE_MANQUANT');
  const path=folder+'/visage-'+'b'.repeat(64)+'.jpg';
  // Même chemin : seul le partenaire affecté peut envoyer une photographie.
  await qa.rejected('client',"insert into storage.objects values('edl-identite',$1)",[path],/row-level security/);
  await qa.rejected('autre',"insert into storage.objects values('edl-identite',$1)",[path],/row-level security/);
  await qa.as('conv',()=>qa.db.query("insert into storage.objects values('edl-identite',$1)",[path]));
  payload.selfie_url='edl-identite/'+path.replace('bbbb','aaaa');
  assert.equal((await call()).code,'SELFIE_NON_ENREGISTRE');
  payload.selfie_url='edl-identite/'+path;
  assert.equal((await qa.as('conv',()=>qa.one('select public.edl_identite_depose($1) ok',[path]))).ok,true);
  assert.equal((await call()).statut,target);
  assert.equal((await call()).code,'DEJA_ENREGISTRE');
  const report=await qa.one('select id,photos from etats_des_lieux where mission_id=$1 and phase=$2',[mid,phase]);
  assert.equal(Object.keys(report.photos).length,19);assert.equal(JSON.stringify(report.photos).includes('visage'),false);
  assert.equal((await qa.as('admin',()=>qa.one('select chemin from edl_identite where edl_id=$1',[report.id]))).chemin,path);
  for(const role of ['conv','client','autre']){
   assert.equal((await qa.as(role,()=>qa.rows('select * from edl_identite where edl_id=$1',[report.id]))).length,0);
   assert.equal((await qa.as(role,()=>qa.rows("select * from storage.objects where bucket_id='edl-identite' and name=$1",[path]))).length,0);
  }
  assert.equal((await qa.as('admin',()=>qa.rows("select * from storage.objects where bucket_id='edl-identite' and name=$1",[path]))).length,1);
  console.log('PASS '+phase+' : selfie exigé avant validation, 19 photos rapport + 1 selfie privé, droits admin seuls, absence de doublon');
 }
 assert.equal((await qa.one('select count(*)::int n from edl_identite')).n,2);
 console.log('PASS 20 preuves par phase, migration idempotente et rapport client sans identité.');
 }finally{await qa.db.close();}
})().catch(e=>{console.error(e.message,e.code,e.query?.slice(0,200));process.exit(1)});
