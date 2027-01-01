-- V177 : automatisation du seul pilote authentifié de recette, aucun envoi public.
CREATE TABLE private.hc_request_preview_pilot_v177(
 auth_user_id uuid PRIMARY KEY REFERENCES auth.users(id),
 email text NOT NULL CHECK(email ~ '^helixcarpro\+qa-[a-z0-9-]+@gmail\.com$'),
 enabled boolean NOT NULL DEFAULT false, created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE private.hc_request_preview_job_v177(
 request_id uuid PRIMARY KEY, run_id uuid NOT NULL UNIQUE REFERENCES private.hc_mail_qa_run_v72(id),
 auth_user_id uuid NOT NULL REFERENCES private.hc_request_preview_pilot_v177(auth_user_id),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), closed_at timestamptz
);
CREATE TABLE private.hc_request_preview_dispatch_v177(
 queue_id uuid PRIMARY KEY REFERENCES private.hc_mail_qa_queue_v77(id),
 request_id uuid NOT NULL REFERENCES private.hc_request_preview_job_v177(request_id),
 attempts integer NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 2),
 last_attempt_at timestamptz, last_net_id bigint
);
ALTER TABLE private.hc_request_preview_pilot_v177 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_request_preview_job_v177 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_request_preview_dispatch_v177 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_request_preview_pilot_v177,private.hc_request_preview_job_v177,private.hc_request_preview_dispatch_v177 FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE FUNCTION public.hc_preview_request_mail_enabled_v177()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT auth.uid() IS NOT NULL AND COALESCE(NULLIF(current_setting('request.headers',true),''),'{}')::jsonb->>'origin'='https://helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app'
 AND EXISTS(SELECT 1 FROM private.hc_request_preview_pilot_v177 p JOIN auth.users u ON u.id=p.auth_user_id AND lower(u.email)=p.email JOIN public.comptes_clients cc ON cc.auth_user_id=u.id WHERE p.auth_user_id=auth.uid() AND p.enabled AND u.email_confirmed_at IS NOT NULL AND u.deleted_at IS NULL)
 AND EXISTS(SELECT 1 FROM private.hc_mail_source_config_v71 WHERE singleton AND mode='recette')
$$;
REVOKE ALL ON FUNCTION public.hc_preview_request_mail_enabled_v177() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_preview_request_mail_enabled_v177() TO authenticated;

CREATE OR REPLACE FUNCTION private.hc_request_mail_current_v110(p_run uuid, p_client uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT EXISTS(
 SELECT 1 FROM private.hc_request_mail_scope_v110 s
 JOIN private.hc_mail_qa_run_v72 r ON r.id=s.run_id AND NOT r.closed AND clock_timestamp()<r.ends_at
 JOIN public.clients c ON c.id=s.request_id AND c.auth_user_id=s.auth_user_id AND lower(c.email)=s.email AND c.type_service=s.service
 JOIN auth.users u ON u.id=s.auth_user_id AND lower(u.email)=s.email AND u.email_confirmed_at IS NOT NULL AND u.deleted_at IS NULL
 JOIN public.comptes_clients cc ON cc.auth_user_id=s.auth_user_id
 WHERE s.run_id=p_run AND s.request_id=p_client AND s.completed_at IS NOT NULL
 AND s.declared_at>=r.started_at AND s.completed_at>=s.declared_at AND s.completed_at<r.ends_at
 AND c.statut='nouveau' AND nullif(c.numero_client,'') IS NOT NULL
 AND (concat_ws(' ',c.notes,c.stockage_notes) LIKE '%TEST QA V110%' OR EXISTS(SELECT 1 FROM private.hc_request_preview_job_v177 j JOIN private.hc_request_preview_pilot_v177 p ON p.auth_user_id=j.auth_user_id AND p.enabled AND p.email=s.email WHERE j.run_id=p_run AND j.request_id=c.id AND j.auth_user_id=s.auth_user_id AND j.closed_at IS NULL))
 AND NOT EXISTS(SELECT 1 FROM public.devis d WHERE d.client_id=c.id)
 AND NOT EXISTS(SELECT 1 FROM private.hc_email_outbox o WHERE o.entity_id=c.id)
 AND EXISTS(SELECT 1 FROM private.hc_mail_source_scope_v71 x WHERE x.kind='client' AND x.entity_id=c.id)
 AND EXISTS(SELECT 1 FROM private.hc_mail_source_config_v71 WHERE singleton AND mode='recette')
 );
$function$;

CREATE OR REPLACE FUNCTION private.hc_request_preview_cleanup_v177()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE j record; n integer:=0;
BEGIN
 FOR j IN SELECT a.request_id,a.run_id,r.ends_at FROM private.hc_request_preview_job_v177 a JOIN private.hc_mail_qa_run_v72 r ON r.id=a.run_id WHERE a.closed_at IS NULL AND (r.ends_at<=clock_timestamp() OR (SELECT count(*) FROM private.hc_request_preview_dispatch_v177 d WHERE d.request_id=a.request_id)=2 AND NOT EXISTS(SELECT 1 FROM private.hc_request_preview_dispatch_v177 d JOIN private.hc_mail_qa_queue_v77 q ON q.id=d.queue_id WHERE d.request_id=a.request_id AND q.state IN('queued','claimed'))) FOR UPDATE OF a SKIP LOCKED LOOP
  UPDATE private.hc_mail_qa_queue_v77 q SET state='expired' WHERE q.run_id=j.run_id AND q.state='queued' AND EXISTS(SELECT 1 FROM private.hc_request_preview_dispatch_v177 d WHERE d.queue_id=q.id AND d.request_id=j.request_id) AND j.ends_at<=clock_timestamp();
  UPDATE private.hc_mail_qa_run_v72 SET closed=true WHERE id=j.run_id AND NOT closed;
  DELETE FROM private.hc_mail_source_scope_v71 WHERE kind='client' AND entity_id=j.request_id;
  UPDATE private.hc_request_preview_job_v177 SET closed_at=clock_timestamp() WHERE request_id=j.request_id;
  n:=n+1;
 END LOOP;
 RETURN n;
END $$;
CREATE OR REPLACE FUNCTION private.hc_request_preview_dispatch_v177(p_run uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE z record; t text; v_net bigint; n integer:=0;
BEGIN
 SELECT decrypted_secret INTO t FROM vault.decrypted_secrets WHERE name='hc_email_recette_worker_token_v44';
 IF t IS NULL OR t !~ '^[a-f0-9]{64}$' THEN RETURN 0; END IF;
 FOR z IN SELECT d.queue_id,q.event_id,q.identity_fingerprint,j.request_id FROM private.hc_request_preview_dispatch_v177 d JOIN private.hc_request_preview_job_v177 j ON j.request_id=d.request_id AND j.run_id=p_run AND j.closed_at IS NULL JOIN private.hc_request_preview_pilot_v177 p ON p.auth_user_id=j.auth_user_id AND p.enabled JOIN private.hc_mail_qa_queue_v77 q ON q.id=d.queue_id AND q.run_id=j.run_id AND q.state='queued' JOIN private.hc_mail_qa_run_v72 r ON r.id=j.run_id AND NOT r.closed AND r.ends_at>clock_timestamp() JOIN private.hc_mail_source_events_v71 e ON e.id=q.event_id AND e.source_id=j.request_id AND e.client_id=j.request_id AND e.template_id IN ('request_client','request_admin') AND e.observed_at>=clock_timestamp()-interval '10 minutes' WHERE d.attempts<2 AND (d.last_attempt_at IS NULL OR d.last_attempt_at<=clock_timestamp()-interval '1 minute') FOR UPDATE OF d SKIP LOCKED LOOP
  IF private.hc_mail_qa_proof_v77(p_run,z.event_id) IS DISTINCT FROM z.identity_fingerprint THEN
   UPDATE private.hc_mail_qa_queue_v77 SET state='obsolete' WHERE id=z.queue_id AND state='queued';
   CONTINUE;
  END IF;
  SELECT net.http_post(url:='https://zsetmqnmmupqbkgqbjbo.supabase.co/functions/v1/helixcar-mail-qa-v77',body:=jsonb_build_object('run_id',p_run,'queue_id',z.queue_id),headers:=jsonb_build_object('Content-Type','application/json','x-hc-email-worker',t)) INTO v_net;
  UPDATE private.hc_request_preview_dispatch_v177 SET attempts=attempts+1,last_attempt_at=clock_timestamp(),last_net_id=v_net WHERE queue_id=z.queue_id;
  n:=n+1;
 END LOOP; RETURN n;
END $$;
CREATE OR REPLACE FUNCTION private.hc_request_preview_pump_v177()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE j record; n integer:=0;
BEGIN
 PERFORM private.hc_request_preview_cleanup_v177();
 FOR j IN SELECT a.run_id FROM private.hc_request_preview_job_v177 a JOIN private.hc_mail_qa_run_v72 r ON r.id=a.run_id AND NOT r.closed AND r.ends_at>clock_timestamp() WHERE a.closed_at IS NULL ORDER BY a.created_at LIMIT 4 LOOP
  n:=n+private.hc_request_preview_dispatch_v177(j.run_id);
 END LOOP;
 PERFORM private.hc_request_preview_cleanup_v177(); RETURN n;
END $$;
REVOKE ALL ON FUNCTION private.hc_request_preview_cleanup_v177(),private.hc_request_preview_dispatch_v177(uuid),private.hc_request_preview_pump_v177() FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.hc_creer_demande_preview_v177(p_demande jsonb,p_vehicules jsonb,p_cle_creation text,p_cle_reclamation text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_id uuid; v_uid uuid:=auth.uid(); p private.hc_request_preview_pilot_v177%ROWTYPE; j private.hc_request_preview_job_v177%ROWTYPE; v_run uuid; res jsonb; e record; q uuid; fp text; n integer:=0; svc text;
BEGIN
 IF public.hc_preview_request_mail_enabled_v177() IS DISTINCT FROM true THEN RAISE EXCEPTION 'HC_QA_ONLY'; END IF;
 SELECT * INTO STRICT p FROM private.hc_request_preview_pilot_v177 WHERE auth_user_id=v_uid AND enabled;
 svc:=p_demande->>'type_service';
 IF lower(p_demande->>'email') IS DISTINCT FROM p.email OR svc IS NULL OR svc NOT IN ('convoyage','stockage','convoyage_stockage','nettoyage','professionnel') OR length(coalesce(p_cle_creation,''))<32 THEN RAISE EXCEPTION 'HC_QA_REQUEST_INVALID'; END IF;
 v_id:=(p_demande->>'id')::uuid; IF v_id IS NULL THEN RAISE EXCEPTION 'HC_QA_REQUEST_INVALID'; END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hc_request_mail_scope_v110',0));
 SELECT * INTO j FROM private.hc_request_preview_job_v177 WHERE request_id=v_id;
 IF FOUND THEN
  IF j.auth_user_id IS DISTINCT FROM v_uid THEN RAISE EXCEPTION 'HC_QA_ONLY';END IF;
  res:=public.creer_demande_avec_vehicules(p_demande,p_vehicules,p_cle_creation,p_cle_reclamation);
  IF res->>'id' IS DISTINCT FROM v_id::text OR res->>'rattachee' IS DISTINCT FROM 'true' OR res->>'deja_existante' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'HC_QA_REPEAT_INVALID';END IF;
  RETURN res||jsonb_build_object('mail_recette_serveur',true);
 END IF;
 PERFORM private.hc_request_preview_cleanup_v177();
 IF EXISTS(SELECT 1 FROM public.clients WHERE id=v_id) OR EXISTS(SELECT 1 FROM private.hc_mail_source_scope_v71) OR EXISTS(SELECT 1 FROM private.hc_mail_qa_run_v72 WHERE NOT closed AND ends_at>clock_timestamp()) THEN RAISE EXCEPTION 'HC_QA_MAIL_BUSY';END IF;
 INSERT INTO private.hc_mail_qa_run_v72(ends_at) VALUES(clock_timestamp()+interval '20 minutes') RETURNING id INTO v_run;
 INSERT INTO private.hc_request_mail_scope_v110(run_id,auth_user_id,email,service) VALUES(v_run,v_uid,p.email,svc);
 INSERT INTO private.hc_request_preview_job_v177(request_id,run_id,auth_user_id) VALUES(v_id,v_run,v_uid);
 INSERT INTO private.hc_mail_source_scope_v71(kind,entity_id) VALUES('client',v_id);
 INSERT INTO private.hc_mail_qa_cohort_v77(run_id,source_table,source_id,template_id,recipient_role) VALUES
 (v_run,'clients',v_id,'request_client','client'),(v_run,'clients',v_id,'request_admin','admin');
 res:=public.creer_demande_avec_vehicules(p_demande,p_vehicules,p_cle_creation,p_cle_reclamation);
 IF res->>'id' IS DISTINCT FROM v_id::text OR res->>'rattachee' IS DISTINCT FROM 'true' OR res->>'deja_existante' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'HC_QA_CANONICAL_CREATION_FAILED';END IF;
 UPDATE private.hc_request_mail_scope_v110 SET request_id=v_id,completed_at=clock_timestamp() WHERE run_id=v_run;
 IF NOT private.hc_request_mail_current_v110(v_run,v_id) THEN RAISE EXCEPTION 'HC_QA_MAIL_PROOF_FAILED';END IF;
 FOR e IN SELECT id FROM private.hc_mail_source_events_v71 WHERE source_table='clients' AND source_id=v_id AND client_id=v_id AND template_id IN('request_client','request_admin') AND mode='recette' AND state='a_verifier' LOOP
  fp:=private.hc_mail_qa_proof_v77(v_run,e.id); IF fp IS NULL THEN RAISE EXCEPTION 'HC_QA_MAIL_PROOF_FAILED'; END IF;
  INSERT INTO private.hc_mail_qa_queue_v77(run_id,event_id,identity_fingerprint) VALUES(v_run,e.id,fp) RETURNING id INTO q;
  INSERT INTO private.hc_request_preview_dispatch_v177(queue_id,request_id) VALUES(q,v_id);
  n:=n+1;
 END LOOP;
 IF n<>2 THEN RAISE EXCEPTION 'HC_QA_MAIL_PROOF_FAILED';END IF;
 PERFORM private.hc_request_preview_dispatch_v177(v_run);
 RETURN res||jsonb_build_object('mail_recette_serveur',true);
END $$;
REVOKE ALL ON FUNCTION public.hc_creer_demande_preview_v177(jsonb,jsonb,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_creer_demande_preview_v177(jsonb,jsonb,text,text) TO authenticated;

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
 RETURN jsonb_build_object('queue_id',q.id,'run_id',q.run_id,'event_id',q.event_id,'claim_token',token,'template_id',e.template_id,'metier',metier,'role',e.recipient_role) || CASE WHEN e.template_id='storage_client_reminder' THEN jsonb_build_object('appointment_kind',(SELECT s.appointment_kind FROM private.hc_storage_reminder_scope_v132 s WHERE s.run_id=p_run AND s.source_id=e.source_id)) WHEN e.template_id='document_request' AND e.source_table='hc_documents_client_mails_v171' THEN jsonb_build_object('client_documents',private.hc_documents_client_mail_render_v171(p_run,e.id)) WHEN e.template_id='request_client' AND e.recipient_role='client' AND e.source_table='clients' AND EXISTS(SELECT 1 FROM private.hc_request_mail_scope_v110 s WHERE s.run_id=p_run AND s.request_id=e.source_id) THEN jsonb_build_object('client_request',private.hc_request_client_mail_context_v176(p_run,e.id)) WHEN e.template_id='request_admin' AND e.recipient_role='admin' AND e.source_table='clients' AND EXISTS(SELECT 1 FROM private.hc_request_preview_job_v177 j WHERE j.run_id=p_run AND j.request_id=e.source_id AND j.closed_at IS NULL) THEN jsonb_build_object('admin_request',(SELECT private.hc_request_client_mail_context_v176(p_run,ce.id) FROM private.hc_mail_source_events_v71 ce WHERE ce.source_table='clients' AND ce.source_id=e.source_id AND ce.template_id='request_client' AND ce.recipient_role='client' AND ce.mode='recette' ORDER BY ce.observed_at LIMIT 1)) ELSE '{}'::jsonb END;
END;$function$;