-- V76 additive candidate. Existing signed webhook route and existing outbox preserved.
BEGIN;
ALTER TABLE private.hc_callback_qa_run_v75 ADD COLUMN manual_receipt_verified_at timestamptz;
ALTER TABLE private.hc_callback_qa_run_v75 ADD COLUMN manual_receipt_verification text CHECK(manual_receipt_verification='gmail_exact_message');
ALTER TABLE private.hc_callback_qa_run_v75 ADD CHECK((manual_receipt_verified_at IS NULL)=(manual_receipt_verification IS NULL));
CREATE TABLE private.hc_callback_qa_provider_events_v76(
 event_id text PRIMARY KEY CHECK(length(event_id) BETWEEN 1 AND 200),
 run_id uuid NOT NULL REFERENCES private.hc_callback_qa_run_v75(run_id),
 provider_id text NOT NULL CHECK(length(provider_id) BETWEEN 1 AND 100),
 event_type text NOT NULL CHECK(event_type IN ('delivered','bounced','complained','failed','suppressed')),
 occurred_at timestamptz NOT NULL, received_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE private.hc_callback_qa_provider_events_v76 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_callback_qa_provider_events_v76 FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.hc_callback_qa_record_webhook_v76(p_event_id text,p_provider text,p_type text,p_time timestamptz) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r private.hc_callback_qa_run_v75%ROWTYPE; prior private.hc_callback_qa_provider_events_v76%ROWTYPE; last_at timestamptz;
BEGIN
 IF auth.uid() IS NOT NULL OR p_event_id IS NULL OR length(p_event_id) NOT BETWEEN 1 AND 200 OR p_provider IS NULL OR length(p_provider) NOT BETWEEN 1 AND 100 OR p_type IS NULL OR p_type NOT IN ('delivered','bounced','complained','failed','suppressed') OR p_time IS NULL OR p_time>clock_timestamp()+interval '5 minutes' THEN RETURN false;END IF;
 SELECT * INTO r FROM private.hc_callback_qa_run_v75 WHERE provider_id=p_provider AND accepted_at IS NOT NULL AND state IN ('accepted','delivered','failed') FOR UPDATE;
 IF NOT FOUND OR r.claimed_at IS NULL OR p_time<r.claimed_at-interval '2 minutes' THEN RETURN false;END IF;
 SELECT * INTO prior FROM private.hc_callback_qa_provider_events_v76 WHERE event_id=p_event_id;
 IF FOUND THEN RETURN prior.run_id=r.run_id AND prior.provider_id=p_provider AND prior.event_type=p_type AND prior.occurred_at=p_time;END IF;
 SELECT max(occurred_at) INTO last_at FROM private.hc_callback_qa_provider_events_v76 WHERE run_id=r.run_id;
 INSERT INTO private.hc_callback_qa_provider_events_v76(event_id,run_id,provider_id,event_type,occurred_at)
 VALUES(p_event_id,r.run_id,p_provider,p_type,p_time) ON CONFLICT(event_id) DO NOTHING;
 IF NOT FOUND THEN
  SELECT * INTO prior FROM private.hc_callback_qa_provider_events_v76 WHERE event_id=p_event_id;
  RETURN prior.run_id=r.run_id AND prior.provider_id=p_provider AND prior.event_type=p_type AND prior.occurred_at=p_time;
 END IF;
 -- Audit all valid terminal provider facts. Never downgrade proven delivery to failed;
 -- an older event cannot overwrite the latest terminal evidence.
 IF r.state<>'delivered' AND (last_at IS NULL OR p_time>=last_at) THEN
  UPDATE private.hc_callback_qa_run_v75 SET state=CASE WHEN p_type='delivered' THEN 'delivered' ELSE 'failed' END,delivery_at=p_time WHERE run_id=r.run_id;
 END IF;
 RETURN true;
END;$f$;
REVOKE ALL ON FUNCTION private.hc_callback_qa_record_webhook_v76(text,text,text,timestamptz) FROM PUBLIC,anon,authenticated,service_role;
-- Owner-only explicit observation of a Gmail message already seen; not an automatic provider receipt.
CREATE FUNCTION private.hc_callback_qa_manual_receipt_v76(p_run uuid,p_provider text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF auth.uid() IS NOT NULL OR p_provider IS NULL THEN RETURN false;END IF;
 UPDATE private.hc_callback_qa_run_v75 SET manual_receipt_verified_at=clock_timestamp(),manual_receipt_verification='gmail_exact_message'
 WHERE run_id=p_run AND provider_id=p_provider AND state IN ('accepted','delivered') AND accepted_at IS NOT NULL AND manual_receipt_verified_at IS NULL;
 RETURN FOUND;
END;$f$;
REVOKE ALL ON FUNCTION private.hc_callback_qa_manual_receipt_v76(uuid,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.hc_record_email_recette_webhook_event(p_event_id text, p_provider_id text, p_type text, p_time timestamp with time zone, p_recipient text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if p_recipient is distinct from 'helixcarpro+qa-mail-v44-2031@gmail.com'
    or p_event_id is null or length(p_event_id) not between 1 and 200
    or p_provider_id is null or length(p_provider_id) not between 1 and 100
    or p_time is null or p_type is null
    or p_type not in ('sent','delayed','delivered','bounced','complained','failed','suppressed') then
   return false;
 end if;
 -- V76: existing outbox remains primary. A separate exact singleton V75 is only
 -- considered when the legacy provider ID has no accepted outbox match.
 if not exists(select 1 from private.hc_email_outbox 
    where provider_id=p_provider_id and recipient=p_recipient and state='accepted') then
   -- If the provider callback wins the race against saving its ID, retry rather than storing an unlinked event.
   if exists(select 1 from private.hc_callback_qa_run_v75 r where r.provider_id=p_provider_id and r.accepted_at is not null and r.state in ('accepted','delivered','failed')) then
     return private.hc_callback_qa_record_webhook_v76(p_event_id,p_provider_id,p_type,p_time);
   end if;
   if p_type in ('delivered','bounced','complained','failed','suppressed')
      and exists(select 1 from private.hc_callback_qa_run_v75 r where r.state='claimed' and r.provider_id is null and r.claimed_at>=clock_timestamp()-interval '15 minutes' and p_time>=r.claimed_at-interval '2 minutes' and p_time<=clock_timestamp()+interval '5 minutes') then
     raise exception 'HC_QA_PROVIDER_PENDING';
   end if;
   if exists(select 1 from private.hc_email_outbox where recipient=p_recipient and state='sending') then
     raise exception 'HC_QA_PROVIDER_PENDING';
   end if;
   return false;
 end if;
 perform public.hc_record_email_event(p_event_id,p_provider_id,p_type,p_time);
 update private.hc_email_outbox set last_delivery_check=now(),delivery_check_error=null
 where provider_id=p_provider_id and recipient=p_recipient;
 return true;
end $function$;
CREATE OR REPLACE FUNCTION public.hc_callback_qa_cleanup_v75(p_run uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r private.hc_callback_qa_run_v75%ROWTYPE;
BEGIN
 IF auth.uid() IS NOT NULL THEN RETURN false;END IF;
 SELECT * INTO r FROM private.hc_callback_qa_run_v75 WHERE run_id=p_run FOR UPDATE;
 IF NOT FOUND OR (r.state NOT IN ('delivered','failed','ambiguous','expired','obsolete') AND NOT (r.state='accepted' AND r.manual_receipt_verified_at IS NOT NULL)) OR r.cleaned_at IS NOT NULL THEN RETURN false;END IF;
 DELETE FROM public.recontacts WHERE id=r.recontact_id AND telephone='RECETTE - AUCUN NUMERO' AND email IS NULL AND prenom IS NULL AND nom='RECETTE V75 - NE PAS CONTACTER' AND statut='recette_ne_pas_contacter' AND message IS NULL;
 IF NOT FOUND AND EXISTS(SELECT 1 FROM public.recontacts WHERE id=r.recontact_id) THEN RETURN false;END IF;
 DELETE FROM private.hc_mail_source_scope_v71 WHERE kind='recontact' AND entity_id=r.recontact_id;
 UPDATE private.hc_mail_source_events_v71 SET state='obsolete' WHERE id=r.event_id;
 UPDATE private.hc_callback_qa_run_v75 SET cleaned_at=clock_timestamp() WHERE run_id=p_run;
 RETURN true;
END;$function$;
REVOKE ALL ON FUNCTION public.hc_record_email_recette_webhook_event(text,text,text,timestamptz,text),public.hc_callback_qa_cleanup_v75(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_record_email_recette_webhook_event(text,text,text,timestamptz,text),public.hc_callback_qa_cleanup_v75(uuid) TO service_role;
COMMIT;

