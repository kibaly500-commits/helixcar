-- V50: isolated recipe; not applied to the shared Supabase project.
-- An expected mail is separate from the transport row. Only server-owned
-- committed business events may create or change an expectation.
create table private.hc_mail_expected (
 id uuid primary key default gen_random_uuid(),
 event_key text not null unique,
 template_id text not null,
 reference text not null,
 entity_id uuid not null,
 recipient_role text not null check(recipient_role in ('client','partenaire','admin','prospect','parrain','filleul')),
 recipient text not null,
 route text not null check(route in ('resend','auth','devis','partenaire','stockage','contract')),
 payload jsonb,
 created_at timestamptz not null default now(),
 valid_until timestamptz,
 obsolete_at timestamptz,
 exclusive_transport boolean not null default false,
 check(route='resend' or payload is null),
 check(payload is null or (jsonb_typeof(payload->'to')='array' and jsonb_array_length(payload->'to')=1 and payload->'to'->>0=recipient))
);
alter table private.hc_mail_expected enable row level security;
revoke all on private.hc_mail_expected from public,anon,authenticated;
create table private.hc_mail_actions (
 id uuid primary key default gen_random_uuid(),
 expected_id uuid not null references private.hc_mail_expected(id),
 operation_key uuid not null unique,
 requested_by uuid not null,
 action text not null,
 outcome text not null,
 source_job uuid,
 created_at timestamptz not null default now()
);
alter table private.hc_mail_actions enable row level security;
revoke all on private.hc_mail_actions from public,anon,authenticated;

-- Adapters record their outcome without passing their sensitive payloads or
-- authentication links into this central registry.
create table private.hc_mail_special_outcomes(
 expected_id uuid primary key references private.hc_mail_expected(id),
 state text not null check(state in ('pending','sending','retry','accepted','failed','reconcile')),
 delivery text not null check(delivery in ('unknown','sent','delayed','delivered','bounced','complained','failed','suppressed')),
 accepted_at timestamptz,
 checked_at timestamptz not null default now(),
 provider_id text,
 attempts integer not null default 0
);
alter table private.hc_mail_special_outcomes enable row level security;
revoke all on private.hc_mail_special_outcomes from public,anon,authenticated;

create function private.hc_mail_expect(p_key text,p_template text,p_ref text,p_entity uuid,p_role text,p_recipient text,p_route text,p_payload jsonb,p_exclusive boolean,p_expires timestamptz default null)
returns uuid language plpgsql security invoker set search_path='' as $$
declare v uuid;
begin
 if nullif(btrim(p_key),'') is null or nullif(btrim(p_ref),'') is null or p_recipient !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'INVALID_EXPECTATION';end if;
 insert into private.hc_mail_expected(event_key,template_id,reference,entity_id,recipient_role,recipient,route,payload,exclusive_transport,valid_until)
 values(p_key,p_template,p_ref,p_entity,p_role,p_recipient,p_route,p_payload,p_exclusive,p_expires)
 on conflict(event_key) do nothing returning id into v;
 if v is null then
  select id into v from private.hc_mail_expected where event_key=p_key and template_id=p_template and reference=p_ref and entity_id=p_entity and recipient_role=p_role and recipient=p_recipient and route=p_route and payload is not distinct from p_payload and exclusive_transport=p_exclusive and valid_until is not distinct from p_expires;
  if v is null then raise exception 'EXPECTATION_CONFLICT';end if;
 end if;
 return v;
end $$;
revoke all on function private.hc_mail_expect(text,text,text,uuid,text,text,text,jsonb,boolean,timestamptz) from public,anon,authenticated;

-- This decision is calculated from the server state, never from a browser
-- supplied email address, template body, status or provider ID.
create function private.hc_mail_retry_policy(p_id uuid) returns text
language plpgsql stable security invoker set search_path='' as $$
declare e private.hc_mail_expected%rowtype; q private.hc_email_outbox%rowtype; s private.hc_mail_special_outcomes%rowtype;
begin
 select * into e from private.hc_mail_expected where id=p_id;
 if not found then return 'INTROUVABLE';end if;
 if e.obsolete_at is not null or (e.valid_until is not null and e.valid_until<=now()) then return 'DOSSIER_OBSOLETE';end if;
 if not e.exclusive_transport then return 'VERIFIER_ANCIEN_ENVOI';end if;
 if e.route<>'resend' then
   select * into s from private.hc_mail_special_outcomes where expected_id=e.id;
   if s.delivery in ('bounced','complained','suppressed') then return 'VERIFIER_DESTINATAIRE';end if;
   if s.delivery='delivered' then return 'DEJA_RECU';end if;
   if s.state in ('accepted','sending','reconcile') then return 'VERIFIER_PRESTATAIRE';end if;
   return 'PROCEDURE_'||upper(e.route);
 end if;
 if e.payload is null then return 'PREPARER_MODELE';end if;
 select * into q from private.hc_email_outbox where event_key=e.event_key;
 if not found then return 'CREER_ENVOI_MANQUANT';end if;
 if q.delivery in ('bounced','complained','suppressed') then return 'VERIFIER_DESTINATAIRE';end if;
 if q.delivery='delivered' then return 'DEJA_RECU';end if;
 if q.provider_id is not null or q.state in ('accepted','reconcile') then return 'VERIFIER_PRESTATAIRE';end if;
 if q.state='sending' then return 'EN_COURS';end if;
 if q.first_attempt_at is not null and q.first_attempt_at<=now()-interval '23 hours' then return 'VERIFIER_PRESTATAIRE';end if;
 if q.state='pending' then return 'EN_FILE';end if;
 if q.attempts>=10 then return 'VERIFIER_PRESTATAIRE';end if;
 if q.state='retry' then return 'RELANCER_MEME_ENVOI';end if;
 -- Only explicit provider rejection known to be repairable, never invalid
 -- recipients, blocks, complaints or unknown results.
 if q.state='failed' and q.last_error in ('HTTP_401','HTTP_403','EMAIL_CONFIGURATION_MISSING') then return 'RELANCER_APRES_CORRECTION';end if;
 return 'VERIFIER_ERREUR';
end $$;
revoke all on function private.hc_mail_retry_policy(uuid) from public,anon,authenticated;

create function public.hc_mail_admin_retry(p_id uuid,p_operation uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare e private.hc_mail_expected%rowtype; q private.hc_email_outbox%rowtype; a private.hc_mail_actions%rowtype; code text; job uuid;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'NON_AUTORISE' using errcode='42501';end if;
 if p_operation is null then raise exception 'INVALID_OPERATION';end if;
 select * into e from private.hc_mail_expected where id=p_id for update;
 if not found then return jsonb_build_object('ok',false,'code','INTROUVABLE');end if;
 select * into a from private.hc_mail_actions where operation_key=p_operation;
 if found then
   if a.expected_id<>p_id then raise exception 'OPERATION_CONFLICT';end if;
   return jsonb_build_object('ok',a.outcome='EN_FILE','code',a.outcome);
 end if;
 select * into q from private.hc_email_outbox where event_key=e.event_key for update;
 code:=private.hc_mail_retry_policy(p_id);
 if code='CREER_ENVOI_MANQUANT' then
   job:=private.hc_enqueue_email(e.event_key,e.template_id,e.entity_id,e.recipient,e.payload);
   code:='EN_FILE';
 elsif code in ('RELANCER_MEME_ENVOI','RELANCER_APRES_CORRECTION') then
   -- Keep exact payload and provider idempotency key (UUID). Never reset attempts.
   update private.hc_email_outbox set state='pending',next_attempt_at=now(),lease_until=null,lease_token=null,attempt_limit=greatest(attempt_limit,attempts+1) where id=q.id;
   job:=q.id;code:='EN_FILE';
 elsif code='EN_FILE' then job:=q.id;
 end if;
 insert into private.hc_mail_actions(expected_id,operation_key,requested_by,action,outcome,source_job)
 values(p_id,p_operation,auth.uid(),'relance_admin',code,job);
 return jsonb_build_object('ok',code='EN_FILE','code',code);
end $$;
revoke all on function public.hc_mail_admin_retry(uuid,uuid) from public,anon;
grant execute on function public.hc_mail_admin_retry(uuid,uuid) to authenticated;

create function public.hc_mail_admin_tracking() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'NON_AUTORISE' using errcode='42501';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'reference',e.reference,'type',e.template_id,'destinataire',e.recipient_role,'etat',coalesce(q.state,s.state,'missing'),'remise',coalesce(q.delivery,s.delivery,'unknown'),'tentatives',coalesce(q.attempts,s.attempts,0),'cree_le',e.created_at,'accepte_le',coalesce(q.accepted_at,s.accepted_at),'action',private.hc_mail_retry_policy(e.id)) order by e.created_at desc,e.id)
 from private.hc_mail_expected e left join private.hc_email_outbox q on q.event_key=e.event_key left join private.hc_mail_special_outcomes s on s.expected_id=e.id where e.obsolete_at is null),'[]'::jsonb);
end $$;
revoke all on function public.hc_mail_admin_tracking() from public,anon;
grant execute on function public.hc_mail_admin_tracking() to authenticated;
