-- V75 candidate isolated one-time callback_admin QA. No run at install; no outbox or legacy writes.
BEGIN;
CREATE TABLE private.hc_callback_qa_run_v75(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 run_id uuid NOT NULL UNIQUE,
 recontact_id uuid NOT NULL UNIQUE,
 event_id uuid UNIQUE REFERENCES private.hc_mail_source_events_v71(id),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 expires_at timestamptz NOT NULL DEFAULT clock_timestamp()+interval '15 minutes',
 state text NOT NULL DEFAULT 'planned' CHECK(state IN ('planned','ready','claimed','accepted','delivered','failed','ambiguous','expired','obsolete')),
 claimed_at timestamptz, claim_token uuid UNIQUE, provider_id text UNIQUE, accepted_at timestamptz, delivery_at timestamptz, cleaned_at timestamptz,
 CHECK(expires_at>created_at AND expires_at<=created_at+interval '30 minutes'),
 CHECK(provider_id IS NULL OR provider_id ~ '^[A-Za-z0-9_-]{1,100}$')
);
ALTER TABLE private.hc_callback_qa_run_v75 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_callback_qa_run_v75 FROM PUBLIC,anon,authenticated;
-- Fixed sentinel is non-dialable, no real person/name/contact. The app's only other trigger signals generic admin refresh.
CREATE FUNCTION public.hc_callback_qa_prepare_v75(p_run uuid) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r private.hc_callback_qa_run_v75%ROWTYPE; eid uuid;
BEGIN
 IF auth.uid() IS NOT NULL THEN RETURN false;END IF;
 SELECT * INTO r FROM private.hc_callback_qa_run_v75 WHERE run_id=p_run FOR UPDATE;
 IF NOT FOUND OR r.state<>'planned' OR clock_timestamp()>=r.expires_at THEN RETURN false;END IF;
 IF NOT EXISTS(SELECT 1 FROM private.hc_mail_source_config_v71 WHERE singleton AND mode='recette') OR EXISTS(SELECT 1 FROM public.recontacts WHERE id=r.recontact_id) OR EXISTS(SELECT 1 FROM private.hc_mail_source_scope_v71 WHERE kind='recontact' AND entity_id=r.recontact_id) OR EXISTS(SELECT 1 FROM private.hc_mail_source_events_v71 WHERE source_table='recontacts' AND source_id=r.recontact_id) THEN RETURN false;END IF;
 INSERT INTO private.hc_mail_source_scope_v71(kind,entity_id) VALUES('recontact',r.recontact_id);
 INSERT INTO public.recontacts(id,telephone,email,nom,statut,created_at)
 VALUES(r.recontact_id,'RECETTE - AUCUN NUMERO',NULL,'RECETTE V75 - NE PAS CONTACTER','recette_ne_pas_contacter',clock_timestamp() AT TIME ZONE 'Europe/Paris');
 SELECT e.id INTO eid FROM private.hc_mail_source_events_v71 e WHERE e.source_table='recontacts' AND e.source_id=r.recontact_id AND e.template_id='callback_admin' AND e.recipient_role='admin' AND e.mode='recette' AND e.state='a_verifier' AND NOT e.autorisation_envoi AND e.observed_at>=r.created_at;
 IF eid IS NULL OR (SELECT count(*) FROM private.hc_mail_source_events_v71 WHERE source_table='recontacts' AND source_id=r.recontact_id)<>1 THEN RAISE EXCEPTION 'CALLBACK_QA_SOURCE_MISSING';END IF;
 UPDATE private.hc_callback_qa_run_v75 SET state='ready',event_id=eid WHERE run_id=p_run;
 RETURN true;
END;$f$;
CREATE FUNCTION public.hc_callback_qa_claim_v75(p_run uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r private.hc_callback_qa_run_v75%ROWTYPE; ct uuid;
BEGIN
 IF auth.uid() IS NOT NULL THEN RETURN NULL;END IF;
 SELECT * INTO r FROM private.hc_callback_qa_run_v75 WHERE run_id=p_run FOR UPDATE;
 IF NOT FOUND OR r.state<>'ready' THEN RETURN NULL;END IF;
 IF clock_timestamp()>=r.expires_at THEN UPDATE private.hc_callback_qa_run_v75 SET state='expired' WHERE run_id=p_run;RETURN NULL;END IF;
 IF NOT EXISTS(SELECT 1 FROM private.hc_mail_source_config_v71 WHERE singleton AND mode='recette')
 OR NOT EXISTS(SELECT 1 FROM private.hc_mail_source_scope_v71 WHERE kind='recontact' AND entity_id=r.recontact_id)
 OR NOT EXISTS(SELECT 1 FROM public.recontacts WHERE id=r.recontact_id AND telephone='RECETTE - AUCUN NUMERO' AND email IS NULL AND prenom IS NULL AND nom='RECETTE V75 - NE PAS CONTACTER' AND statut='recette_ne_pas_contacter' AND message IS NULL)
 OR NOT EXISTS(SELECT 1 FROM private.hc_mail_source_events_v71 e WHERE e.id=r.event_id AND e.event_key='callback_admin/recontacts/'||r.recontact_id::text||'/created/admin' AND e.source_table='recontacts' AND e.source_id=r.recontact_id AND e.template_id='callback_admin' AND e.recipient_role='admin' AND e.mode='recette' AND e.state='a_verifier' AND NOT e.autorisation_envoi AND e.observed_at>=r.created_at AND e.observed_at>=clock_timestamp()-interval '10 minutes')
 OR (SELECT count(*) FROM private.hc_mail_source_events_v71 WHERE source_table='recontacts' AND source_id=r.recontact_id)<>1 THEN
   UPDATE private.hc_callback_qa_run_v75 SET state='obsolete' WHERE run_id=p_run;RETURN NULL;
 END IF;
 ct:=gen_random_uuid();
 UPDATE private.hc_callback_qa_run_v75 SET state='claimed',claimed_at=clock_timestamp(),claim_token=ct WHERE run_id=p_run;
 RETURN jsonb_build_object('run_id',p_run,'event_id',r.event_id,'claim_token',ct);
END;$f$;
-- A claimed run is never reclaimed, even after timeout or worker crash.
CREATE FUNCTION public.hc_callback_qa_finish_v75(p_run uuid,p_claim uuid,p_state text,p_provider text DEFAULT NULL) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF auth.uid() IS NOT NULL OR p_state NOT IN ('accepted','failed','ambiguous') OR (p_state='accepted' AND (p_provider IS NULL OR p_provider !~ '^[A-Za-z0-9_-]{1,100}$')) OR (p_state<>'accepted' AND p_provider IS NOT NULL) THEN RETURN false;END IF;
 UPDATE private.hc_callback_qa_run_v75 SET state=p_state,provider_id=p_provider,accepted_at=CASE WHEN p_state='accepted' THEN clock_timestamp() END
 WHERE run_id=p_run AND claim_token=p_claim AND state='claimed';
 RETURN FOUND;
END;$f$;
CREATE FUNCTION public.hc_callback_qa_provider_v75(p_run uuid) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT provider_id FROM private.hc_callback_qa_run_v75 WHERE run_id=p_run AND state IN ('accepted','delivered') AND auth.uid() IS NULL
$f$;
CREATE FUNCTION public.hc_callback_qa_delivery_v75(p_run uuid,p_provider text,p_state text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF auth.uid() IS NOT NULL OR p_state NOT IN ('delivered','failed') THEN RETURN false;END IF;
 UPDATE private.hc_callback_qa_run_v75 SET state=p_state,delivery_at=clock_timestamp() WHERE run_id=p_run AND provider_id=p_provider AND state='accepted';
 RETURN FOUND;
END;$f$;
-- Cleanup after test only; never remove a modified contact. Preserve run/source audit.
CREATE FUNCTION public.hc_callback_qa_cleanup_v75(p_run uuid) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r private.hc_callback_qa_run_v75%ROWTYPE;
BEGIN
 IF auth.uid() IS NOT NULL THEN RETURN false;END IF;
 SELECT * INTO r FROM private.hc_callback_qa_run_v75 WHERE run_id=p_run FOR UPDATE;
 IF NOT FOUND OR r.state NOT IN ('delivered','failed','ambiguous','expired','obsolete') OR r.cleaned_at IS NOT NULL THEN RETURN false;END IF;
 DELETE FROM public.recontacts WHERE id=r.recontact_id AND telephone='RECETTE - AUCUN NUMERO' AND email IS NULL AND prenom IS NULL AND nom='RECETTE V75 - NE PAS CONTACTER' AND statut='recette_ne_pas_contacter' AND message IS NULL;
 IF NOT FOUND AND EXISTS(SELECT 1 FROM public.recontacts WHERE id=r.recontact_id) THEN RETURN false;END IF;
 DELETE FROM private.hc_mail_source_scope_v71 WHERE kind='recontact' AND entity_id=r.recontact_id;
 UPDATE private.hc_mail_source_events_v71 SET state='obsolete' WHERE id=r.event_id;
 UPDATE private.hc_callback_qa_run_v75 SET cleaned_at=clock_timestamp() WHERE run_id=p_run;
 RETURN true;
END;$f$;
REVOKE ALL ON FUNCTION public.hc_callback_qa_prepare_v75(uuid),public.hc_callback_qa_claim_v75(uuid),public.hc_callback_qa_finish_v75(uuid,uuid,text,text),public.hc_callback_qa_provider_v75(uuid),public.hc_callback_qa_delivery_v75(uuid,text,text),public.hc_callback_qa_cleanup_v75(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_callback_qa_prepare_v75(uuid),public.hc_callback_qa_claim_v75(uuid),public.hc_callback_qa_finish_v75(uuid,uuid,text,text),public.hc_callback_qa_provider_v75(uuid),public.hc_callback_qa_delivery_v75(uuid,text,text),public.hc_callback_qa_cleanup_v75(uuid) TO service_role;
COMMIT;
