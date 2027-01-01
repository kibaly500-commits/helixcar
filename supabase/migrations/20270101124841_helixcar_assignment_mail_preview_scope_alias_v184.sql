CREATE OR REPLACE FUNCTION public.hc_decider_candidature_preview_v184(p_candidature_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE job private.hc_assignment_preview_job_v184%ROWTYPE; mid uuid; cid uuid; pid uuid; did uuid; prep uuid; v_run uuid; res jsonb; e record; q uuid; fp text; n integer:=0;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() OR coalesce(nullif(current_setting('request.headers',true),''),'{}')::jsonb->>'origin' IS DISTINCT FROM 'https://helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app' THEN RAISE EXCEPTION 'HC_QA_ONLY';END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hc_request_mail_scope_v110',0));
 SELECT * INTO job FROM private.hc_assignment_preview_job_v184 WHERE candidature_id=p_candidature_id;
 IF FOUND THEN RETURN jsonb_build_object('ok',true,'code','INCHANGEE','mail_recette_serveur',true);END IF;
 IF public.hc_assignment_preview_enabled_v184(p_candidature_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'HC_QA_ONLY';END IF;
 PERFORM private.hc_assignment_preview_cleanup_v184();
 IF EXISTS(SELECT 1 FROM private.hc_mail_source_scope_v71) OR EXISTS(SELECT 1 FROM private.hc_mail_qa_run_v72 WHERE NOT closed AND ends_at>clock_timestamp()) THEN RAISE EXCEPTION 'HC_QA_MAIL_BUSY';END IF;
 SELECT m.id,m.client_id,oc.convoyeur_id,m.devis_source_id,m.preparation_id INTO STRICT mid,cid,pid,did,prep
 FROM public.opportunite_candidatures oc JOIN public.opportunites o ON o.id=oc.opportunite_id JOIN public.missions m ON m.id=o.mission_id WHERE oc.id=p_candidature_id;
 IF EXISTS(SELECT 1 FROM private.hc_mail_source_events_v71 evt WHERE evt.mission_id=mid AND evt.template_id IN ('mission_assigned_client','mission_assigned_partner','mission_assigned_admin')) THEN RAISE EXCEPTION 'HC_QA_PREEXISTING_EVENT';END IF;
 INSERT INTO private.hc_mail_qa_run_v72(ends_at) VALUES(clock_timestamp()+interval '20 minutes') RETURNING id INTO v_run;
 INSERT INTO private.hc_assignment_preview_job_v184(candidature_id,run_id,mission_id,client_id,partenaire_id,devis_id) VALUES(p_candidature_id,v_run,mid,cid,pid,did);
 INSERT INTO private.hc_mail_source_scope_v71(kind,entity_id) VALUES('client',cid);
 INSERT INTO private.hc_opportunity_mail_scope_v118(run_id,preparation_id,client_id,devis_id,partenaire_id) VALUES(v_run,prep,cid,did,pid);
 INSERT INTO private.hc_mail_qa_cohort_v77(run_id,source_table,source_id,template_id,recipient_role) VALUES
 (v_run,'missions',mid,'mission_assigned_client','client'),(v_run,'missions',mid,'mission_assigned_admin','admin'),(v_run,'missions',mid,'mission_assigned_partner','partenaire');
 res:=public.decider_candidature(p_candidature_id,'retenu');
 IF res->>'ok' IS DISTINCT FROM 'true' OR res->>'code' IS DISTINCT FROM 'POURVUE' OR NOT private.hc_assignment_mail_current_v119(v_run,mid,pid,cid,did) THEN RAISE EXCEPTION 'HC_QA_ASSIGNMENT_NOT_CONFIRMED';END IF;
 FOR e IN SELECT id FROM private.hc_mail_source_events_v71 WHERE source_table='missions' AND source_id=mid AND mission_id=mid AND client_id=cid AND partenaire_id=pid AND devis_id=did AND template_id IN ('mission_assigned_client','mission_assigned_admin','mission_assigned_partner') AND mode='recette' AND state='a_verifier' LOOP
  fp:=private.hc_mail_qa_proof_v77(v_run,e.id);IF fp IS NULL THEN RAISE EXCEPTION 'HC_QA_MAIL_PROOF_FAILED';END IF;
  INSERT INTO private.hc_mail_qa_queue_v77(run_id,event_id,identity_fingerprint) VALUES(v_run,e.id,fp) RETURNING id INTO q;
  INSERT INTO private.hc_assignment_preview_dispatch_v184(queue_id,candidature_id) VALUES(q,p_candidature_id);
  n:=n+1;
 END LOOP;
 IF n<>3 THEN RAISE EXCEPTION 'HC_QA_MAIL_PROOF_FAILED';END IF;
 PERFORM private.hc_assignment_preview_dispatch_v184(v_run);
 RETURN res||jsonb_build_object('mail_recette_serveur',true);
END $$;
