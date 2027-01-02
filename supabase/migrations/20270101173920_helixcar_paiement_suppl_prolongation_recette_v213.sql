-- Règlement du supplément distinct du devis d'origine. Recette uniquement.
CREATE TABLE private.hc_stockage_prolongation_payments_v213(
 prolongation_id uuid PRIMARY KEY REFERENCES private.hc_stockage_prolongations_v1(id),
 client_id uuid NOT NULL REFERENCES public.clients(id),devis_id uuid NOT NULL REFERENCES public.devis(id),owner_uid uuid NOT NULL,
 montant_centimes bigint NOT NULL CHECK(montant_centimes>0 AND montant_centimes<=10000000),
 email text NOT NULL,orig text NOT NULL,cree_le timestamptz NOT NULL DEFAULT now(),
 session_id text UNIQUE,payment_intent text UNIQUE,provider text CHECK(provider IN ('stripe_test','simulation_interne')),
 confirme_le timestamptz,
 CHECK((confirme_le IS NULL AND provider IS NULL AND payment_intent IS NULL) OR
 (confirme_le IS NOT NULL AND provider IS NOT NULL AND payment_intent IS NOT NULL))
);
ALTER TABLE private.hc_stockage_prolongation_payments_v213 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_stockage_prolongation_payments_v213 FROM public,anon,authenticated,service_role;

CREATE FUNCTION private.hc_stockage_prolongation_payment_ok_v213(pid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT coalesce((SELECT p.montant_centimes=0 OR EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_payments_v213 r
 WHERE r.prolongation_id=p.id AND r.client_id=p.client_id AND r.devis_id=p.devis_id AND r.montant_centimes=p.montant_centimes AND r.confirme_le IS NOT NULL
 AND r.provider IN ('stripe_test','simulation_interne') AND (r.provider<>'stripe_test' OR r.session_id LIKE 'cs_test_%'))
 FROM private.hc_stockage_prolongations_v1 p WHERE id=pid),false)
$$;
REVOKE ALL ON FUNCTION private.hc_stockage_prolongation_payment_ok_v213(uuid) FROM public,anon,authenticated,service_role;
CREATE FUNCTION public.hc_stockage_prolongation_payment_status_v213(p_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE p private.hc_stockage_prolongations_v1%rowtype;r private.hc_stockage_prolongation_payments_v213%rowtype;
BEGIN
 SELECT * INTO p FROM private.hc_stockage_prolongations_v1 WHERE id=p_id;
 IF NOT FOUND OR auth.uid() IS NULL OR (public.est_admin() IS DISTINCT FROM true AND NOT EXISTS(SELECT 1 FROM public.clients WHERE id=p.client_id AND auth_user_id=auth.uid()))
 THEN RETURN jsonb_build_object('code','NON_DISPONIBLE');END IF;
 SELECT * INTO r FROM private.hc_stockage_prolongation_payments_v213 WHERE prolongation_id=p_id;
 RETURN jsonb_build_object('code','OK','montant',p.montant_centimes,'paye',private.hc_stockage_prolongation_payment_ok_v213(p_id),
 'etat',CASE WHEN p.montant_centimes=0 THEN 'gratuit' WHEN r.confirme_le IS NOT NULL THEN 'paye' WHEN r.session_id IS NOT NULL THEN 'session' ELSE 'attente' END,'provider',r.provider);
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_payment_status_v213(uuid) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_payment_status_v213(uuid) TO authenticated;

CREATE FUNCTION private.hc_stockage_prolongation_pay_context_v213(p_uid uuid,p_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p private.hc_stockage_prolongations_v1%rowtype;c public.clients%rowtype;x jsonb;
BEGIN
 SELECT * INTO p FROM private.hc_stockage_prolongations_v1 WHERE id=p_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','NON_AUTORISE');END IF;
 SELECT * INTO c FROM public.clients WHERE id=p.client_id AND auth_user_id=p_uid FOR UPDATE;
 IF NOT FOUND OR c.email !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR private.hc_mode_paiement_devis(p.devis_id) IS DISTINCT FROM 'recette' THEN RETURN jsonb_build_object('code','NON_AUTORISE');END IF;
 x:=private.hc_stockage_prolongation_contexte_v1(p.client_id);
 IF x->>'code' IS DISTINCT FROM 'OK' OR x->>'scope_ouvert' IS DISTINCT FROM 'true' OR x->>'projection_autorisee' IS DISTINCT FROM 'true'
 OR x->>'empreinte' IS DISTINCT FROM p.empreinte OR x->>'date_fin' IS DISTINCT FROM p.date_avant::text OR x->>'heure_fin' IS DISTINCT FROM p.heure_avant
 OR private.hc_stockage_prolongation_etat_v1(p.id) IS DISTINCT FROM 'acceptee' OR p.montant_centimes<=0
 OR (p.date_apres::text||' '||p.heure_apres)::timestamp AT TIME ZONE 'Europe/Paris'<=clock_timestamp()
 THEN RETURN jsonb_build_object('code','DOSSIER_A_RECONTROLER');END IF;
 RETURN jsonb_build_object('code','OK','id',p.id,'client_id',p.client_id,'devis_id',p.devis_id,'email',c.email,'montant',p.montant_centimes);
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_prolongation_pay_context_v213(uuid,uuid) FROM public,anon,authenticated,service_role;

CREATE FUNCTION public.hc_stockage_prolongation_checkout_reserve_v213(p_uid uuid,p_id uuid,p_origin text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE x jsonb;r private.hc_stockage_prolongation_payments_v213%rowtype;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 IF p_origin IS DISTINCT FROM 'https://helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app' THEN RETURN jsonb_build_object('code','NON_AUTORISE');END IF;
 x:=private.hc_stockage_prolongation_pay_context_v213(p_uid,p_id);IF x->>'code'<>'OK' THEN RETURN x;END IF;
 INSERT INTO private.hc_stockage_prolongation_payments_v213(prolongation_id,client_id,devis_id,owner_uid,montant_centimes,email,orig)
 VALUES(p_id,(x->>'client_id')::uuid,(x->>'devis_id')::uuid,p_uid,(x->>'montant')::bigint,x->>'email',p_origin) ON CONFLICT DO NOTHING;
 SELECT * INTO r FROM private.hc_stockage_prolongation_payments_v213 WHERE prolongation_id=p_id FOR UPDATE;
 IF r.owner_uid IS DISTINCT FROM p_uid OR r.montant_centimes IS DISTINCT FROM (x->>'montant')::bigint OR r.email IS DISTINCT FROM x->>'email' OR r.orig IS DISTINCT FROM p_origin
 THEN RETURN jsonb_build_object('code','DOSSIER_A_RECONTROLER');END IF;
 RETURN x||jsonb_build_object('session_id',r.session_id,'confirme',r.confirme_le IS NOT NULL,'provider',r.provider,'cree_le',r.cree_le);
END $$;

CREATE FUNCTION public.hc_stockage_prolongation_checkout_save_v213(p_uid uuid,p_id uuid,p_session text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE x jsonb;r private.hc_stockage_prolongation_payments_v213%rowtype;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 x:=private.hc_stockage_prolongation_pay_context_v213(p_uid,p_id);IF x->>'code'<>'OK' OR p_session !~ '^cs_test_[a-zA-Z0-9_]+$' THEN RETURN false;END IF;
 SELECT * INTO r FROM private.hc_stockage_prolongation_payments_v213 WHERE prolongation_id=p_id AND owner_uid=p_uid FOR UPDATE;
 IF NOT FOUND OR r.confirme_le IS NOT NULL OR (r.session_id IS NOT NULL AND r.session_id<>p_session) THEN RETURN false;END IF;
 UPDATE private.hc_stockage_prolongation_payments_v213 SET session_id=p_session WHERE prolongation_id=p_id;RETURN FOUND;
END $$;

CREATE FUNCTION public.hc_stockage_prolongation_checkout_confirm_v213(p_uid uuid,p_id uuid,p_session text,p_intent text,p_amount bigint,p_currency text,p_live boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE x jsonb;r private.hc_stockage_prolongation_payments_v213%rowtype;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 IF p_live IS DISTINCT FROM false OR p_currency IS DISTINCT FROM 'eur' OR p_session !~ '^cs_test_[a-zA-Z0-9_]+$' OR p_intent !~ '^pi_[a-zA-Z0-9_]+$' THEN RETURN jsonb_build_object('code','PREUVE_INVALIDE');END IF;
 x:=private.hc_stockage_prolongation_pay_context_v213(p_uid,p_id);IF x->>'code'<>'OK' THEN RETURN x;END IF;
 SELECT * INTO r FROM private.hc_stockage_prolongation_payments_v213 WHERE prolongation_id=p_id AND owner_uid=p_uid FOR UPDATE;
 IF NOT FOUND OR r.session_id IS DISTINCT FROM p_session OR r.montant_centimes IS DISTINCT FROM p_amount OR (x->>'montant')::bigint IS DISTINCT FROM p_amount THEN RETURN jsonb_build_object('code','PREUVE_INVALIDE');END IF;
 IF r.confirme_le IS NOT NULL THEN RETURN jsonb_build_object('code',CASE WHEN r.provider='stripe_test' AND r.payment_intent=p_intent THEN 'DEJA_PAYE' ELSE 'PREUVE_INVALIDE' END);END IF;
 UPDATE private.hc_stockage_prolongation_payments_v213 SET payment_intent=p_intent,provider='stripe_test',confirme_le=clock_timestamp() WHERE prolongation_id=p_id;
 RETURN jsonb_build_object('code','PAYE','provider','stripe_test');
END $$;

REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_checkout_reserve_v213(uuid,uuid,text),public.hc_stockage_prolongation_checkout_save_v213(uuid,uuid,text),public.hc_stockage_prolongation_checkout_confirm_v213(uuid,uuid,text,text,bigint,text,boolean) FROM public,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_checkout_reserve_v213(uuid,uuid,text),public.hc_stockage_prolongation_checkout_save_v213(uuid,uuid,text),public.hc_stockage_prolongation_checkout_confirm_v213(uuid,uuid,text,text,bigint,text,boolean) TO service_role;
CREATE OR REPLACE FUNCTION public.hc_stockage_prolongation_planifier_v2(p_id uuid,p_disponibilite_confirmee boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p private.hc_stockage_prolongations_v1%rowtype; s private.hc_stockage_prolongation_scope_v1%rowtype;
 ctx jsonb; ass jsonb; veh jsonb; a private.hc_stockage_assurance_declarations_v1%rowtype;
 r private.hc_stockage_assurance_controles_v1%rowtype; retr text;
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Accès administration requis' USING errcode='42501'; END IF;
 IF p_disponibilite_confirmee IS DISTINCT FROM true THEN RETURN jsonb_build_object('code','DISPONIBILITE_A_CONFIRMER'); END IF;
 SELECT * INTO p FROM private.hc_stockage_prolongations_v1 WHERE id=p_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','PROPOSITION_INCONNUE'); END IF;
 PERFORM 1 FROM public.clients WHERE id=p.client_id FOR UPDATE;
 SELECT * INTO s FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=p.client_id AND devis_id=p.devis_id FOR UPDATE;
 IF NOT FOUND OR NOT s.projection_autorisee OR s.expire_at<=clock_timestamp() THEN RETURN jsonb_build_object('code','RECETTE_FERMEE'); END IF;
 IF private.hc_stockage_prolongation_etat_v1(p.id)='planifiee' THEN RETURN jsonb_build_object('code','DEJA_PLANIFIEE'); END IF;
 IF private.hc_stockage_prolongation_etat_v1(p.id) IS DISTINCT FROM 'acceptee' THEN RETURN jsonb_build_object('code','ACCORD_CLIENT_REQUIS'); END IF;
 IF private.hc_stockage_prolongation_payment_ok_v213(p.id) IS DISTINCT FROM true THEN RETURN jsonb_build_object('code','PAIEMENT_SUPPLEMENT_REQUIS'); END IF;
 IF (p.date_apres::text||' '||p.heure_apres)::timestamp AT TIME ZONE 'Europe/Paris' <= clock_timestamp() THEN RETURN jsonb_build_object('code','PROPOSITION_CADUQUE'); END IF;
 ctx:=private.hc_stockage_prolongation_contexte_v1(p.client_id);
 IF ctx->>'code' IS DISTINCT FROM 'OK' OR ctx->>'empreinte' IS DISTINCT FROM p.empreinte OR ctx->>'vehicule' IS DISTINCT FROM p.vehicule::text
 OR ctx->>'date_fin' IS DISTINCT FROM p.date_avant::text OR ctx->>'heure_fin' IS DISTINCT FROM p.heure_avant
 OR private.hc_contexte_stockage_direct_v97(p.devis_id)->>'code' IS DISTINCT FROM 'OK'
 THEN RETURN jsonb_build_object('code','DOSSIER_A_RECONTROLER'); END IF;
 retr:=ctx->>'etape_retrait';
 -- Ni données existantes ni codes anciens ne sont réinterprétés.
 IF EXISTS(SELECT 1 FROM public.planning_passages_clients WHERE client_id=p.client_id AND evenement=retr AND cles_effectuees_le IS NOT NULL)
 OR EXISTS(SELECT 1 FROM private.hc_edl_stockage_v153 WHERE client_id=p.client_id AND evenement=retr)
 OR EXISTS(SELECT 1 FROM private.hc_remise_stockage_codes_v154 WHERE client_id=p.client_id AND evenement=retr)
 THEN RETURN jsonb_build_object('code','RESTITUTION_DEJA_ENGAGEE'); END IF;
 ass:=private.hc_stockage_assurance_contexte_v1(p.client_id);
 SELECT value INTO veh FROM jsonb_array_elements(coalesce(ass->'vehicules','[]')) WHERE value->>'vehicule'=p.vehicule::text;
 IF ass->>'code' IS DISTINCT FROM 'OK' OR ass->>'scope_ouverte' IS DISTINCT FROM 'true'
 OR private.hc_stockage_assurance_vehicule_ok_v162(p.client_id,ass,veh) IS DISTINCT FROM true
 THEN RETURN jsonb_build_object('code','COUVERTURE_A_VERIFIER'); END IF;
 SELECT * INTO a FROM private.hc_stockage_assurance_declarations_v1 WHERE client_id=p.client_id AND devis_id=p.devis_id AND vehicule=p.vehicule::text ORDER BY id DESC LIMIT 1;
 SELECT * INTO r FROM private.hc_stockage_assurance_controles_v1 WHERE declaration_id=a.id;
 IF NOT FOUND OR r.decision<>'valide' OR r.fin<p.date_apres OR r.fin IS NULL OR
 NOT EXISTS(SELECT 1 FROM private.hc_stockage_assurance_preuves_v166 WHERE declaration_id=a.id AND client_id=p.client_id AND devis_id=p.devis_id)
 THEN RETURN jsonb_build_object('code','COUVERTURE_PROLONGEE_INSUFFISANTE'); END IF;
 -- En recette seulement : aucun encaissement, facture ou prélèvement. Le supplément reste distinct.
 INSERT INTO private.hc_stockage_prolongation_decisions_v1(prolongation_id,decision,auteur,motif)
 VALUES(p.id,'planifiee',auth.uid(),'Recette : disponibilité confirmée ; contrôle assurance historique '||a.id||' ; supplément de recette confirmé.')
 ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','DEJA_PLANIFIEE'); END IF;
 RETURN jsonb_build_object('code','PLANIFIEE','date_fin',p.date_apres,'heure_fin',p.heure_apres,'montant_centimes',p.montant_centimes,'paiement',CASE WHEN p.montant_centimes=0 THEN 'gratuit' ELSE 'paye_recette' END);
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_planifier_v2(uuid,boolean) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_planifier_v2(uuid,boolean) TO authenticated;
