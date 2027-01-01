CREATE FUNCTION public.hc_preview_admin_request_mail_enabled_v229(p_numero text)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$ SELECT auth.uid() IS NOT NULL AND public.est_admin()
 AND COALESCE(NULLIF(current_setting('request.headers',true),''),'{}')::jsonb->>'origin'='https://helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app'
 AND EXISTS(SELECT 1 FROM private.hc_request_preview_pilot_v177 p JOIN auth.users u ON u.id=p.auth_user_id AND lower(u.email)=p.email JOIN public.comptes_clients cc ON cc.auth_user_id=u.id WHERE cc.numero=upper(btrim(p_numero)) AND p.enabled AND p.email ~* '^helixcarpro[+]qa-[a-z0-9._-]+@gmail[.]com$' AND u.email_confirmed_at IS NOT NULL AND u.deleted_at IS NULL)
 AND EXISTS(SELECT 1 FROM private.hc_mail_source_config_v71 WHERE singleton AND mode='recette') $$;
REVOKE ALL ON FUNCTION public.hc_preview_admin_request_mail_enabled_v229(text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hc_preview_admin_request_mail_enabled_v229(text) TO authenticated;
CREATE OR REPLACE FUNCTION public.hc_creer_demande_admin_preview_v229(p_numero text, p_demande jsonb, p_vehicules jsonb, p_cle_creation text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_id uuid; v_uid uuid; p private.hc_request_preview_pilot_v177%ROWTYPE; j private.hc_request_preview_job_v177%ROWTYPE; v_run uuid; res jsonb; e record; q uuid; fp text; n integer:=0; svc text;
BEGIN
 IF public.hc_preview_admin_request_mail_enabled_v229(p_numero) IS DISTINCT FROM true THEN RAISE EXCEPTION 'HC_QA_ONLY'; END IF;
 SELECT auth_user_id INTO STRICT v_uid FROM public.comptes_clients WHERE numero=upper(btrim(p_numero));
 SELECT * INTO STRICT p FROM private.hc_request_preview_pilot_v177 WHERE auth_user_id=v_uid AND enabled;
 svc:=p_demande->>'type_service';
 IF lower(p_demande->>'email') IS DISTINCT FROM p.email OR svc IS NULL OR svc NOT IN ('convoyage','stockage','convoyage_stockage','nettoyage','professionnel') OR length(coalesce(p_cle_creation,''))<32 THEN RAISE EXCEPTION 'HC_QA_REQUEST_INVALID'; END IF;
 v_id:=(p_demande->>'id')::uuid; IF v_id IS NULL THEN RAISE EXCEPTION 'HC_QA_REQUEST_INVALID'; END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hc_request_mail_scope_v110',0));
 SELECT * INTO j FROM private.hc_request_preview_job_v177 WHERE request_id=v_id;
 IF FOUND THEN
  IF j.auth_user_id IS DISTINCT FROM v_uid THEN RAISE EXCEPTION 'HC_QA_ONLY';END IF;
  res:=public.creer_demande_admin(p_numero,p_demande,p_vehicules,p_cle_creation);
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
 res:=public.creer_demande_admin(p_numero,p_demande,p_vehicules,p_cle_creation);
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
END $function$
;
REVOKE ALL ON FUNCTION public.hc_creer_demande_admin_preview_v229(text,jsonb,jsonb,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hc_creer_demande_admin_preview_v229(text,jsonb,jsonb,text) TO authenticated;
