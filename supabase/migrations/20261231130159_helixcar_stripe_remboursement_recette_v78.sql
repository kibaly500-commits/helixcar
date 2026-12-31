BEGIN;
DO $$ BEGIN IF md5(pg_get_functiondef('public.traiter_paiement_confirme(uuid,text,text,numeric,text,jsonb)'::regprocedure)) <> '3e2ffcb2fee67e989cccf85b8bd0f4f2' OR md5(pg_get_functiondef('public.confirmer_stripe_checkout_test(text,text,bigint,text,text)'::regprocedure)) <> 'b1779bb0add9fc49bbf5f5b91b388283' THEN RAISE EXCEPTION 'Source inattendue: migration interrompue'; END IF; END $$;
-- Candidat recette isolée : Stripe TEST uniquement. Aucun secret ni réseau.

create or replace function public.confirmer_stripe_checkout_test(p_session_id text,p_evenement_id text,p_montant_centimes bigint,p_devise text,p_payment_intent text) returns jsonb
language plpgsql set search_path to 'public','pg_temp' as $$
declare s public.stripe_checkout_sessions%rowtype; d public.devis%rowtype; r jsonb;
begin
 if auth.uid() is not null then raise exception 'Serveur seulement';end if;
 if p_session_id is null or p_session_id not like 'cs\_test\_%' escape '\' then return jsonb_build_object('ok',false,'code','SESSION_HORS_RECETTE');end if;
 select * into s from public.stripe_checkout_sessions where session_id=p_session_id;
 if not found then return jsonb_build_object('ok',false,'code','SESSION_INCONNUE');end if;
 select * into d from public.devis where id=s.devis_id for update;
 if d.version is distinct from s.version or d.version_acceptee is distinct from s.version or p_montant_centimes is distinct from s.montant_centimes
 or round(d.prix*100) is distinct from s.montant_centimes::numeric or p_devise is distinct from 'eur'
 or p_payment_intent is null or p_payment_intent not like 'pi\_%' escape '\' or p_evenement_id is null or p_evenement_id not like 'evt\_%' escape '\'
 then return jsonb_build_object('ok',false,'code','PAIEMENT_INCOHERENT');end if;
 -- A webhook reappearing after refund cannot reactivate a paid quote or resend documents.
 if d.paiement_statut in ('rembourse','rembourse_partiel') then
  if exists(select 1 from public.paiement_evenements e where e.devis_id=d.id and e.fournisseur='stripe' and e.type='paiement_confirme' and e.resultat in ('PAYE','DEJA_PAYE') and e.detail->>'livemode'='false' and e.detail->>'session_id'=p_session_id and e.detail->>'payment_intent'=p_payment_intent and e.detail->>'version'=s.version::text and e.montant=p_montant_centimes::numeric/100 and e.devise='EUR') then
   return jsonb_build_object('ok',true,'code','REMBOURSE_DEJA','paiement_statut',d.paiement_statut);
  end if;
  return jsonb_build_object('ok',false,'code','REMBOURSEMENT_A_RAPPROCHER');
 end if;
 if d.statut is distinct from 'accepte' or d.annule_le is not null then return jsonb_build_object('ok',false,'code','DEVIS_A_RAPPROCHER');end if;
 if d.paiement_statut is distinct from 'paye' and d.parrainage_avantage_id is not null and not exists(select 1 from public.parrainage_avantages a where a.id=d.parrainage_avantage_id and a.etat='reserve' and a.consomme_devis_id=d.id) then
   return jsonb_build_object('ok',false,'code','REMISE_A_RAPPROCHER');
 end if;
 if exists(select 1 from public.paiement_evenements e where e.fournisseur='stripe' and e.evenement_id=p_evenement_id and (e.devis_id<>d.id or e.type<>'paiement_confirme' or e.detail->>'session_id' is distinct from p_session_id or e.detail->>'payment_intent' is distinct from p_payment_intent)) then
  return jsonb_build_object('ok',false,'code','EVENEMENT_INCOHERENT');end if;
 r:=public.traiter_paiement_confirme(d.id,'stripe',p_evenement_id,p_montant_centimes::numeric/100,'EUR',jsonb_build_object('livemode',false,'session_id',p_session_id,'payment_intent',p_payment_intent,'version',s.version));
 if not coalesce((r->>'ok')::boolean,false) then return r;end if;
 if not exists(select 1 from public.devis where id=d.id and paiement_statut='paye') then raise exception 'Paiement non enregistré';end if;
 return r;
end $$;
revoke all on function public.confirmer_stripe_checkout_test(text,text,bigint,text,text) from public,anon,authenticated;
grant execute on function public.confirmer_stripe_checkout_test(text,text,bigint,text,text) to service_role;

create function public.rapprocher_stripe_remboursement_test(p_session_id text,p_evenement_id text,p_payment_intent text,p_charge_id text,p_total_centimes bigint,p_rembourse_centimes bigint,p_devise text) returns jsonb
language plpgsql set search_path to 'public','pg_temp' as $$
declare s public.stripe_checkout_sessions%rowtype; d public.devis%rowtype; cumul bigint; v_code text; v_type text;
begin
 if auth.uid() is not null then raise exception 'Serveur seulement';end if;
 if p_session_id is null or p_session_id not like 'cs\_test\_%' escape '\' or p_evenement_id is null or p_evenement_id not like 'evt\_%' escape '\' or p_payment_intent is null or p_payment_intent not like 'pi\_%' escape '\' or p_charge_id is null or p_charge_id not like 'ch\_%' escape '\' or p_devise is distinct from 'eur' or p_total_centimes is null or p_rembourse_centimes is null or p_rembourse_centimes<=0 or p_rembourse_centimes>p_total_centimes then
  return jsonb_build_object('ok',false,'code','REMBOURSEMENT_INCOHERENT');end if;
 select * into s from public.stripe_checkout_sessions where session_id=p_session_id;
 if not found then return jsonb_build_object('ok',false,'code','SESSION_INCONNUE');end if;
 select * into d from public.devis where id=s.devis_id for update;
 if d.version is distinct from s.version or d.version_acceptee is distinct from s.version or p_total_centimes is distinct from s.montant_centimes or round(d.prix*100) is distinct from s.montant_centimes::numeric then return jsonb_build_object('ok',false,'code','MONTANT_A_RAPPROCHER');end if;
 -- A confirmed actual Stripe sandbox event is mandatory, never SQL simulation.
 if not exists(select 1 from public.paiement_evenements e where e.devis_id=d.id and e.fournisseur='stripe' and e.type='paiement_confirme' and e.resultat in ('PAYE','DEJA_PAYE') and e.detail->>'livemode'='false' and e.detail->>'simulation' is distinct from 'true' and e.detail->>'session_id'=p_session_id and e.detail->>'payment_intent'=p_payment_intent and e.detail->>'version'=s.version::text and e.montant=p_total_centimes::numeric/100 and e.devise='EUR') then
  return jsonb_build_object('ok',false,'code','PAIEMENT_PREALABLE_MANQUANT');end if;
 if exists(select 1 from public.paiement_evenements e where e.fournisseur='stripe' and e.evenement_id=p_evenement_id) then
  if exists(select 1 from public.paiement_evenements e where e.fournisseur='stripe' and e.evenement_id=p_evenement_id and e.devis_id=d.id and e.type in ('remboursement','remboursement_partiel') and e.detail->>'payment_intent'=p_payment_intent and e.detail->>'charge_id'=p_charge_id) then return jsonb_build_object('ok',true,'code','DEJA_TRAITE','paiement_statut',d.paiement_statut);end if;
  return jsonb_build_object('ok',false,'code','EVENEMENT_INCOHERENT');
 end if;
 if d.paiement_statut not in ('paye','rembourse_partiel','rembourse') then return jsonb_build_object('ok',false,'code','ETAT_A_RAPPROCHER');end if;
 select coalesce(max(round(montant*100)::bigint),0) into cumul from public.paiement_evenements where devis_id=d.id and fournisseur='stripe' and type in ('remboursement','remboursement_partiel') and detail->>'payment_intent'=p_payment_intent and detail->>'charge_id'=p_charge_id and detail->>'livemode'='false' and detail->>'cumul'='true';
 v_type:=case when p_rembourse_centimes=p_total_centimes then 'remboursement' else 'remboursement_partiel' end;
 v_code:=case when p_rembourse_centimes<=cumul or d.paiement_statut='rembourse' then 'DEJA_RAPPROCHE' when v_type='remboursement' then 'REMBOURSE' else 'REMBOURSE_PARTIEL' end;
 insert into public.paiement_evenements(devis_id,fournisseur,evenement_id,type,montant,devise,resultat,detail)
 values(d.id,'stripe',p_evenement_id,v_type,p_rembourse_centimes::numeric/100,'EUR',v_code,jsonb_build_object('livemode',false,'session_id',p_session_id,'payment_intent',p_payment_intent,'charge_id',p_charge_id,'version',s.version,'cumul',true));
 if v_code='REMBOURSE' then update public.devis set paiement_statut='rembourse' where id=d.id;
 elsif v_code='REMBOURSE_PARTIEL' and d.paiement_statut='paye' then update public.devis set paiement_statut='rembourse_partiel' where id=d.id;end if;
 return jsonb_build_object('ok',true,'code',v_code);
end $$;
revoke all on function public.rapprocher_stripe_remboursement_test(text,text,text,text,bigint,bigint,text) from public,anon,authenticated;
grant execute on function public.rapprocher_stripe_remboursement_test(text,text,text,text,bigint,bigint,text) to service_role;

-- Candidat autonome : éviter que la simulation QA écrase une vraie session
-- sandbox ou fasse revivre un devis remboursé. Aucun impact sur Stripe live.

do $$
declare def text; anchor text:='  -- Q02-009 : chaque événement est traité UNE fois. Le rejeu répond';
begin
 select pg_get_functiondef('public.traiter_paiement_confirme(uuid,text,text,numeric,text,jsonb)'::regprocedure) into def;
 if position(anchor in def)=0 then raise exception 'Contrat RPC inattendu';end if;
 def:=replace(def,anchor,$guard$  -- Ne jamais réactiver un dossier remboursé/annulé par une écriture TEST.
  if p_fournisseur='test' or (p_fournisseur='stripe' and p_detail->>'livemode'='false') then
    if d.paiement_statut in ('rembourse','rembourse_partiel') or d.annule_le is not null then
      return jsonb_build_object('ok',false,'code','DEVIS_REMBOURSE_OU_ANNULE');
    end if;
    if p_fournisseur='test' and exists(select 1 from public.stripe_checkout_sessions s where s.devis_id=d.id and s.version=d.version) then
      return jsonb_build_object('ok',false,'code','SESSION_STRIPE_TEST_RESERVEE');
    end if;
  end if;
$guard$||anchor);
 execute def;
end $$;
-- This table is the existing Stripe TEST checkout reservation ledger.
-- Serialize both reservation and generic simulation against the SAME quote row.
-- No change to a real Stripe processing route; no such reservation route is activated.
create function private.hc_garder_reservation_stripe_test() returns trigger
language plpgsql security definer set search_path='' as $$
declare d public.devis%rowtype;
begin
 select * into d from public.devis where id=new.devis_id for update;
 if not found or d.statut is distinct from 'accepte' or d.version is distinct from new.version or d.version_acceptee is distinct from new.version
 or d.paiement_statut in ('paye','rembourse','rembourse_partiel') or d.annule_le is not null or round(d.prix*100) is distinct from new.montant_centimes::numeric then
   raise exception 'Réservation Stripe TEST indisponible' using errcode='23514';
 end if;
 return new;
end $$;
revoke all on function private.hc_garder_reservation_stripe_test() from public,anon,authenticated;
create trigger hc_garder_reservation_stripe_test before insert on public.stripe_checkout_sessions for each row execute function private.hc_garder_reservation_stripe_test();

COMMIT;