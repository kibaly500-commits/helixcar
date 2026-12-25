// Base éphémère locale, aucune clé, aucun appel réseau ni compte réel.
const fs=require('node:fs'),assert=require('node:assert/strict'),{randomUUID}=require('node:crypto'),{PGlite}=require('@electric-sql/pglite');
const read=f=>fs.readFileSync(f,'utf8');
const uuid=()=>randomUUID();
const actor={admin:uuid(),conv:uuid(),client:uuid(),autre:uuid()}, pid=uuid(),pid2=uuid(),cid=uuid(),mid=uuid(),othermid=uuid(),nextmid=uuid();
const ids={actor,pid,pid2,cid,mid,othermid,nextmid};
const db=new PGlite();
const sql=(q,p=[])=>db.query(q,p);
const rows=async(q,p=[])=> (await sql(q,p)).rows;
const one=async(q,p=[])=> (await rows(q,p))[0];
let chain=Promise.resolve();
function as(role,fn){
 const task=chain.then(async()=>{
  await db.exec('begin; set local role authenticated;');
  try{await sql("select set_config('test.uid',$1,true)",[actor[role]]);const r=await fn();await db.exec('commit');return r;}
  catch(e){await db.exec('rollback');throw e;}
 });chain=task.catch(()=>{});return task;
}
function rejected(role,q,p,reason){return assert.rejects(as(role,()=>sql(q,p)),reason);}
const pass=message=>console.log('PASS '+message);
async function setup(){
 await db.exec(`
 create schema auth;create schema private;create schema storage;create role anon;create role authenticated;
 grant usage on schema auth,public,private,storage to authenticated;
 create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('test.uid',true),'')::uuid$$;
 create table admins(auth_user_id uuid,actif bool);
 create table convoyeurs(id uuid primary key,auth_user_id uuid,bloque bool default false,statut text default 'actif',created_at timestamptz default now(),prenom text,nom text,rib_iban text);
 create table clients(id uuid primary key,auth_user_id uuid,created_at timestamptz default now(),nom text,prenom text);
 create table missions(id uuid primary key,convoyeur_id uuid references convoyeurs,client_id uuid references clients,devis_source_id uuid,vehicule_source_id uuid,type_mission text,statut text,restitution bool default false,date_prise_en_charge timestamp,date_livraison timestamp,prestation_validee_le timestamptz,prestation_validee_par uuid,validee_paiement bool default false,remuneration_prevue numeric,prix_ttc numeric,lettre_voiture_signee_url text,lettre_voiture_signee_date timestamptz,date_validation_paiement timestamptz,reference_courte text,reference text,ville_depart text,ville_arrivee text,updated_at timestamptz);
 create table mission_photos(mission_id uuid,etape text);
 create table etats_des_lieux(id uuid primary key default gen_random_uuid(),mission_id uuid,phase text,submission_id uuid unique,vehicule_source_id uuid,km integer,carburant text,etat_general text,observations text,dommages text,signature_url text,photos jsonb,created_at timestamptz default now());
 create table storage.objects(bucket_id text,name text);
 create table storage.buckets(id text primary key,name text,public bool,file_size_limit bigint,allowed_mime_types text[]);
 create function storage.foldername(text) returns text[] language sql immutable as $$select (string_to_array($1,'/'))[1:cardinality(string_to_array($1,'/'))-1]$$;
 create table factures_convoyeur(id uuid primary key default gen_random_uuid(),reference text unique,convoyeur_id uuid references convoyeurs,mission_ids jsonb,montant_total numeric,statut text default 'en_attente',date_generation timestamptz,date_validation timestamptz,date_paiement_prevue timestamptz,date_paiement timestamptz);
 -- Seulement le transport de notifications est simulé : aucun email ou réseau.
 create function private.hc_signaler_modification() returns trigger language plpgsql as $$begin return new;end$$;
 `);
 await db.exec(read('migrations/00_helpers.sql'));
 const helper=read('migrations/05_blocage_partenaire.sql').match(/create or replace function public\.partenaire_actif\(\)[\s\S]*?grant execute on function public\.partenaire_actif\(\) to authenticated;/)[0];
 await db.exec(helper);
 await db.exec(read('migrations/108_opportunites_missions.sql').match(/create or replace function public\.convoyeur_de_session\(\)[\s\S]*?\$\$;/)[0]);
 await db.exec(`
 grant select on clients,convoyeurs,missions,etats_des_lieux to authenticated;
 grant insert,select on storage.objects to authenticated;
 alter table storage.objects enable row level security;
 alter table missions enable row level security;
 create policy qa_missions_lecture on missions for select to authenticated using(public.est_admin() or public.est_proprietaire_convoyeur(convoyeur_id));
 alter table etats_des_lieux enable row level security;
 create policy qa_edl_lecture on etats_des_lieux for select to authenticated using(exists(select 1 from missions m where m.id=mission_id));
 `);
 await db.exec('do $$ begin\n'+read('migrations/115_durcissement_analyseur_supabase.sql').match(/  if to_regclass\('public.factures_convoyeur'\)[\s\S]*?  end if;/)[0]+'\nend $$;');
 let m=read('supabase/migrations/20261101214321_edl_toutes_missions_atomique.sql');await db.exec(m.slice(m.indexOf('create or replace function private.enregistrer_edl_mission')));
 await db.exec(read('migrations/97_missions_verrou_serveur.sql'));
 await db.exec(read('supabase/migrations/20261225170446_edl_creneau_depart_arrivee_atomique.sql'));
 await db.exec(read('supabase/migrations/20261225184300_edl_couleur_vehicule.sql'));
 await db.exec('create trigger garder_edl before insert or update on etats_des_lieux for each row execute function garder_edl_test();create trigger garder_etapes before update on missions for each row execute function garder_etapes_mission_test()');
 await db.exec(read('supabase/migrations/20261118152112_controle_final_documents_facturation.sql'));
 await db.exec(read('supabase/migrations/20261118153923_renforcer_controle_lettre.sql'));
 await sql('insert into admins values($1,true)',[actor.admin]);
 await sql("insert into convoyeurs(id,auth_user_id,prenom,nom) values($1,$2,'QA','Convoyeur'),($3,$4,'QA','Autre')",[pid,actor.conv,pid2,actor.autre]);
 await sql("insert into clients(id,auth_user_id,prenom,nom) values($1,$2,'QA','Client')",[cid,actor.client]);
 await sql("insert into missions(id,convoyeur_id,client_id,type_mission,statut,date_prise_en_charge,date_livraison,remuneration_prevue,prix_ttc,reference_courte,ville_depart,ville_arrivee) values($1,$2,$3,'convoyage','acceptee',(now() at time zone 'Europe/Paris')-interval '2 hours',(now() at time zone 'Europe/Paris')+interval '1 day',40,120,'HC-QA-0001','Paris','Noisy-le-Grand')",[mid,pid,cid]);
 await sql("insert into missions(id,convoyeur_id,client_id,type_mission,statut,remuneration_prevue,prix_ttc,validee_paiement,reference_courte,ville_depart,ville_arrivee) values($1,$2,$3,'professionnel','terminee',80,240,true,'HC-QA-AUTRE','Lyon','Lyon')",[othermid,pid2,cid]);
 // Les deux autres fixtures servent à tester les refus et ne sont pas facturées par le parcours principal.
 await sql("insert into missions(id,convoyeur_id,client_id,type_mission,statut,remuneration_prevue,prix_ttc,reference_courte,ville_depart,ville_arrivee) values($1,$2,$3,'professionnel','fini',50,170,'HC-QA-0002','Paris','Paris')",[nextmid,pid,cid]);
 pass('environnement PGlite sans connexion Supabase, migrations et politiques facture actives');
}
const slots=['vin','avant','arriere','gauche','droit','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre'];
async function edl(phase,km,colour){
 const sid=uuid(),photos={};for(const slot of [...slots,'signature']){const path=mid+'/'+phase+'/'+sid+'/'+slot+'.png';await sql('insert into storage.objects values($1,$2)',['edl-test',path]);photos[slot]='edl-test/'+path;}const signature=photos.signature;delete photos.signature;
 const p={km,carburant:'Essence',couleur:colour,etat_general:'bon',signature_url:signature,photos};
 return as('conv',async()=> (await one('select public.enregistrer_edl_test($1,$2,$3,$4) r',[mid,phase,sid,p])).r);
}
const insertInvoice="insert into factures_convoyeur(convoyeur_id,mission_ids,montant_total) values($1,$2::jsonb,$3) returning *";
async function seedJourney(){
 await rejected('conv',insertInvoice,[pid,JSON.stringify([mid]),40],/non validée/);
 assert.equal((await edl('depart',48250,'Gris métallisé')).statut,'en_cours');
 const dep=await as('conv',()=>one("select * from etats_des_lieux where mission_id=$1 and phase='depart'",[mid]));
 const infos=require('../assets/documents-mission.js').infosVehicule({},'arrivee',dep);
 assert.deepEqual(infos,{carburant:'Essence',couleur:'Gris métallisé'});
 assert.equal((await edl('arrivee',48272,infos.couleur)).statut,'edl_termine');
 assert.deepEqual((await as('admin',()=>rows('select phase,carburant,couleur from etats_des_lieux where mission_id=$1 order by created_at',[mid]))).map(x=>[x.phase,x.carburant,x.couleur]),[['depart','Essence','Gris métallisé'],['arrivee','Essence','Gris métallisé']]);
 assert.equal((await one("select count(*)::int n from etats_des_lieux where mission_id=$1 and (select count(*) from jsonb_object_keys(photos))=19",[mid])).n,2);
 pass('EDL départ/arrivée : Essence, couleur persistée et réutilisée, 38 photos et 2 signatures de recette');
 await rejected('admin',"select public.controler_fin_mission($1,'validee')",[mid],/Lettre de voiture/);
 const letter=cid+'/'+actor.conv+'/'+uuid()+'.pdf';
 await as('conv',()=>sql("insert into storage.objects values('pieces-missions',$1)",[letter]));
 await as('conv',()=>sql("insert into pieces_mission(client_id,mission_id,nom,chemin,auteur_role,categorie) values($1,$2,'SPECIMEN TEST.pdf',$3,'Partenaire','lettre_signee')",[cid,mid,letter]));
 assert.equal((await one('select statut from missions where id=$1',[mid])).statut,'fini');
 await rejected('conv',"select public.controler_fin_mission($1,'validee')",[mid],/Administration/);
 await as('admin',()=>sql("select public.controler_fin_mission($1,'validee','Document TEST vérifié')",[mid]));
 assert.equal((await one('select statut from missions where id=$1',[mid])).statut,'terminee');
 assert.equal((await one('select etat from pieces_mission where mission_id=$1',[mid])).etat,'valide');
 pass('lettre signée fictive privée : absence bloque, admin valide, mission terminée');
 await rejected('conv',insertInvoice,[pid,JSON.stringify([othermid]),80],/non attribuée/);
 await rejected('conv',insertInvoice,[pid,JSON.stringify([mid,mid]),80],/deux fois/);
}
async function dbApi(role,path,opts={}){
 const u=new URL(path,'http://isolated.test/'),table=u.pathname.slice(1);
 if(!['missions','factures_convoyeur','convoyeurs','etats_des_lieux'].includes(table))throw Error('Table hors scénario: '+table);
 const method=opts.method||'GET',body=typeof opts.body==='string'?JSON.parse(opts.body):opts.body;
 return as(role,async()=>{
  if(method==='POST'){
   assert.equal(table,'factures_convoyeur');
   return rows(insertInvoice,[body.convoyeur_id,JSON.stringify(body.mission_ids),body.montant_total]);
  }
  if(method==='PATCH'){
   assert.equal(table,'factures_convoyeur');const id=u.searchParams.get('id').slice(3);
   const fields=Object.keys(body);assert(fields.every(x=>['statut','date_validation','date_paiement_prevue','date_paiement','correction_commentaire'].includes(x)));
   return rows('update factures_convoyeur set '+fields.map((x,i)=>x+'=$'+(i+1)).join(',')+' where id=$'+(fields.length+1)+' returning *',[...Object.values(body),id]);
  }
  const filters=[],params=[];
  for(const [k,v] of u.searchParams){
   if(['order','select','limit'].includes(k))continue;
   assert(['id','convoyeur_id','statut','mission_id'].includes(k));
   if(v.startsWith('eq.')){params.push(v.slice(3));filters.push(k+'=$'+params.length);}
   else if(v.startsWith('in.(')){const a=v.slice(4,-1).split(',');filters.push(k+' in ('+a.map(x=>{params.push(x);return '$'+params.length;}).join(',')+')');}
   else throw Error('Filtre imprévu '+v);
  }
  let order=u.searchParams.get('order')||'';
  if(order){const [key,dir]=order.split('.');assert(['date_generation','date_livraison'].includes(key)&&dir==='desc');order=' order by '+key+' desc';}
  return rows('select * from '+table+(filters.length?' where '+filters.join(' and '):'')+order,params);
 });
}
async function testGuards(fid){
 assert.equal((await as('autre',()=>rows('select * from factures_convoyeur'))).length,0);
 assert.equal((await as('client',()=>rows('select * from factures_convoyeur'))).length,0);
 assert.equal((await as('conv',()=>rows('select * from factures_convoyeur'))).length,1);
 await rejected('conv',insertInvoice,[pid,JSON.stringify([mid]),0.01],/déjà facturée/);
 await rejected('admin',"update factures_convoyeur set statut='payee' where id=$1",[fid],/non autorisée/);
 const denied=await as('conv',()=>rows("update factures_convoyeur set statut='validee' where id=$1 returning *",[fid]));assert.equal(denied.length,0);
 await as('admin',()=>sql("select public.controler_fin_mission($1,'validee')",[nextmid]));
 await rejected('conv',insertInvoice,[pid,JSON.stringify([nextmid]),50],/cinq jours ouvrés/);
 pass('client et autre partenaire isolés ; double facture, auto-validation, paiement direct et délai de 5 jours refusés');
}
module.exports={setup,seedJourney,dbApi,testGuards,db,as,rows,one,rejected,ids,pass};
