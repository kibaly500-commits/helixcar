-- Paiement et validation humaine sont deux conditions distinctes.
-- Aucun dossier historique ni mission déjà publiée n'est modifié.
create schema if not exists private;
create table private.validations_preparation_dossiers (
  client_id uuid primary key references public.clients(id) on delete cascade,
  devis_id uuid not null references public.devis(id) on delete cascade,
  empreinte text not null,
  validee_le timestamptz not null default now(),
  validee_par uuid not null
);
alter table private.validations_preparation_dossiers enable row level security;
revoke all on private.validations_preparation_dossiers from public, anon, authenticated;

-- Conserver la lecture de référence (identités, véhicules et planification).
-- Le chemin sans validation n'est plus accessible aux sessions.
alter function public.source_preparation_missions(uuid) rename to source_preparation_avant_validation;
alter function public.source_preparation_avant_validation(uuid) set schema private;
revoke all on function private.source_preparation_avant_validation(uuid) from public, anon, authenticated, service_role;

create function private.contexte_validation_preparation(p_client_id uuid) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare d public.devis%rowtype; src jsonb; infos jsonb; signature text;
begin
  if auth.uid() is null or not public.est_admin() then
    raise exception 'Accès réservé à HelixCar' using errcode='42501';
  end if;
  -- Même ordre de verrouillage que la préparation et la publication.
  perform 1 from public.clients where id=p_client_id for update;
  if not found then return jsonb_build_object('code','INTROUVABLE'); end if;
  select * into d from public.devis where client_id=p_client_id
    order by date_generation desc nulls last,id desc limit 1 for share;
  if not found or d.statut is distinct from 'accepte' or d.paiement_statut is distinct from 'paye'
     or d.annule_le is not null or d.expire_le is not null
     or (d.version is not null and d.version_acceptee is not null and d.version<>d.version_acceptee) then
    return jsonb_build_object('code','PAIEMENT_NON_CONFIRME');
  end if;
  select coalesce(jsonb_agg(to_jsonb(i) order by i.cle),'[]'::jsonb) into infos
    from public.informations_demande(p_client_id) i;
  if jsonb_array_length(infos)=0 or exists(select 1 from jsonb_array_elements(infos) i
    where coalesce(i->>'statut','') not in ('fournie','validee')) then
    return jsonb_build_object('code','INFORMATIONS_A_TRAITER');
  end if;
  src:=private.source_preparation_avant_validation(p_client_id);
  if (src->>'devis_id') is distinct from d.id::text then
    return jsonb_build_object('code','PAIEMENT_NON_CONFIRME');
  end if;
  -- Un changement de données, de version, de prix ou d'information rend
  -- la validation précédente caduque. Les lectures/compteurs ne la changent pas.
  signature:=md5(jsonb_build_object('dossier',src->>'empreinte','devis',d.id,
    'version',d.version,'version_acceptee',d.version_acceptee,'prix',d.prix,
    'paiement',d.paiement_confirme_le,'informations',infos)::text);
  return jsonb_build_object('code','A_VALIDER','empreinte',signature,'source',src,'devis_id',d.id);
end $$;
revoke all on function private.contexte_validation_preparation(uuid) from public,anon,authenticated,service_role;

create function public.etat_validation_dossier_admin(p_client_id uuid) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare ctx jsonb; v private.validations_preparation_dossiers%rowtype;
begin
  ctx:=private.contexte_validation_preparation(p_client_id);
  if ctx->>'code'<>'A_VALIDER' then return ctx-'source'; end if;
  select * into v from private.validations_preparation_dossiers where client_id=p_client_id;
  if found and v.devis_id::text=ctx->>'devis_id' and v.empreinte=ctx->>'empreinte' then
    return jsonb_build_object('code','VALIDE','validee_le',v.validee_le);
  end if;
  return jsonb_build_object('code','A_VALIDER','empreinte',ctx->>'empreinte');
end $$;
revoke all on function public.etat_validation_dossier_admin(uuid) from public,anon;
grant execute on function public.etat_validation_dossier_admin(uuid) to authenticated;

create function public.valider_dossier_pour_preparation(p_client_id uuid,p_empreinte text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare ctx jsonb; v private.validations_preparation_dossiers%rowtype;
begin
  ctx:=private.contexte_validation_preparation(p_client_id);
  if ctx->>'code'<>'A_VALIDER' then return ctx-'source'; end if;
  if p_empreinte is null or p_empreinte is distinct from ctx->>'empreinte' then
    return jsonb_build_object('code','DOSSIER_MODIFIE');
  end if;
  -- Double clic idempotent : pas de nouvelle date pour le même dossier.
  insert into private.validations_preparation_dossiers(client_id,devis_id,empreinte,validee_par)
  values(p_client_id,(ctx->>'devis_id')::uuid,p_empreinte,auth.uid())
  on conflict(client_id) do update set devis_id=excluded.devis_id,empreinte=excluded.empreinte,
    validee_le=now(),validee_par=excluded.validee_par
  where validations_preparation_dossiers.empreinte is distinct from excluded.empreinte
     or validations_preparation_dossiers.devis_id is distinct from excluded.devis_id;
  select * into v from private.validations_preparation_dossiers where client_id=p_client_id;
  return jsonb_build_object('code','VALIDE','validee_le',v.validee_le);
end $$;
revoke all on function public.valider_dossier_pour_preparation(uuid,text) from public,anon;
grant execute on function public.valider_dossier_pour_preparation(uuid,text) to authenticated;

-- Rendre possible une correction d'une valeur initialement fournie sans
-- créer de clé arbitraire : la liste des champs est décidée par le serveur.
create function public.demander_correction_dossier_admin(p_client_id uuid,p_cle text,p_motif text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare i record;
begin
  if auth.uid() is null or not public.est_admin() then
    raise exception 'Accès réservé à HelixCar' using errcode='42501';
  end if;
  if nullif(btrim(p_motif),'') is null or length(p_motif)>1000 then
    raise exception 'Motif de correction obligatoire (1000 caractères maximum)';
  end if;
  perform 1 from public.clients where id=p_client_id for update;
  select * into i from public.informations_demande(p_client_id) where cle=p_cle;
  if not found then return jsonb_build_object('code','INFORMATION_INTROUVABLE'); end if;
  insert into public.demande_informations_manquantes(client_id,cle,libelle,statut,valeur,ancienne_valeur,commentaire)
  values(p_client_id,i.cle,i.libelle,'a_corriger',i.valeur,i.valeur,btrim(p_motif))
  on conflict(client_id,cle) do update set statut='a_corriger',commentaire=excluded.commentaire,
    ancienne_valeur=coalesce(demande_informations_manquantes.valeur,excluded.ancienne_valeur),
    correction_recue=false,validee_le=null,validee_par=null;
  delete from private.validations_preparation_dossiers where client_id=p_client_id;
  return jsonb_build_object('code','CORRECTION_DEMANDEE');
end $$;
revoke all on function public.demander_correction_dossier_admin(uuid,text,text) from public,anon;
grant execute on function public.demander_correction_dossier_admin(uuid,text,text) to authenticated;

-- Tous les chemins existants d'enregistrement et de publication appellent
-- cette RPC. Elle refuse même un appel direct avec un UUID connu.
create function public.source_preparation_missions(p_client_id uuid) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare ctx jsonb; v private.validations_preparation_dossiers%rowtype;
begin
  ctx:=private.contexte_validation_preparation(p_client_id);
  if ctx->>'code'='PAIEMENT_NON_CONFIRME' then raise exception 'Le devis doit être accepté et le paiement confirmé'; end if;
  if ctx->>'code'<>'A_VALIDER' then raise exception 'Dossier incomplet : informations manquantes ou à vérifier'; end if;
  select * into v from private.validations_preparation_dossiers where client_id=p_client_id;
  if not found or v.devis_id::text is distinct from ctx->>'devis_id' or v.empreinte is distinct from ctx->>'empreinte' then
    raise exception 'Dossier non validé : validation administrateur requise';
  end if;
  return ctx->'source';
end $$;
revoke all on function public.source_preparation_missions(uuid) from public,anon;
grant execute on function public.source_preparation_missions(uuid) to authenticated;

-- Le webhook doit enregistrer le paiement sans créer de mission, y compris
-- pour le nettoyage. L'ancienne création directe ne peut contourner la file.
create or replace function public.creer_mission_si_prete(p_client_id uuid) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_service text;
begin
  select type_service into v_service from public.clients where id=p_client_id;
  if v_service is null then return jsonb_build_object('ok',false,'code','DEMANDE_INTROUVABLE'); end if;
  if v_service='nettoyage' then return jsonb_build_object('ok',false,'code','VALIDATION_ADMIN_REQUISE'); end if;
  return jsonb_build_object('ok',false,'code','SERVICE_SANS_CREATION_AUTOMATIQUE','service',v_service);
end $$;
create or replace function public.creer_mission_nettoyage_si_prete(p_client_id uuid) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  return jsonb_build_object('ok',false,'code','PREPARATION_MANUELLE_REQUISE');
end $$;
