const {PGlite}=require('@electric-sql/pglite');
const fs=require('node:fs');const assert=require('node:assert/strict');
(async()=>{
 const db=new PGlite();
 await db.exec(`
 create schema private;create schema auth;create role anon;create role authenticated;
 create function auth.uid() returns uuid language sql as $$select nullif(current_setting('qa.uid',true),'')::uuid$$;
 create function public.est_admin() returns boolean language sql as $$select current_setting('qa.admin',true)='1'$$;
 create table convoyeurs(id uuid primary key,email text,auth_user_id uuid,statut text,bloque boolean,metiers text[]);
 create table clients(id uuid,professionnel_details jsonb);
 create table professionnel_badges(professionnel_id uuid,decision text,metier text);
 create table paiement_evenements(devis_id uuid,fournisseur text,detail jsonb);
 create table preparations_missions(id uuid,devis_id uuid);
 create table missions(id uuid,client_id uuid,preparation_id uuid,devis_source_id uuid,reference text,type_mission text);
 create table opportunites(id uuid,mission_id uuid,statut text,badges_requis text[],categorie text,nb_professionnels integer,description_publique text,intitule text,publiee_le timestamptz,cloturee_le timestamptz);
 create table opportunite_candidatures(id uuid default gen_random_uuid(),opportunite_id uuid,convoyeur_id uuid,etat text,decidee_le timestamptz,decidee_par uuid,unique(opportunite_id,convoyeur_id));
 create table opportunite_notifications(opportunite_id uuid,convoyeur_id uuid,destinataire_role text,evenement text,etat text);
 create table convoyeur_decisions(convoyeur_id uuid,decision text,activite text);
 create function public.convoyeur_de_session() returns uuid language sql as $$select id from convoyeurs where auth_user_id=auth.uid()$$;
 create function public.partenaire_actif() returns boolean language sql as $$select exists(select 1 from convoyeurs where auth_user_id=auth.uid() and statut='actif')$$;
 create function public.activites_validees_partenaire() returns text[] language sql as $$select array['convoyage']::text[]$$;
 `);
 const read=(name)=>fs.readFileSync(name,'utf8');
 const fn=(name,path)=>{
  const src=read(path);
  const marker=new RegExp('create (?:or replace )?function '+name.replaceAll('.','\\.')+'\\(','i');
  const start=src.search(marker);
  if(start<0)throw new Error('Missing function '+name);
  const tail=src.slice(start);
  const delimiter=tail.match(/\bas\s+(\$[a-z_]*\$)/i)[1];
  return tail.slice(0,tail.indexOf(delimiter,tail.indexOf(delimiter)+delimiter.length)+delimiter.length)+';';
 };
 const motor='supabase/migrations/20260920170316_motorisation_vehicules.sql';
 const metiers='supabase/migrations/20261027114006_validation_metiers_professionnels.sql';
 const opp='migrations/108_opportunites_missions.sql';
 const migration=read('supabase/migrations/20261225174131_isoler_opportunites_recette.sql');
 const baseline=[
  fn('public.publier_preparation_mission',motor),
  fn('public.postuler_opportunite',motor),
  fn('public.badge_autorise_mission',metiers),
  fn('private.garder_badge_candidature',metiers),
  fn('public.decider_candidature',opp),
  fn('public.publier_opportunite',opp).replace('public.publier_opportunite(','private.publier_opportunite_avant_validation(').replace('and d.activite = any (o.badges_requis)','and d.activite = o.categorie and d.activite = any (o.badges_requis)'),
  fn('public.filtrer_notification_opportunite_test','supabase/migrations/20260919162933_paid_test_assignment.sql')
 ].join('\n');
 await db.exec(baseline);
 await db.exec(migration);
 const qa='11111111-1111-4111-8111-111111111111', outsider='22222222-2222-4222-8222-222222222222';
 const ids=Array.from({length:5},()=>crypto.randomUUID());
 await db.query("insert into convoyeurs values($1,'kibaly500@gmail.com',$1,'actif',false,array['convoyage']),($2,'outside@example.invalid',$2,'actif',false,array['convoyage'])",[qa,outsider]);
 for(let i=0;i<5;i++){
 const dev=crypto.randomUUID(),prep=crypto.randomUUID();
 await db.query('insert into preparations_missions values($1,$2)',[prep,dev]);
 await db.query("insert into missions(id,preparation_id,reference,type_mission) values($1,$2,'M-fixture','convoyage')",[ids[i],prep]);
 const payments=[['test',{}],['stripe',{simulation:true}],['stripe',{livemode:false}],['stripe',{livemode:true}],null];
 if(payments[i])await db.query('insert into paiement_evenements values($1,$2,$3)',[dev,...payments[i]]);
 }
 for(let i=0;i<5;i++)for(const p of [qa,outsider]){
 await db.query("select set_config('qa.uid',$1,false)",[p]);
 const {rows:[result]}=await db.query('select public.badge_autorise_mission($1) as visible',[ids[i]]);
 assert.equal(result.visible,p===qa||i>=3);
 }
 console.log('PASS Stripe test, simulation, fournisseur test : seuls comptes recette ; production et devis hors paiement de recette inchangés');
 const op=crypto.randomUUID();
 await db.query("insert into opportunites(id,mission_id,statut,badges_requis,categorie,nb_professionnels) values($1,$2,'a_pourvoir',array['convoyage'],'convoyage',1)",[op,ids[0]]);
 await db.query("select set_config('qa.uid',$1,false)",[outsider]);
 assert.equal((await db.query('select public.postuler_opportunite($1) as r',[op])).rows[0].r.code,'INTROUVABLE');
 await db.query("select set_config('qa.uid',$1,false)",[qa]);
 assert.equal((await db.query('select public.postuler_opportunite($1) as r',[op])).rows[0].r.code,'CANDIDATURE_ENREGISTREE');
 console.log('PASS candidature directe : compte externe refusé, compte recette accepté');
 await db.exec(`create trigger garder_badge before insert on opportunite_candidatures for each row execute function private.garder_badge_candidature();
 create trigger filtrer_notif before insert on opportunite_notifications for each row execute function public.filtrer_notification_opportunite_test();`);
 await db.query("select set_config('qa.admin','1',false)");
 const pub=crypto.randomUUID();
 await db.query("insert into convoyeur_decisions values($1,'oui','convoyage'),($2,'oui','convoyage')",[qa,outsider]);
 await db.query("insert into opportunites(id,mission_id,statut,badges_requis,categorie,nb_professionnels,description_publique,intitule) values($1,$2,'brouillon',array['convoyage'],'convoyage',1,'Test','Test')",[pub,ids[0]]);
 assert.equal((await db.query('select private.publier_opportunite_avant_validation($1) as r',[pub])).rows[0].r.notifications_a_envoyer,1);
 assert.deepEqual((await db.query('select convoyeur_id from opportunite_notifications')).rows.map(r=>r.convoyeur_id),[qa]);
 await assert.rejects(db.query("insert into opportunite_candidatures(opportunite_id,convoyeur_id,etat) values($1,$2,'a_etudier')",[pub,outsider]));
 await db.query("insert into opportunite_notifications values($1,$2,'partenaire','retenu','a_envoyer')",[pub,outsider]);
 assert.equal((await db.query('select count(*)::int as n from opportunite_notifications')).rows[0].n,1);
 console.log('PASS publication et notification : aucune intention hors recette, insertion forcée refusée');
 await db.close();
})().catch(e=>{console.error(e);process.exitCode=1;});
