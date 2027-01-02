-- FUTURE V51 INTEGRATION: staged local fixture, not applied to shared DB.
-- The old mail route stays active until the new server commits the two
-- intentions atomically; an old existing dossier is never backfilled.
create table private.hc_email_routes_v51(
 singleton boolean primary key default true check(singleton),
 mode text not null default 'disabled' check(mode in ('disabled','recette','production')),
 recette_recipient text check(recette_recipient is null or recette_recipient ~ '^helixcarpro\+qa-[a-z0-9-]+@gmail\.com$'),
 admin_recipient text,
 request_enabled boolean not null default false
);
alter table private.hc_email_routes_v51 enable row level security;
revoke all on private.hc_email_routes_v51 from public,anon,authenticated;
insert into private.hc_email_routes_v51(singleton) values(true);
create table private.hc_email_business_intents_v51(
 id uuid primary key default gen_random_uuid(),
 event_key text not null unique,
 template_id text not null check(template_id in ('request_client','request_admin')),
 entity_id uuid not null references public.clients(id),
 recipient_role text not null check(recipient_role in ('client','admin')),
 recipient text not null,
 reference text not null,
 variables jsonb not null,
 mode text not null check(mode in ('recette','production')),
 created_at timestamptz not null default now(),
 check((template_id='request_client' and recipient_role='client') or (template_id='request_admin' and recipient_role='admin'))
);
alter table private.hc_email_business_intents_v51 enable row level security;
revoke all on private.hc_email_business_intents_v51 from public,anon,authenticated;
create or replace function public.hc_creer_demande_mail_v51(p_demande jsonb,p_vehicules jsonb,p_cle_creation text,p_cle_reclamation text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare cfg private.hc_email_routes_v51%rowtype; d public.clients%rowtype; r jsonb; requested_id uuid; actual_id uuid; existed boolean; n int; service_label text; admin_to text; nm text;
begin
 -- Serialize retries to avoid switching providers mid-event.
 begin requested_id:=nullif(p_demande->>'id','')::uuid; exception when others then requested_id:=null;end;
 if requested_id is not null then perform pg_advisory_xact_lock(hashtextextended(requested_id::text,8251));end if;
 r:=public.creer_demande_avec_vehicules(p_demande,p_vehicules,p_cle_creation,p_cle_reclamation);
 -- Existing secured RPC retains all account/creation proof checks. It may
 -- return a new ID rather than disclose an inaccessible existing request.
 actual_id:=(r->>'id')::uuid;
 existed:=coalesce((r->>'deja_existante')::boolean,false);
 if actual_id is null then raise exception 'REFERENCE_INVALIDE';end if;
 select * into strict d from public.clients where id=actual_id;
 select * into cfg from private.hc_email_routes_v51 where singleton for share;
 select count(*) into n from private.hc_email_business_intents_v51 where entity_id=d.id;
 if n=2 then return r||jsonb_build_object('mail_serveur_v51',true);end if;
 if n<>0 then raise exception 'MAIL_INTENTION_INCOMPLETE';end if;
 -- Neither account-only registrations nor historical retries create a new send.
 if existed or not cfg.request_enabled or cfg.mode='disabled' or d.type_service is null or d.statut='compte_cree' then
  return r||jsonb_build_object('mail_serveur_v51',false);
 end if;
 if lower(btrim(d.email)) !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or nullif(d.numero_client,'') is null then raise exception 'DESTINATAIRE_OU_REFERENCE_INVALIDE';end if;
 if cfg.mode='recette' and lower(btrim(d.email)) is distinct from cfg.recette_recipient then return r||jsonb_build_object('mail_serveur_v51',false);end if;
 admin_to:=case when cfg.mode='recette' then cfg.recette_recipient else cfg.admin_recipient end;
 if admin_to is null or admin_to !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'ADMIN_MAIL_NON_CONFIGURE';end if;
 service_label:=case d.type_service when 'convoyage' then 'Convoyage automobile' when 'stockage' then 'Stockage automobile' when 'convoyage_stockage' then 'Convoyage et stockage' when 'nettoyage' then 'Nettoyage professionnel' when 'professionnel' then 'Renfort professionnel' else null end;
 if service_label is null then raise exception 'TYPE_SERVICE_INCONNU';end if;
 nm:=coalesce(nullif(btrim(concat_ws(' ',d.prenom,d.nom)),''),'Client HelixCar');
 insert into private.hc_email_business_intents_v51(event_key,template_id,entity_id,recipient_role,recipient,reference,variables,mode)
 values('request/'||d.id||'/client','request_client',d.id,'client',lower(btrim(d.email)),d.numero_client,jsonb_build_object('prenom',coalesce(d.prenom,''),'nom',coalesce(d.nom,''),'details',jsonb_build_object('Référence',d.numero_client,'Prestation',service_label)),cfg.mode),
 ('request/'||d.id||'/admin','request_admin',d.id,'admin',admin_to,d.numero_client,jsonb_build_object('details',jsonb_build_object('Référence',d.numero_client,'Prestation',service_label,'Client',nm)),cfg.mode);
 return r||jsonb_build_object('mail_serveur_v51',true);
end $$;
revoke all on function public.hc_creer_demande_mail_v51(jsonb,jsonb,text,text) from public;
grant execute on function public.hc_creer_demande_mail_v51(jsonb,jsonb,text,text) to anon,authenticated;
