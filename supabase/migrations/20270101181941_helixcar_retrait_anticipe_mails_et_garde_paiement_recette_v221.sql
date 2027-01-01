CREATE OR REPLACE FUNCTION public.hc_stockage_retrait_anticipe_decider_v212(p_id uuid,p_decision text,p_disponibilite boolean,p_motif text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r private.hc_stockage_retrait_anticipe_v212%rowtype; ctx jsonb; retr text; raison text:=btrim(coalesce(p_motif,''));
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Administration requise' USING errcode='42501'; END IF;
 SELECT * INTO r FROM private.hc_stockage_retrait_anticipe_v212 WHERE id=p_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','INTROUVABLE'); END IF;
 PERFORM 1 FROM public.clients WHERE id=r.client_id FOR UPDATE;
 SELECT * INTO r FROM private.hc_stockage_retrait_anticipe_v212 WHERE id=p_id FOR UPDATE;
 IF r.decision IS NOT NULL THEN RETURN jsonb_build_object('code','DEJA_TRAITEE');END IF;
 ctx:=private.hc_stockage_prolongation_contexte_v1(r.client_id);
 IF ctx->>'code' IS DISTINCT FROM 'OK' OR ctx->>'scope_ouvert' IS DISTINCT FROM 'true' OR ctx->>'projection_autorisee' IS DISTINCT FROM 'true'
 OR ctx->>'empreinte' IS DISTINCT FROM r.empreinte OR ctx->>'devis_id' IS DISTINCT FROM r.devis_id::text OR ctx->>'vehicule' IS DISTINCT FROM r.vehicule::text
 OR ctx->>'date_fin' IS DISTINCT FROM r.date_avant::text OR ctx->>'heure_fin' IS DISTINCT FROM r.heure_avant
 THEN RETURN jsonb_build_object('code','DOSSIER_A_RECONTROLER'); END IF;
 IF p_decision NOT IN ('confirmee','refusee') OR p_decision IS NULL OR char_length(raison) NOT BETWEEN 3 AND 300 THEN RETURN jsonb_build_object('code','MOTIF_REQUIS');END IF;
 IF p_decision='confirmee' THEN
  IF p_disponibilite IS DISTINCT FROM true THEN RETURN jsonb_build_object('code','DISPONIBILITE_A_CONFIRMER');END IF;
  IF (r.date_souhaitee::text||' '||r.heure_souhaitee)::timestamp AT TIME ZONE 'Europe/Paris' <= clock_timestamp() THEN RETURN jsonb_build_object('code','DATE_INVALIDE'); END IF;
  retr:=ctx->>'etape_retrait';
  IF EXISTS(SELECT 1 FROM public.planning_passages_clients WHERE client_id=r.client_id AND evenement=retr AND cles_effectuees_le IS NOT NULL)
   OR EXISTS(SELECT 1 FROM private.hc_edl_stockage_v153 WHERE client_id=r.client_id AND evenement=retr)
   OR EXISTS(SELECT 1 FROM private.hc_remise_stockage_codes_v154 WHERE client_id=r.client_id AND evenement=retr)
  THEN RETURN jsonb_build_object('code','RESTITUTION_DEJA_ENGAGEE');END IF;
  -- Un supplément payé mais non encore planifié nécessite d'abord une décision financière explicite.
  IF EXISTS(SELECT 1 FROM private.hc_stockage_prolongations_v1 p WHERE p.client_id=r.client_id AND p.devis_id=r.devis_id AND p.montant_centimes>0 AND private.hc_stockage_prolongation_etat_v1(p.id)='acceptee' AND private.hc_stockage_prolongation_payment_ok_v213(p.id)) THEN RETURN jsonb_build_object('code','SUPPLEMENT_DEJA_REGLE_A_TRAITER');END IF;
  -- Ne pas laisser une proposition de prolongation obsolète en cours.
  INSERT INTO private.hc_stockage_prolongation_decisions_v1(prolongation_id,decision,auteur,motif)
  SELECT p.id,'retiree',auth.uid(),'Supplantée par la demande de restitution anticipée du client.'
  FROM private.hc_stockage_prolongations_v1 p WHERE p.client_id=r.client_id AND p.devis_id=r.devis_id AND private.hc_stockage_prolongation_etat_v1(p.id) IN ('proposee','acceptee')
  ON CONFLICT DO NOTHING;
  UPDATE private.hc_stockage_prolongation_demandes_v2 SET refuse_le=clock_timestamp(),refuse_par=auth.uid(),
    motif_refus='Demande devenue caduque : restitution anticipée confirmée à la demande du client.'
  WHERE client_id=r.client_id AND devis_id=r.devis_id AND proposition_id IS NULL AND refuse_le IS NULL;
 END IF;
 UPDATE private.hc_stockage_retrait_anticipe_v212 SET decision=p_decision,decide_le=clock_timestamp(),decide_par=auth.uid(),motif=raison WHERE id=r.id AND decision IS NULL;
 RETURN jsonb_build_object('code',CASE WHEN p_decision='confirmee' THEN 'RETRAIT_CONFIRME' ELSE 'DEMANDE_REFUSEE' END,'paiement','aucun_mouvement');
END $$;

CREATE OR REPLACE FUNCTION private.hc_stockage_retrait_anticipe_enqueue_mail_v212(pid uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p private.hc_stockage_retrait_anticipe_v212%rowtype; c public.clients%rowtype; d public.devis%rowtype; x jsonb;
BEGIN
 SELECT * INTO p FROM private.hc_stockage_retrait_anticipe_v212 WHERE id=pid;
 IF NOT FOUND OR p.decision NOT IN ('confirmee','refusee') OR p.decision IS NULL
 OR NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=p.client_id AND devis_id=p.devis_id AND projection_autorisee)
 THEN RETURN false; END IF;
 SELECT * INTO c FROM public.clients WHERE id=p.client_id;
 SELECT * INTO d FROM public.devis WHERE id=p.devis_id AND client_id=p.client_id;
 x:=CASE WHEN p.decision='refusee' THEN private.hc_stockage_prolongation_contexte_v1(p.client_id) ELSE private.hc_stockage_prolongation_effective_v1(p.client_id,p.vehicule) END;
 IF x->>'code' IS DISTINCT FROM 'OK' OR (p.decision='confirmee' AND x->>'id' IS DISTINCT FROM p.id::text) OR (p.decision='refusee' AND (x->>'date_fin' IS DISTINCT FROM p.date_avant::text OR x->>'heure_fin' IS DISTINCT FROM p.heure_avant))
 OR c.email !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR private.hc_mode_paiement_devis(d.id) IS DISTINCT FROM 'recette' THEN RETURN false; END IF;
 INSERT INTO private.hc_stockage_retrait_anticipe_mails_v212(retrait_id,client_id,devis_id,snapshot)
 VALUES(p.id,p.client_id,p.devis_id,jsonb_build_object('email',c.email,'prenom',split_part(btrim(coalesce(c.prenom,'')),' ',1),'reference',d.reference,
 'depot',c.stockage_date_debut,'heure_depot',left(c.stockage_heure_entree::text,5),'ancienne',p.date_avant,'heure_ancienne',p.heure_avant,
 'nouvelle',p.date_souhaitee,'heure_nouvelle',p.heure_souhaitee,'decision',p.decision,'motif',p.motif,'recette',true))
 ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_retrait_anticipe_enqueue_mail_v212(uuid) FROM public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION private.hc_stockage_retrait_anticipe_mail_trigger_v212()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN IF new.decision IN ('confirmee','refusee') AND old.decision IS NULL THEN PERFORM private.hc_stockage_retrait_anticipe_enqueue_mail_v212(new.id); END IF; RETURN new; END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_retrait_anticipe_mail_trigger_v212() FROM public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.hc_stockage_retrait_anticipe_mail_claim_v212(p_id uuid,p_admin uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m private.hc_stockage_retrait_anticipe_mails_v212%rowtype; p private.hc_stockage_retrait_anticipe_v212%rowtype; x jsonb; token uuid:=gen_random_uuid();
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 SELECT * INTO m FROM private.hc_stockage_retrait_anticipe_mails_v212 WHERE retrait_id=p_id FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','ABSENT'); END IF;
 SELECT * INTO p FROM private.hc_stockage_retrait_anticipe_v212 WHERE id=p_id;
 IF p.decision NOT IN ('confirmee','refusee') OR p.decision IS NULL OR coalesce(m.snapshot->>'decision','confirmee') IS DISTINCT FROM p.decision OR p.decide_par IS DISTINCT FROM p_admin
 OR NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=m.client_id AND devis_id=m.devis_id AND projection_autorisee AND expire_at>clock_timestamp())
 THEN RETURN jsonb_build_object('code','NON_AUTORISE'); END IF;
 IF m.etat<>'pending' THEN RETURN jsonb_build_object('code',upper(m.etat)); END IF;
 IF m.snapshot->>'email' !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR NOT EXISTS(SELECT 1 FROM public.clients WHERE id=m.client_id AND email=m.snapshot->>'email')
 OR private.hc_mode_paiement_devis(m.devis_id) IS DISTINCT FROM 'recette'
 THEN RETURN jsonb_build_object('code','NON_AUTORISE'); END IF;
 x:=CASE WHEN p.decision='refusee' THEN private.hc_stockage_prolongation_contexte_v1(p.client_id) ELSE private.hc_stockage_prolongation_effective_v1(p.client_id,p.vehicule) END;
 IF x->>'code' IS DISTINCT FROM 'OK' OR (p.decision='confirmee' AND x->>'id' IS DISTINCT FROM p_id::text) OR (p.decision='refusee' AND (x->>'date_fin' IS DISTINCT FROM p.date_avant::text OR x->>'heure_fin' IS DISTINCT FROM p.heure_avant)) THEN RETURN jsonb_build_object('code','OBSOLETE'); END IF;
 UPDATE private.hc_stockage_retrait_anticipe_mails_v212 SET etat='claimed',claim_token=token,premier_essai=clock_timestamp() WHERE retrait_id=p_id;
 RETURN jsonb_build_object('code','CLAIMED','token',token,'snapshot',m.snapshot);
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_retrait_anticipe_mail_claim_v212(uuid,uuid) FROM public,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_retrait_anticipe_mail_claim_v212(uuid,uuid) TO service_role;
ALTER TABLE private.hc_stockage_retrait_anticipe_mails_v212
 ADD COLUMN tentatives_dispatch integer NOT NULL DEFAULT 0 CHECK(tentatives_dispatch BETWEEN 0 AND 3),
 ADD COLUMN dernier_dispatch timestamptz;
CREATE FUNCTION private.hc_stockage_retrait_mail_pump_v221() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE z record;t text;n integer:=0;
BEGIN
 UPDATE private.hc_stockage_retrait_anticipe_mails_v212 SET etat='ambiguous',termine_le=clock_timestamp()
 WHERE etat='claimed' AND premier_essai<clock_timestamp()-interval '5 minutes';
 SELECT decrypted_secret INTO t FROM vault.decrypted_secrets WHERE name='hc_email_recette_worker_token_v44';
 IF t IS NULL OR t !~ '^[a-f0-9]{64}$' THEN RETURN 0;END IF;
 FOR z IN
 SELECT m.retrait_id,q.decide_par actor
 FROM private.hc_stockage_retrait_anticipe_mails_v212 m
 JOIN private.hc_stockage_retrait_anticipe_v212 q ON q.id=m.retrait_id AND q.decision IN ('confirmee','refusee')
 JOIN private.hc_stockage_prolongation_scope_v1 sc ON sc.client_id=m.client_id AND sc.devis_id=m.devis_id AND sc.projection_autorisee AND sc.expire_at>clock_timestamp()
 JOIN public.clients c ON c.id=m.client_id AND c.email=m.snapshot->>'email' AND c.email ~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 WHERE m.etat='pending' AND m.tentatives_dispatch<3 AND (m.dernier_dispatch IS NULL OR m.dernier_dispatch<clock_timestamp()-interval '1 minute')
 AND private.hc_mode_paiement_devis(m.devis_id)='recette' AND coalesce(m.snapshot->>'decision','confirmee')=q.decision
 ORDER BY m.cree_le LIMIT 4 FOR UPDATE OF m SKIP LOCKED
 LOOP
 PERFORM net.http_post(url:='https://zsetmqnmmupqbkgqbjbo.supabase.co/functions/v1/helixcar-stockage-avenant-mail-v216',
 body:=jsonb_build_object('prolongation_id',z.retrait_id,'event','early_decision','actor',z.actor),
 headers:=jsonb_build_object('Content-Type','application/json','x-hc-email-worker',t));
 UPDATE private.hc_stockage_retrait_anticipe_mails_v212 SET tentatives_dispatch=tentatives_dispatch+1,dernier_dispatch=clock_timestamp() WHERE retrait_id=z.retrait_id;
 n:=n+1;
 END LOOP;
 RETURN n;
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_retrait_mail_pump_v221() FROM public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.hc_stockage_prolongation_boite_admin_v5()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE r record; out_rows jsonb;
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Administration requise' USING errcode='42501'; END IF;
 out_rows:=public.hc_stockage_prolongation_boite_admin_v4();
 FOR r IN SELECT q.id,q.client_id,c.numero_client,d.reference,q.date_souhaitee,q.heure_souhaitee
 FROM private.hc_stockage_retrait_anticipe_v212 q JOIN private.hc_stockage_prolongation_scope_v1 s ON s.client_id=q.client_id AND s.devis_id=q.devis_id
 JOIN public.clients c ON c.id=q.client_id JOIN public.devis d ON d.id=q.devis_id
 WHERE q.decision IS NULL AND s.expire_at>now() ORDER BY q.cree_le,q.id LIMIT 100
 LOOP out_rows:=out_rows||jsonb_build_array(jsonb_build_object('id',r.id,'client_id',r.client_id,'reference',r.numero_client,'devis_reference',r.reference,
 'date_souhaitee',r.date_souhaitee,'heure_souhaitee',r.heure_souhaitee,'etat','retrait_anticipe','traitable',true)); END LOOP;
 FOR r IN SELECT q.id,q.client_id,c.numero_client,d.reference,q.date_souhaitee,q.heure_souhaitee,m.etat
 FROM private.hc_stockage_retrait_anticipe_mails_v212 m JOIN private.hc_stockage_retrait_anticipe_v212 q ON q.id=m.retrait_id
 JOIN private.hc_stockage_prolongation_scope_v1 s ON s.client_id=q.client_id AND s.devis_id=q.devis_id
 JOIN public.clients c ON c.id=q.client_id JOIN public.devis d ON d.id=q.devis_id
 WHERE (s.expire_at>now() OR m.etat IN ('claimed','failed','ambiguous')) AND m.etat<>'accepted' AND q.decision IN ('confirmee','refusee')
 ORDER BY m.cree_le,q.id LIMIT 100
 LOOP out_rows:=out_rows||jsonb_build_array(jsonb_build_object('id',r.id,'client_id',r.client_id,'reference',r.numero_client,'devis_reference',r.reference,
 'date_souhaitee',r.date_souhaitee,'heure_souhaitee',r.heure_souhaitee,'etat','retrait_mail','mail_etat',r.etat,'traitable',r.etat='pending'));END LOOP;
 RETURN out_rows;
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_boite_admin_v5() FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_boite_admin_v5() TO authenticated;
