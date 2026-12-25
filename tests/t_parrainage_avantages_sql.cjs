const fs=require('node:fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const db=new PGlite(),id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const migration='supabase/migrations/20261225132912_parrainage_avantages_serveur.sql';
let count=0;const ok=s=>{count++;console.log('PASS - '+s);};
const x=(sql,params=[])=>db.query(sql,params), one=async(s,p=[]) => (await x(s,p)).rows[0];
const uid=async(n)=>x("select set_config('test.uid',$1,false)",[n?id(n):'']);
async function account(n){await x('insert into auth.users values($1,$2,now(),null)',[id(n),'qa'+n+'@example.invalid']);await x('insert into comptes_clients values($1,$2)',[id(n),'CLI-'+n]);}
async function demande(n,acct,code=null){await x('insert into clients(id,auth_user_id,parraine_par) values($1,$2,$3)',[id(n),id(acct),code]);}
async function referral(n,a,b,code){await x('insert into parrainages(id,parrain_email,filleul_email,code_utilise) values($1,$2,$3,$4)',[id(n),'qa'+a+'@example.invalid','qa'+b+'@example.invalid',code]);}
async function verify(n){return (await one('select public.valider_lien_parrainage($1) r',[id(n)])).r;}
async function quote(n,c){await x("insert into devis(id,client_id,reference,prix,statut,paiement_statut) values($1,$2,$3,100,'accepte','en_attente')",[id(n),id(c),'QA-'+n]);}
async function mission(n,c,d){await x("insert into missions(id,client_id,devis_source_id,statut) values($1,$2,$3,'en_cours')",[id(n),id(c),id(d)]);}
async function status(d,s){await x('update devis set paiement_statut=$2 where id=$1',[id(d),s]);}
async function finish(n){await x("update missions set statut='terminee' where id=$1",[id(n)]);}
async function bonus(a){return Number((await one("select coalesce(sum(points),0) pts from fidelite_mouvements where auth_user_id=$1 and motif in ('parrainage_bonus','parrainage_annule')",[id(a)])).pts);}
async function states(ref){return (await x('select a.nature,a.etat,a.remise_pct from parrainage_avantages a join parrainage_liens_verifies l on l.id=a.lien_id where l.parrainage_id=$1 order by nature',[id(ref)])).rows;}
(async()=>{try{
 await db.exec(`create role anon;create role authenticated;create schema auth;create schema private;grant usage on schema public,private,auth to authenticated;
 create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz,deleted_at timestamptz);
 create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('test.uid',true),'')::uuid$$;
 create function public.est_admin() returns boolean language sql stable as $$select coalesce(auth.uid()='${id(1)}'::uuid,false)$$;
 create table comptes_clients(auth_user_id uuid primary key references auth.users,numero text);
 create table clients(id uuid primary key,auth_user_id uuid references auth.users,parraine_par text,type_service text default 'convoyage');
 create table devis(id uuid primary key,client_id uuid references clients,reference text,prix numeric,statut text,paiement_statut text,paiement_confirme_le timestamptz,annule_le timestamptz,version int default 1,version_acceptee int default 1);
 create table missions(id uuid primary key,client_id uuid references clients,devis_source_id uuid references devis,statut text);
 create table parrainages(id uuid primary key,parrain_email text,filleul_email text,code_utilise text,points_credites boolean default false,reduction_appliquee boolean default false);
 `);
 // Rejouer le moteur normal et appliquer le garde exact de la production
 // (la migration 20261027195656 l'avait renforcé par ces deux remplacements).
 let base=fs.readFileSync('migrations/109_fidelite_points.sql','utf8');
 base=base.replace("if d.paiement_statut is distinct from 'paye' then","if d.paiement_statut is distinct from 'paye' or d.statut is distinct from 'accepte' or d.annule_le is not null then").replace('and m.client_id = d.client_id','and m.client_id = d.client_id and (m.devis_source_id = d.id or m.devis_source_id is null)');
 await db.exec(base);await db.exec(fs.readFileSync(migration,'utf8'));
 for(let n=1;n<=12;n++)await account(n);
 await demande(101,2);await demande(102,3,'HC-A');await referral(201,2,3,'HC-A');
 await uid(3);await assert.rejects(verify(201),/réservée/);await uid(1);assert.equal((await verify(201)).code,'VERIFIE');assert.equal((await verify(201)).code,'DEJA_VERIFIE');assert.deepEqual((await states(201)).map(z=>[z.nature,z.etat,z.remise_pct]),[['filleul','disponible',10],['parrain','en_attente',10]]);ok('administrateur seul, deux droits de 10 %, lien idempotent');
 await referral(202,3,3,'HC-A');assert.equal((await verify(202)).code,'AUTO_PARRAINAGE');await referral(203,4,3,'HC-A');assert.equal((await verify(203)).code,'FILLEUL_DEJA_LIE');await demande(103,4,'FAUX');await referral(204,2,4,'INCONNU');assert.equal((await verify(204)).code,'CODE_NON_CONFIRME_PAR_FILLEUL');ok('auto-parrainage, doublon filleul, code non confirmé refusés');
 await quote(301,102);await mission(401,102,301);await mission(402,102,301);await status(301,'paye');assert.equal(await bonus(2),0);await finish(401);assert.equal(await bonus(2),0);await finish(402);assert.equal(await bonus(2),200);assert.equal(await bonus(3),0);assert.equal((await states(201)).find(z=>z.nature==='parrain').etat,'disponible');ok('devis payé + toutes les missions validées : parrain seul +200');
 await x("update missions set statut='terminee' where id=$1",[id(402)]);await status(301,'paye');assert.equal(await bonus(2),200);await demande(104,3);await quote(302,104);await mission(403,104,302);await finish(403);await status(302,'paye');assert.equal(await bonus(2),200);ok('rejeu et nouvelle prestation : aucun deuxième bonus');
 await status(301,'rembourse_partiel');assert.equal(await bonus(2),0);await status(301,'rembourse');assert.equal(await bonus(2),0);assert.equal((await states(201)).find(z=>z.nature==='parrain').etat,'annule');ok('remboursement même partiel : contrepassation fixe -200, sans doublon');
 await demande(105,5,'HC-B');await referral(205,2,5,'HC-B');assert.equal((await verify(205)).code,'VERIFIE');await quote(303,105);await mission(404,105,303);await finish(404);assert.equal(await bonus(2),0);await x("update devis set annule_le=now(),statut='annule' where id=$1",[id(303)]);await status(303,'paye');assert.equal(await bonus(2),0);ok('annulation avant qualification : aucun bonus');
 await demande(106,6,'HC-C');await referral(206,2,6,'HC-C');assert.equal((await verify(206)).code,'VERIFIE');await quote(304,106);await mission(405,106,304);await finish(405);await status(304,'paye');assert.equal(await bonus(2),200);await x("update devis set annule_le=now(),statut='annule' where id=$1",[id(304)]);assert.equal(await bonus(2),0);ok('annulation après qualification : retrait unique');
 await demande(107,7);await demande(108,8,'HC-D');await referral(207,7,8,'HC-D');await uid(1);assert.equal((await verify(207)).code,'VERIFIE');
 await quote(305,108);await x("update devis set statut='genere' where id=$1",[id(305)]);
 const remise=async(d,p)=>(await one('select public.appliquer_remise_parrainage($1,$2) r',[id(d),p])).r;
 await uid(8);await assert.rejects(remise(305,123.45),/réservée/);await uid(1);let rd=await remise(305,123.45);assert.equal(rd.code,'RESERVEE');assert.equal(Number(rd.remise),12.35);assert.equal(Number(rd.prix_ttc),111.1);assert.equal((await remise(305,123.45)).code,'RESERVEE');assert.equal(Number((await one('select prix from devis where id=$1',[id(305)])).prix),111.1);ok('remise exacte au centime, admin uniquement, rejeu sans réduction cumulée');
 await demande(109,8);await quote(306,109);await x("update devis set statut='genere' where id=$1",[id(306)]);assert.equal((await remise(306,100)).code,'AUCUNE_REMISE');ok('réduction réservée sur un devis, pas deux');
 await x("update devis set statut='annule',annule_le=now() where id=$1",[id(305)]);assert.equal((await states(207)).find(z=>z.nature==='filleul').etat,'disponible');assert.equal((await remise(306,100)).code,'RESERVEE');ok('devis annulé avant paiement : remise libérée, aucun bonus');
 await x("update devis set statut='accepte' where id=$1",[id(306)]);await mission(406,109,306);await status(306,'paye');assert.equal((await states(207)).find(z=>z.nature==='filleul').etat,'consomme');assert.equal((await states(207)).find(z=>z.nature==='parrain').etat,'en_attente');await finish(406);assert.equal(await bonus(7),200);assert.equal((await states(207)).find(z=>z.nature==='parrain').etat,'disponible');ok('première prestation : réduction filleul consommée, bonus et remise parrain débloqués après validation');
 await quote(307,107);await x("update devis set statut='genere' where id=$1",[id(307)]);assert.equal((await remise(307,200)).prix_ttc,180);await status(306,'rembourse');assert.equal(await bonus(7),0);assert.equal((await states(207)).find(z=>z.nature==='parrain').etat,'a_controler');assert.equal((await remise(307,200)).code,'REMISE_A_CONTROLER');ok('remboursement après réservation de la remise parrain : contrôle manuel, pas de débit automatique');
 await demande(110,9);await demande(111,10,'HC-E');await x("update clients set type_service='nettoyage' where id=$1",[id(111)]);await referral(208,9,10,'HC-E');assert.equal((await verify(208)).code,'VERIFIE');
 await x('select ajuster_points_admin($1,1900,$2,null,$3)',[id(9),'solde fictif de départ','qa-parrain-1900']);await quote(308,111);await x("update devis set statut='genere' where id=$1",[id(308)]);assert.equal(Number((await remise(308,123.99)).prix_ttc),111.59);await x("update devis set statut='accepte' where id=$1",[id(308)]);await mission(407,111,308);await status(308,'paye');await finish(407);
 const total=async(a)=>Number((await one('select coalesce(sum(points),0) pts from fidelite_mouvements where auth_user_id=$1',[id(a)])).pts);
 assert.equal(await total(10),111);assert.equal(await total(9),2100);assert.equal((await one('select fidelite_prochain_palier(2100) r')).r.palier_courant,2000);await status(308,'rembourse');await status(308,'rembourse');assert.equal(await total(9),1900);assert.equal(await total(10),0);ok('nettoyage : 123,99 € → 111,59 €, 111 points normaux, parrain 1900 → 2100 → 1900 après remboursement');
 await uid(3);await db.exec('set role authenticated');assert.equal((await x('select * from parrainage_liens_verifies')).rows.length,0);assert.ok((await x('select * from parrainage_avantages')).rows.every(z=>z.beneficiaire===id(3)));await assert.rejects(x("update parrainage_avantages set etat='disponible'"),/permission denied/);await db.exec('reset role');ok('droits RLS : privé par compte, aucun changement navigateur');
 console.log('=== '+count+' PASS / 0 FAIL ===');
}finally{await db.close();}})().catch(e=>{console.error(e.message);process.exitCode=1;});
