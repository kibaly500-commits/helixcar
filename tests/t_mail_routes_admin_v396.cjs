const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {PGlite}=require('@electric-sql/pglite');const uid=n=>('00000000-0000-4000-8000-'+String(n).padStart(12,'0'));
(async()=>{const db=new PGlite();let n=0;try{
await db.exec(`create schema private;create schema auth;create role anon;create role authenticated;create role service_role;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create table private.hc_mail_qa_run_v72(id uuid primary key,closed boolean,ends_at timestamptz);
create table private.hc_mail_source_events_v71(id uuid primary key,mission_id uuid,client_id uuid,partenaire_id uuid,devis_id uuid,recipient_role text,template_id text,mode text,state text);
create table private.hc_mail_qa_queue_v77(id uuid primary key,run_id uuid,event_id uuid,claim_token uuid,state text,dispatch_confirmed_at timestamptz,claimed_at timestamptz,identity_fingerprint text);
create table public.missions(id uuid primary key,reference text,reference_courte text,client_id uuid,convoyeur_id uuid,devis_source_id uuid,statut text);
create function private.hc_retard_horaire(m public.missions,phase text) returns timestamp language sql stable as $$select '2027-01-03 14:30'::timestamp$$;
create function private.hc_mail_qa_proof_v77(p_run uuid,p_event uuid) returns text language sql stable as $$select 'preuve-qa'::text$$;
insert into public.missions values('${uid(1)}','TEST-M-QA','HC-2027-9000','${uid(2)}','${uid(3)}','${uid(4)}','acceptee');
insert into private.hc_mail_qa_run_v72 values('${uid(5)}',false,now()+interval '10 minutes');
insert into private.hc_mail_source_events_v71 values('${uid(6)}','${uid(1)}','${uid(2)}','${uid(3)}','${uid(4)}','admin','mission_assigned_admin','recette','a_verifier');
insert into private.hc_mail_qa_queue_v77 values('${uid(7)}','${uid(5)}','${uid(6)}','${uid(8)}','claimed',null,now(),'preuve-qa');`);
await db.exec(fs.readFileSync(path.join(__dirname,'../supabase/migrations/20270102185203_helixcar_routes_mails_admin_fidelite_recette_v396.sql'),'utf8').split('-- Lecture seule de la preuve de mail recette déjà réclamée')[0]);
const call=async(r=uid(5),q=uid(7),c=uid(8))=>(await db.query('select public.hc_mail_qa_mission_route_v385($1,$2,$3) result',[r,q,c])).rows[0].result;
const expect=async(x)=>{assert.deepEqual(await call(),x);n++};
const good={id:uid(1),reference:'HC-2027-9000',role:'admin',template_id:'mission_assigned_admin',date_heure:'03/01/2027 à 14:30'};
await expect(good);for(const t of ['mission_control_admin','mission_delay_admin']){await db.query('update private.hc_mail_source_events_v71 set template_id=$1',[t]);await expect({...good,template_id:t});}await db.query('update private.hc_mail_source_events_v71 set template_id=$1',['mission_assigned_admin']);assert.equal(await call(uid(9)),null);assert.equal(await call(uid(5),uid(9)),null);assert.equal(await call(uid(5),uid(7),uid(9)),null);n+=3;
for(const [bad,restore] of [
["update private.hc_mail_qa_queue_v77 set state='delivered'","update private.hc_mail_qa_queue_v77 set state='claimed'"],
["update private.hc_mail_qa_queue_v77 set identity_fingerprint='wrong'","update private.hc_mail_qa_queue_v77 set identity_fingerprint='preuve-qa'"],
["update private.hc_mail_qa_queue_v77 set dispatch_confirmed_at=now()","update private.hc_mail_qa_queue_v77 set dispatch_confirmed_at=null"],
["update private.hc_mail_qa_queue_v77 set claimed_at=now()-interval '3 minutes'","update private.hc_mail_qa_queue_v77 set claimed_at=now()"],
["update private.hc_mail_qa_run_v72 set closed=true","update private.hc_mail_qa_run_v72 set closed=false"],
["update private.hc_mail_source_events_v71 set recipient_role='partenaire'","update private.hc_mail_source_events_v71 set recipient_role='admin'"],
["update private.hc_mail_source_events_v71 set mode='observation_ordinaire'","update private.hc_mail_source_events_v71 set mode='recette'"],
["update private.hc_mail_source_events_v71 set template_id='mission_reminder_48'","update private.hc_mail_source_events_v71 set template_id='mission_assigned_admin'"],
["update public.missions set reference_courte='TEST'","update public.missions set reference_courte='HC-2027-9000'"],
["update public.missions set convoyeur_id=null",`update public.missions set convoyeur_id='${uid(3)}'`]
]){await db.exec(bad);await expect(null);await db.exec(restore);await expect(good);}
for(const role of ['anon','authenticated','service_role']){const allowed=(await db.query('select has_function_privilege($1,$2,$3) a',[role,'public.hc_mail_qa_mission_route_v385(uuid,uuid,uuid)','EXECUTE'])).rows[0].a;assert.equal(allowed,role==='service_role');n++}
await db.exec(`select set_config('request.jwt.claim.sub','${uid(9)}',false)`);await expect(null);
console.log(': preuve claim exacte, rôle, mission, scope, expiration, aucun accès anon/auth');console.log(n+' PASS / 0 FAIL');
}finally{await db.close()}})().catch(e=>{console.error(e);process.exit(1)});
