-- ISOLATED PGlite recipe only; not a production migration or sender.
-- Receipt proof must be imported/verified by the trusted transport adapter.
-- No browser endpoint may set proof, recipient, provider ID, or message payload.
create table private.hc_mail_receipt_fixture (
 expected_id uuid not null references private.hc_mail_expected(id),
 provider_id text not null,
 verified_at timestamptz not null,
 primary key(expected_id, provider_id)
);
alter table private.hc_mail_receipt_fixture enable row level security;
revoke all on private.hc_mail_receipt_fixture from public,anon,authenticated;

create function private.hc_mail_diagnose_staging(p_entity uuid, p_id uuid)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare
 e private.hc_mail_expected%rowtype;
 q private.hc_email_outbox%rowtype;
 s private.hc_mail_special_outcomes%rowtype;
 v_delivery text; v_state text; v_provider text; v_status text;
 v_accepted timestamptz; v_delivery_at timestamptz; v_checked_at timestamptz;
 v_proof timestamptz; v_action text;
begin
 select * into e from private.hc_mail_expected where id=p_id and entity_id=p_entity;
 if not found then return jsonb_build_object('ok',false,'code','INTROUVABLE');end if;
 if e.route='resend' then
   select * into q from private.hc_email_outbox where event_key=e.event_key;
   v_state:=q.state;v_delivery:=q.delivery;v_provider:=q.provider_id;
   v_accepted:=q.accepted_at;v_delivery_at:=q.delivery_at;
 else
   select * into s from private.hc_mail_special_outcomes where expected_id=e.id;
   v_state:=s.state;v_delivery:=s.delivery;v_provider:=s.provider_id;
   v_accepted:=s.accepted_at;v_checked_at:=s.checked_at;
 end if;
 if v_provider is not null then
   select verified_at into v_proof from private.hc_mail_receipt_fixture
   where expected_id=e.id and provider_id=v_provider and verified_at<=now()
   and (v_accepted is null or verified_at>=v_accepted);
 end if;
 if v_delivery in ('bounced','complained','failed','suppressed') then v_status:='ANOMALIE_TRANSPORT';
 elsif v_proof is not null and v_delivery='delivered' then v_status:='RECEPTION_VERIFIEE';
 elsif v_delivery='delivered' then v_status:='REMIS_MESSAGERIE';
 elsif v_state='accepted' or v_provider is not null then v_status:='TRANSMISSION_EN_COURS';
 elsif v_state='reconcile' then v_status:='RESULTAT_INCERTAIN';
 elsif v_state='sending' then v_status:='EN_COURS';
 elsif v_state='failed' then v_status:='ANOMALIE_TRANSPORT';
 elsif v_state in ('pending','retry') then v_status:='EN_FILE';
 else v_status:='NON_ENVOYE';
 end if;

 -- Never turn "delivered" into a blind send. For a live quote/account, route
 -- to the existing dedicated flow; it must recheck the current document,
 -- immutable PDF/version/recipient or Auth state, and deliberate approval.
 if e.obsolete_at is not null or (e.valid_until is not null and e.valid_until<=now()) then
   v_action:='DOSSIER_OBSOLETE';
 elsif not e.exclusive_transport then v_action:='VERIFIER_ANCIEN_ENVOI';
 elsif v_delivery in ('bounced','complained','suppressed') then v_action:='VERIFIER_DESTINATAIRE';
 elsif v_status='RECEPTION_VERIFIEE' then v_action:='CONSULTER_PREUVE';
 elsif v_status='REMIS_MESSAGERIE' then
   if e.route='devis' then
     v_action:='DIAGNOSTIC_DEVIS';
   elsif e.route='auth' then v_action:='DIAGNOSTIC_AUTH';
   else v_action:='DIAGNOSTIC_MESSAGERIE';
   end if;
 else
   v_action:=private.hc_mail_retry_policy(e.id);
 end if;
 return jsonb_build_object(
   'ok',true,'reference',e.reference,'type',e.template_id,'destinataire',e.recipient,
   'etat',v_status,'action',v_action,'accepte_le',v_accepted,
   'remis_le',v_delivery_at,'verifie_transport_le',v_checked_at,
   'reception_verifiee_le',case when v_status='RECEPTION_VERIFIEE' then v_proof end,
   'envoi_automatique',false);
end $$;
revoke all on function private.hc_mail_diagnose_staging(uuid,uuid) from public,anon,authenticated;

-- Local endpoint matching the existing admin-only dossier boundary. Real
-- rollout must use the actual staff permission matrix and scoped dossier ACL,
-- and retain the existing safe retry RPC / specialized quote and Auth guards.
create function public.hc_mail_admin_diagnostic_staging(p_entity uuid,p_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not public.est_admin() then
   raise exception 'NON_AUTORISE' using errcode='42501';
 end if;
 return private.hc_mail_diagnose_staging(p_entity,p_id);
end $$;
revoke all on function public.hc_mail_admin_diagnostic_staging(uuid,uuid) from public,anon;
grant execute on function public.hc_mail_admin_diagnostic_staging(uuid,uuid) to authenticated;
