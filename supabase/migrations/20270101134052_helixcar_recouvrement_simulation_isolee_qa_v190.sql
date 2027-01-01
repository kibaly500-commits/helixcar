-- V190: simulation only; no links to real invoices, debts, bank accounts or payment providers.
create table private.hc_solde_qa_v190(
 dossier_id uuid primary key references private.hc_penalite_dossier_qa_v188(id), nominal_centimes bigint not null check(nominal_centimes>0),
 clause_specimen text not null check(clause_specimen='HELIXCAR-SPECIMEN-QA-V190'), recours_simule boolean not null check(recours_simule),
 autorise_par uuid not null, autorise_le timestamptz not null default clock_timestamp(),
 financier_reel boolean not null default false check(not financier_reel)
);
create table private.hc_releve_qa_v190(
 id uuid primary key default gen_random_uuid(), operation_id uuid unique not null, dossier_id uuid not null references private.hc_solde_qa_v190(dossier_id),
 facture_specimen text not null check(facture_specimen in('RECETTE-F1','RECETTE-F2')),
 brut_centimes bigint not null check(brut_centimes>0), imputation_centimes bigint not null check(imputation_centimes>0 and imputation_centimes<=brut_centimes),
 net_centimes bigint generated always as (brut_centimes-imputation_centimes) stored,
 etat text not null check(etat in('prepare','confirme','annule')), prepare_par uuid not null, prepare_le timestamptz not null default clock_timestamp(),
 decide_par uuid, decide_le timestamptz, financier_reel boolean not null default false check(not financier_reel),
 check((facture_specimen='RECETTE-F1' and brut_centimes=3000) or (facture_specimen='RECETTE-F2' and brut_centimes=8000))
);
create unique index hc_releve_qa_v190_un_actif on private.hc_releve_qa_v190(dossier_id,facture_specimen) where etat in('prepare','confirme');
create table private.hc_plan_qa_v190(
 id uuid primary key default gen_random_uuid(), operation_id uuid unique not null, dossier_id uuid not null references private.hc_solde_qa_v190(dossier_id),
 lignes jsonb not null, total_centimes bigint not null check(total_centimes>0), etat text not null check(etat in('propose','accepte','revision_requise')),
 propose_par uuid not null, propose_le timestamptz not null default clock_timestamp(), accepte_par uuid, accepte_le timestamptz,
 financier_reel boolean not null default false check(not financier_reel)
);
create unique index hc_plan_qa_v190_un_actif on private.hc_plan_qa_v190(dossier_id) where etat in('propose','accepte');
alter table private.hc_solde_qa_v190 enable row level security;
alter table private.hc_releve_qa_v190 enable row level security;
alter table private.hc_plan_qa_v190 enable row level security;
revoke all on private.hc_solde_qa_v190,private.hc_releve_qa_v190,private.hc_plan_qa_v190 from public,anon,authenticated;

create function private.hc_recouvrement_role_qa_v190(did uuid) returns text language sql stable security definer set search_path='' as $$
 select (private.hc_penalite_current_qa_v188(d.mission_id)->>'role') from private.hc_penalite_dossier_qa_v188 d where d.id=did and d.initiateur='partenaire' and not d.financier_reel and not d.autorisation_envoi;
$$;
create function private.hc_recouvrement_solde_qa_v190(did uuid) returns bigint language sql stable security definer set search_path='' as $$
 select s.nominal_centimes-coalesce((select sum(r.imputation_centimes) from private.hc_releve_qa_v190 r where r.dossier_id=s.dossier_id and r.etat='confirme'),0) from private.hc_solde_qa_v190 s where s.dossier_id=did;
$$;
create function private.hc_recouvrement_dispo_qa_v190(did uuid) returns bigint language sql stable security definer set search_path='' as $$
 select private.hc_recouvrement_solde_qa_v190(did)-coalesce((select sum(r.imputation_centimes) from private.hc_releve_qa_v190 r where r.dossier_id=did and r.etat='prepare'),0);
$$;
create function private.hc_recouvrement_autorise_qa_v190(did uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from private.hc_solde_qa_v190 s join private.hc_penalite_dossier_qa_v188 d on d.id=s.dossier_id where d.id=did and d.etat='penalite_decidee_fictive' and d.conteste_le is null and d.decide_par is not null and d.decide_le is not null and d.taux=100 and exists(select 1 from private.hc_penalite_preuve_qa_v188 p join storage.objects o on o.bucket_id='penalites-recette-v188' and o.name=p.chemin join storage.buckets b on b.id=o.bucket_id and not b.public where p.id=d.preuve_id and p.mission_id=d.mission_id and p.verifie_le is not null and o.metadata->>'size'=p.taille::text) and d.montant_centimes=s.nominal_centimes and not d.financier_reel and not s.financier_reel and private.hc_recouvrement_role_qa_v190(did) in('admin','partenaire'));
$$;
revoke all on function private.hc_recouvrement_role_qa_v190(uuid),private.hc_recouvrement_solde_qa_v190(uuid),private.hc_recouvrement_dispo_qa_v190(uuid),private.hc_recouvrement_autorise_qa_v190(uuid) from public,anon,authenticated,service_role;

create function public.hc_recouvrement_autoriser_qa_v190(did uuid,confirmation_specimen boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare d private.hc_penalite_dossier_qa_v188%rowtype;
begin
 if private.hc_recouvrement_role_qa_v190(did) is distinct from 'admin' or confirmation_specimen is distinct from true then raise exception 'QA_INELIGIBLE';end if;
 select * into d from private.hc_penalite_dossier_qa_v188 where id=did for update;
 if d.etat<>'penalite_decidee_fictive' or d.conteste_le is not null or d.decide_par is null or d.decide_le is null or d.taux<>100 or not exists(select 1 from private.hc_penalite_preuve_qa_v188 p join storage.objects o on o.bucket_id='penalites-recette-v188' and o.name=p.chemin join storage.buckets b on b.id=o.bucket_id and not b.public where p.id=d.preuve_id and p.mission_id=d.mission_id and p.verifie_le is not null and o.metadata->>'size'=p.taille::text) then raise exception 'RECOUVREMENT_BLOQUE';end if;
 insert into private.hc_solde_qa_v190(dossier_id,nominal_centimes,clause_specimen,recours_simule,autorise_par) values(d.id,d.montant_centimes,'HELIXCAR-SPECIMEN-QA-V190',true,auth.uid()) on conflict(dossier_id) do nothing;
 return jsonb_build_object('solde_centimes',private.hc_recouvrement_solde_qa_v190(did),'financier_reel',false,'clause_specimen',true);
end $$;

create function public.hc_recouvrement_preparer_qa_v190(did uuid,op uuid,reference text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r private.hc_releve_qa_v190%rowtype; brut bigint; amount bigint;
begin
 if private.hc_recouvrement_role_qa_v190(did) is distinct from 'admin' or op is null or reference is null or reference not in('RECETTE-F1','RECETTE-F2') then raise exception 'QA_INELIGIBLE';end if;
 perform 1 from private.hc_penalite_dossier_qa_v188 where id=did for update;
 if not private.hc_recouvrement_autorise_qa_v190(did) then raise exception 'RECOUVREMENT_BLOQUE';end if;
 select * into r from private.hc_releve_qa_v190 where operation_id=op;
 if found then if(r.dossier_id,r.facture_specimen) is distinct from (did,reference) then raise exception 'REJEU_DIFFERENT';end if;
 else
  brut:=case reference when 'RECETTE-F1' then 3000 else 8000 end;
  amount:=least(brut,private.hc_recouvrement_dispo_qa_v190(did));if amount<=0 then raise exception 'AUCUN_SOLDE_DISPONIBLE';end if;
  insert into private.hc_releve_qa_v190(operation_id,dossier_id,facture_specimen,brut_centimes,imputation_centimes,etat,prepare_par) values(op,did,reference,brut,amount,'prepare',auth.uid()) returning * into r;
 end if;
 return jsonb_build_object('id',r.id,'facture_specimen',r.facture_specimen,'brut_centimes',r.brut_centimes,'imputation_centimes',r.imputation_centimes,'net_centimes',r.net_centimes,'etat',r.etat,'financier_reel',false,'solde_centimes',private.hc_recouvrement_solde_qa_v190(did));
end $$;

create function public.hc_recouvrement_terminer_qa_v190(rid uuid,confirmer boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare r private.hc_releve_qa_v190%rowtype; did uuid;
begin
 select dossier_id into did from private.hc_releve_qa_v190 where id=rid;
 if private.hc_recouvrement_role_qa_v190(did) is distinct from 'admin' or confirmer is null then raise exception 'QA_INELIGIBLE';end if;
 perform 1 from private.hc_penalite_dossier_qa_v188 where id=did for update;
 select * into r from private.hc_releve_qa_v190 where id=rid for update;
 if r.etat<>'prepare' then if r.etat=(case when confirmer then 'confirme' else 'annule' end) then return jsonb_build_object('etat',r.etat,'solde_centimes',private.hc_recouvrement_solde_qa_v190(did),'financier_reel',false,'rejeu',true);end if;raise exception 'ACTION_DEJA_TERMINEE';end if;
 if confirmer and not private.hc_recouvrement_autorise_qa_v190(did) then raise exception 'RECOUVREMENT_BLOQUE';end if;
 update private.hc_releve_qa_v190 set etat=case when confirmer then 'confirme' else 'annule' end,decide_par=auth.uid(),decide_le=clock_timestamp() where id=rid returning * into r;
 if confirmer then update private.hc_plan_qa_v190 set etat='revision_requise' where dossier_id=did and etat in('propose','accepte');end if;
 return jsonb_build_object('etat',r.etat,'solde_centimes',private.hc_recouvrement_solde_qa_v190(did),'financier_reel',false);
end $$;

create function public.hc_recouvrement_proposer_qa_v190(did uuid,op uuid,lignes jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare rec private.hc_plan_qa_v190%rowtype; item jsonb; previous date; day date; montant bigint; total bigint:=0; restant bigint;
begin
 if private.hc_recouvrement_role_qa_v190(did) is distinct from 'admin' or op is null or lignes is null or jsonb_typeof(lignes)<>'array' or jsonb_array_length(lignes) not between 1 and 12 then raise exception 'PLAN_INVALIDE';end if;
 perform 1 from private.hc_penalite_dossier_qa_v188 where id=did for update;
 if not private.hc_recouvrement_autorise_qa_v190(did) then raise exception 'RECOUVREMENT_BLOQUE';end if;
 select * into rec from private.hc_plan_qa_v190 where operation_id=op;
 if found then if (rec.dossier_id,rec.lignes) is distinct from (did,lignes) then raise exception 'REJEU_DIFFERENT';end if; return jsonb_build_object('id',rec.id,'etat',rec.etat,'total_centimes',rec.total_centimes,'financier_reel',false);end if;
 if exists(select 1 from private.hc_releve_qa_v190 where dossier_id=did and etat='prepare') then raise exception 'COMPENSATION_EN_PREPARATION';end if;
 restant:=private.hc_recouvrement_solde_qa_v190(did);
 for item in select value from jsonb_array_elements(lignes) loop
  if jsonb_typeof(item)<>'object' or not(item?'date' and item?'montant_centimes') or (select count(*) from jsonb_object_keys(item))<>2 or coalesce(item->>'date','')!~'^\d{4}-\d{2}-\d{2}$' or coalesce(item->>'montant_centimes','')!~'^[1-9][0-9]{0,9}$' then raise exception 'PLAN_INVALIDE';end if;
  day:=(item->>'date')::date;montant:=(item->>'montant_centimes')::bigint;
  if day<=(clock_timestamp() at time zone 'Europe/Paris')::date or (previous is not null and day<=previous) then raise exception 'DATES_INVALIDES';end if;
  previous:=day;total:=total+montant;
 end loop;
 if total<>restant or restant<=0 then raise exception 'SOMME_INCORRECTE';end if;
 insert into private.hc_plan_qa_v190(operation_id,dossier_id,lignes,total_centimes,etat,propose_par) values(op,did,lignes,total,'propose',auth.uid()) returning * into rec;
 return jsonb_build_object('id',rec.id,'etat',rec.etat,'total_centimes',rec.total_centimes,'financier_reel',false);
end $$;

create function public.hc_recouvrement_accepter_qa_v190(pid uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare rec private.hc_plan_qa_v190%rowtype; did uuid;
begin
 select dossier_id into did from private.hc_plan_qa_v190 where id=pid;
 if private.hc_recouvrement_role_qa_v190(did) is distinct from 'partenaire' then raise exception 'QA_INELIGIBLE';end if;
 perform 1 from private.hc_penalite_dossier_qa_v188 where id=did for update;
 if not private.hc_recouvrement_autorise_qa_v190(did) then raise exception 'RECOUVREMENT_BLOQUE';end if;
 select * into rec from private.hc_plan_qa_v190 where id=pid for update;
 if rec.etat='accepte' then return jsonb_build_object('etat','accepte','financier_reel',false,'rejeu',true);end if;
 if rec.etat<>'propose' or rec.total_centimes<>private.hc_recouvrement_solde_qa_v190(did) or exists(select 1 from private.hc_releve_qa_v190 where dossier_id=did and etat='prepare') then raise exception 'REVISION_REQUISE';end if;
 update private.hc_plan_qa_v190 set etat='accepte',accepte_par=auth.uid(),accepte_le=clock_timestamp() where id=pid;
 return jsonb_build_object('etat','accepte','financier_reel',false);
end $$;

create function public.hc_recouvrement_lire_qa_v190(did uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare rl text; res jsonb; plans jsonb; solde bigint; d private.hc_penalite_dossier_qa_v188%rowtype;
begin
 rl:=private.hc_recouvrement_role_qa_v190(did);if rl is null or rl not in('admin','partenaire') then raise exception 'QA_INELIGIBLE';end if;
 select * into d from private.hc_penalite_dossier_qa_v188 where id=did;
 solde:=private.hc_recouvrement_solde_qa_v190(did);
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'facture_specimen',facture_specimen,'brut_centimes',brut_centimes,'imputation_centimes',imputation_centimes,'net_centimes',net_centimes,'etat',etat) order by prepare_le),'[]'::jsonb) into res from private.hc_releve_qa_v190 where dossier_id=did;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'lignes',lignes,'total_centimes',total_centimes,'etat',etat) order by propose_le),'[]'::jsonb) into plans from private.hc_plan_qa_v190 where dossier_id=did;
 return jsonb_build_object('role',rl,'etat_dossier',d.etat,'autorise',private.hc_recouvrement_autorise_qa_v190(did),'solde_centimes',solde,'releves',res,'plans',plans,'financier_reel',false,'aucun_mandat',true);
end $$;
revoke all on function public.hc_recouvrement_autoriser_qa_v190(uuid,boolean),public.hc_recouvrement_preparer_qa_v190(uuid,uuid,text),public.hc_recouvrement_terminer_qa_v190(uuid,boolean),public.hc_recouvrement_proposer_qa_v190(uuid,uuid,jsonb),public.hc_recouvrement_accepter_qa_v190(uuid),public.hc_recouvrement_lire_qa_v190(uuid) from public,anon,authenticated,service_role;
grant execute on function public.hc_recouvrement_autoriser_qa_v190(uuid,boolean),public.hc_recouvrement_preparer_qa_v190(uuid,uuid,text),public.hc_recouvrement_terminer_qa_v190(uuid,boolean),public.hc_recouvrement_proposer_qa_v190(uuid,uuid,jsonb),public.hc_recouvrement_accepter_qa_v190(uuid),public.hc_recouvrement_lire_qa_v190(uuid) to authenticated;
