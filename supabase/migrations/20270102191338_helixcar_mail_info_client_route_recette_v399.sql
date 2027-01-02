-- Candidate: exact QA-only links to the existing request, with no writes, triggers or sends.
CREATE OR REPLACE FUNCTION public.hc_mail_qa_info_route_v398(p_run uuid,p_queue uuid,p_claim uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT jsonb_build_object('reference',c.numero_client,'role',e.recipient_role,'template_id',e.template_id)
 FROM private.hc_mail_qa_queue_v77 q
 JOIN private.hc_mail_qa_run_v72 r ON r.id=q.run_id
 JOIN private.hc_mail_source_events_v71 e ON e.id=q.event_id
 JOIN public.clients c ON c.id=e.client_id
 WHERE auth.uid() IS NULL
 AND q.id=p_queue AND q.run_id=p_run AND q.claim_token=p_claim
 AND q.state='claimed' AND q.dispatch_confirmed_at IS NULL
 AND q.claimed_at>=clock_timestamp()-interval '2 minutes'
 AND NOT r.closed AND r.ends_at>clock_timestamp()
 AND e.mode='recette' AND e.state='a_verifier'
 AND private.hc_mail_qa_proof_v77(p_run,q.event_id)=q.identity_fingerprint
 AND c.numero_client ~ '^HC-[0-9]{4}-[0-9]{4,8}$'
 AND e.template_id='info_client' AND e.recipient_role='client'
 AND e.source_table='devis'
 AND EXISTS (SELECT 1 FROM public.devis d WHERE d.id=e.source_id AND d.id=e.devis_id AND d.client_id=c.id AND d.version=e.source_version AND private.hc_info_client_mail_eligible_v106(d.id,c.id,e.source_version) IS TRUE)
$f$;
REVOKE ALL ON FUNCTION public.hc_mail_qa_info_route_v398(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_mail_qa_info_route_v398(uuid,uuid,uuid) TO service_role;
