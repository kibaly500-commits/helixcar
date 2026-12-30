-- Recette mail V44: one explicitly authorized test dossier. No historical replay.
-- Transactional outbox: one event/recipient, immutable payload and stable key.
create schema if not exists private;
create table private.hc_email_outbox (
  id uuid primary key default gen_random_uuid(),
  event_key text not null unique check(length(event_key) between 1 and 200),
  event_type text not null check(event_type in ('qa_client_confirmation','qa_admin_demande')),
  entity_id uuid not null,
  recipient text not null check(recipient='helixcarpro+qa-mail-v44-2031@gmail.com'),
  payload jsonb not null check(jsonb_typeof(payload)='object')
    check (coalesce(jsonb_typeof(payload->'to')='array' and jsonb_array_length(payload->'to')=1 and payload->'to'->>0=recipient,false)),
  state text not null default 'pending' check(state in ('pending','sending','retry','accepted','failed','reconcile')),
  delivery text not null default 'unknown' check(delivery in ('unknown','sent','delayed','delivered','bounced','complained','failed','suppressed')),
  provider_id text unique,
  created_at timestamptz not null default now(),
  first_attempt_at timestamptz,
  attempts integer not null default 0,
  next_attempt_at timestamptz not null default now(),
  lease_token uuid,
  lease_until timestamptz,
  accepted_at timestamptz,
  last_error text,
  delivery_at timestamptz,
  last_delivery_check timestamptz,
  delivery_check_error text
);
alter table private.hc_email_outbox enable row level security;
revoke all on private.hc_email_outbox from public, anon, authenticated;
create index hc_email_outbox_due on private.hc_email_outbox(next_attempt_at) where state in ('pending','sending','retry');

create table private.hc_email_provider_events (
  event_id text primary key,
  provider_id text not null,
  event_type text not null check(event_type in ('sent','delayed','delivered','bounced','complained','failed','suppressed')),
  occurred_at timestamptz not null,
  received_at timestamptz not null default now()
);
alter table private.hc_email_provider_events enable row level security;
revoke all on private.hc_email_provider_events from public, anon, authenticated;
create index hc_email_provider_events_id on private.hc_email_provider_events(provider_id,occurred_at);

-- Only trusted server code can insert a prebuilt message. Recipients/templates
-- are derived from authorized business records, NOT from arbitrary browser requests.
create function private.hc_enqueue_email(p_key text,p_type text,p_entity uuid,p_recipient text,p_payload jsonb)
returns uuid language plpgsql security invoker set search_path='' as $$
declare v_id uuid;
begin
  insert into private.hc_email_outbox(event_key,event_type,entity_id,recipient,payload)
  values(p_key,p_type,p_entity,p_recipient,p_payload)
  on conflict(event_key) do nothing returning id into v_id;
  if v_id is null then
    select id into v_id from private.hc_email_outbox where event_key=p_key;
    if not exists(select 1 from private.hc_email_outbox where id=v_id and event_type=p_type and entity_id=p_entity and recipient=p_recipient and payload=p_payload) then
      raise exception 'EMAIL_EVENT_PAYLOAD_CONFLICT';
    end if;
  end if;
  return v_id;
end $$;
revoke all on function private.hc_enqueue_email(text,text,uuid,text,jsonb) from public,anon,authenticated;

create function public.hc_claim_email_batch(p_limit integer default 10)
returns setof private.hc_email_outbox language plpgsql security definer set search_path='' as $$
begin
  -- Provider idempotency is valid 24h. Never blindly resend after 23h.
  update private.hc_email_outbox set state='reconcile',last_error='PROVIDER_RECONCILIATION_REQUIRED',lease_token=null,lease_until=null
  where state in('pending','sending','retry') and first_attempt_at<=now()-interval '23 hours' and (lease_until is null or lease_until<=now());
  return query
    with candidates as (
      select id from private.hc_email_outbox
      where state in('pending','sending','retry') and next_attempt_at<=now()
      and (lease_until is null or lease_until<=now())
      and (first_attempt_at is null or first_attempt_at>now()-interval '23 hours')
      order by next_attempt_at,created_at limit greatest(1,least(p_limit,20))
      for update skip locked
    )
    update private.hc_email_outbox q set state='sending',lease_token=gen_random_uuid(),
      lease_until=now()+interval '5 minutes',first_attempt_at=coalesce(first_attempt_at,now()),attempts=attempts+1
    from candidates where q.id=candidates.id returning q.*;
end $$;
revoke all on function public.hc_claim_email_batch(integer) from public,anon,authenticated;
grant execute on function public.hc_claim_email_batch(integer) to service_role;

-- Fold signed, deduplicated provider events in timestamp order. Do not mark
-- a delayed event after delivery as a failure. A later bounce/complaint wins.
create function private.hc_reconcile_email_delivery(p_provider_id text)
returns void language sql security invoker set search_path='' as $$
  update private.hc_email_outbox q set delivery=e.event_type,delivery_at=e.occurred_at
  from (
    select event_type,occurred_at from private.hc_email_provider_events
    where provider_id=p_provider_id
    order by case when event_type in ('complained','bounced','failed','suppressed') then 3
                  when event_type='delivered' then 2 when event_type='delayed' then 1 else 0 end desc,
             occurred_at desc,event_id desc limit 1
  ) e where q.provider_id=p_provider_id;
$$;
revoke all on function private.hc_reconcile_email_delivery(text) from public,anon,authenticated;

create function public.hc_finish_email(p_id uuid,p_token uuid,p_provider_id text,p_result text,p_error text default null)
returns boolean language plpgsql security definer set search_path='' as $$
declare q private.hc_email_outbox%rowtype;
begin
  select * into q from private.hc_email_outbox where id=p_id and lease_token=p_token and state='sending' for update;
  if not found then return false; end if;
  if p_result='accepted' and nullif(p_provider_id,'') is not null then
    update private.hc_email_outbox set state='accepted',provider_id=p_provider_id,accepted_at=now(),
      lease_token=null,lease_until=null,last_error=null where id=p_id;
    perform private.hc_reconcile_email_delivery(p_provider_id);
  elsif p_result='retry' then
    update private.hc_email_outbox set state=case when first_attempt_at<=now()-interval '23 hours' then 'reconcile' else 'retry' end,
      last_error=left(coalesce(p_error,'PROVIDER_RETRY'),100),lease_token=null,lease_until=null,
      next_attempt_at=now()+make_interval(secs=>least(3600,30*power(2,least(attempts,7))::int)) where id=p_id;
  elsif p_result='failed' then
    update private.hc_email_outbox set state='failed',last_error=left(coalesce(p_error,'PROVIDER_FAILED'),100),
      lease_token=null,lease_until=null where id=p_id;
  else
    raise exception 'EMAIL_RESULT_INVALID';
  end if;
  return true;
end $$;
revoke all on function public.hc_finish_email(uuid,uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.hc_finish_email(uuid,uuid,text,text,text) to service_role;

-- Only the server endpoint that verifies Resend's signature calls this RPC.
create function public.hc_record_email_event(p_event_id text,p_provider_id text,p_type text,p_time timestamptz)
returns boolean language plpgsql security definer set search_path='' as $$
declare inserted integer;
begin
  insert into private.hc_email_provider_events(event_id,provider_id,event_type,occurred_at)
  values(p_event_id,p_provider_id,p_type,p_time) on conflict do nothing;
  get diagnostics inserted = row_count;
  perform private.hc_reconcile_email_delivery(p_provider_id);
  return inserted=1;
end $$;
revoke all on function public.hc_record_email_event(text,text,text,timestamptz) from public,anon,authenticated;
grant execute on function public.hc_record_email_event(text,text,text,timestamptz) to service_role;
-- The configuration is empty at installation. A single high-entropy test
-- token is configured separately. No public client gets the test token.
create table private.hc_email_recette_config (
  singleton boolean primary key default true check(singleton),
  email text not null check(email='helixcarpro+qa-mail-v44-2031@gmail.com'),
  token_hash text not null check(token_hash ~ '^[0-9a-f]{64}$'),
  request_id uuid,
  expires_at timestamptz not null
);
alter table private.hc_email_recette_config enable row level security;
revoke all on private.hc_email_recette_config from public,anon,authenticated;

create function public.hc_creer_demande_recette_mail(p_demande jsonb,p_vehicules jsonb,p_cle_creation text,p_cle_reclamation text,p_token text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare cfg private.hc_email_recette_config%rowtype;
        dossier public.clients%rowtype; r jsonb; v_id uuid; ref text; mail_count int;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then raise exception 'HC_RECETTE_NON_AUTORISEE'; end if;
  select * into cfg from private.hc_email_recette_config
   where singleton and expires_at>now() and token_hash=encode(extensions.digest(p_token,'sha256'),'hex') for update;
  if not found or lower(p_demande->>'email') is distinct from cfg.email then
    raise exception 'HC_RECETTE_NON_AUTORISEE';
  end if;
  v_id:=(p_demande->>'id')::uuid;
  if v_id is null or p_demande->>'type_service' not in ('convoyage','stockage','convoyage_stockage','nettoyage','professionnel') then
    raise exception 'HC_RECETTE_DEMANDE_INVALIDE';
  end if;
  if cfg.request_id is not null and cfg.request_id<>v_id then raise exception 'HC_RECETTE_DEJA_UTILISEE'; end if;
  if cfg.request_id is null and exists(select 1 from public.clients where id=v_id) then raise exception 'HC_RECETTE_HISTORIQUE_INTERDIT';end if;
  -- Existing RPC retains all account, creation-secret and vehicle checks.
  r:=public.creer_demande_avec_vehicules(p_demande,p_vehicules,p_cle_creation,p_cle_reclamation);
  if (r->>'id')::uuid is distinct from v_id or nullif(r->>'numero_client','') is null then raise exception 'HC_RECETTE_REPONSE_INVALIDE';end if;
  select * into strict dossier from public.clients where id=v_id and lower(email)=cfg.email;
  ref:=dossier.numero_client;
  if ref is distinct from r->>'numero_client' then raise exception 'HC_RECETTE_REFERENCE_INVALIDE';end if;
  if cfg.request_id is null then
    update private.hc_email_recette_config set request_id=v_id where singleton;
    perform private.hc_enqueue_email('qa-confirmation/'||v_id,'qa_client_confirmation',v_id,cfg.email,jsonb_build_object(
      'from','HelixCar <devis@helixcar.fr>','to',jsonb_build_array(cfg.email),
      'subject','[TEST] Votre demande HelixCar est enregistrée — '||ref,
      'text','Bonjour, merci d’avoir choisi HelixCar ! Votre demande de test '||ref||' est enregistrée. Ceci est un e-mail de recette : aucune prestation, aucun paiement ni déplacement à effectuer.'));
    perform private.hc_enqueue_email('qa-admin/'||v_id,'qa_admin_demande',v_id,cfg.email,jsonb_build_object(
      'from','HelixCar <devis@helixcar.fr>','to',jsonb_build_array(cfg.email),
      'subject','[TEST ADMIN] Nouvelle demande HelixCar — '||ref,
      'text','Une demande de recette '||ref||' a été enregistrée. Aucun client réel contacté. Aucun devis ni paiement à traiter pour ce test.'));
  end if;
  select count(*) into mail_count from private.hc_email_outbox where entity_id=v_id;
  if mail_count<>2 then raise exception 'HC_RECETTE_FILE_INCOMPLETE';end if;
  return r||jsonb_build_object('mail_recette_serveur',true);
end $$;
revoke all on function public.hc_creer_demande_recette_mail(jsonb,jsonb,text,text,text) from public;
grant execute on function public.hc_creer_demande_recette_mail(jsonb,jsonb,text,text,text) to anon,authenticated;

-- Strict admin-only status. No secrets, payloads, recipient or personal data exposed.
create function public.hc_email_recette_etat_admin()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if auth.uid() is null or not public.est_admin() then raise exception 'HC_NON_AUTORISE';end if;
  return coalesce((select jsonb_agg(jsonb_build_object('reference',c.numero_client,'type',q.event_type,'etat',q.state,'remise',q.delivery,'tentatives',q.attempts,'cree_le',q.created_at,'accepte_le',q.accepted_at,'remise_le',q.delivery_at,'erreur',coalesce(q.last_error,q.delivery_check_error)) order by q.created_at,q.event_type)
    from private.hc_email_outbox q join public.clients c on c.id=q.entity_id),'[]'::jsonb);
end $$;
revoke all on function public.hc_email_recette_etat_admin() from public,anon;
grant execute on function public.hc_email_recette_etat_admin() to authenticated;

-- The initial QA status check uses provider retrieval, not a broad webhook.
create function public.hc_email_recette_delivery_due()
returns jsonb language sql security definer set search_path='' as $$
 with due as (
   select id from private.hc_email_outbox where state='accepted' and delivery in ('unknown','sent','delayed')
     and accepted_at>now()-interval '24 hours' and (last_delivery_check is null or last_delivery_check<now()-interval '55 seconds')
     order by accepted_at limit 10 for update skip locked
 ), updated as (
   update private.hc_email_outbox q set last_delivery_check=now() from due where q.id=due.id
     returning q.provider_id,q.id
 )
 select coalesce(jsonb_agg(to_jsonb(updated)),'[]'::jsonb) from updated;
$$;
revoke all on function public.hc_email_recette_delivery_due() from public,anon,authenticated;
grant execute on function public.hc_email_recette_delivery_due() to service_role;
create function public.hc_email_recette_delivery_error(p_id uuid,p_error text)
returns void language sql security definer set search_path='' as $$
 update private.hc_email_outbox set delivery_check_error=left(p_error,100) where id=p_id and state='accepted';
$$;
revoke all on function public.hc_email_recette_delivery_error(uuid,text) from public,anon,authenticated;
grant execute on function public.hc_email_recette_delivery_error(uuid,text) to service_role;
-- Worker authentication follows the existing storage-worker pattern.
do $$ begin
 if not exists(select 1 from vault.secrets where name='hc_email_recette_worker_token_v44') then
  perform vault.create_secret(encode(extensions.gen_random_bytes(32),'hex'),'hc_email_recette_worker_token_v44');
 end if;
end $$;
create function public.hc_verifier_email_recette_worker(p_token text) returns boolean
language sql stable security definer set search_path='' as $$
 select coalesce(length(p_token)=64 and exists(select 1 from vault.decrypted_secrets
 where name='hc_email_recette_worker_token_v44' and decrypted_secret=p_token),false);
$$;
revoke all on function public.hc_verifier_email_recette_worker(text) from public,anon,authenticated;
grant execute on function public.hc_verifier_email_recette_worker(text) to service_role;
select cron.schedule('helixcar-mails-recette-v44','* * * * *',$cron$
 select net.http_post(
 url:='https://zsetmqnmmupqbkgqbjbo.supabase.co/functions/v1/hc-email-recette-worker',
 headers:=jsonb_build_object('Content-Type','application/json','x-hc-email-worker',
 (select decrypted_secret from vault.decrypted_secrets where name='hc_email_recette_worker_token_v44')),
 body:='{}'::jsonb,timeout_milliseconds:=30000)
 where exists(select 1 from private.hc_email_outbox where
 (state in('pending','retry','sending') and next_attempt_at<=now() and (lease_until is null or lease_until<=now()))
 or (state='accepted' and delivery in('unknown','sent','delayed') and accepted_at>now()-interval '24 hours'
 and (last_delivery_check is null or last_delivery_check<now()-interval '55 seconds')));
$cron$);
