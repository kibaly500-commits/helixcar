-- V184: one explicitly isolated QA assignment. No production dispatch or real recipient.
CREATE TABLE private.hc_assignment_preview_job_v184(
 candidature_id uuid PRIMARY KEY, run_id uuid NOT NULL UNIQUE REFERENCES private.hc_mail_qa_run_v72(id), mission_id uuid NOT NULL UNIQUE, client_id uuid NOT NULL, partenaire_id uuid NOT NULL, devis_id uuid NOT NULL, created_at timestamptz NOT NULL DEFAULT clock_timestamp(), closed_at timestamptz
);
CREATE TABLE private.hc_assignment_preview_dispatch_v184(
 queue_id uuid PRIMARY KEY REFERENCES private.hc_mail_qa_queue_v77(id), candidature_id uuid NOT NULL REFERENCES private.hc_assignment_preview_job_v184(candidature_id), attempts integer NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 2), last_attempt_at timestamptz, last_net_id bigint
);
ALTER TABLE private.hc_assignment_preview_job_v184 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_assignment_preview_dispatch_v184 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_assignment_preview_job_v184, private.hc_assignment_preview_dispatch_v184 FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.hc_assignment_preview_enabled_v184(p_candidature_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT auth.uid() IS NOT NULL AND public.est_admin()
 AND coalesce(nullif(current_setting('request.headers',true),''),'{}')::jsonb->>'origin'='https://helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app'
 AND EXISTS(SELECT 1 FROM private.hc_mail_source_config_v71 WHERE singleton AND mode='recette')
 AND EXISTS(SELECT 1 FROM public.opportunite_candidatures oc JOIN public.opportunites o ON o.id=oc.opportunite_id
 JOIN public.missions m ON m.id=o.mission_id JOIN public.clients c ON c.id=m.client_id JOIN public.devis d ON d.id=m.devis_source_id AND d.client_id=c.id
 JOIN public.convoyeurs co ON co.id=oc.convoyeur_id JOIN auth.users u ON u.id=c.auth_user_id AND u.email_confirmed_at IS NOT NULL AND u.deleted_at IS NULL
 WHERE oc.id=p_candidature_id AND oc.etat IN ('a_etudier','preselectionne') AND o.statut='a_pourvoir' AND o.nb_professionnels=1 AND m.statut='en_attente' AND m.convoyeur_id IS NULL
 AND c.id='0492939d-1675-4c7b-95e2-4aa977157ffd' AND c.auth_user_id='ffa6f944-9cc7-4b1b-acce-d97e34431497' AND lower(c.email)='helixcarpro+qa-v58-filleul-1021@gmail.com' AND lower(u.email)=lower(c.email)
 AND d.id='288dac94-a670-4fef-89f2-8ed2beb4cd7f' AND d.reference='DEV-2027-0006' AND d.paiement_statut='paye' AND private.hc_mail_source_paid_v71(d.id,c.id)
 AND co.id='6ef8109b-8cc1-4b06-914a-3b1983642303' AND co.auth_user_id='41b98d29-e2b1-432a-9c64-542be8f94ead'
 AND private.hc_mode_mission(m.id)='recette' AND private.hc_opportunity_recette_eligible_v118(o.id,co.id)
 AND m.type_mission='convoyage' AND m.date_prise_en_charge AT TIME ZONE 'Europe/Paris'>clock_timestamp()+interval '30 minutes'
 AND NOT EXISTS(SELECT 1 FROM public.opportunite_candidatures other WHERE other.opportunite_id=o.id AND other.etat='retenu')
 AND NOT EXISTS(SELECT 1 FROM public.paiement_evenements e WHERE e.devis_id=d.id AND e.fournisseur<>'test')
 );
$$;
REVOKE ALL ON FUNCTION public.hc_assignment_preview_enabled_v184(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_assignment_preview_enabled_v184(uuid) TO authenticated;

CREATE FUNCTION private.hc_assignment_preview_cleanup_v184() RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE j record; n integer:=0;
BEGIN
 FOR j IN SELECT a.*,r.ends_at FROM private.hc_assignment_preview_job_v184 a JOIN private.hc_mail_qa_run_v72 r ON r.id=a.run_id WHERE a.closed_at IS NULL AND (r.ends_at<=clock_timestamp() OR ((SELECT count(*) FROM private.hc_assignment_preview_dispatch_v184 d WHERE d.candidature_id=a.candidature_id)=3 AND NOT EXISTS(SELECT 1 FROM private.hc_assignment_preview_dispatch_v184 d JOIN private.hc_mail_qa_queue_v77 q ON q.id=d.queue_id WHERE d.candidature_id=a.candidature_id AND q.state IN('queued','claimed')))) FOR UPDATE OF a SKIP LOCKED LOOP
  UPDATE private.hc_mail_qa_queue_v77 q SET state='expired' WHERE q.run_id=j.run_id AND q.state='queued' AND EXISTS(SELECT 1 FROM private.hc_assignment_preview_dispatch_v184 di WHERE di.queue_id=q.id AND di.candidature_id=j.candidature_id) AND j.ends_at<=clock_timestamp();
  UPDATE private.hc_mail_qa_run_v72 SET closed=true WHERE id=j.run_id AND NOT closed;
  DELETE FROM private.hc_mail_source_scope_v71 WHERE kind='client' AND entity_id=j.client_id;
  UPDATE private.hc_assignment_preview_job_v184 SET closed_at=clock_timestamp() WHERE candidature_id=j.candidature_id;
  n:=n+1;
 END LOOP;RETURN n;
END $$;
CREATE FUNCTION private.hc_assignment_preview_dispatch_v184(p_run uuid) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE z record; t text; v_net bigint; n integer:=0;
BEGIN
 SELECT decrypted_secret INTO t FROM vault.decrypted_secrets WHERE name='hc_email_recette_worker_token_v44';
 IF t IS NULL OR t !~ '^[a-f0-9]{64}$' THEN RETURN 0; END IF;
 FOR z IN SELECT di.queue_id,q.event_id,q.identity_fingerprint,j.candidature_id FROM private.hc_assignment_preview_dispatch_v184 di JOIN private.hc_assignment_preview_job_v184 j ON j.candidature_id=di.candidature_id AND j.run_id=p_run AND j.closed_at IS NULL JOIN private.hc_mail_qa_queue_v77 q ON q.id=di.queue_id AND q.run_id=j.run_id AND q.state='queued' JOIN private.hc_mail_qa_run_v72 r ON r.id=j.run_id AND NOT r.closed AND r.ends_at>clock_timestamp() JOIN private.hc_mail_source_events_v71 e ON e.id=q.event_id AND e.source_id=j.mission_id AND e.client_id=j.client_id AND e.partenaire_id=j.partenaire_id AND e.devis_id=j.devis_id AND e.template_id IN ('mission_assigned_client','mission_assigned_partner','mission_assigned_admin') AND e.observed_at>=clock_timestamp()-interval '10 minutes' WHERE di.attempts<2 AND (di.last_attempt_at IS NULL OR di.last_attempt_at<=clock_timestamp()-interval '1 minute') FOR UPDATE OF di SKIP LOCKED LOOP
  IF private.hc_mail_qa_proof_v77(p_run,z.event_id) IS DISTINCT FROM z.identity_fingerprint THEN UPDATE private.hc_mail_qa_queue_v77 SET state='obsolete' WHERE id=z.queue_id AND state='queued';CONTINUE;END IF;
  SELECT net.http_post(url:='https://zsetmqnmmupqbkgqbjbo.supabase.co/functions/v1/helixcar-mail-attribution-qa-v184',body:=jsonb_build_object('run_id',p_run,'queue_id',z.queue_id),headers:=jsonb_build_object('Content-Type','application/json','x-hc-email-worker',t)) INTO v_net;
  UPDATE private.hc_assignment_preview_dispatch_v184 SET attempts=attempts+1,last_attempt_at=clock_timestamp(),last_net_id=v_net WHERE queue_id=z.queue_id;
  n:=n+1;
 END LOOP;RETURN n;
END $$;
CREATE FUNCTION private.hc_assignment_preview_pump_v184() RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE j record; n integer:=0;
BEGIN
 PERFORM private.hc_assignment_preview_cleanup_v184();
 FOR j IN SELECT a.run_id FROM private.hc_assignment_preview_job_v184 a JOIN private.hc_mail_qa_run_v72 r ON r.id=a.run_id AND NOT r.closed AND r.ends_at>clock_timestamp() WHERE a.closed_at IS NULL LOOP n:=n+private.hc_assignment_preview_dispatch_v184(j.run_id); END LOOP;
 PERFORM private.hc_assignment_preview_cleanup_v184();RETURN n;
END $$;
REVOKE ALL ON FUNCTION private.hc_assignment_preview_cleanup_v184(),private.hc_assignment_preview_dispatch_v184(uuid),private.hc_assignment_preview_pump_v184() FROM PUBLIC,anon,authenticated;

CREATE FUNCTION public.hc_decider_candidature_preview_v184(p_candidature_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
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
 IF EXISTS(SELECT 1 FROM private.hc_mail_source_events_v71 e WHERE e.mission_id=mid AND e.template_id IN ('mission_assigned_client','mission_assigned_partner','mission_assigned_admin')) THEN RAISE EXCEPTION 'HC_QA_PREEXISTING_EVENT';END IF;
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
REVOKE ALL ON FUNCTION public.hc_decider_candidature_preview_v184(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_decider_candidature_preview_v184(uuid) TO authenticated;

CREATE FUNCTION public.hc_assignment_preview_context_v184(p_run uuid,p_queue uuid,p_claim uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT jsonb_build_object('reference',m.reference_courte,'template_id',e.template_id,'role',e.recipient_role,'metier',m.type_mission,'prenom',CASE e.recipient_role WHEN 'client' THEN 'Camille' WHEN 'partenaire' THEN 'Aya' ELSE '' END)
 FROM private.hc_mail_qa_queue_v77 q JOIN private.hc_assignment_preview_dispatch_v184 di ON di.queue_id=q.id JOIN private.hc_assignment_preview_job_v184 j ON j.candidature_id=di.candidature_id AND j.run_id=q.run_id AND j.closed_at IS NULL
 JOIN private.hc_mail_source_events_v71 e ON e.id=q.event_id AND e.source_id=j.mission_id AND e.mission_id=j.mission_id AND e.client_id=j.client_id AND e.partenaire_id=j.partenaire_id AND e.devis_id=j.devis_id
 JOIN public.missions m ON m.id=j.mission_id
 WHERE auth.uid() IS NULL AND q.run_id=p_run AND q.id=p_queue AND q.claim_token=p_claim AND q.state='claimed'
 AND j.client_id='0492939d-1675-4c7b-95e2-4aa977157ffd' AND j.devis_id='288dac94-a670-4fef-89f2-8ed2beb4cd7f' AND j.partenaire_id='6ef8109b-8cc1-4b06-914a-3b1983642303'
 AND e.template_id IN ('mission_assigned_client','mission_assigned_admin','mission_assigned_partner') AND m.type_mission='convoyage'
 AND private.hc_mail_qa_proof_v77(p_run,e.id)=q.identity_fingerprint
$$;
REVOKE ALL ON FUNCTION public.hc_assignment_preview_context_v184(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_assignment_preview_context_v184(uuid,uuid,uuid) TO service_role;
-- Cron activation after the isolated endpoint and UI are verified.
