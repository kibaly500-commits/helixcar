-- CANDIDAT QA V232 : non installé. Aucun transport, aucune modification du worker général.
create table if not exists private.hc_stockage_rdv_initial_scope_v232(
  devis_id uuid primary key,
  client_id uuid not null,
  owner_uid uuid not null,
  recipient text not null check(recipient ~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'),
  vehicle_ids uuid[] not null check(cardinality(vehicle_ids) between 1 and 100),
  opened_at timestamptz not null default now(),
  expires_at timestamptz not null,
  check(expires_at>opened_at and expires_at<=opened_at+interval '2 hours')
);
alter table private.hc_stockage_rdv_initial_scope_v232 enable row level security;
revoke all on private.hc_stockage_rdv_initial_scope_v232 from public, anon, authenticated;
grant select on private.hc_stockage_rdv_initial_scope_v232 to service_role;

-- A scope is only opened before a fresh QA payment. No historical queue can be captured.
create or replace function private.hc_stockage_rdv_initial_scope_guard_v232()
returns trigger language plpgsql security definer set search_path to '' as $$
declare c public.clients%rowtype;
        d public.devis%rowtype;
        ids uuid[];
begin
 if tg_op='DELETE' then
   if exists(select 1 from public.notifications_stockage n where n.devis_id=old.devis_id and n.fournisseur_id is null) then
     raise exception 'SCOPE_PENDING_NOTIFICATION';
   end if;
   return old;
 end if;
 if tg_op='UPDATE' then
   if new.devis_id is distinct from old.devis_id or new.client_id is distinct from old.client_id or
      new.owner_uid is distinct from old.owner_uid or new.recipient is distinct from old.recipient or
      new.vehicle_ids is distinct from old.vehicle_ids or new.opened_at is distinct from old.opened_at or
      new.expires_at>old.expires_at then raise exception 'SCOPE_IMMUTABLE'; end if;
   return new;
 end if;
 if new.opened_at<now()-interval '10 seconds' or new.opened_at>now()+interval '10 seconds' then raise exception 'SCOPE_FRESH_REQUIRED'; end if;
 select * into d from public.devis where id=new.devis_id and client_id=new.client_id for update;
 if not found or d.paiement_statut='paye' or exists(select 1 from public.paiement_evenements p where p.devis_id=new.devis_id) then
   raise exception 'SCOPE_FRESH_UNPAID_QUOTE_REQUIRED';
 end if;
 select * into c from public.clients where id=new.client_id for update;
 if not found or c.auth_user_id is distinct from new.owner_uid or c.email is distinct from new.recipient or
    coalesce(c.type_service,'') not in ('stockage','convoyage_stockage') then raise exception 'SCOPE_IDENTITY_MISMATCH'; end if;
 if exists(select 1 from public.notifications_stockage n where n.devis_id=new.devis_id or n.client_id=new.client_id) then
   raise exception 'SCOPE_HISTORICAL_NOTIFICATION_EXISTS';
 end if;
 select array_agg(v.id order by v.id) into ids from public.vehicules v where v.dossier_id=c.id;
 if ids is null or cardinality(ids) is distinct from c.stockage_nb_vehicules or
    ids is distinct from (select array_agg(x order by x) from unnest(new.vehicle_ids) x) then raise exception 'SCOPE_VEHICLE_MISMATCH'; end if;
 return new;
end $$;
revoke all on function private.hc_stockage_rdv_initial_scope_guard_v232() from public,anon,authenticated,service_role;
create trigger hc_stockage_rdv_initial_scope_guard_v232 before insert or update or delete
on private.hc_stockage_rdv_initial_scope_v232 for each row execute function private.hc_stockage_rdv_initial_scope_guard_v232();
create or replace function public.hc_stockage_rdv_initial_context_v232(p_notification uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare s private.hc_stockage_rdv_initial_scope_v232%rowtype;
        n public.notifications_stockage%rowtype;
        d public.devis%rowtype;
        c public.clients%rowtype;
        ids uuid[];
        dep boolean;
        ret boolean;
begin
  -- Grants are restricted to the existing service worker; no API identity may self-authorize.
  if (auth.jwt()->>'role') is distinct from 'service_role' then return '{"kind":"denied"}'::jsonb; end if;
  select * into n from public.notifications_stockage where id=p_notification;
  if not found then return '{"kind":"denied"}'::jsonb; end if;
  select * into s from private.hc_stockage_rdv_initial_scope_v232 where devis_id=n.devis_id;
  if not found then return '{"kind":"legacy"}'::jsonb; end if;
  -- An explicitly scoped QA event must never fall back to legacy if stale or inconsistent.
  if n.fournisseur_id is not null or n.client_id is distinct from s.client_id or
     n.cree_le is null or n.cree_le<s.opened_at or n.cree_le>=s.expires_at or now()>=s.expires_at or
     n.snapshot->>'test' is distinct from 'true' or n.snapshot->>'email' is distinct from s.recipient then
    return '{"kind":"denied"}'::jsonb;
  end if;
  select * into d from public.devis where id=s.devis_id and client_id=s.client_id;
  if not found or d.statut is distinct from 'accepte' or d.paiement_statut is distinct from 'paye' or
     d.reference is distinct from n.snapshot->>'reference' then return '{"kind":"denied"}'::jsonb; end if;
  select * into c from public.clients where id=s.client_id;
  if not found or c.auth_user_id is distinct from s.owner_uid or c.email is distinct from s.recipient or
     coalesce(c.type_service,'') not in ('stockage','convoyage_stockage') then return '{"kind":"denied"}'::jsonb; end if;
  if not exists(select 1 from public.paiement_evenements p where p.devis_id=d.id and p.fournisseur='test') or
     exists(select 1 from public.paiement_evenements p where p.devis_id=d.id and (p.fournisseur is distinct from 'test' or p.detail->>'livemode'='true')) then
    return '{"kind":"denied"}'::jsonb;
  end if;
  select array_agg(v.id order by v.id) into ids from public.vehicules v where v.dossier_id=c.id;
  if ids is null or cardinality(ids) is distinct from c.stockage_nb_vehicules or
     ids is distinct from (select array_agg(x order by x) from unnest(s.vehicle_ids) x) then return '{"kind":"denied"}'::jsonb; end if;
  dep:=coalesce(c.stockage_acheminement='depot_client',false);
  ret:=coalesce(c.stockage_sortie='recuperation_client',false);
  if not (dep or ret) or n.snapshot->>'depotClient' is distinct from dep::text or
     n.snapshot->>'recuperationClient' is distinct from ret::text or
     (dep and (c.stockage_date_debut is null or coalesce(left(c.stockage_heure_entree,5),'') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or n.snapshot->>'dateDepot' is distinct from c.stockage_date_debut::text or
               left(n.snapshot->>'heureDepot',5) is distinct from left(c.stockage_heure_entree,5))) or
     (ret and (c.stockage_date_fin is null or coalesce(left(c.stockage_heure_sortie,5),'') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or n.snapshot->>'dateRecuperation' is distinct from c.stockage_date_fin::text or
               left(n.snapshot->>'heureRecuperation',5) is distinct from left(c.stockage_heure_sortie,5))) then
    return '{"kind":"denied"}'::jsonb;
  end if;
  if exists(select 1 from private.hc_stockage_lot_retraits_v226 x where x.devis_id=d.id) or
     exists(select 1 from private.hc_stockage_retrait_anticipe_v212 x where x.devis_id=d.id) or
     exists(select 1 from private.hc_stockage_prolongations_v1 x where x.devis_id=d.id) or
     exists(select 1 from private.hc_stockage_prolongation_demandes_v2 x where x.devis_id=d.id) then
    return '{"kind":"denied"}'::jsonb;
  end if;
  return jsonb_build_object('kind','qa','context',jsonb_build_object(
    'reference',d.reference,'prenom',c.prenom,'vehicleCount',cardinality(ids),'depotClient',dep,'recuperationClient',ret,
    'dateDepot',c.stockage_date_debut,'heureDepot',left(c.stockage_heure_entree,5),
    'dateRecuperation',c.stockage_date_fin,'heureRecuperation',left(c.stockage_heure_sortie,5),
    'recette',true,'email',s.recipient));
end $$;
revoke all on function public.hc_stockage_rdv_initial_context_v232(uuid) from public,anon,authenticated;
grant execute on function public.hc_stockage_rdv_initial_context_v232(uuid) to service_role;

-- Partition du transport : hors scope, requête historique strictement inchangée.
create or replace function public.reclamer_notifications_stockage()
returns setof public.notifications_stockage
language sql
set search_path to 'public','pg_temp'
as $function$
 update public.notifications_stockage n set verrou_jusqua=now()+interval '5 minutes'
 where n.id in (select q.id from public.notifications_stockage q
  where q.fournisseur_id is null and coalesce(q.erreur,'') not in ('RECONCILIATION_REQUIRED','DOSSIER_MODIFIE')
  and (q.verrou_jusqua is null or q.verrou_jusqua<now())
  and not exists(select 1 from private.hc_stockage_rdv_initial_scope_v232 s where s.devis_id=q.devis_id)
  order by q.cree_le limit 20 for update skip locked)
 returning n.*;
$function$;
revoke all on function public.reclamer_notifications_stockage() from public,anon,authenticated;
grant execute on function public.reclamer_notifications_stockage() to service_role;

-- Réservation de l'unique notification explicitement autorisée, sans envoi.
create or replace function public.hc_stockage_rdv_initial_claim_v232(p_notification uuid)
returns jsonb language plpgsql volatile security definer set search_path to '' as $$
declare n public.notifications_stockage%rowtype;
        ctx jsonb;
        lease timestamptz;
begin
 if (auth.jwt()->>'role') is distinct from 'service_role' then return '{"kind":"denied"}'::jsonb; end if;
 select * into n from public.notifications_stockage where id=p_notification for update skip locked;
 if not found or n.fournisseur_id is not null or
    coalesce(n.erreur,'') in ('RECONCILIATION_REQUIRED','DOSSIER_MODIFIE') or
    (n.verrou_jusqua is not null and n.verrou_jusqua>=clock_timestamp()) then return '{"kind":"denied"}'::jsonb; end if;
 ctx:=public.hc_stockage_rdv_initial_context_v232(p_notification);
 if ctx->>'kind' is distinct from 'qa' then return '{"kind":"denied"}'::jsonb; end if;
 lease:=clock_timestamp()+interval '5 minutes';
 update public.notifications_stockage set verrou_jusqua=lease where id=p_notification;
 return ctx||jsonb_build_object('lease',lease,'premier_essai',n.premier_essai,'payload',n.payload);
end $$;
revoke all on function public.hc_stockage_rdv_initial_claim_v232(uuid) from public,anon,authenticated;
grant execute on function public.hc_stockage_rdv_initial_claim_v232(uuid) to service_role;
