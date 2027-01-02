-- STAGING ONLY. Verified against column names and notification transitions on the actual HelixCar project.
-- Durable source candidates, not send authorization. Default OFF. No live migration.
create schema if not exists private;
create table private.hc_mail_source_flags_v56 (
 singleton boolean primary key default true check(singleton),enabled boolean not null default false
);
insert into private.hc_mail_source_flags_v56 default values;
alter table private.hc_mail_source_flags_v56 enable row level security;
revoke all on private.hc_mail_source_flags_v56 from public,anon,authenticated;

create table private.hc_mail_source_events_v56 (
 id uuid primary key default gen_random_uuid(),
 event_key text not null unique,
 template_id text not null,
 source_table text not null check(source_table in ('devis','missions')),
 source_id uuid not null,
 client_id uuid not null,
 partenaire_id uuid,
 recipient_role text not null check(recipient_role in ('client','admin','partenaire')),
 source_version integer,
 observed_at timestamptz not null default transaction_timestamp(),
 status text not null default 'a_verifier' check(status in ('a_verifier','obsolete')),
 -- Recipient address, amount, document authorization and secure link are resolved from
 -- their authorized source record; this table contains no browser-supplied payload.
 check (recipient_role<>'partenaire' or partenaire_id is not null)
);
alter table private.hc_mail_source_events_v56 enable row level security;
revoke all on private.hc_mail_source_events_v56 from public,anon,authenticated;
create function private.hc_mail_source_append_v56(p_key text,p_template text,p_source text,p_id uuid,p_client uuid,p_partner uuid,p_role text,p_version integer)
returns void language sql security invoker set search_path='' as $$
 insert into private.hc_mail_source_events_v56(event_key,template_id,source_table,source_id,client_id,partenaire_id,recipient_role,source_version)
 values(p_key,p_template,p_source,p_id,p_client,p_partner,p_role,p_version)
 on conflict(event_key) do nothing;
$$;
revoke all on function private.hc_mail_source_append_v56(text,text,text,uuid,uuid,uuid,text,integer) from public,anon,authenticated;

create function private.hc_mail_observe_devis_v56() returns trigger
language plpgsql security definer set search_path='' as $$
declare k text:='devis/'||new.id::text;
begin
 if not exists(select 1 from private.hc_mail_source_flags_v56 where singleton and enabled) then return new; end if;
 if new.client_id is null or nullif(new.reference,'') is null then return new; end if;
 if new.version_envoyee is not null and new.version_envoyee is distinct from old.version_envoyee and new.pdf_path is not null and new.snapshot_devis is not null then
   -- Legacy quote transport must be reconciled, PDFs frozen, no generic automatic re-send.
   perform private.hc_mail_source_append_v56(k||'/envoi/'||new.version_envoyee,
     case when old.version_envoyee is null then 'quote' else 'quote_revised' end,'devis',new.id,new.client_id,null,'client',new.version_envoyee);
 end if;
 if new.date_acceptation is not null and new.date_acceptation is distinct from old.date_acceptation and new.version_acceptee=new.version_envoyee then
   perform private.hc_mail_source_append_v56(k||'/acceptation/'||new.version_acceptee,'quote_accepted','devis',new.id,new.client_id,null,'admin',new.version_acceptee);
 end if;
 if new.expire_le is not null and old.expire_le is distinct from new.expire_le and new.date_acceptation is null and new.version_envoyee is not null then
   perform private.hc_mail_source_append_v56(k||'/expiration/'||new.version_envoyee,'quote_expired','devis',new.id,new.client_id,null,'client',new.version_envoyee);
 end if;
 if new.paiement_statut='paye' and (old.paiement_statut is distinct from 'paye' or old.paiement_confirme_le is null) and new.paiement_confirme_le is not null and new.version_acceptee is not null then
   perform private.hc_mail_source_append_v56(k||'/paiement/'||new.version_acceptee||'/client','payment_client','devis',new.id,new.client_id,null,'client',new.version_acceptee);
   perform private.hc_mail_source_append_v56(k||'/paiement/'||new.version_acceptee||'/admin','payment_admin','devis',new.id,new.client_id,null,'admin',new.version_acceptee);
 end if;
 return new;
end $$;
revoke all on function private.hc_mail_observe_devis_v56() from public,anon,authenticated;
create trigger hc_mail_observe_devis_v56 after update on public.devis for each row execute function private.hc_mail_observe_devis_v56();

create function private.hc_mail_observe_mission_v56() returns trigger
language plpgsql security definer set search_path='' as $$
declare before_status text; before_partner uuid; k text:='mission/'||new.id::text; version_key text;
begin
 if not exists(select 1 from private.hc_mail_source_flags_v56 where singleton and enabled) then return new; end if;
 if new.client_id is null or nullif(new.reference,'') is null then return new; end if;
 if tg_op='UPDATE' then before_status:=old.statut;before_partner:=old.convoyeur_id; end if;
 if new.convoyeur_id is not null and new.statut in ('acceptee','en_cours','restitution_requise','restitution_en_cours')
 and (new.convoyeur_id is distinct from before_partner or coalesce(before_status,'') in ('brouillon','en_attente')) then
  -- Event for one confirmed business transition; distinct assignment replays
  -- must be reconciled against actual offers/assignment evidence before authorization.
  version_key:=k||'/attribution/'||new.convoyeur_id::text||'/'||extract(epoch from transaction_timestamp())::text;
  perform private.hc_mail_source_append_v56(version_key||'/partenaire','mission_assigned_partner','missions',new.id,new.client_id,new.convoyeur_id,'partenaire',null);
  perform private.hc_mail_source_append_v56(version_key||'/client','mission_assigned_client','missions',new.id,new.client_id,new.convoyeur_id,'client',null);
  perform private.hc_mail_source_append_v56(version_key||'/admin','mission_assigned_admin','missions',new.id,new.client_id,new.convoyeur_id,'admin',null);
 end if;
 if new.statut is distinct from before_status then
   if new.statut='fini' then
      perform private.hc_mail_source_append_v56(k||'/controle','mission_control_admin','missions',new.id,new.client_id,new.convoyeur_id,'admin',null);
   elsif new.statut='terminee' and new.prestation_validee_le is not null then
      -- Rendering remains blocked unless client documents are validated and authorized.
      perform private.hc_mail_source_append_v56(k||'/cloture/client','mission_closed_client','missions',new.id,new.client_id,new.convoyeur_id,'client',null);
      if new.convoyeur_id is not null then
         perform private.hc_mail_source_append_v56(k||'/cloture/'||new.convoyeur_id::text,'mission_closed_partner','missions',new.id,new.client_id,new.convoyeur_id,'partenaire',null);
      end if;
   end if;
 end if;
 return new;
end $$;
revoke all on function private.hc_mail_observe_mission_v56() from public,anon,authenticated;
create trigger hc_mail_observe_mission_v56 after insert or update on public.missions for each row execute function private.hc_mail_observe_mission_v56();
