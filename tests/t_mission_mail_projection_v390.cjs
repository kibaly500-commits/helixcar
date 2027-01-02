const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {PGlite}=require('@electric-sql/pglite');
const uid=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
(async()=>{let n=0;const db=new PGlite();const eq=(a,b)=>{assert.deepEqual(a,b);n++};try{
await db.exec(`create schema private;create schema auth;create role anon;create role authenticated;create role service_role;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create function public.est_admin() returns boolean language sql stable as $$select auth.uid()='${uid(1)}'::uuid$$;
create function public.convoyeur_de_session() returns uuid language sql stable as $$select case when auth.uid()='${uid(2)}'::uuid then '${uid(3)}'::uuid when auth.uid()='${uid(4)}'::uuid then '${uid(5)}'::uuid when auth.uid()='${uid(6)}'::uuid then '${uid(7)}'::uuid else null end$$;
create function public.partenaire_actif() returns boolean language sql stable as $$select auth.uid() in ('${uid(2)}','${uid(4)}')$$;
create function private.hc_documents_fin_actifs(p_id uuid) returns boolean language sql stable as $$select true$$;
create table public.missions(id uuid primary key,reference text,client_id uuid,convoyeur_id uuid,devis_source_id uuid,preparation_id uuid,statut text,type_mission text,prix_ttc numeric,contact_depart_nom text,date_prise_en_charge timestamp,date_livraison timestamp,restitution boolean,date_restitution_depart timestamp,date_restitution_arrivee timestamp,date_intervention date,date_fin_intervention date,heure_intervention text,heure_debut_intervention time,heure_fin_intervention time);
create table public.preparations_missions(id uuid primary key,client_id uuid,mission_id uuid,devis_id uuid,plan jsonb);
create table public.v_opportunites_admin(id uuid primary key,mission_id uuid,created_at timestamp,nb_retenus int);
create table public.clients(id uuid primary key,prenom text,nom text,numero_client text,type_service text);
create table public.convoyeurs(id uuid primary key,prenom text,nom text,numero_partenaire text,nb_missions int,note numeric,rib_iban text,auth_user_id uuid,statut text,bloque boolean);
create table public.devis(id uuid primary key,client_id uuid,reference text,prix numeric,statut text,paiement_statut text,date_generation timestamp,acceptation_token_hash text);
create table public.evaluations(id uuid primary key,convoyeur_id uuid,note_totale numeric,commentaire text);
create table public.opportunites(id uuid primary key,mission_id uuid);
create table public.opportunite_candidatures(convoyeur_id uuid,opportunite_id uuid,etat text);
insert into clients values('${uid(10)}','Camille','QA','HC-2027-3333','convoyage'),('${uid(11)}','Autre','QA','HC-2027-5555','convoyage');
insert into convoyeurs values('${uid(3)}','Test','Partenaire','PART-001',3,18,'IBAN-SENSIBLE','${uid(2)}','actif',false),('${uid(5)}','Autre','Partenaire','PART-002',0,0,'IBAN-SENSIBLE','${uid(4)}','actif',false);
insert into devis values('${uid(20)}','${uid(10)}','DEV-2027-0001',310,'accepte','paye',now(),'SECRET'),('${uid(21)}','${uid(11)}','DEV-2027-0002',900,'accepte','paye',now(),'SECRET');
insert into missions(id,reference,client_id,convoyeur_id,devis_source_id,preparation_id,statut,type_mission,prix_ttc,contact_depart_nom,date_prise_en_charge,date_livraison) values
('${uid(30)}','HC-2027-9000','${uid(10)}','${uid(3)}','${uid(20)}','${uid(40)}','acceptee','convoyage',310,'CONTACT-PRIVE','2027-01-03 14:30','2027-01-03 17:00'),
('${uid(31)}','HC-2027-9001','${uid(11)}','${uid(5)}','${uid(21)}',null,'acceptee','convoyage',900,'AUTRE','2027-01-03 14:30','2027-01-03 17:00'),
('${uid(32)}','HC-2027-9002','${uid(10)}',null,'${uid(20)}',null,'proposee','convoyage',310,'CONTACT-PRIVE','2027-01-04 14:30','2027-01-04 17:00');
insert into preparations_missions values('${uid(40)}','${uid(10)}','${uid(30)}','${uid(20)}','{"calcul_interne":{"fees":12}}');
insert into v_opportunites_admin values('${uid(50)}','${uid(32)}',now(),1),('${uid(51)}','${uid(30)}',now(),0);
insert into evaluations values('${uid(60)}','${uid(3)}',18,'COMMENTAIRE-PRIVE');
insert into opportunites values('${uid(50)}','${uid(32)}');
insert into opportunite_candidatures values('${uid(3)}','${uid(50)}','retenu');
`);
await db.exec(fs.readFileSync(path.join(__dirname,'../supabase/migrations/20270102183243_helixcar_projection_mission_lien_cible_v390.sql'),'utf8'));
const actor=async(id)=>db.query("select set_config('request.jwt.claim.sub',$1,false)",[id||'']);
const call=async(id,role)=>(await db.query('select public.hc_mission_lien_cible_v390($1,$2) r',[id,role])).rows[0].r;
eq((await call(uid(30),'admin')).code,'ACCES_REFUSE');
await actor(uid(1));let a=await call(uid(30),'admin');eq(a.code,'OK');eq(a.mission.id,uid(30));eq(a.devis.id,uid(20));eq(a.devis.prix,310);eq(a.partenaire.id,uid(3));eq(a.preparation.devis_id,uid(20));eq(a.avis,[{convoyeur_id:uid(3),note_totale:18}]);eq(a.opportunite.id,uid(51));eq(a.mission.documents_fin_actifs,true);eq('rib_iban'in a.partenaire,false);eq('acceptation_token_hash'in a.devis,false);eq((await call(uid(99),'admin')).code,'ABSENT');eq((await call(uid(30),'partenaire')).code,'ACCES_REFUSE');
await actor(uid(2));let p=await call(uid(30),'partenaire');eq(p.code,'OK');eq(p.id,uid(30));eq(p.partenaire_id,uid(3));eq(p.mission.documents_fin_actifs,true);eq('prix_ttc'in p.mission,false);eq(p.mission.contact_depart_nom,'CONTACT-PRIVE');eq('devis'in p,false);eq((await call(uid(31),'partenaire')).code,'ABSENT');eq((await call(uid(30),'admin')).code,'ACCES_REFUSE');p=await call(uid(32),'partenaire');eq(p.code,'OK');eq(p.mission.partenaire_retenu,true);eq(p.mission.convoyeur_id,null);eq('contact_depart_nom'in p.mission,false);eq('prix_ttc'in p.mission,false);
await actor(uid(2));await db.exec(`update convoyeurs set statut='en_attente' where id='${uid(3)}'`);eq((await call(uid(30),'partenaire')).code,'ACCES_REFUSE');await db.exec(`update convoyeurs set statut='actif',bloque=true where id='${uid(3)}'`);eq((await call(uid(30),'partenaire')).code,'ACCES_REFUSE');await db.exec(`update convoyeurs set bloque=false where id='${uid(3)}'`);eq((await call(uid(30),'partenaire')).code,'OK');
await actor(uid(4));eq((await call(uid(32),'partenaire')).code,'ABSENT');eq((await call(uid(31),'partenaire')).code,'OK');await actor(uid(6));eq((await call(uid(30),'partenaire')).code,'ACCES_REFUSE');await actor(uid(8));eq((await call(uid(30),'admin')).code,'ACCES_REFUSE');
await actor(uid(1));await db.exec(`update preparations_missions set devis_id='${uid(21)}' where id='${uid(40)}'`);eq((await call(uid(30),'admin')).code,'DOSSIER_A_REVALIDER');
for(let role of ['anon','authenticated','service_role'])eq((await db.query('select has_function_privilege($1,$2,$3) a',[role,'public.hc_mission_lien_cible_v390(uuid,text)','EXECUTE'])).rows[0].a,role==='authenticated');
console.log(n+' PASS / 0 FAIL');
}finally{await db.close()}})().catch(e=>{console.error(e);process.exit(1)});
