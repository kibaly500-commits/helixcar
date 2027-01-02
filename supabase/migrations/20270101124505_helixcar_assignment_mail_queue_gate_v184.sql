CREATE FUNCTION public.hc_assignment_preview_queue_v184(p_run uuid,p_queue uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT auth.uid() IS NULL AND EXISTS (
 SELECT 1 FROM private.hc_mail_qa_queue_v77 q JOIN private.hc_assignment_preview_dispatch_v184 di ON di.queue_id=q.id JOIN private.hc_assignment_preview_job_v184 j ON j.candidature_id=di.candidature_id AND j.run_id=q.run_id AND j.closed_at IS NULL
 JOIN private.hc_mail_source_events_v71 e ON e.id=q.event_id AND e.mission_id=j.mission_id AND e.source_id=j.mission_id AND e.client_id=j.client_id AND e.partenaire_id=j.partenaire_id AND e.devis_id=j.devis_id
 JOIN private.hc_mail_qa_run_v72 r ON r.id=q.run_id AND NOT r.closed AND r.ends_at>clock_timestamp()
 WHERE q.id=p_queue AND q.run_id=p_run AND q.state='queued' AND e.template_id IN ('mission_assigned_client','mission_assigned_admin','mission_assigned_partner')
 AND j.client_id='0492939d-1675-4c7b-95e2-4aa977157ffd' AND j.devis_id='288dac94-a670-4fef-89f2-8ed2beb4cd7f' AND j.partenaire_id='6ef8109b-8cc1-4b06-914a-3b1983642303'
 AND private.hc_mail_qa_proof_v77(p_run,e.id)=q.identity_fingerprint );
$$;
REVOKE ALL ON FUNCTION public.hc_assignment_preview_queue_v184(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_assignment_preview_queue_v184(uuid,uuid) TO service_role;
