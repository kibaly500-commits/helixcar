-- V70 : activation prospective autorisée ; aucun dossier historique réinscrit, aucune communication externe.
begin;
do $$begin
 if exists(select 1 from private.hc_lifecycle_config where recette_seule is distinct from true)
 or exists(select 1 from private.hc_auto_fin_config where recette_seule is distinct from true)
 or exists(select 1 from private.hc_documents_fin_configuration where recette_seule is distinct from true)
 or exists(select 1 from private.hc_doc_signes_config where recette_seule is distinct from true)
 or exists(select 1 from private.hc_notifications_configuration where recette_seule is distinct from true)
 then raise exception 'Configurations divergentes : vérifier avant montage';end if;
end$$;
create table private.hc_cohorte_future_config(
 id boolean primary key default true check(id),
 admission boolean not null default false,
 notifications_app boolean not null default false,
 qa_perimetre_valide boolean not null default false,
 check(qa_perimetre_valide or (not admission and not notifications_app))
);
insert into private.hc_cohorte_future_config default values;
-- Exclusions renseignées uniquement par l'opérateur autorisé dans le schéma privé.
-- Aucune adresse de recette ni donnée d'identité ne doit figurer dans le dépôt.
create table private.hc_cohorte_qa_exclusions(
 email_normalise text primary key check(email_normalise=lower(btrim(email_normalise)) and length(email_normalise)>0)
);
alter table private.hc_cohorte_qa_exclusions enable row level security;
revoke all on private.hc_cohorte_qa_exclusions from public,anon,authenticated;
-- Récupère les exclusions actuellement inscrites dans les gardes serveur,
-- sans les sérialiser, ni les afficher, ni les exposer à un rôle navigateur.
-- L'opérateur contrôle le périmètre exhaustif avant de marquer qa_perimetre_valide.
insert into private.hc_cohorte_qa_exclusions(email_normalise)
select distinct lower(x.email[1])
from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
cross join lateral pg_catalog.regexp_matches(pg_catalog.pg_get_functiondef(p.oid),
 '([[:alnum:]._%+-]+@[[:alnum:].-]+[.][[:alpha:]]+)', 'gi') x(email)
where n.nspname='private' and p.proname in ('hc_notification_recette','partenaire_recette_autorise','hc_notification_bienvenue','hc_notification_creer','hc_actualiser_retards','hc_notifier_piece_client')
on conflict do nothing;
DO $guard$
BEGIN
 IF (SELECT count(*) FROM private.hc_cohorte_qa_exclusions)<>4 THEN
  RAISE EXCEPTION 'Périmètre recette divergent : activation interrompue';
 END IF;
END $guard$;
create function private.hc_cohorte_config_garde() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.qa_perimetre_valide and not exists(select 1 from private.hc_cohorte_qa_exclusions) then
  raise exception 'Périmètre recette à contrôler avant admission';
 end if;
 return new;
end$$;
revoke all on function private.hc_cohorte_config_garde() from public,anon,authenticated;
create trigger hc_cohorte_config_garde before update on private.hc_cohorte_future_config for each row execute function private.hc_cohorte_config_garde();
create table private.hc_cohorte_future_devis(
 devis_id uuid primary key references public.devis(id) on delete cascade,
 client_id uuid not null,
 inscrit_le timestamptz not null default transaction_timestamp()
);
create table private.hc_cohorte_future_missions(
 mission_id uuid primary key references public.missions(id) on delete cascade,
 client_id uuid not null,
 devis_source_id uuid,
 preparation_id uuid,
 inscrit_le timestamptz not null default transaction_timestamp()
);
alter table private.hc_cohorte_future_config enable row level security;
alter table private.hc_cohorte_future_devis enable row level security;
alter table private.hc_cohorte_future_missions enable row level security;
revoke all on private.hc_cohorte_future_config,private.hc_cohorte_future_devis,private.hc_cohorte_future_missions from public,anon,authenticated;
-- Les marqueurs TEST-QA sont une protection supplémentaire, jamais une permission.
create function private.hc_cohorte_client_ordinaire(cid uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.clients c where c.id=cid and
    not exists(select 1 from private.hc_cohorte_qa_exclusions x where x.email_normalise=lower(btrim(coalesce(c.email,''))))
    and (coalesce(c.prenom,'')||' '||coalesce(c.nom,'')) not ilike '%TEST-QA%')
$$;
create function private.hc_cohorte_devis_ordinaire(did uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from private.hc_cohorte_future_devis x join public.devis d on d.id=x.devis_id and d.client_id=x.client_id
   where x.devis_id=did and coalesce(d.reference,'') not ilike 'TEST-%'
   and private.hc_cohorte_client_ordinaire(d.client_id)
   and not coalesce(private.hc_notification_recette(NULL::uuid,d.id),true))
$$;
-- La cohorte « inscriptions après activation » ne dépend pas d'une date modifiable par un client.
create function private.hc_cohorte_inscrire_devis() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if coalesce((select admission from private.hc_cohorte_future_config where id),false)
 and private.hc_cohorte_client_ordinaire(new.client_id) and coalesce(new.reference,'') not ilike 'TEST-%'
 and not coalesce(private.hc_notification_recette(NULL::uuid,new.id),true) then
  insert into private.hc_cohorte_future_devis(devis_id,client_id) values(new.id,new.client_id) on conflict do nothing;
 end if;
 return new;
end$$;
create function private.hc_cohorte_inscrire_mission() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if coalesce((select admission from private.hc_cohorte_future_config where id),false)
 and private.hc_cohorte_client_ordinaire(new.client_id)
 and coalesce(new.reference,'') not ilike 'TEST-%'
 and not coalesce(private.hc_notification_recette(new.id,NULL::uuid),true)
 and private.hc_mode_mission(new.id) in ('reel','historique')
 and (new.devis_source_id is null or private.hc_cohorte_devis_ordinaire(new.devis_source_id))
 and (new.preparation_id is null or exists(select 1 from public.preparations_missions p where p.id=new.preparation_id
      and p.client_id=new.client_id and private.hc_cohorte_devis_ordinaire(p.devis_id)))
 and new.statut in ('brouillon','en_attente','proposee','acceptee') and not coalesce(new.validee_paiement,false)
 then
  insert into private.hc_cohorte_future_missions(mission_id,client_id,devis_source_id,preparation_id)
  values(new.id,new.client_id,new.devis_source_id,new.preparation_id) on conflict do nothing;
 end if;
 return new;
end$$;
-- Ces triggers AFTER INSERT précèdent hc_doc_attribution / hc_notifications_missions.
create trigger aa_hc_cohorte_future_devis after insert on public.devis for each row execute function private.hc_cohorte_inscrire_devis();
-- V60 peut réutiliser un brouillon non affecté issu du dossier courant.
-- Aucun rattrapage si le brouillon n'appartient pas déjà à la cohorte.
create function private.hc_cohorte_lier_source() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is not null and public.est_admin()
 and old.statut in ('brouillon','en_attente') and new.statut in ('brouillon','en_attente')
 and old.convoyeur_id is null and new.convoyeur_id is null
 and old.devis_source_id is null and old.preparation_id is null
 and new.devis_source_id is not null and new.preparation_id is not null
 and new.client_id=old.client_id
 and private.hc_mode_mission(new.id)='reel'
 and private.hc_cohorte_devis_ordinaire(new.devis_source_id)
 and exists(select 1 from public.preparations_missions p where p.id=new.preparation_id and p.client_id=new.client_id and p.devis_id=new.devis_source_id)
 then
  update private.hc_cohorte_future_missions x set devis_source_id=new.devis_source_id,preparation_id=new.preparation_id
  where x.mission_id=old.id and x.client_id=old.client_id and x.devis_source_id is null and x.preparation_id is null;
 end if;
 return new;
end$$;
revoke all on function private.hc_cohorte_lier_source() from public,anon,authenticated;
create trigger aa_hc_cohorte_lier_source after update of devis_source_id,preparation_id on public.missions for each row execute function private.hc_cohorte_lier_source();
create trigger aa_hc_cohorte_future_mission after insert on public.missions for each row execute function private.hc_cohorte_inscrire_mission();
-- Une garde historique ne se désactive pas si admission suspendue ou dossier modifié.
create function private.hc_cohorte_mission_inscrite(mid uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from private.hc_cohorte_future_missions where mission_id=mid)
$$;
-- Canaux de lecture/émission : current snapshot strict et exclusion dynamique QA.
create function private.hc_cohorte_mission_ordinaire(mid uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from private.hc_cohorte_future_missions x join public.missions m on m.id=x.mission_id and m.client_id=x.client_id
  and m.devis_source_id is not distinct from x.devis_source_id and m.preparation_id is not distinct from x.preparation_id
  where x.mission_id=mid and coalesce(m.reference,'') not ilike 'TEST-%'
  and private.hc_cohorte_client_ordinaire(m.client_id)
  and not coalesce(private.hc_notification_recette(m.id,NULL::uuid),true)
  and private.hc_mode_mission(m.id) in ('reel','historique')
  and (m.devis_source_id is null or private.hc_cohorte_devis_ordinaire(m.devis_source_id))
  and (m.preparation_id is null or exists(select 1 from public.preparations_missions p where p.id=m.preparation_id and p.client_id=m.client_id and private.hc_cohorte_devis_ordinaire(p.devis_id))))
$$;
create function private.hc_cohorte_notification_app(mid uuid,did uuid) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce((select notifications_app from private.hc_cohorte_future_config where id),false)
 and ((mid is not null and private.hc_cohorte_mission_ordinaire(mid)) or (mid is null and did is not null and private.hc_cohorte_devis_ordinaire(did)))
$$;
revoke all on function private.hc_cohorte_client_ordinaire(uuid),private.hc_cohorte_devis_ordinaire(uuid),private.hc_cohorte_inscrire_devis(),private.hc_cohorte_inscrire_mission(),private.hc_cohorte_mission_inscrite(uuid),private.hc_cohorte_mission_ordinaire(uuid),private.hc_cohorte_notification_app(uuid,uuid) from public,anon,authenticated;
do $patch$
declare def text;
begin
 select pg_get_functiondef('private.hc_auto_fin_active(uuid)'::regprocedure) into def;
 if (length(def)-length(replace(def,$old$   OR coalesce(private.hc_notification_recette(mid,NULL::uuid),false)
$old$,'')))<>length($old$   OR coalesce(private.hc_notification_recette(mid,NULL::uuid),false)
$old$) then raise exception 'Contrat hc_auto_fin_active inattendu';end if;
 def:=replace(def,$old$   OR coalesce(private.hc_notification_recette(mid,NULL::uuid),false)
$old$,$new$   OR coalesce(private.hc_notification_recette(mid,NULL::uuid),false)
   OR private.hc_cohorte_mission_ordinaire(mid)
$new$);
 execute def;
end $patch$;
do $patch$
declare def text;
begin
 select pg_get_functiondef('private.hc_lifecycle_active(uuid,uuid)'::regprocedure) into def;
 if (length(def)-length(replace(def,$old$ SELECT coalesce((SELECT NOT recette_seule FROM private.hc_lifecycle_config WHERE id),false)
$old$,'')))<>length($old$ SELECT coalesce((SELECT NOT recette_seule FROM private.hc_lifecycle_config WHERE id),false)
$old$) then raise exception 'Contrat hc_lifecycle_active inattendu';end if;
 def:=replace(def,$old$ SELECT coalesce((SELECT NOT recette_seule FROM private.hc_lifecycle_config WHERE id),false)
$old$,$new$ SELECT coalesce((SELECT NOT recette_seule FROM private.hc_lifecycle_config WHERE id),false)
 OR (mid IS NOT NULL AND private.hc_cohorte_mission_inscrite(mid))
$new$);
 execute def;
end $patch$;
do $patch$
declare def text;
begin
 select pg_get_functiondef('private.hc_documents_fin_actifs(uuid)'::regprocedure) into def;
 if (length(def)-length(replace(def,$old$ select not coalesce((select recette_seule from private.hc_documents_fin_configuration where id),true) or private.hc_notification_recette(mid,null)
$old$,'')))<>length($old$ select not coalesce((select recette_seule from private.hc_documents_fin_configuration where id),true) or private.hc_notification_recette(mid,null)
$old$) then raise exception 'Contrat hc_documents_fin_actifs inattendu';end if;
 def:=replace(def,$old$ select not coalesce((select recette_seule from private.hc_documents_fin_configuration where id),true) or private.hc_notification_recette(mid,null)
$old$,$new$ select not coalesce((select recette_seule from private.hc_documents_fin_configuration where id),true) or private.hc_notification_recette(mid,null)
 or private.hc_cohorte_mission_inscrite(mid)
$new$);
 execute def;
end $patch$;
do $patch$
declare def text;
begin
 select pg_get_functiondef('private.hc_doc_signes_actif(uuid,uuid)'::regprocedure) into def;
 if (length(def)-length(replace(def,$old$ or private.hc_notification_recette(mid,(select devis_id from public.preparations_missions where id=pid))
$old$,'')))<>length($old$ or private.hc_notification_recette(mid,(select devis_id from public.preparations_missions where id=pid))
$old$) then raise exception 'Contrat hc_doc_signes_actif inattendu';end if;
 def:=replace(def,$old$ or private.hc_notification_recette(mid,(select devis_id from public.preparations_missions where id=pid))
$old$,$new$ or private.hc_notification_recette(mid,(select devis_id from public.preparations_missions where id=pid))
 or (mid is not null and private.hc_cohorte_mission_ordinaire(mid))
 or (mid is null and pid is not null and exists(select 1 from public.preparations_missions p where p.id=pid and private.hc_cohorte_devis_ordinaire(p.devis_id)))
$new$);
 execute def;
end $patch$;
do $patch$
declare def text;
begin
 select pg_get_functiondef('private.hc_notification_creer(text,text,uuid,uuid,text,uuid)'::regprocedure) into def;
 if (length(def)-length(replace(def,$old$ if coalesce(mode_recette,true) and not test then return; end if;
$old$,'')))<>length($old$ if coalesce(mode_recette,true) and not test then return; end if;
$old$) then raise exception 'Contrat hc_notification_creer inattendu';end if;
 def:=replace(def,$old$ if coalesce(mode_recette,true) and not test then return; end if;
$old$,$new$ if coalesce(mode_recette,true) and not test and not private.hc_cohorte_notification_app(p_mission,p_devis) then return; end if;
$new$);
 execute def;
end $patch$;
do $patch$
declare def text;
begin
 select pg_get_functiondef('private.hc_notification_bienvenue()'::regprocedure) into def;
 if (length(def)-length(replace(def,$old$ if coalesce(mode_recette,true) and not coalesce(adresse_test,false) then return new; end if;
$old$,'')))<>length($old$ if coalesce(mode_recette,true) and not coalesce(adresse_test,false) then return new; end if;
$old$) then raise exception 'Contrat hc_notification_bienvenue inattendu';end if;
 def:=replace(def,$old$ if coalesce(mode_recette,true) and not coalesce(adresse_test,false) then return new; end if;
$old$,$new$ if coalesce(mode_recette,true) and not coalesce(adresse_test,false) then
   if not coalesce((select notifications_app from private.hc_cohorte_future_config where id),false) then return new;end if;
   if tg_table_name='comptes_clients' and not exists(select 1 from public.clients c where c.auth_user_id=new.auth_user_id and private.hc_cohorte_client_ordinaire(c.id)) then return new;end if;
 end if;
$new$);
 execute def;
end $patch$;
do $patch$
declare def text;
begin
 select pg_get_functiondef('private.hc_notification_correction_piece()'::regprocedure) into def;
 if (length(def)-length(replace(def,$old$ if coalesce(mode_recette,true) and not test then return new;end if;
$old$,'')))<>length($old$ if coalesce(mode_recette,true) and not test then return new;end if;
$old$) then raise exception 'Contrat hc_notification_correction_piece inattendu';end if;
 def:=replace(def,$old$ if coalesce(mode_recette,true) and not test then return new;end if;
$old$,$new$ if coalesce(mode_recette,true) and not test and not private.hc_cohorte_notification_app(new.mission_id,NULL::uuid) then return new;end if;
$new$);
 execute def;
end $patch$;
do $patch$
declare def text;
begin
 select pg_get_functiondef('private.hc_notifier_piece_client()'::regprocedure) into def;
 if (length(def)-length(replace(def,$old$ IF coalesce(mode,true) AND NOT t THEN RETURN NEW;END IF;
$old$,'')))<>length($old$ IF coalesce(mode,true) AND NOT t THEN RETURN NEW;END IF;
$old$) then raise exception 'Contrat hc_notifier_piece_client inattendu';end if;
 def:=replace(def,$old$ IF coalesce(mode,true) AND NOT t THEN RETURN NEW;END IF;
$old$,$new$ IF coalesce(mode,true) AND NOT t AND NOT private.hc_cohorte_notification_app(NEW.mission_id,NULL::uuid) THEN RETURN NEW;END IF;
$new$);
 execute def;
end $patch$;
do $patch$
declare def text;
begin
 select pg_get_functiondef('private.hc_actualiser_retards()'::regprocedure) into def;
 if (length(def)-length(replace(def,$old$        OR private.hc_notification_recette(m.id,NULL::uuid))
$old$,'')))<>length($old$        OR private.hc_notification_recette(m.id,NULL::uuid))
$old$) then raise exception 'Contrat hc_actualiser_retards inattendu';end if;
 def:=replace(def,$old$        OR private.hc_notification_recette(m.id,NULL::uuid))
$old$,$new$        OR private.hc_notification_recette(m.id,NULL::uuid)
        OR private.hc_cohorte_notification_app(m.id,NULL::uuid))
$new$);
 execute def;
end $patch$;
do $patch$
declare def text;
begin
 select pg_get_functiondef('private.hc_notification_piece_obligatoire_recue()'::regprocedure) into def;
 if (length(def)-length(replace(def,$old$ or not private.hc_documents_fin_actifs(new.mission_id) or not private.hc_notification_recette(new.mission_id,null) then return new; end if;
$old$,'')))<>length($old$ or not private.hc_documents_fin_actifs(new.mission_id) or not private.hc_notification_recette(new.mission_id,null) then return new; end if;
$old$) then raise exception 'Contrat hc_notification_piece_obligatoire_recue inattendu';end if;
 def:=replace(def,$old$ or not private.hc_documents_fin_actifs(new.mission_id) or not private.hc_notification_recette(new.mission_id,null) then return new; end if;
$old$,$new$ or not private.hc_documents_fin_actifs(new.mission_id) or not (private.hc_notification_recette(new.mission_id,null) or private.hc_cohorte_notification_app(new.mission_id,NULL::uuid)) then return new; end if;
$new$);
 execute def;
end $patch$;

UPDATE private.hc_cohorte_future_config SET qa_perimetre_valide=true,admission=true,notifications_app=true WHERE id;
commit;
