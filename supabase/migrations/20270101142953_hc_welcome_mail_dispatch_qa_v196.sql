CREATE TABLE private.hc_welcome_mail_dispatch_qa_v196 (
  event_id uuid PRIMARY KEY REFERENCES private.hc_mail_source_events_v71(id),
  run_id uuid NOT NULL REFERENCES private.hc_mail_qa_run_v72(id),
  queue_id uuid NOT NULL UNIQUE REFERENCES private.hc_mail_qa_queue_v77(id),
  net_request_id bigint NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE private.hc_welcome_mail_dispatch_qa_v196 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_welcome_mail_dispatch_qa_v196 FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.hc_welcome_mail_dispatch_qa_v196() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE rid uuid; qid uuid; t text; req bigint;
BEGIN
  IF NEW.template_id<>'account_welcome' OR NEW.source_table<>'comptes_clients' OR NEW.recipient_role<>'client' OR NEW.mode<>'recette' OR NEW.compte_id IS DISTINCT FROM NEW.source_id THEN RETURN NEW; END IF;
  SELECT s.run_id INTO rid FROM private.hc_welcome_mail_scope_v123 s
    JOIN private.hc_mail_qa_run_v72 r ON r.id=s.run_id AND NOT r.closed AND clock_timestamp()<r.ends_at
    WHERE s.account_id=NEW.compte_id AND s.recipient='helixcarpro+qa-v123-v196-default-url@gmail.com'
      AND NEW.observed_at>=s.declared_at AND private.hc_welcome_mail_current_v123(s.run_id,s.account_id)
      AND NOT EXISTS (SELECT 1 FROM private.hc_welcome_mail_dispatch_qa_v196 d WHERE d.event_id=NEW.id);
  IF rid IS NULL THEN RETURN NEW; END IF;
  qid:=public.hc_mail_qa_enqueue_v77(rid,NEW.id); IF qid IS NULL THEN RETURN NEW; END IF;
  SELECT decrypted_secret INTO t FROM vault.decrypted_secrets WHERE name='hc_email_recette_worker_token_v44';
  IF t IS NULL OR t!~'^[a-f0-9]{64}$' THEN RETURN NEW; END IF;
  SELECT net.http_post(url:='https://zsetmqnmmupqbkgqbjbo.supabase.co/functions/v1/helixcar-mail-qa-v77',body:=jsonb_build_object('run_id',rid,'queue_id',qid),headers:=jsonb_build_object('Content-Type','application/json','x-hc-email-worker',t)) INTO req;
  IF req IS NOT NULL THEN
    INSERT INTO private.hc_welcome_mail_dispatch_qa_v196(event_id,run_id,queue_id,net_request_id) VALUES(NEW.id,rid,qid,req);
  END IF;
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  INSERT INTO private.hc_mail_source_observer_errors_v71(source_table,source_id,sqlstate) VALUES('welcome_dispatch_v196',NEW.source_id,sqlstate);
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.hc_welcome_mail_dispatch_qa_v196() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER hc_welcome_mail_dispatch_qa_v196 AFTER INSERT ON private.hc_mail_source_events_v71
 FOR EACH ROW WHEN(NEW.template_id='account_welcome' AND NEW.source_table='comptes_clients' AND NEW.recipient_role='client' AND NEW.mode='recette') EXECUTE FUNCTION private.hc_welcome_mail_dispatch_qa_v196();