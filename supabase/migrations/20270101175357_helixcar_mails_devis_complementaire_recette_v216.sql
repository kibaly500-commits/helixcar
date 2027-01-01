-- V216 candidate: apply only after V215 avenant and V213 payment. No backfill or network.
CREATE TABLE private.hc_stockage_avenant_mails_v216(
 prolongation_id uuid NOT NULL REFERENCES private.hc_stockage_avenants_v215(prolongation_id),
 evenement text NOT NULL CHECK(evenement IN ('quote_available','payment_received')),
 client_id uuid NOT NULL REFERENCES public.clients(id), devis_id uuid NOT NULL REFERENCES public.devis(id),
 snapshot jsonb NOT NULL, cree_le timestamptz NOT NULL DEFAULT clock_timestamp(),
 etat text NOT NULL DEFAULT 'pending' CHECK(etat IN ('pending','claimed','accepted','failed','ambiguous','obsolete')),
 claim_token uuid UNIQUE, premier_essai timestamptz, fournisseur_id uuid UNIQUE, termine_le timestamptz,
 PRIMARY KEY(prolongation_id,evenement),CHECK((claim_token IS NULL)=(premier_essai IS NULL)),
 CHECK((etat='accepted')=(fournisseur_id IS NOT NULL))
);
ALTER TABLE private.hc_stockage_avenant_mails_v216 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_stockage_avenant_mails_v216 FROM public,anon,authenticated,service_role;

CREATE FUNCTION private.hc_stockage_avenant_mail_enqueue_v216(pid uuid,ev text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE a private.hc_stockage_avenants_v215%rowtype;c public.clients%rowtype;p private.hc_stockage_prolongation_payments_v213%rowtype;s jsonb;
BEGIN
 IF ev NOT IN ('quote_available','payment_received') THEN RETURN false;END IF;
 SELECT * INTO a FROM private.hc_stockage_avenants_v215 WHERE prolongation_id=pid;
 IF NOT FOUND OR a.snapshot->>'recette' IS DISTINCT FROM 'true' OR a.empreinte IS DISTINCT FROM md5(a.snapshot::text)
 OR private.hc_mode_paiement_devis(a.devis_id) IS DISTINCT FROM 'recette'
 OR NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=a.client_id AND devis_id=a.devis_id AND expire_at>clock_timestamp() AND projection_autorisee)
 THEN RETURN false;END IF;
 SELECT * INTO c FROM public.clients WHERE id=a.client_id;
 IF NOT FOUND OR c.email IS NULL OR c.email !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$' THEN RETURN false;END IF;
 s:=a.snapshot||jsonb_build_object('email',c.email,'evenement',ev,'empreinte',a.empreinte);
 IF ev='payment_received' THEN
  SELECT * INTO p FROM private.hc_stockage_prolongation_payments_v213 WHERE prolongation_id=pid;
  IF NOT FOUND OR p.confirme_le IS NULL OR p.provider IS DISTINCT FROM 'stripe_test' OR p.session_id IS NULL OR p.session_id !~ '^cs_test_[a-zA-Z0-9_]+$'
  OR p.payment_intent IS NULL OR p.payment_intent !~ '^pi_[a-zA-Z0-9_]+$' OR p.client_id IS DISTINCT FROM a.client_id OR p.devis_id IS DISTINCT FROM a.devis_id
  OR p.email IS DISTINCT FROM c.email OR p.owner_uid IS DISTINCT FROM c.auth_user_id OR a.accepte_le IS NULL
  OR p.montant_centimes IS DISTINCT FROM (s->>'montant_centimes')::bigint THEN RETURN false;END IF;
  s:=s||jsonb_build_object('provider','stripe_test','confirme_le',p.confirme_le);
 END IF;
 INSERT INTO private.hc_stockage_avenant_mails_v216(prolongation_id,evenement,client_id,devis_id,snapshot)
 VALUES(pid,ev,a.client_id,a.devis_id,s) ON CONFLICT DO NOTHING;RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_avenant_mail_enqueue_v216(uuid,text) FROM public,anon,authenticated,service_role;

CREATE FUNCTION private.hc_stockage_avenant_mail_insert_v216() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN PERFORM private.hc_stockage_avenant_mail_enqueue_v216(new.prolongation_id,'quote_available'); RETURN new;END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_avenant_mail_insert_v216() FROM public,anon,authenticated,service_role;
CREATE TRIGGER hc_stockage_avenant_mail_v216 AFTER INSERT ON private.hc_stockage_avenants_v215 FOR EACH ROW EXECUTE FUNCTION private.hc_stockage_avenant_mail_insert_v216();

CREATE FUNCTION private.hc_stockage_avenant_mail_payment_v216() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN IF old.confirme_le IS NULL AND new.confirme_le IS NOT NULL AND new.provider='stripe_test' THEN PERFORM private.hc_stockage_avenant_mail_enqueue_v216(new.prolongation_id,'payment_received');END IF; RETURN new;END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_avenant_mail_payment_v216() FROM public,anon,authenticated,service_role;
CREATE TRIGGER hc_stockage_avenant_mail_payment_v216 AFTER UPDATE OF confirme_le ON private.hc_stockage_prolongation_payments_v213 FOR EACH ROW EXECUTE FUNCTION private.hc_stockage_avenant_mail_payment_v216();

CREATE FUNCTION public.hc_stockage_avenant_mail_claim_v216(p_id uuid,p_event text,p_actor uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m private.hc_stockage_avenant_mails_v216%rowtype;a private.hc_stockage_avenants_v215%rowtype;p private.hc_stockage_prolongation_payments_v213%rowtype; tok uuid:=gen_random_uuid();
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 SELECT * INTO m FROM private.hc_stockage_avenant_mails_v216 WHERE prolongation_id=p_id AND evenement=p_event FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','ABSENT');END IF;
 IF NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=m.client_id AND devis_id=m.devis_id AND projection_autorisee AND expire_at>clock_timestamp())
 OR private.hc_mode_paiement_devis(m.devis_id) IS DISTINCT FROM 'recette'
 OR m.snapshot->>'email' !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR NOT EXISTS(SELECT 1 FROM public.clients WHERE id=m.client_id AND email=m.snapshot->>'email')
 OR (p_event='quote_available' AND NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongations_v1 WHERE id=p_id AND auteur=p_actor))
 OR (p_event='payment_received' AND NOT EXISTS(SELECT 1 FROM public.clients WHERE id=m.client_id AND auth_user_id=p_actor))
 THEN RETURN jsonb_build_object('code','NON_AUTORISE');END IF;
 IF m.etat<>'pending' THEN RETURN jsonb_build_object('code',upper(m.etat));END IF;
 SELECT * INTO a FROM private.hc_stockage_avenants_v215 WHERE prolongation_id=p_id;
 IF NOT FOUND OR a.empreinte IS DISTINCT FROM m.snapshot->>'empreinte' OR a.empreinte IS DISTINCT FROM md5(a.snapshot::text) THEN RETURN jsonb_build_object('code','NON_AUTORISE');END IF;
 IF p_event='quote_available' AND (a.accepte_le IS NOT NULL OR a.valable_jusqua<=clock_timestamp()) THEN
 UPDATE private.hc_stockage_avenant_mails_v216 SET etat='obsolete',termine_le=clock_timestamp() WHERE prolongation_id=p_id AND evenement=p_event;
 RETURN jsonb_build_object('code','OBSOLETE');END IF;
 IF p_event='payment_received' THEN
 SELECT * INTO p FROM private.hc_stockage_prolongation_payments_v213 WHERE prolongation_id=p_id;
 IF NOT FOUND OR p.provider IS DISTINCT FROM 'stripe_test' OR p.confirme_le IS NULL OR p.session_id IS NULL OR p.session_id !~ '^cs_test_[a-zA-Z0-9_]+$' OR p.payment_intent IS NULL OR p.payment_intent !~ '^pi_[a-zA-Z0-9_]+$'
 OR p.owner_uid IS DISTINCT FROM p_actor OR p.client_id IS DISTINCT FROM m.client_id OR p.devis_id IS DISTINCT FROM m.devis_id
 OR p.email IS DISTINCT FROM m.snapshot->>'email' OR p.montant_centimes IS DISTINCT FROM (m.snapshot->>'montant_centimes')::bigint
 THEN RETURN jsonb_build_object('code','NON_AUTORISE');END IF;
 END IF;
 UPDATE private.hc_stockage_avenant_mails_v216 SET etat='claimed',claim_token=tok,premier_essai=clock_timestamp() WHERE prolongation_id=p_id AND evenement=p_event;
 RETURN jsonb_build_object('code','CLAIMED','token',tok,'snapshot',m.snapshot);
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_avenant_mail_claim_v216(uuid,text,uuid) FROM public,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_avenant_mail_claim_v216(uuid,text,uuid) TO service_role;
CREATE FUNCTION public.hc_stockage_avenant_mail_finish_v216(p_id uuid,p_event text,p_token uuid,p_etat text,p_provider uuid DEFAULT NULL)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 IF p_etat NOT IN ('accepted','failed','ambiguous') OR (p_etat='accepted') IS DISTINCT FROM (p_provider IS NOT NULL) THEN RETURN false;END IF;
 UPDATE private.hc_stockage_avenant_mails_v216 SET etat=p_etat,fournisseur_id=p_provider,termine_le=clock_timestamp() WHERE prolongation_id=p_id AND evenement=p_event AND claim_token=p_token AND etat='claimed';
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_avenant_mail_finish_v216(uuid,text,uuid,text,uuid) FROM public,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_avenant_mail_finish_v216(uuid,text,uuid,text,uuid) TO service_role;
CREATE FUNCTION public.hc_stockage_avenant_mail_status_v216(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 RETURN coalesce((SELECT jsonb_object_agg(evenement,etat) FROM private.hc_stockage_avenant_mails_v216 WHERE prolongation_id=p_id),'{}'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_avenant_mail_status_v216(uuid) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_avenant_mail_status_v216(uuid) TO authenticated;
-- OPTIONAL automatic server pump, install after dedicated edge endpoint verified.
-- Reuse existing recipe worker token vault entry & verification RPC; never reveal or copy secret.
-- Cron scheduling intentionally separate; no emails are sent by applying this file, or by tests.
ALTER TABLE private.hc_stockage_avenant_mails_v216
 ADD COLUMN tentatives_dispatch integer NOT NULL DEFAULT 0 CHECK(tentatives_dispatch BETWEEN 0 AND 3),
 ADD COLUMN dernier_dispatch timestamptz;
CREATE FUNCTION private.hc_stockage_avenant_mail_pump_v216() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE z record;t text; n integer:=0;
BEGIN
 -- A worker crash after claiming cannot prove whether network transport occurred. Never retry.
 UPDATE private.hc_stockage_avenant_mails_v216 SET etat='ambiguous',termine_le=clock_timestamp()
 WHERE etat='claimed' AND premier_essai<clock_timestamp()-interval '5 minutes';
 SELECT decrypted_secret INTO t FROM vault.decrypted_secrets WHERE name='hc_email_recette_worker_token_v44';
 IF t IS NULL OR t !~ '^[a-f0-9]{64}$' THEN RETURN 0;END IF;
 FOR z IN
 SELECT m.prolongation_id,m.evenement,CASE WHEN m.evenement='quote_available' THEN p.auteur ELSE x.owner_uid END AS actor
 FROM private.hc_stockage_avenant_mails_v216 m
 JOIN private.hc_stockage_avenants_v215 a ON a.prolongation_id=m.prolongation_id
 JOIN private.hc_stockage_prolongations_v1 p ON p.id=m.prolongation_id
 LEFT JOIN private.hc_stockage_prolongation_payments_v213 x ON x.prolongation_id=m.prolongation_id
 JOIN private.hc_stockage_prolongation_scope_v1 sc ON sc.client_id=m.client_id AND sc.devis_id=m.devis_id AND sc.projection_autorisee AND sc.expire_at>clock_timestamp()
 JOIN public.clients c ON c.id=m.client_id AND c.email=m.snapshot->>'email' AND c.email ~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 WHERE m.etat='pending' AND m.tentatives_dispatch<3 AND (m.dernier_dispatch IS NULL OR m.dernier_dispatch<clock_timestamp()-interval '1 minute')
 AND private.hc_mode_paiement_devis(m.devis_id)='recette' AND a.empreinte=m.snapshot->>'empreinte'
 AND ((m.evenement='quote_available' AND a.accepte_le IS NULL AND a.valable_jusqua>clock_timestamp())
 OR (m.evenement='payment_received' AND x.provider='stripe_test' AND x.confirme_le IS NOT NULL AND x.session_id ~ '^cs_test_[a-zA-Z0-9_]+$' AND x.owner_uid=c.auth_user_id AND x.email=c.email AND x.montant_centimes=(m.snapshot->>'montant_centimes')::bigint))
 ORDER BY m.cree_le LIMIT 4 FOR UPDATE OF m SKIP LOCKED
 LOOP
  PERFORM net.http_post(url:='https://zsetmqnmmupqbkgqbjbo.supabase.co/functions/v1/helixcar-stockage-avenant-mail-v216',
    body:=jsonb_build_object('prolongation_id',z.prolongation_id,'event',z.evenement,'actor',z.actor),
    headers:=jsonb_build_object('Content-Type','application/json','x-hc-email-worker',t));
  UPDATE private.hc_stockage_avenant_mails_v216 SET tentatives_dispatch=tentatives_dispatch+1,dernier_dispatch=clock_timestamp() WHERE prolongation_id=z.prolongation_id AND evenement=z.evenement;
  n:=n+1;
 END LOOP;
 RETURN n;
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_avenant_mail_pump_v216() FROM public,anon,authenticated,service_role;
-- Do not schedule until verified Stripe test + explicit QA activation and endpoint JWT bypass 
-- (auth is checked with existing server worker token; browser auth remains required by endpoint).
-- SELECT cron.schedule('hc-stockage-avenant-mail-v216','* * * * *','select private.hc_stockage_avenant_mail_pump_v216()');
