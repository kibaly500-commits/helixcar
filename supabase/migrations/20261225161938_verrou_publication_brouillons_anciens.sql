-- Un ancien brouillon issu du devis ne peut pas être publié directement.
-- Le chemin canonique réemploie le même identifiant de mission, puis
-- renseigne preparation_id AVANT d'appeler publier_opportunite.
-- Les missions déjà publiées/attribuées et les anciennes données sont conservées.
alter function public.publier_opportunite(uuid) rename to publier_opportunite_avant_validation;
alter function public.publier_opportunite_avant_validation(uuid) set schema private;
revoke all on function private.publier_opportunite_avant_validation(uuid) from public,anon,authenticated,service_role;

create function public.publier_opportunite(p_id uuid) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare o public.opportunites%rowtype; m public.missions%rowtype;
begin
  if auth.uid() is null or not public.est_admin() then
    return jsonb_build_object('ok',false,'code','NON_AUTORISE');
  end if;
  select * into o from public.opportunites where id=p_id;
  if not found then return jsonb_build_object('ok',false,'code','INTROUVABLE'); end if;
  -- Idempotence pour les offres déjà publiées; aucune réécriture historique.
  if o.statut in ('a_pourvoir','pourvue') then
    return private.publier_opportunite_avant_validation(p_id);
  end if;
  select * into m from public.missions where id=o.mission_id;
  if m.client_id is not null and (m.devis_source_id is not null or m.preparation_id is not null
      or exists(select 1 from public.devis d where d.client_id=m.client_id)) then
    -- Même ordre de verrouillage que publier_preparation_mission.
    perform 1 from public.clients where id=m.client_id for update;
    select * into m from public.missions where id=o.mission_id;
    if m.preparation_id is null or not exists(select 1 from public.preparations_missions p
       where p.id=m.preparation_id and p.client_id=m.client_id) then
      return jsonb_build_object('ok',false,'code','PREPARATION_MANUELLE_REQUISE');
    end if;
    -- Vérifie paiement et validation administrateur du dossier courant.
    perform public.source_preparation_missions(m.client_id);
  end if;
  return private.publier_opportunite_avant_validation(p_id);
end $$;
revoke all on function public.publier_opportunite(uuid) from public,anon;
grant execute on function public.publier_opportunite(uuid) to authenticated;
