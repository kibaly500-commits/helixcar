CREATE OR REPLACE FUNCTION private.hc_stockage_prolongation_enqueue_mail_v210(pid uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p private.hc_stockage_prolongations_v1%rowtype; c public.clients%rowtype; d public.devis%rowtype; x jsonb;
BEGIN
 SELECT * INTO p FROM private.hc_stockage_prolongations_v1 WHERE id=pid;
 IF NOT FOUND OR private.hc_stockage_prolongation_etat_v1(pid)<>'planifiee'
 OR NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=p.client_id AND devis_id=p.devis_id AND projection_autorisee)
 THEN RETURN false; END IF;
 SELECT * INTO c FROM public.clients WHERE id=p.client_id;
 SELECT * INTO d FROM public.devis WHERE id=p.devis_id AND client_id=p.client_id;
 x:=private.hc_stockage_prolongation_effective_v1(p.client_id,p.vehicule);
 IF x->>'code' IS DISTINCT FROM 'OK' OR x->>'id' IS DISTINCT FROM p.id::text
 OR c.email !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR private.hc_mode_paiement_devis(d.id) IS DISTINCT FROM 'recette' THEN RETURN false; END IF;
 INSERT INTO private.hc_stockage_prolongation_mails_v210(prolongation_id,client_id,devis_id,snapshot)
 VALUES(p.id,p.client_id,p.devis_id,jsonb_build_object('email',c.email,'prenom',split_part(btrim(coalesce(c.prenom,'')),' ',1),'reference',d.reference,
 'depot',c.stockage_date_debut,'heure_depot',left(c.stockage_heure_entree::text,5),'ancienne',p.date_avant,'heure_ancienne',p.heure_avant,
 'nouvelle',p.date_apres,'heure_nouvelle',p.heure_apres,'supplement',p.montant_centimes,'supplement_paye_recette',private.hc_stockage_prolongation_payment_ok_v213(p.id),'reference_complementaire',(SELECT a.reference FROM private.hc_stockage_avenants_v215 a WHERE a.prolongation_id=p.id),'recette',true))
 ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_prolongation_enqueue_mail_v210(uuid) FROM public,anon,authenticated,service_role;
ALTER TABLE private.hc_stockage_prolongation_mails_v210
 ADD COLUMN tentatives_dispatch integer NOT NULL DEFAULT 0 CHECK(tentatives_dispatch BETWEEN 0 AND 3),
 ADD COLUMN dernier_dispatch timestamptz;
CREATE FUNCTION private.hc_stockage_prolongation_mail_pump_v217() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE z record;t text;n integer:=0;
BEGIN
 UPDATE private.hc_stockage_prolongation_mails_v210 SET etat='ambiguous',termine_le=clock_timestamp()
 WHERE etat='claimed' AND premier_essai<clock_timestamp()-interval '5 minutes';
 SELECT decrypted_secret INTO t FROM vault.decrypted_secrets WHERE name='hc_email_recette_worker_token_v44';
 IF t IS NULL OR t !~ '^[a-f0-9]{64}$' THEN RETURN 0;END IF;
 FOR z IN
 SELECT m.prolongation_id,d.auteur actor
 FROM private.hc_stockage_prolongation_mails_v210 m
 JOIN private.hc_stockage_prolongation_decisions_v1 d ON d.prolongation_id=m.prolongation_id AND d.decision='planifiee'
 JOIN private.hc_stockage_avenants_v215 a ON a.prolongation_id=m.prolongation_id
 JOIN private.hc_stockage_prolongation_scope_v1 sc ON sc.client_id=m.client_id AND sc.devis_id=m.devis_id AND sc.projection_autorisee AND sc.expire_at>clock_timestamp()
 JOIN public.clients c ON c.id=m.client_id AND c.email=m.snapshot->>'email' AND c.email ~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 WHERE m.etat='pending' AND m.tentatives_dispatch<3 AND (m.dernier_dispatch IS NULL OR m.dernier_dispatch<clock_timestamp()-interval '1 minute')
 AND private.hc_mode_paiement_devis(m.devis_id)='recette' AND a.accepte_le IS NOT NULL AND m.snapshot->>'reference_complementaire'=a.reference
 AND private.hc_stockage_prolongation_payment_ok_v213(m.prolongation_id)
 ORDER BY m.cree_le LIMIT 4 FOR UPDATE OF m SKIP LOCKED
 LOOP
 PERFORM net.http_post(url:='https://zsetmqnmmupqbkgqbjbo.supabase.co/functions/v1/helixcar-stockage-avenant-mail-v216',
 body:=jsonb_build_object('prolongation_id',z.prolongation_id,'event','planning_confirmed','actor',z.actor),
 headers:=jsonb_build_object('Content-Type','application/json','x-hc-email-worker',t));
 UPDATE private.hc_stockage_prolongation_mails_v210 SET tentatives_dispatch=tentatives_dispatch+1,dernier_dispatch=clock_timestamp() WHERE prolongation_id=z.prolongation_id;
 n:=n+1;
 END LOOP;
 RETURN n;
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_prolongation_mail_pump_v217() FROM public,anon,authenticated,service_role;
