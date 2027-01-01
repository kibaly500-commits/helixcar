CREATE OR REPLACE FUNCTION public.hc_paiement_documents_qa_v181(p_uid uuid, p_devis_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE d public.devis%ROWTYPE;c public.clients%ROWTYPE;result jsonb;
 event_key constant text:='TEST-QA-V181-SUCCESS-DEV-2027-0005-V1';
BEGIN
 IF auth.uid() IS NOT NULL OR p_uid IS DISTINCT FROM 'ffa6f944-9cc7-4b1b-acce-d97e34431497'::uuid OR p_devis_id IS DISTINCT FROM 'b77b3b08-b281-4396-a2bd-36fea2b8da76'::uuid
 OR NOT EXISTS(SELECT 1 FROM private.hc_documents_client_scope_v168 s WHERE s.devis_id=p_devis_id AND s.client_id='5c3d130b-da90-4520-aa6f-bc75dba019d1' AND s.version=1 AND s.expire_le>clock_timestamp())
 THEN RETURN jsonb_build_object('ok',false,'code','QA_ONLY');END IF;
 SELECT * INTO d FROM public.devis WHERE id=p_devis_id FOR UPDATE;
 IF NOT FOUND OR d.reference IS DISTINCT FROM 'DEV-2027-0005' OR d.client_id IS DISTINCT FROM '5c3d130b-da90-4520-aa6f-bc75dba019d1'::uuid
 OR d.statut IS DISTINCT FROM 'accepte' OR d.version IS DISTINCT FROM 1 OR d.version_envoyee IS DISTINCT FROM 1 OR d.version_acceptee IS DISTINCT FROM 1
 OR d.accepte_par IS DISTINCT FROM p_uid OR d.prix IS DISTINCT FROM 100::numeric OR coalesce(d.remise_parrainage_ttc,0)<>0 OR d.annule_le IS NOT NULL OR d.expire_le IS NOT NULL OR d.paiement_statut NOT IN ('en_attente','paye')
 THEN RETURN jsonb_build_object('ok',false,'code','DEVIS_INCOHERENT');END IF;
 SELECT * INTO c FROM public.clients WHERE id=d.client_id;
 IF NOT FOUND OR c.numero_client IS DISTINCT FROM 'HC-2027-1644' OR c.email IS DISTINCT FROM 'helixcarpro+qa-v58-filleul-1021@gmail.com' OR c.type_service IS DISTINCT FROM 'professionnel' OR c.auth_user_id IS DISTINCT FROM p_uid
 OR NOT EXISTS(SELECT 1 FROM auth.users WHERE id=p_uid AND lower(email)=c.email AND email_confirmed_at IS NOT NULL AND deleted_at IS NULL)
 OR EXISTS(SELECT 1 FROM private.hc_documents_client_etat_v168(c.id))
 OR NOT EXISTS(SELECT 1 FROM private.hc_documents_client_partage_v169 p WHERE p.client_id=c.id AND p.devis_id=d.id AND p.version=1 AND p.destination='professionnel' AND p.piece_id='0d2198a6-fd29-4976-82ba-ae683d598580')
 THEN RETURN jsonb_build_object('ok',false,'code','NON_AUTORISE');END IF;
 IF EXISTS(SELECT 1 FROM public.stripe_checkout_sessions WHERE devis_id=d.id)
 OR EXISTS(SELECT 1 FROM public.paiement_evenements WHERE devis_id=d.id AND NOT (fournisseur='test' AND evenement_id=event_key))
 THEN RETURN jsonb_build_object('ok',false,'code','AUTRE_PAIEMENT');END IF;
 IF d.paiement_statut='paye' THEN
  IF EXISTS(SELECT 1 FROM public.paiement_evenements WHERE devis_id=d.id AND fournisseur='test' AND evenement_id=event_key AND type='paiement_confirme' AND resultat='PAYE' AND montant=100 AND devise='EUR' AND detail->>'simulation'='true' AND detail->>'version'='1') THEN RETURN jsonb_build_object('ok',true,'code','DEJA_PAYE','paiement_statut','paye');END IF;
  RETURN jsonb_build_object('ok',false,'code','AUTRE_PAIEMENT');
 END IF;
 result:=public.traiter_paiement_confirme(d.id,'test',event_key,100,'EUR',jsonb_build_object('simulation',true,'scenario','success','version',1,'recette','V181'));
 IF NOT coalesce((result->>'ok')::boolean,false) OR NOT EXISTS(SELECT 1 FROM public.devis WHERE id=d.id AND paiement_statut='paye')
 OR NOT EXISTS(SELECT 1 FROM public.paiement_evenements WHERE devis_id=d.id AND fournisseur='test' AND evenement_id=event_key AND resultat='PAYE') THEN RAISE EXCEPTION 'HC_V181_CONFIRMATION_INCOHERENTE';END IF;
 RETURN jsonb_build_object('ok',true,'code','PAYE','paiement_statut','paye');
END $function$
;
REVOKE ALL ON FUNCTION public.hc_paiement_documents_qa_v181(uuid,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.hc_paiement_documents_qa_v181(uuid,uuid) TO service_role;
