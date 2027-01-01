-- Recette uniquement. File isolée et événement métier unique, aucune somme encaissée.
CREATE TABLE private.hc_stockage_prolongation_mails_v210(
 prolongation_id uuid PRIMARY KEY REFERENCES private.hc_stockage_prolongations_v1(id),
 client_id uuid NOT NULL REFERENCES public.clients(id), devis_id uuid NOT NULL REFERENCES public.devis(id),
 snapshot jsonb NOT NULL, cree_le timestamptz NOT NULL DEFAULT now(),
 etat text NOT NULL DEFAULT 'pending' CHECK(etat IN ('pending','claimed','accepted','failed','ambiguous')),
 claim_token uuid, premier_essai timestamptz, fournisseur_id uuid, termine_le timestamptz
);
ALTER TABLE private.hc_stockage_prolongation_mails_v210 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_stockage_prolongation_mails_v210 FROM public,anon,authenticated,service_role;

CREATE FUNCTION private.hc_stockage_prolongation_enqueue_mail_v210(pid uuid)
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
 'nouvelle',p.date_apres,'heure_nouvelle',p.heure_apres,'supplement',p.montant_centimes,'recette',true))
 ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_prolongation_enqueue_mail_v210(uuid) FROM public,anon,authenticated,service_role;
CREATE FUNCTION private.hc_stockage_prolongation_mail_trigger_v210()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN IF new.decision='planifiee' THEN PERFORM private.hc_stockage_prolongation_enqueue_mail_v210(new.prolongation_id); END IF; RETURN new; END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_prolongation_mail_trigger_v210() FROM public,anon,authenticated,service_role;
CREATE TRIGGER hc_stockage_prolongation_mail_v210 AFTER INSERT ON private.hc_stockage_prolongation_decisions_v1
FOR EACH ROW EXECUTE FUNCTION private.hc_stockage_prolongation_mail_trigger_v210();

CREATE FUNCTION public.hc_stockage_prolongation_mail_claim_v210(p_id uuid,p_admin uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m private.hc_stockage_prolongation_mails_v210%rowtype; p private.hc_stockage_prolongations_v1%rowtype; x jsonb; token uuid:=gen_random_uuid();
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 SELECT * INTO m FROM private.hc_stockage_prolongation_mails_v210 WHERE prolongation_id=p_id FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','ABSENT'); END IF;
 SELECT * INTO p FROM private.hc_stockage_prolongations_v1 WHERE id=p_id;
 IF NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_decisions_v1 WHERE prolongation_id=p_id AND decision='planifiee' AND auteur=p_admin)
 OR NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=m.client_id AND devis_id=m.devis_id AND projection_autorisee AND expire_at>clock_timestamp())
 THEN RETURN jsonb_build_object('code','NON_AUTORISE'); END IF;
 IF m.etat<>'pending' THEN RETURN jsonb_build_object('code',upper(m.etat)); END IF;
 IF m.snapshot->>'email' !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR NOT EXISTS(SELECT 1 FROM public.clients WHERE id=m.client_id AND email=m.snapshot->>'email')
 OR private.hc_mode_paiement_devis(m.devis_id) IS DISTINCT FROM 'recette'
 THEN RETURN jsonb_build_object('code','NON_AUTORISE'); END IF;
 x:=private.hc_stockage_prolongation_effective_v1(p.client_id,p.vehicule);
 IF x->>'code' IS DISTINCT FROM 'OK' OR x->>'id' IS DISTINCT FROM p_id::text THEN RETURN jsonb_build_object('code','OBSOLETE'); END IF;
 UPDATE private.hc_stockage_prolongation_mails_v210 SET etat='claimed',claim_token=token,premier_essai=clock_timestamp() WHERE prolongation_id=p_id;
 RETURN jsonb_build_object('code','CLAIMED','token',token,'snapshot',m.snapshot);
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_mail_claim_v210(uuid,uuid) FROM public,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_mail_claim_v210(uuid,uuid) TO service_role;
CREATE FUNCTION public.hc_stockage_prolongation_mail_finish_v210(p_id uuid,p_token uuid,p_etat text,p_provider uuid DEFAULT NULL)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 IF p_etat NOT IN ('accepted','failed','ambiguous') OR (p_etat='accepted') IS DISTINCT FROM (p_provider IS NOT NULL) THEN RETURN false;END IF;
 UPDATE private.hc_stockage_prolongation_mails_v210 SET etat=p_etat,fournisseur_id=p_provider,termine_le=clock_timestamp() WHERE prolongation_id=p_id AND claim_token=p_token AND etat='claimed';
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_mail_finish_v210(uuid,uuid,text,uuid) FROM public,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_mail_finish_v210(uuid,uuid,text,uuid) TO service_role;

CREATE FUNCTION public.hc_stockage_prolongation_mail_status_v210(p_id uuid)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE result text;
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 SELECT etat INTO result FROM private.hc_stockage_prolongation_mails_v210 WHERE prolongation_id=p_id;
 RETURN coalesce(result,'absent');
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_mail_status_v210(uuid) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_mail_status_v210(uuid) TO authenticated;
