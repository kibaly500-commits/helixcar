const {PGlite}=require('@electric-sql/pglite');
const fs=require('node:fs');const assert=require('node:assert/strict');
const uid=(n)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
(async()=>{
 const db=new PGlite();let checks=0;
 const eq=(actual,expected)=>{assert.deepEqual(actual,expected);checks++;};
 const denied=async(p)=>{await assert.rejects(p);checks++;};
 await db.exec(`
 create schema private;create schema auth;create role anon;create role authenticated;
 grant usage on schema private,auth to authenticated;
 create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('qa.uid',true),'')::uuid$$;
 create table admins(id uuid primary key,auth_user_id uuid,email text,actif boolean);
 create table clients(id uuid primary key,auth_user_id uuid,email text,prenom text,nom text);
 create table comptes_clients(auth_user_id uuid primary key,numero text);
 create table convoyeurs(id uuid primary key,auth_user_id uuid,email text,statut text,bloque boolean);
 create table devis(id uuid primary key,client_id uuid references clients,version_envoyee int,paiement_statut text);
 create table preparations_missions(id uuid primary key,devis_id uuid references devis);
 create table paiement_evenements(devis_id uuid,fournisseur text,detail jsonb);
 create table missions(id uuid primary key,client_id uuid,convoyeur_id uuid,preparation_id uuid,devis_source_id uuid,reference text,statut text);
 create table opportunites(id uuid primary key,mission_id uuid references missions,statut text);
 create table opportunite_candidatures(id uuid primary key,opportunite_id uuid references opportunites,convoyeur_id uuid,etat text);
 create function public.est_admin() returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from public.admins where auth_user_id=auth.uid() and actif)$$;
 `);
 const isolation=fs.readFileSync('supabase/migrations/20261225174131_isoler_opportunites_recette.sql','utf8').split('-- Préserver les contrôles')[0];
 await db.exec(isolation);
 await db.query("insert into admins values ($1,$1,'helixcarpro@gmail.com',true),($2,$2,'another-admin@example.invalid',true)",[uid(1),uid(2)]);
 await db.query("insert into clients values ($1,$1,'kibaly500+hcqa25@gmail.com','TEST-QA','Recette'),($2,$2,'client@example.invalid','Client','Test')",[uid(3),uid(4)]);
 await db.query("insert into convoyeurs values($1,$1,'kibaly500@gmail.com','actif',false),($2,$2,'partner@example.invalid','actif',false),($3,$3,'partner2@example.invalid','actif',false)",[uid(5),uid(6),uid(7)]);
 await db.query("insert into devis values($1,$2,null,'en_attente'),($3,$4,null,'en_attente')",[uid(10),uid(3),uid(11),uid(4)]);
 await db.query("insert into preparations_missions values($1,$2),($3,$4)",[uid(20),uid(10),uid(21),uid(11)]);
 await db.query("insert into paiement_evenements values($1,'test','{\"simulation\":true}')",[uid(10)]);
 await db.query("insert into missions values($1,$2,null,$3,null,'TEST-M-ancien','en_attente'),($4,$5,null,$6,null,'M-normal','en_attente')",[uid(30),uid(3),uid(20),uid(31),uid(4),uid(21)]);
 await db.query("insert into opportunites values($1,$2,'a_pourvoir'),($3,$4,'a_pourvoir')",[uid(40),uid(30),uid(41),uid(31)]);
 await db.query("insert into comptes_clients values($1,'CLI-TEST1'),($2,'CLI-TEST2')",[uid(3),uid(4)]);
 await db.exec(fs.readFileSync('supabase/migrations/20261225201000_notifications_privees.sql','utf8'));
 const total=async()=>+(await db.query('select count(*) n from notifications_espaces')).rows[0].n;
 const as=async(user,role='authenticated')=>{await db.exec('reset role');await db.query("select set_config('qa.uid',$1,false)",[user||'']);await db.exec('set role '+role);};
 const root=()=>db.exec('reset role');
 const mine=async(user)=>{await as(user);const rows=(await db.query('select evenement,espace,lu_le,id from notifications_espaces order by evenement')).rows;await root();return rows;};
 const events=async(user)=>(await mine(user)).map(x=>x.evenement);
 eq(await total(),0); // Pas de reprise historique.
 await db.query('update devis set version_envoyee=1 where id=$1',[uid(10)]);
 await db.query('update devis set version_envoyee=1 where id=$1',[uid(11)]);
 eq(await events(uid(3)),['devis_envoye']);eq(await events(uid(4)),[]);
 await db.query("update devis set paiement_statut='paye' where id=$1",[uid(10)]);
 await db.query("insert into opportunite_candidatures values($1,$2,$3,'a_etudier')",[uid(50),uid(40),uid(5)]);
 await db.query("update opportunite_candidatures set etat='retenu' where id=$1",[uid(50)]);
 await db.query("update opportunites set statut='pourvue' where id=$1",[uid(40)]);
 await db.query("update missions set convoyeur_id=$1,statut='acceptee' where id=$2",[uid(5),uid(30)]);
 eq(await events(uid(5)),['mission_attribuee']); // candidature + attribution directe = 1.
 eq(await events(uid(3)),['devis_envoye','mission_planifiee']);
 eq(await events(uid(1)),['candidature_recue','paiement_confirme']);eq(await events(uid(2)),[]);
 eq(await events(uid(6)),[]); // ni autre partenaire ni compte test absent.
 // Ecritures répétées et faux candidat externe même si forcé au niveau de la fixture.
 await db.query("update missions set statut='acceptee' where id=$1",[uid(30)]);
 await db.query("update opportunite_candidatures set etat='retenu' where id=$1",[uid(50)]);
 await db.query("insert into opportunite_candidatures values($1,$2,$3,'retenu')",[uid(51),uid(40),uid(6)]);
 eq(await events(uid(5)),['mission_attribuee']);eq(await events(uid(6)),[]);
 // Lecture, colonne seule, aucune écriture du contenu, aucun accès croisé.
 const n=(await mine(uid(5)))[0];const cn=(await mine(uid(3)))[0];
 await as(uid(5));
 eq((await db.query('update notifications_espaces set lu_le=now() where id=$1 returning id',[cn.id])).rows,[]);
 await denied(db.query("update notifications_espaces set evenement='mission_terminee' where id=$1",[n.id]));
 await denied(db.query("insert into notifications_espaces(destinataire,espace,evenement,mission_id,cle) values($1,'convoyeur','mission_attribuee',$2,'faux')",[uid(5),uid(30)]));
 await denied(db.query('delete from notifications_espaces where id=$1',[n.id]));
 eq((await db.query('update notifications_espaces set lu_le=now() where id=$1 returning id',[n.id])).rows.length,1);
 eq((await db.query('update notifications_espaces set lu_le=now() where id=$1 returning id',[n.id])).rows.length,0);
 await root();eq(!!(await mine(uid(5)))[0].lu_le,true);
 await as(null,'anon');await denied(db.query('select * from notifications_espaces'));await root();
 await db.query("update missions set statut='en_cours' where id=$1",[uid(30)]);
 await db.query("update missions set statut='fini' where id=$1",[uid(30)]);
 await db.query("update missions set statut='terminee' where id=$1",[uid(30)]);
 eq(await events(uid(3)),['devis_envoye','mission_demarrage','mission_planifiee','mission_terminee']);
 eq(await events(uid(1)),['candidature_recue','mission_a_valider','paiement_confirme']);
 eq(await events(uid(5)),['mission_attribuee','mission_terminee']);
 // Une révocation retire immédiatement l'accès à la boîte partenaire.
 await db.query("update convoyeurs set bloque=true where id=$1",[uid(5)]);eq(await events(uid(5)),[]);
 await db.query("update convoyeurs set bloque=false where id=$1",[uid(5)]);eq((await events(uid(5))).length,2);
 // Le mode préversion ne crée aucun événement de production.
 await db.query("update missions set convoyeur_id=$1,statut='acceptee' where id=$2",[uid(6),uid(31)]);eq(await events(uid(6)),[]);
 // Activation générale simulée seulement dans cette base locale.
 await db.query('update private.hc_notifications_configuration set recette_seule=false');
 await db.query("insert into missions values($1,$2,$3,$4,null,'M-normal-2','acceptee')",[uid(32),uid(4),uid(6),uid(21)]);
 eq(await events(uid(6)),['mission_attribuee']);eq(await events(uid(4)),['mission_planifiee']);
 await db.query("update missions set convoyeur_id=$1 where id=$2",[uid(7),uid(32)]);
 eq(await events(uid(6)),[]);eq(await events(uid(7)),['mission_attribuee']);eq(await events(uid(4)),['mission_planifiee']);
 await db.query("update admins set actif=false where id=$1",[uid(1)]);eq(await events(uid(1)),[]);
 // L'accueil est créé une seule fois avec le premier véritable espace.
 await db.query("insert into clients values($1,$2,'welcome@example.invalid','Nouveau','Client')",[uid(80),uid(81)]);
 await db.query("insert into comptes_clients values($1,'CLI-NOUV1')",[uid(81)]);
 eq(await events(uid(81)),['bienvenue']);
 await db.query("insert into clients values($1,$2,'welcome@example.invalid','Nouveau','Client')",[uid(82),uid(81)]);
 eq(await events(uid(81)),['bienvenue']); // autre demande, pas une deuxième bienvenue.
 const w=(await mine(uid(81)))[0];await as(uid(81));
 eq((await db.query('update notifications_espaces set lu_le=now() where id=$1 returning id',[w.id])).rows.length,1);await root();
 await db.query("insert into convoyeurs values($1,$2,'newpartner@example.invalid','en_attente',false)",[uid(83),uid(84)]);
 eq(await events(uid(84)),[]);
 await db.query("update convoyeurs set statut='actif' where id=$1",[uid(83)]);
 eq(await events(uid(84)),['bienvenue']);
 await db.query("update convoyeurs set statut='actif' where id=$1",[uid(83)]);
 eq(await events(uid(84)),['bienvenue']);
 await db.query("update convoyeurs set bloque=true where id=$1",[uid(83)]);eq(await events(uid(84)),[]);
 await db.query('update private.hc_notifications_configuration set recette_seule=true');
 await db.query("insert into clients values($1,$2,'real-new@example.invalid','Client','Réel')",[uid(85),uid(86)]);
 await db.query("insert into comptes_clients values($1,'CLI-NOUV2')",[uid(86)]);eq(await events(uid(86)),[]);
 await db.query("insert into convoyeurs values($1,$2,'real-partner@example.invalid','actif',false)",[uid(87),uid(88)]);eq(await events(uid(88)),[]);
 console.log('PASS '+checks+' assertions PostgreSQL : 3 espaces, transitions, dédoublonnage, lecture persistante, isolation recette, droits et réattribution.');
 await db.close();
})().catch(e=>{console.error(e);process.exit(1)});
