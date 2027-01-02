CREATE FUNCTION public.hc_paiement_stockage_qa_v206(p_uid uuid,p_devis_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE d public.devis%ROWTYPE; c public.clients%ROWTYPE; result jsonb;
 event_key constant text:='TEST-QA-V206-SUCCESS-DEV-2027-0009-V1';
BEGIN
 IF auth.uid() IS NOT NULL OR p_uid IS DISTINCT FROM '76f98d6f-ac1a-4781-b8af-9972a319c8df'::uuid
 OR p_devis_id IS DISTINCT FROM '17c3037c-c5e4-4c0e-880c-26dd193bffb8'::uuid
 OR NOT EXISTS(SELECT 1 FROM private.hc_stockage_direct_scope_v97 s WHERE s.devis_id=p_devis_id AND s.client_id='2466e8ec-4daf-4dff-8998-672e63bc7a3a'::uuid AND s.email='helixcarpro+qa-v123-v196-default-url@gmail.com' AND s.actif AND s.expire_at>clock_timestamp())
 THEN RETURN jsonb_build_object('ok',false,'code','QA_ONLY'); END IF;
 SELECT * INTO d FROM public.devis WHERE id=p_devis_id FOR UPDATE;
 IF NOT FOUND OR d.reference IS DISTINCT FROM 'DEV-2027-0009' OR d.client_id IS DISTINCT FROM '2466e8ec-4daf-4dff-8998-672e63bc7a3a'::uuid
 OR d.statut IS DISTINCT FROM 'accepte' OR d.version IS DISTINCT FROM 1 OR d.version_envoyee IS DISTINCT FROM 1 OR d.version_acceptee IS DISTINCT FROM 1
 OR d.accepte_par IS DISTINCT FROM p_uid OR d.prix IS DISTINCT FROM 36::numeric OR coalesce(d.remise_parrainage_ttc,0)<>0 OR d.annule_le IS NOT NULL OR d.expire_le IS NOT NULL
 OR d.paiement_statut NOT IN ('en_attente','paye') THEN RETURN jsonb_build_object('ok',false,'code','DEVIS_INCOHERENT'); END IF;
 SELECT * INTO c FROM public.clients WHERE id=d.client_id;
 IF NOT FOUND OR c.numero_client IS DISTINCT FROM 'HC-2027-8446' OR c.email IS DISTINCT FROM 'helixcarpro+qa-v123-v196-default-url@gmail.com' OR c.auth_user_id IS DISTINCT FROM p_uid
 OR c.type_service IS DISTINCT FROM 'stockage' OR c.stockage_acheminement IS DISTINCT FROM 'depot_client' OR c.stockage_sortie IS DISTINCT FROM 'recuperation_client'
 OR c.stockage_date_debut IS DISTINCT FROM DATE '2027-01-12' OR c.stockage_date_fin IS DISTINCT FROM DATE '2027-01-13' OR left(c.stockage_heure_entree::text,5) IS DISTINCT FROM '14:30' OR left(c.stockage_heure_sortie::text,5) IS DISTINCT FROM '14:30'
 OR NOT EXISTS(SELECT 1 FROM auth.users WHERE id=p_uid AND lower(email)=c.email AND email_confirmed_at IS NOT NULL AND deleted_at IS NULL)
 OR (SELECT count(*) FROM public.vehicules WHERE dossier_id=c.id)<>1
 OR NOT EXISTS(SELECT 1 FROM public.vehicules WHERE dossier_id=c.id AND id='95656406-02da-4621-897a-75150ee1bed3'::uuid AND immatriculation='ZZ-205-ZZ')
 OR EXISTS(SELECT 1 FROM public.missions WHERE client_id=c.id)
 OR EXISTS(SELECT 1 FROM public.stripe_checkout_sessions WHERE devis_id=d.id)
 OR EXISTS(SELECT 1 FROM public.paiement_evenements WHERE devis_id=d.id AND NOT(fournisseur='test' AND evenement_id=event_key))
 THEN RETURN jsonb_build_object('ok',false,'code','NON_AUTORISE'); END IF;
 IF d.paiement_statut='paye' THEN
  IF EXISTS(SELECT 1 FROM public.paiement_evenements WHERE devis_id=d.id AND fournisseur='test' AND evenement_id=event_key AND type='paiement_confirme' AND resultat='PAYE' AND montant=36 AND devise='EUR' AND detail->>'simulation'='true' AND detail->>'version'='1')
  THEN RETURN jsonb_build_object('ok',true,'code','DEJA_PAYE','paiement_statut','paye'); END IF;
  RETURN jsonb_build_object('ok',false,'code','AUTRE_PAIEMENT');
 END IF;
 result:=public.traiter_paiement_confirme(d.id,'test',event_key,36,'EUR',jsonb_build_object('simulation',true,'scenario','success','version',1,'recette','V206'));
 IF NOT coalesce((result->>'ok')::boolean,false)
 OR NOT EXISTS(SELECT 1 FROM public.devis WHERE id=d.id AND paiement_statut='paye')
 OR NOT EXISTS(SELECT 1 FROM public.paiement_evenements WHERE devis_id=d.id AND fournisseur='test' AND evenement_id=event_key AND resultat='PAYE')
 OR EXISTS(SELECT 1 FROM public.missions WHERE client_id=c.id)
 THEN RAISE EXCEPTION 'HC_V206_CONFIRMATION_INCOHERENTE'; END IF;
 RETURN jsonb_build_object('ok',true,'code','PAYE','paiement_statut','paye');
END $$;
REVOKE ALL ON FUNCTION public.hc_paiement_stockage_qa_v206(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_paiement_stockage_qa_v206(uuid,uuid) TO service_role;
COMMENT ON FUNCTION public.hc_paiement_stockage_qa_v206(uuid,uuid) IS 'Simulation exacte d’un stockage direct fictif, ni Stripe ni débit.';