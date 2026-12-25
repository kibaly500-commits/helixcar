const fs=require('node:fs'),assert=require('node:assert/strict'),{randomUUID}=require('node:crypto');
const {setup,db,as,rows,one,ids}=require('./facturation-isolee-fixture.cjs');
const {actor,pid,pid2,cid,mid,nextmid}=ids;
const read=p=>fs.readFileSync(p,'utf8');
(async()=>{
 let n=0;const eq=(a,b)=>{assert.deepEqual(a,b);n++;};
 await setup();
 await db.exec(`
 alter table admins add column email text;
 alter table clients add column email text;
 alter table convoyeurs add column email text;
 alter table missions add column preparation_id uuid;
 create table devis(id uuid primary key,client_id uuid,version_envoyee int,paiement_statut text);
 create table preparations_missions(id uuid primary key,devis_id uuid);
 create table paiement_evenements(devis_id uuid,fournisseur text,detail jsonb);
 create table comptes_clients(auth_user_id uuid primary key,numero text);
 create table opportunites(id uuid primary key,mission_id uuid references missions,statut text);
 create table opportunite_candidatures(id uuid primary key,opportunite_id uuid references opportunites,convoyeur_id uuid,etat text);
 `);
 await db.query("update admins set email='helixcarpro@gmail.com'");
 await db.query("update clients set email='kibaly500+hcqa25@gmail.com',prenom='TEST-QA' where id=$1",[cid]);
 await db.query("update convoyeurs set email='kibaly500@gmail.com' where id=$1",[pid]);
 await db.query("update convoyeurs set email='external@example.invalid' where id=$1",[pid2]);
 await db.query("update missions set reference='TEST-MISSION' where id in ($1,$2)",[mid,nextmid]);
 await db.exec(read('supabase/migrations/20261225174131_isoler_opportunites_recette.sql').split('-- Préserver les contrôles')[0]);
 await db.exec(read('supabase/migrations/20261225201000_notifications_privees.sql'));
 await db.exec(read('supabase/migrations/20261225205000_revision_documents_notifications.sql'));
 const upload=async(m,category='document',old=null,role='conv')=>{
  const path=cid+'/'+actor[role]+'/'+randomUUID()+'.pdf';
  await db.query("insert into storage.objects values('pieces-missions',$1)",[path]);
  return as(role,()=>one('insert into pieces_mission(client_id,mission_id,nom,chemin,auteur_role,categorie,remplace_piece_id) values($1,$2,$3,$4,$5,$6,$7) returning *',[cid,m,'Document test',path,'Partenaire',category,old]));
 };
 const old=await upload(nextmid);
 await as('admin',()=>db.query("update pieces_mission set obligatoire=true,etat='a_corriger',commentaire='Merci de renvoyer le document lisible' where id=$1",[old.id]));
 const notif=await as('conv',()=>rows("select evenement,mission_id,piece_id,lu_le from notifications_espaces where evenement='document_a_corriger'"));
 eq(notif.length,1);eq(notif[0].piece_id,old.id);eq(notif[0].mission_id,nextmid);eq(notif[0].lu_le,null);
 eq((await as('autre',()=>rows("select * from notifications_espaces where evenement='document_a_corriger'"))).length,0);
 eq((await as('client',()=>rows("select * from notifications_espaces where evenement='document_a_corriger'"))).length,0);
 eq((await as('conv',()=>one('select etat,commentaire from pieces_mission where id=$1',[old.id]))).etat,'a_corriger');
 await as('admin',()=>db.query("update pieces_mission set etat='a_corriger',commentaire='Merci de renvoyer le document lisible' where id=$1",[old.id]));
 eq((await as('conv',()=>rows("select id from notifications_espaces where evenement='document_a_corriger'"))).length,1);
 await assert.rejects(upload(mid,'document',old.id),/même dossier/);n++;
 await assert.rejects(upload(nextmid,'lettre_signee',old.id),/même dossier/);n++;
 await assert.rejects(upload(nextmid,'document',old.id,'autre'));n++;
 await assert.rejects(as('admin',()=>db.query("select public.controler_fin_mission($1,'validee')",[nextmid])),/obligatoire reste/);n++;
 const fresh=await upload(nextmid,'document',old.id);
 eq(fresh.remplace_piece_id,old.id);eq(fresh.obligatoire,true);eq(fresh.etat,'recu');eq(fresh.auteur,actor.conv);
 eq((await as('conv',()=>rows('select id from pieces_mission where mission_id=$1',[nextmid]))).length,2);
 await assert.rejects(upload(nextmid,'document',old.id),/version corrigée a déjà été reçue|unique/);n++;
 await assert.rejects(as('admin',()=>db.query('update pieces_mission set remplace_piece_id=null where id=$1',[fresh.id])),/immuable/);n++;
 await as('admin',()=>db.query("select public.controler_fin_mission($1,'validee')",[nextmid]));
 eq((await as('admin',()=>one('select statut from missions where id=$1',[nextmid]))).statut,'terminee');
 eq((await as('admin',()=>one('select etat from pieces_mission where id=$1',[fresh.id]))).etat,'valide');
 // Une véritable lettre signée révisée utilise le même lien et l'ancienne
 // lettre reste consultable tandis que la mission pointe vers la nouvelle.
 const slots=['vin','avant','arriere','gauche','droit','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre'];
 async function edl(phase,km){
  const sid=randomUUID(),photos={};for(const slot of [...slots,'signature']){const path=mid+'/'+phase+'/'+sid+'/'+slot+'.png';await db.query('insert into storage.objects values($1,$2)',['edl-test',path]);photos[slot]='edl-test/'+path;}const signature_url=photos.signature;delete photos.signature;
  return as('conv',async()=> (await one('select public.enregistrer_edl_test($1,$2,$3,$4) r',[mid,phase,sid,{km,carburant:'Essence',couleur:'Gris',etat_general:'bon',signature_url,photos}])).r);
 }
 eq((await edl('depart',100)).statut,'en_cours');eq((await edl('arrivee',120)).statut,'edl_termine');
 const lettre=await upload(mid,'lettre_signee');
 await as('admin',()=>db.query("update pieces_mission set etat='a_corriger',commentaire='Signature illisible' where id=$1",[lettre.id]));
 eq((await as('conv',()=>rows("select id from notifications_espaces where evenement='document_a_corriger' and piece_id=$1",[lettre.id]))).length,1);
 await assert.rejects(as('admin',()=>db.query("select public.controler_fin_mission($1,'validee')",[mid])),/obligatoire reste/);n++;
 const corrected=await upload(mid,'lettre_signee',lettre.id);
 eq((await as('conv',()=>one('select lettre_voiture_signee_url from missions where id=$1',[mid]))).lettre_voiture_signee_url,'pieces-missions/'+corrected.chemin);
 eq((await as('conv',()=>rows('select id from pieces_mission where mission_id=$1',[mid]))).length,2);
 await as('admin',()=>db.query("select public.controler_fin_mission($1,'validee')",[mid]));
 eq((await as('admin',()=>one('select statut from missions where id=$1',[mid]))).statut,'terminee');
 console.log('PASS '+n+' assertions : notification ciblée, correction privée, version liée, tiers et doublons refusés, lettre et obligation validées uniquement après renvoi.');
 await db.close();
})().catch(e=>{console.error(e);process.exit(1)});
