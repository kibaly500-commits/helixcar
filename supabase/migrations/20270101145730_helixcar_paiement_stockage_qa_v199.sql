CREATE FUNCTION public.hc_paiement_stockage_qa_v199(p_uid uuid,p_devis_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE d public.devis%ROWTYPE; c public.clients%ROWTYPE; result jsonb;
 event_key constant text:='TEST-QA-V199-SUCCESS-DEV-2027-0007-V1';
BEGIN
 IF auth.uid() IS NOT NULL OR p_uid IS DISTINCT FROM 'cf840e52-9fa2-4985-a3a8-db347f5020a9'::uuid
 OR p_devis_id IS DISTINCT FROM 'fda291c9-8142-4f12-9d68-68236bac164e'::uuid
 OR NOT EXISTS(SELECT 1 FROM private.hc_stockage_direct_scope_v97 s WHERE s.devis_id=p_devis_id AND s.client_id='4bc10018-5c63-4512-875d-80ef86fd049c'::uuid AND s.email='helixcarpro+qa-auth-v194@gmail.com' AND s.actif AND s.expire_at>clock_timestamp())
 THEN RETURN jsonb_build_object('ok',false,'code','QA_ONLY'); END IF;
 SELECT * INTO d FROM public.devis WHERE id=p_devis_id FOR UPDATE;
 IF NOT FOUND OR d.reference IS DISTINCT FROM 'DEV-2027-0007' OR d.client_id IS DISTINCT FROM '4bc10018-5c63-4512-875d-80ef86fd049c'::uuid
 OR d.statut IS DISTINCT FROM 'accepte' OR d.version IS DISTINCT FROM 1 OR d.version_envoyee IS DISTINCT FROM 1 OR d.version_acceptee IS DISTINCT FROM 1
 OR d.accepte_par IS DISTINCT FROM p_uid OR d.prix IS DISTINCT FROM 36::numeric OR coalesce(d.remise_parrainage_ttc,0)<>0 OR d.annule_le IS NOT NULL OR d.expire_le IS NOT NULL
 OR d.paiement_statut NOT IN ('en_attente','paye') THEN RETURN jsonb_build_object('ok',false,'code','DEVIS_INCOHERENT'); END IF;
 SELECT * INTO c FROM public.clients WHERE id=d.client_id;
 IF NOT FOUND OR c.numero_client IS DISTINCT FROM 'HC-2027-6995' OR c.email IS DISTINCT FROM 'helixcarpro+qa-auth-v194@gmail.com' OR c.auth_user_id IS DISTINCT FROM p_uid
 OR c.type_service IS DISTINCT FROM 'stockage' OR c.stockage_acheminement IS DISTINCT FROM 'depot_client' OR c.stockage_sortie IS DISTINCT FROM 'recuperation_client'
 OR NOT EXISTS(SELECT 1 FROM auth.users WHERE id=p_uid AND lower(email)=c.email AND email_confirmed_at IS NOT NULL AND deleted_at IS NULL)
 OR (SELECT count(*) FROM public.vehicules WHERE dossier_id=c.id)<>1
 OR NOT EXISTS(SELECT 1 FROM public.vehicules WHERE dossier_id=c.id AND id='fef72419-86a6-4c29-9709-d7eed799b092'::uuid AND immatriculation='ZZ-198-ZZ')
 OR EXISTS(SELECT 1 FROM public.missions WHERE client_id=c.id)
 OR EXISTS(SELECT 1 FROM public.stripe_checkout_sessions WHERE devis_id=d.id)
 OR EXISTS(SELECT 1 FROM public.paiement_evenements WHERE devis_id=d.id AND NOT(fournisseur='test' AND evenement_id=event_key))
 THEN RETURN jsonb_build_object('ok',false,'code','NON_AUTORISE'); END IF;
 IF d.paiement_statut='paye' THEN
  IF EXISTS(SELECT 1 FROM public.paiement_evenements WHERE devis_id=d.id AND fournisseur='test' AND evenement_id=event_key AND type='paiement_confirme' AND resultat='PAYE' AND montant=36 AND devise='EUR' AND detail->>'simulation'='true' AND detail->>'version'='1')
  THEN RETURN jsonb_build_object('ok',true,'code','DEJA_PAYE','paiement_statut','paye'); END IF;
  RETURN jsonb_build_object('ok',false,'code','AUTRE_PAIEMENT');
 END IF;
 result:=public.traiter_paiement_confirme(d.id,'test',event_key,36,'EUR',jsonb_build_object('simulation',true,'scenario','success','version',1,'recette','V199'));
 IF NOT coalesce((result->>'ok')::boolean,false)
 OR NOT EXISTS(SELECT 1 FROM public.devis WHERE id=d.id AND paiement_statut='paye')
 OR NOT EXISTS(SELECT 1 FROM public.paiement_evenements WHERE devis_id=d.id AND fournisseur='test' AND evenement_id=event_key AND resultat='PAYE')
 OR EXISTS(SELECT 1 FROM public.missions WHERE client_id=c.id)
 THEN RAISE EXCEPTION 'HC_V199_CONFIRMATION_INCOHERENTE'; END IF;
 RETURN jsonb_build_object('ok',true,'code','PAYE','paiement_statut','paye');
END $$;
REVOKE ALL ON FUNCTION public.hc_paiement_stockage_qa_v199(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_paiement_stockage_qa_v199(uuid,uuid) TO service_role;
COMMENT ON FUNCTION public.hc_paiement_stockage_qa_v199(uuid,uuid) IS 'Simulation exacte d’un stockage direct fictif, ni Stripe ni débit.';