const assert=require('node:assert/strict'),fs=require('node:fs'),{PGlite}=require('@electric-sql/pglite');
const c='00000000-0000-0000-0000-000000000001',m='00000000-0000-0000-0000-000000000002',o='00000000-0000-0000-0000-000000000003',p='00000000-0000-0000-0000-000000000004';
(async()=>{const db=new PGlite();try{
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;create schema private;
 create function auth.uid() returns uuid language sql as $$select '00000000-0000-0000-0000-000000000005'::uuid$$;
 create function est_admin() returns boolean language sql as $$select current_setting('test.admin',true)='yes'$$;
 create table clients(id uuid primary key);create table devis(client_id uuid);
 create table missions(id uuid primary key,client_id uuid,devis_source_id uuid,preparation_id uuid);
 create table preparations_missions(id uuid primary key,client_id uuid);
 create table opportunites(id uuid primary key,mission_id uuid,statut text);
 create function source_preparation_missions(p_client_id uuid) returns jsonb language plpgsql as $$begin if current_setting('test.valide',true) is distinct from 'yes' then raise exception 'Dossier non validé'; end if;return '{}'::jsonb;end$$;
 create function publier_opportunite(p_id uuid) returns jsonb language plpgsql as $$begin update opportunites set statut='a_pourvoir' where id=p_id;return jsonb_build_object('ok',true);end$$;
 insert into clients values('${c}');insert into devis values('${c}');insert into missions values('${m}','${c}',null,null);insert into opportunites values('${o}','${m}','brouillon');
 select set_config('test.admin','yes',false);`);
 await db.exec(fs.readFileSync('supabase/migrations/20261225161938_verrou_publication_brouillons_anciens.sql','utf8'));
 const publish=async()=>(await db.query('select publier_opportunite($1) as r',[o])).rows[0].r;
 assert.equal((await publish()).code,'PREPARATION_MANUELLE_REQUISE');
 await db.exec(`insert into preparations_missions values('${p}','${c}');update missions set preparation_id='${p}';`);
 await assert.rejects(publish,/Dossier non validé/);
 await db.exec("select set_config('test.valide','yes',false)");
 assert.equal((await publish()).ok,true);
 await db.exec("select set_config('test.valide','no',false)");
 assert.equal((await publish()).ok,true); // historique : l'offre publiée reste accessible.
 await db.exec("select set_config('test.admin','no',false)");
 assert.equal((await publish()).code,'NON_AUTORISE');
 assert.equal((await db.query("select has_function_privilege('authenticated','private.publier_opportunite_avant_validation(uuid)','execute') as f")).rows[0].f,false);
 console.log('OK: publication ancienne bloquée, validation exigée, canonique autorisée, historique et droits préservés.');
 }finally{await db.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
