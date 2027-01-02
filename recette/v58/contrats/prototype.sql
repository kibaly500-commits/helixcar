-- ISOLATED PGLITE RECEIPT ONLY. Never apply this to real Supabase.
-- The schema has no public grants and no actual, legally usable signature status.
create schema hc_contract_recette;
revoke all on schema hc_contract_recette from public;
set search_path = hc_contract_recette, pg_catalog;
create table configuration (
  id boolean primary key default true check(id),
  mode text not null default 'off' check(mode in ('off','simulation')),
  started_at timestamptz,
  simulation_only boolean not null default true check(simulation_only)
);
insert into configuration default values;
create table versions(
 id uuid primary key default gen_random_uuid(),
 code text not null unique,
 audience text not null check(audience in ('client','partenaire')),
 scope text not null,
 pdf bytea not null check(octet_length(pdf)>0),
 hash text generated always as (encode(sha256(pdf),'hex')) stored,
 annex_catalog jsonb not null check(jsonb_typeof(annex_catalog)='array'),
 status text not null default 'draft' check(status in ('draft','active_simulation','retired_simulation')),
 created_at timestamptz not null default clock_timestamp()
);
create unique index uniq_active on versions(audience,scope) where status='active_simulation';
create table review(
 version_id uuid references versions(id), category text check(category in ('legal','insurance','domiciliation','accounting','signature_provider')) ,
 evidence text not null check(length(btrim(evidence))>0), reviewer_reference text not null check(length(btrim(reviewer_reference))>0),
 reviewed_at timestamptz not null default clock_timestamp(),
 simulation boolean not null default true check(simulation),
 primary key(version_id,category)
);
create table subjects(
 user_id uuid primary key,
 role text not null check(role in ('client','partenaire')),
 subject_id uuid not null unique,
 identity_snapshot jsonb not null check(jsonb_typeof(identity_snapshot)='object'),
 qualified_scopes text[] not null default '{}',
 enabled boolean not null default true
);
create table quote_fixture(
 id uuid primary key, version integer not null check(version>0), client_id uuid not null references subjects(subject_id),
 scope text not null, created_at timestamptz not null default clock_timestamp(),
 unique(id,version)
);
create table mission_fixture(
 id uuid primary key, scope text not null,
 confirmed_partner uuid references subjects(subject_id), contract_acceptance uuid,
 payment_confirmed boolean not null default false
);
create table offers(
 id uuid primary key default gen_random_uuid(),
 version_id uuid not null references versions(id),
 user_id uuid not null references subjects(user_id),
 subject_id uuid not null references subjects(subject_id),
 audience text not null, scope text not null,
 context_key text not null,
 created_at timestamptz not null default clock_timestamp(),
 unique(version_id,subject_id,context_key)
);
create table acceptances(
 id uuid primary key default gen_random_uuid(),
 offer_id uuid not null unique references offers(id),
 version_id uuid not null references versions(id),
 subject_id uuid not null references subjects(subject_id),
 user_id uuid not null references subjects(user_id),
 context_key text not null,
 signed_hash text not null,
 identity_snapshot jsonb not null,
 consent_statement text not null,
 provider_event_id text not null unique,
 proof_at timestamptz not null,
 accepted_at timestamptz not null default clock_timestamp(),
 status text not null default 'simulation_only' check(status='simulation_only')
);
alter table mission_fixture add foreign key(contract_acceptance) references acceptances(id);
create table copy_outbox(
 id uuid primary key default gen_random_uuid(),
 acceptance_id uuid not null unique references acceptances(id),
 kind text not null default 'contract.copy.prepared.simulation' check(kind='contract.copy.prepared.simulation'),
 created_at timestamptz not null default clock_timestamp(),
 state text not null default 'local_only' check(state='local_only')
);
create table quote_gate_snapshot(
 quote_id uuid not null,
 quote_version integer not null,
 acceptance_id uuid not null references acceptances(id),
 created_at timestamptz not null default clock_timestamp(),
 primary key(quote_id,quote_version)
);
-- Immutable evidence; only status of version may change via the release routine.
create function protect_version() returns trigger language plpgsql set search_path=hc_contract_recette,pg_catalog as $$
begin
 if tg_op='DELETE' then raise exception 'immutable contract'; end if;
 if (new.id,new.code,new.audience,new.scope,new.pdf,new.annex_catalog,new.created_at)
  is distinct from (old.id,old.code,old.audience,old.scope,old.pdf,old.annex_catalog,old.created_at)
 then raise exception 'immutable contract'; end if; return new;
end $$;
create trigger immutable_version before update or delete on versions for each row execute function protect_version();
create function protect_history() returns trigger language plpgsql set search_path=hc_contract_recette,pg_catalog as $$begin raise exception 'immutable evidence'; end$$;
create trigger immutable_acceptance before update or delete on acceptances for each row execute function protect_history();
create trigger immutable_offer before update or delete on offers for each row execute function protect_history();
create trigger immutable_copy before update or delete on copy_outbox for each row execute function protect_history();
create trigger immutable_snapshot before update or delete on quote_gate_snapshot for each row execute function protect_history();
create trigger immutable_review before update or delete on review for each row execute function protect_history();
create function activate_simulation(p_id uuid) returns void language plpgsql set search_path=hc_contract_recette,pg_catalog as $$
declare v versions%rowtype;
begin
 select * into v from versions where id=p_id for update;
 if not found or v.status<>'draft' then raise exception 'draft required';end if;
 if (select count(*) from review where version_id=p_id)<>5 then raise exception 'missing independent reviews';end if;
 perform pg_advisory_xact_lock(hashtextextended(v.audience||':'||v.scope,0));
 update versions set status='retired_simulation' where audience=v.audience and scope=v.scope and status='active_simulation';
 update versions set status='active_simulation' where id=p_id;
end$$;
create function start_simulation() returns void language plpgsql set search_path=hc_contract_recette,pg_catalog as $$
begin
 if not exists(select 1 from versions where status='active_simulation' and audience='client')
 or not exists(select 1 from versions where status='active_simulation' and audience='partenaire')
 then raise exception 'approved fixtures missing'; end if;
 update configuration set mode='simulation',started_at=coalesce(started_at,clock_timestamp()) where id;
end$$;
-- Called with identity verified by the SERVER, never forwarded from an untrusted request body.
create function resolve_subject(p_user uuid,p_role text) returns subjects language plpgsql stable set search_path=hc_contract_recette,pg_catalog as $$
declare s subjects%rowtype;
begin select * into s from subjects where user_id=p_user and role=p_role and enabled; if not found then raise exception 'identity or role unavailable'; end if; return s;end$$;
-- Client context quote-id:version from trusted SQL. Partner frame per qualified scope (not mission acceptance).
create function offer(p_user uuid,p_role text,p_quote uuid,p_scope text) returns jsonb language plpgsql set search_path=hc_contract_recette,pg_catalog as $$
declare s subjects%rowtype; q quote_fixture%rowtype; v versions%rowtype; o offers%rowtype; k text; sc text;
begin
 if (select mode from configuration where id)<>'simulation' then raise exception 'contracts disabled'; end if;
 s:=resolve_subject(p_user,p_role);
 if p_role='client' then
 select * into q from quote_fixture where id=p_quote and client_id=s.subject_id;
 if not found then raise exception 'quote unavailable';end if;
 k:=q.id||':'||q.version;sc:=q.scope;
 else
 if p_quote is not null or p_scope is null or not(p_scope=any(s.qualified_scopes)) then raise exception 'scope unavailable';end if;
 sc:=p_scope;k:='framework:'||sc;
 end if;
 select * into v from versions where audience=p_role and scope=sc and status='active_simulation' for share;
 if not found then raise exception 'no approved document';end if;
 insert into offers(version_id,user_id,subject_id,audience,scope,context_key) values(v.id,p_user,s.subject_id,p_role,sc,k) on conflict(version_id,subject_id,context_key) do nothing;
 select * into o from offers where version_id=v.id and subject_id=s.subject_id and context_key=k;
 return jsonb_build_object('offer_id',o.id,'version_code',v.code,'hash',v.hash,'context',k,'pdf_hex',encode(v.pdf,'hex'),'annexes',v.annex_catalog,'simulation',true);
end$$;
create function accept(p_user uuid,p_offer uuid,p_hash text,p_explicit boolean,p_statement text,p_provider_event text,p_proof_at timestamptz) returns uuid language plpgsql set search_path=hc_contract_recette,pg_catalog as $$
declare o offers%rowtype;v versions%rowtype;s subjects%rowtype;a acceptances%rowtype;q quote_fixture%rowtype;
begin
 if (select mode from configuration where id)<>'simulation' then raise exception 'contracts disabled';end if;
 select * into o from offers where id=p_offer and user_id=p_user for update;
 if not found then raise exception 'offer unavailable';end if;
 s:=resolve_subject(p_user,o.audience);
 if s.subject_id<>o.subject_id then raise exception 'signer mismatch';end if;
 select * into v from versions where id=o.version_id for share;
 if v.hash is distinct from p_hash then raise exception 'document hash mismatch';end if;
 if p_explicit is distinct from true or p_statement<>'J’accepte explicitement ce document de simulation' then raise exception 'explicit consent required';end if;
 if p_provider_event is null or p_provider_event not like 'recette:%' or p_proof_at is null or p_proof_at<clock_timestamp()-interval '5 minutes' or p_proof_at>clock_timestamp()+interval '5 seconds' then raise exception 'fresh simulated proof required';end if;
 select * into a from acceptances where offer_id=o.id;
 if found then
 if a.provider_event_id<>p_provider_event then raise exception 'conflicting replay';end if;
 return a.id;
 end if;
 if v.status<>'active_simulation' then raise exception 'version superseded';end if;
 if o.audience='client' then
 select * into q from quote_fixture where id=split_part(o.context_key,':',1)::uuid and client_id=s.subject_id;
 if not found or q.version::text<>split_part(o.context_key,':',2) then raise exception 'quote version superseded';end if;
 elsif not(o.scope=any(s.qualified_scopes)) then raise exception 'scope unavailable';end if;
 insert into acceptances(offer_id,version_id,subject_id,user_id,context_key,signed_hash,identity_snapshot,consent_statement,provider_event_id,proof_at)
 values(o.id,v.id,s.subject_id,p_user,o.context_key,v.hash,s.identity_snapshot,p_statement,p_provider_event,p_proof_at) returning id into a.id;
 insert into copy_outbox(acceptance_id) values(a.id);
 return a.id;
end$$;
create function own_copy(p_user uuid,p_acceptance uuid) returns jsonb language plpgsql set search_path=hc_contract_recette,pg_catalog as $$
declare a acceptances%rowtype;v versions%rowtype;
begin
 select * into a from acceptances where id=p_acceptance and user_id=p_user;
 if not found then raise exception 'copy unavailable';end if;
 select * into v from versions where id=a.version_id;
 return jsonb_build_object('acceptance_id',a.id,'hash',a.signed_hash,'version',v.code,'accepted_at',a.accepted_at,'context',a.context_key,'pdf_hex',encode(v.pdf,'hex'),'annexes',v.annex_catalog,'status','simulation_only');
end$$;
-- Called transactionally on quote checkout admission; preserve a locked, previously admitted checkout.
-- Old quotes need explicit grandfathering if desired in real rollout; no retroactively fabricated acceptance.
create function guard_checkout(p_user uuid,p_quote uuid) returns text language plpgsql set search_path=hc_contract_recette,pg_catalog as $$
declare q quote_fixture%rowtype;s subjects%rowtype; a acceptances%rowtype;
begin
 s:=resolve_subject(p_user,'client');
 select * into q from quote_fixture where id=p_quote and client_id=s.subject_id for update;
 if not found then raise exception 'quote unavailable';end if;
 if (select mode from configuration where id)='off' then return 'existing_flow_off';end if;
 if exists(select 1 from quote_gate_snapshot where quote_id=q.id and quote_version=q.version) then return 'admitted_simulation';end if;
 select aa.* into a from acceptances aa join versions v on v.id=aa.version_id
 where aa.subject_id=s.subject_id and aa.context_key=q.id||':'||q.version and v.audience='client' and v.scope=q.scope and v.status='active_simulation';
 if not found then raise exception 'client approval of current quote and agreement required';end if;
 insert into quote_gate_snapshot(quote_id,quote_version,acceptance_id) values(q.id,q.version,a.id);
 return 'admitted_simulation';
end$$;
-- Trusted assignment path derives mission scope from the locked mission row (not from request).
create function assign(p_partner_subject uuid,p_mission uuid) returns text language plpgsql set search_path=hc_contract_recette,pg_catalog as $$
declare m mission_fixture%rowtype;s subjects%rowtype;a acceptances%rowtype;
begin
 select * into m from mission_fixture where id=p_mission for update;
 if not found or not m.payment_confirmed then raise exception 'unavailable or not paid';end if;
 if m.confirmed_partner is not null then
 if m.confirmed_partner=p_partner_subject then return 'already_assigned'; end if;
 raise exception 'already assigned';
 end if;
 select * into s from subjects where subject_id=p_partner_subject and role='partenaire' and enabled;
 if not found or not(m.scope=any(s.qualified_scopes)) then raise exception 'partner not qualified';end if;
 if (select mode from configuration where id)='simulation' then
 select aa.* into a from acceptances aa join versions v on v.id=aa.version_id
 where aa.subject_id=s.subject_id and aa.context_key='framework:'||m.scope and v.audience='partenaire' and v.scope=m.scope and v.status='active_simulation';
 if not found then raise exception 'partner approval required';end if;
 end if;
 update mission_fixture set confirmed_partner=s.subject_id,contract_acceptance=a.id where id=m.id;
 return 'assigned_simulation';
end$$;
-- Close all access. Only a dedicated trusted DB server role may call narrow functions (proposed production adapter; no browser DB grants).
revoke all on all tables in schema hc_contract_recette from public;
revoke all on all functions in schema hc_contract_recette from public;
reset search_path;
