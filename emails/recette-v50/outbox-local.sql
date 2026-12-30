-- Prototype in isolated database only. Not a deployed migration.
-- Transactional outbox: one event/recipient, immutable payload and stable key.
create schema if not exists private;
create table private.hc_email_outbox (
  id uuid primary key default gen_random_uuid(),
  event_key text not null unique check(length(event_key) between 1 and 200),
  event_type text not null,
  entity_id uuid not null,
  recipient text not null check(length(recipient) between 3 and 320),
  payload jsonb not null check(jsonb_typeof(payload)='object')
    check (coalesce(jsonb_typeof(payload->'to')='array' and jsonb_array_length(payload->'to')=1 and payload->'to'->>0=recipient,false)),
  state text not null default 'pending' check(state in ('pending','sending','retry','accepted','failed','reconcile')),
  delivery text not null default 'unknown' check(delivery in ('unknown','sent','delayed','delivered','bounced','complained','failed','suppressed')),
  provider_id text unique,
  created_at timestamptz not null default now(),
  first_attempt_at timestamptz,
  attempts integer not null default 0,
  attempt_limit integer not null default 4 check(attempt_limit between 1 and 10),
  next_attempt_at timestamptz not null default now(),
  lease_token uuid,
  lease_until timestamptz,
  accepted_at timestamptz,
  last_error text,
  delivery_at timestamptz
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
  update private.hc_email_outbox set state='retry',last_error='LEASE_EXPIRED',lease_token=null,lease_until=null,next_attempt_at='infinity'
  where state='sending' and lease_until<=now() and attempts>=attempt_limit;
  return query
    with candidates as (
      select id from private.hc_email_outbox
      where state in('pending','sending','retry') and next_attempt_at<=now() and attempts<attempt_limit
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
      next_attempt_at=case when attempts>=attempt_limit then 'infinity'::timestamptz else now()+make_interval(secs=>least(3600,30*power(2,least(attempts,7))::int)) end where id=p_id;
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
