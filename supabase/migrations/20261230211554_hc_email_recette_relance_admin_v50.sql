-- V50: only the already authorized, one-dossier QA scope. No automatic mail,
-- no widening of the recipient allowlist, no replay, no cron enablement.
create table if not exists private.hc_email_recette_relances (
 operation_id uuid primary key,
 dossier_id uuid not null,
 kind text not null check(kind in ('qa_client_confirmation','qa_admin_demande')),
 auteur uuid not null,
 resultat text not null,
 cree_le timestamptz not null default now()
);
alter table private.hc_email_recette_relances enable row level security;
revoke all on private.hc_email_recette_relances from public,anon,authenticated;

create or replace function private.hc_email_recette_action(p_type text) returns text
language plpgsql stable security invoker set search_path='' as $$
declare d uuid; key text; q private.hc_email_outbox%rowtype;
begin
 if p_type not in ('qa_client_confirmation','qa_admin_demande') then return 'INTROUVABLE';end if;
 select cfg.request_id into d from private.hc_email_recette_config cfg join public.clients c on c.id=cfg.request_id
 where cfg.email='helixcarpro+qa-mail-v44-2031@gmail.com' and lower(c.email)=cfg.email;
 if d is null then return 'INTROUVABLE';end if;
 key:=(case when p_type='qa_client_confirmation' then 'qa-confirmation/' else 'qa-admin/' end)||d;
 select * into q from private.hc_email_outbox where event_key=key and entity_id=d and event_type=p_type and recipient='helixcarpro+qa-mail-v44-2031@gmail.com';
 if not found then return 'CREER_ENVOI_MANQUANT';end if;
 if q.delivery in ('bounced','complained','failed','suppressed') then return 'VERIFIER_DESTINATAIRE';end if;
 if q.delivery='delivered' or q.receipt_verified_manually_at is not null then return 'DEJA_RECU';end if;
 if q.provider_id is not null or q.state in ('accepted','reconcile') then return 'VERIFIER_PRESTATAIRE';end if;
 if q.state='sending' then return 'EN_COURS';end if;
 if q.attempts>=10 or (q.first_attempt_at is not null and q.first_attempt_at<=now()-interval '23 hours') then return 'VERIFIER_PRESTATAIRE';end if;
 if q.state='pending' then return 'EN_FILE';end if;
 if q.state='retry' then return 'RELANCER_MEME_ENVOI';end if;
 if q.state='failed' and q.last_error in ('HTTP_401','HTTP_403','EMAIL_CONFIGURATION_MISSING') then return 'RELANCER_APRES_CORRECTION';end if;
 return 'VERIFIER_ERREUR';
end $$;
revoke all on function private.hc_email_recette_action(text) from public,anon,authenticated;

create or replace function public.hc_email_recette_relancer_admin(p_type text,p_operation uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d uuid; ref text; key text; code text; old private.hc_email_recette_relances%rowtype; q private.hc_email_outbox%rowtype;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'HC_NON_AUTORISE' using errcode='42501';end if;
 if p_operation is null or p_type not in ('qa_client_confirmation','qa_admin_demande') then return jsonb_build_object('ok',false,'code','INTROUVABLE');end if;
 select cfg.request_id,c.numero_client into d,ref from private.hc_email_recette_config cfg join public.clients c on c.id=cfg.request_id
 where cfg.email='helixcarpro+qa-mail-v44-2031@gmail.com' and lower(c.email)=cfg.email for update of cfg;
 if d is null or ref is null then return jsonb_build_object('ok',false,'code','INTROUVABLE');end if;
 select * into old from private.hc_email_recette_relances where operation_id=p_operation;
 if found then
  if old.dossier_id<>d or old.kind<>p_type then raise exception 'HC_RELANCE_CONFLIT';end if;
  return jsonb_build_object('ok',old.resultat='EN_FILE','code',old.resultat);
 end if;
 key:=(case when p_type='qa_client_confirmation' then 'qa-confirmation/' else 'qa-admin/' end)||d;
 select * into q from private.hc_email_outbox where event_key=key for update;
 code:=private.hc_email_recette_action(p_type);
 if code='CREER_ENVOI_MANQUANT' then
  -- Same original QA message, bound to existing test dossier and exact alias.
  perform private.hc_enqueue_email(key,p_type,d,'helixcarpro+qa-mail-v44-2031@gmail.com',jsonb_build_object(
   'from','HelixCar <devis@helixcar.fr>','to',jsonb_build_array('helixcarpro+qa-mail-v44-2031@gmail.com'),
   'subject',case when p_type='qa_client_confirmation' then '[TEST] Votre demande HelixCar est enregistrée — '||ref else '[TEST ADMIN] Nouvelle demande HelixCar — '||ref end,
   'text',case when p_type='qa_client_confirmation' then 'Bonjour, merci d’avoir choisi HelixCar ! Votre demande de test '||ref||' est enregistrée. Ceci est un e-mail de recette : aucune prestation, aucun paiement ni déplacement à effectuer.' else 'Une demande de recette '||ref||' a été enregistrée. Aucun client réel contacté. Aucun devis ni paiement à traiter pour ce test.' end));
  code:='EN_FILE';
 elsif code in ('RELANCER_MEME_ENVOI','RELANCER_APRES_CORRECTION') then
  update private.hc_email_outbox set state='pending',next_attempt_at=now(),lease_until=null,lease_token=null where id=q.id;
  code:='EN_FILE';
 end if;
 insert into private.hc_email_recette_relances(operation_id,dossier_id,kind,auteur,resultat) values(p_operation,d,p_type,auth.uid(),code);
 return jsonb_build_object('ok',code='EN_FILE','code',code,'recette',true);
end $$;
revoke all on function public.hc_email_recette_relancer_admin(text,uuid) from public,anon;
grant execute on function public.hc_email_recette_relancer_admin(text,uuid) to authenticated;

create or replace function public.hc_email_recette_etat_admin()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'HC_NON_AUTORISE';end if;
 return coalesce((
  with dossiers as (
   select c.id,c.numero_client,cfg.email
   from private.hc_email_recette_config cfg join public.clients c on c.id=cfg.request_id
   where cfg.email='helixcarpro+qa-mail-v44-2031@gmail.com' and lower(c.email)=cfg.email
  ), expected as (
   select d.id,d.numero_client,d.email,t.kind,t.prefix
   from dossiers d cross join (values ('qa_client_confirmation','qa-confirmation/'),('qa_admin_demande','qa-admin/')) t(kind,prefix)
  ), rows as (
   select e.numero_client as reference,e.kind as type,coalesce(q.state,'missing') as etat,coalesce(q.delivery,'unknown') as remise,
    q.receipt_verified_manually_at as reception_verifiee,coalesce(q.attempts,0) as tentatives,q.created_at as cree_le,
    q.accepted_at as accepte_le,q.delivery_at as remise_le,coalesce(q.last_error,q.delivery_check_error) as erreur,
    private.hc_email_recette_action(e.kind) as action
   from expected e left join private.hc_email_outbox q on q.entity_id=e.id and q.recipient=e.email and q.event_type=e.kind and q.event_key=e.prefix||e.id
   union all
   select d.numero_client,'qa_statut_remise',q.state,q.delivery,q.receipt_verified_manually_at,q.attempts,q.created_at,q.accepted_at,q.delivery_at,coalesce(q.last_error,q.delivery_check_error),'DIAGNOSTIC'
   from dossiers d join private.hc_email_outbox q on q.entity_id=d.id and q.recipient=d.email and q.event_key like 'qa:webhook-delivery-check:%'
  )
  select jsonb_agg(to_jsonb(r) order by r.reference,case when r.type='qa_client_confirmation' then 0 when r.type='qa_admin_demande' then 1 else 2 end) from rows r
 ),'[]'::jsonb);
end $$;
revoke all on function public.hc_email_recette_etat_admin() from public,anon;
grant execute on function public.hc_email_recette_etat_admin() to authenticated;
