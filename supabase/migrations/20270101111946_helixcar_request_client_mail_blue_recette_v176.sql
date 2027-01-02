CREATE OR REPLACE FUNCTION private.hc_request_client_mail_context_v176(p_run uuid,p_event uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
 SELECT jsonb_build_object('reference',c.numero_client,'numero_client',cc.numero,'prenom',btrim(c.prenom))
 FROM private.hc_mail_source_events_v71 e
 JOIN private.hc_request_mail_scope_v110 s ON s.run_id=p_run AND s.request_id=e.source_id AND s.request_id=e.client_id
 JOIN public.clients c ON c.id=s.request_id AND c.auth_user_id=s.auth_user_id AND lower(c.email)=s.email
 JOIN public.comptes_clients cc ON cc.auth_user_id=s.auth_user_id
 WHERE e.id=p_event AND e.source_table='clients' AND e.template_id='request_client' AND e.recipient_role='client'
 AND e.mode='recette' AND e.state='a_verifier'
 AND s.email ~ '^helixcarpro\+qa-[a-z0-9-]+@gmail\.com$'
 AND c.numero_client ~ '^HC-[0-9]{4}-[0-9]{4,8}$' AND cc.numero ~ '^CLI-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{5}$'
 AND length(btrim(c.prenom)) BETWEEN 1 AND 60 AND btrim(c.prenom) !~ '[\r\n]'
 AND EXISTS(SELECT 1 FROM private.hc_mail_qa_cohort_v77 k WHERE k.run_id=p_run AND k.source_table=e.source_table AND k.source_id=e.source_id AND k.template_id=e.template_id AND k.recipient_role=e.recipient_role AND k.declared_at<=e.observed_at)
 AND private.hc_request_mail_current_v110(p_run,c.id)
$function$;
REVOKE ALL ON FUNCTION private.hc_request_client_mail_context_v176(uuid,uuid) FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE FUNCTION public.hc_mail_qa_claim_v77(p_run uuid, p_queue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q private.hc_mail_qa_queue_v77%ROWTYPE; e private.hc_mail_source_events_v71%ROWTYPE; token uuid; metier text;
BEGIN
 IF auth.uid() IS NOT NULL THEN RETURN NULL;END IF;
 SELECT * INTO q FROM private.hc_mail_qa_queue_v77 WHERE id=p_queue AND run_id=p_run FOR UPDATE;
 IF NOT FOUND OR q.state<>'queued' THEN RETURN NULL;END IF;
 IF NOT EXISTS(SELECT 1 FROM private.hc_mail_qa_run_v72 WHERE id=p_run AND NOT closed AND clock_timestamp()<ends_at) THEN UPDATE private.hc_mail_qa_queue_v77 SET state='expired' WHERE id=q.id;RETURN NULL;END IF;
 IF private.hc_mail_qa_proof_v77(p_run,q.event_id) IS DISTINCT FROM q.identity_fingerprint THEN UPDATE private.hc_mail_qa_queue_v77 SET state='obsolete' WHERE id=q.id;RETURN NULL;END IF;
 SELECT * INTO e FROM private.hc_mail_source_events_v71 WHERE id=q.event_id;
 SELECT coalesce((SELECT m.type_mission FROM public.missions m WHERE m.id=e.mission_id),(SELECT c.type_service FROM public.clients c WHERE c.id=e.client_id)) INTO metier;
 -- Only category enum, opaque event ID and template. No addresses, real business data or body.
 IF metier IS NULL OR metier NOT IN ('convoyage','nettoyage','professionnel','stockage','convoyage_stockage') THEN metier:='recette';END IF;
 token:=gen_random_uuid();UPDATE private.hc_mail_qa_queue_v77 SET state='claimed',claim_token=token,claimed_at=clock_timestamp() WHERE id=q.id;
 RETURN jsonb_build_object('queue_id',q.id,'run_id',q.run_id,'event_id',q.event_id,'claim_token',token,'template_id',e.template_id,'metier',metier,'role',e.recipient_role) || CASE WHEN e.template_id='storage_client_reminder' THEN jsonb_build_object('appointment_kind',(SELECT s.appointment_kind FROM private.hc_storage_reminder_scope_v132 s WHERE s.run_id=p_run AND s.source_id=e.source_id)) WHEN e.template_id='document_request' AND e.source_table='hc_documents_client_mails_v171' THEN jsonb_build_object('client_documents',private.hc_documents_client_mail_render_v171(p_run,e.id)) WHEN e.template_id='request_client' AND e.recipient_role='client' AND e.source_table='clients' AND EXISTS(SELECT 1 FROM private.hc_request_mail_scope_v110 s WHERE s.run_id=p_run AND s.request_id=e.source_id) THEN jsonb_build_object('client_request',private.hc_request_client_mail_context_v176(p_run,e.id)) ELSE '{}'::jsonb END;
END;$function$;