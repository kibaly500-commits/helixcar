const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {PGlite}=require('@electric-sql/pglite');const uid=n=>('00000000-0000-4000-8000-'+String(n).padStart(12,'0'));
(async()=>{const db=new PGlite();let n=0;try{
await db.exec(`create schema private;create schema auth;create role anon;create role authenticated;create role service_role;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create table private.hc_mail_qa_run_v72(id uuid primary key,closed boolean,ends_at timestamptz);
create table private.hc_mail_source_events_v71(id uuid primary key,source_id uuid,source_table text,source_version integer,client_id uuid,devis_id uuid,recipient_role text,template_id text,mode text,state text);
create table private.hc_mail_qa_queue_v77(id uuid primary key,run_id uuid,event_id uuid,claim_token uuid,state text,dispatch_confirmed_at timestamptz,claimed_at timestamptz,identity_fingerprint text);
create table public.clients(id uuid primary key,numero_client text);
create table public.devis(id uuid primary key,client_id uuid,version integer);
create table public.demande_informations_manquantes(id uuid primary key,client_id uuid,statut text,transmise_le timestamptz);
create function private.hc_info_client_mail_eligible_v106(a uuid,b uuid,c integer) returns boolean language sql stable as $$select c=4$$;
create function private.hc_mail_qa_proof_v77(p_run uuid,p_event uuid) returns text language sql stable as $$select 'preuve-qa'::text$$;
insert into public.clients values('${uid(2)}','HC-2027-9000');
insert into public.devis values('${uid(4)}','${uid(2)}',4);
insert into public.demande_informations_manquantes values('${uid(1)}','${uid(2)}','transmise',now());
insert into private.hc_mail_qa_run_v72 values('${uid(5)}',false,now()+interval '10 minutes');
insert into private.hc_mail_source_events_v71 values('${uid(6)}','${uid(1)}','demande_informations_manquantes',null,'${uid(2)}',null,'admin','info_received_admin','recette','a_verifier');
insert into private.hc_mail_qa_queue_v77 values('${uid(7)}','${uid(5)}','${uid(6)}','${uid(8)}','claimed',null,now(),'preuve-qa');`);
await db.exec(fs.readFileSync(path.join(__dirname,'../supabase/migrations/20270102191338_helixcar_mail_info_client_route_recette_v399.sql'),'utf8'));
const call=async(r=uid(5),q=uid(7),c=uid(8))=>(await db.query('select public.hc_mail_qa_info_route_v398($1,$2,$3) result',[r,q,c])).rows[0].result;
const expect=async(x)=>{assert.deepEqual(await call(),x);n++};
const good={reference:'HC-2027-9000',role:'client',template_id:'info_client'};
await expect(null); // admin received model never uses this restricted route
await db.exec("update public.demande_informations_manquantes set statut='a_corriger'");
await db.exec("update private.hc_mail_source_events_v71 set recipient_role='client',template_id='info_correction_client'");await expect(null);
await db.exec(`update private.hc_mail_source_events_v71 set template_id='info_client',source_table='devis',source_id='${uid(4)}',devis_id='${uid(4)}',source_version=4`);await expect(good);
await db.exec("update public.devis set version=5");await expect(null);await db.exec("update public.devis set version=4");
await expect(good);
assert.equal(await call(uid(9)),null);assert.equal(await call(uid(5),uid(9)),null);assert.equal(await call(uid(5),uid(7),uid(9)),null);n+=3;
for(const [bad,restore] of [
["update private.hc_mail_qa_queue_v77 set state='delivered'","update private.hc_mail_qa_queue_v77 set state='claimed'"],
["update private.hc_mail_qa_queue_v77 set identity_fingerprint='wrong'","update private.hc_mail_qa_queue_v77 set identity_fingerprint='preuve-qa'"],
["update private.hc_mail_qa_queue_v77 set dispatch_confirmed_at=now()","update private.hc_mail_qa_queue_v77 set dispatch_confirmed_at=null"],
["update private.hc_mail_qa_queue_v77 set claimed_at=now()-interval '3 minutes'","update private.hc_mail_qa_queue_v77 set claimed_at=now()"],
["update private.hc_mail_qa_run_v72 set closed=true","update private.hc_mail_qa_run_v72 set closed=false"],
["update private.hc_mail_source_events_v71 set recipient_role='partenaire'","update private.hc_mail_source_events_v71 set recipient_role='client'"],
["update private.hc_mail_source_events_v71 set mode='observation_ordinaire'","update private.hc_mail_source_events_v71 set mode='recette'"],
["update private.hc_mail_source_events_v71 set template_id='quote'","update private.hc_mail_source_events_v71 set template_id='info_client'"],
["update public.clients set numero_client='TEST'","update public.clients set numero_client='HC-2027-9000'"],
["update public.devis set version=5",`update public.devis set version=4`]
]){await db.exec(bad);await expect(null);await db.exec(restore);await expect(good);}
for(const role of ['anon','authenticated','service_role']){const allowed=(await db.query('select has_function_privilege($1,$2,$3) a',[role,'public.hc_mail_qa_info_route_v398(uuid,uuid,uuid)','EXECUTE'])).rows[0].a;assert.equal(allowed,role==='service_role');n++}
await db.exec(`select set_config('request.jwt.claim.sub','${uid(9)}',false)`);await expect(null);
console.log(': preuve claim exacte, rôle, dossier, état, scope, expiration, aucun accès anon/auth');console.log(n+' PASS / 0 FAIL');
}finally{await db.close()}})().catch(e=>{console.error(e);process.exit(1)});
