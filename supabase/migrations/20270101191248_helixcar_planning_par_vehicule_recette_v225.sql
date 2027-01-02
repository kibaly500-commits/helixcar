CREATE FUNCTION public.hc_planning_snapshot_v225()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 v_preps jsonb; v_clients jsonb; v_states jsonb; v_returns jsonb; v_passages jsonb;
 v_ids uuid[]; v_batch uuid[]; v_checks jsonb := '[]'::jsonb; i integer;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN
  RAISE EXCEPTION 'Accès réservé à HelixCar' USING errcode='42501';
 END IF;

 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'id',p.id,'client_id',p.client_id,'cle',p.cle,'empreinte',p.empreinte,'plan',p.plan,'mission_id',p.mission_id,
   'clients',CASE WHEN c.id IS NULL THEN NULL ELSE jsonb_build_object('numero_client',c.numero_client) END,
   'missions',CASE WHEN m.id IS NULL THEN NULL ELSE jsonb_build_object('reference_courte',m.reference_courte,'reference',m.reference,
      'statut',m.statut,'convoyeurs',CASE WHEN cv.id IS NULL THEN NULL ELSE jsonb_build_object('prenom',cv.prenom,'nom',cv.nom) END) END
 ) ORDER BY p.updated_at DESC),'[]'::jsonb) INTO v_preps
 FROM public.preparations_missions p
 LEFT JOIN public.clients c ON c.id=p.client_id
 LEFT JOIN public.missions m ON m.id=p.mission_id
 LEFT JOIN public.convoyeurs cv ON cv.id=m.convoyeur_id
 WHERE (m.statut IS NULL OR m.statut NOT IN ('annule','annulee'))
 AND (p.plan->>'kind' IN ('avant_stockage','apres_stockage')
  OR (jsonb_typeof(p.plan->'retour_helixcar')='object' AND p.plan->'mission'->>'restitution'='true'));

 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id',c.id,'numero_client',c.numero_client,'prenom',c.prenom,'nom',c.nom,'telephone',c.telephone,'societe',c.societe,
  'statut',c.statut,'type_service',c.type_service,'marque_modele',c.marque_modele,'immatriculation',c.immatriculation,
  'nb_vehicules',c.nb_vehicules,'stockage_nb_vehicules',c.stockage_nb_vehicules,'stockage_acheminement',c.stockage_acheminement,
  'stockage_sortie',c.stockage_sortie,'stockage_date_debut',c.stockage_date_debut,'stockage_date_fin',c.stockage_date_fin,
  'stockage_heure_entree',c.stockage_heure_entree,'stockage_heure_sortie',c.stockage_heure_sortie,
  'vehicules',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',v.id,'marque_modele',v.marque_modele,'immatriculation',v.immatriculation,
       'livraison_apres_stockage',v.livraison_apres_stockage,'heure_recuperation_client',v.heure_recuperation_client,
       'stockage_rdv_retrait',CASE WHEN proj.val->>'code'='OK' AND proj.val->>'date_fin' ~ '^\d{4}-\d{2}-\d{2}$' AND proj.val->>'heure_fin' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
       THEN jsonb_build_object('date',proj.val->>'date_fin','heure',proj.val->>'heure_fin') ELSE NULL END) ORDER BY v.position),'[]'::jsonb)
       FROM public.vehicules v
       LEFT JOIN LATERAL (SELECT public.hc_stockage_prolongation_projection_v2(c.id,v.id::text) val OFFSET 0) proj ON true
       WHERE v.dossier_id=c.id),
  'devis',(SELECT coalesce(jsonb_agg(jsonb_build_object('statut',d.statut,'paiement_statut',d.paiement_statut)),'[]'::jsonb)
       FROM public.devis d WHERE d.client_id=c.id)
 ) ORDER BY c.created_at DESC),'[]'::jsonb) INTO v_clients
 FROM public.clients c
 WHERE c.type_service='stockage' AND coalesce(c.statut,'') NOT IN ('annule','annulee')
 AND EXISTS(SELECT 1 FROM public.devis d WHERE d.client_id=c.id AND d.paiement_statut='paye' AND coalesce(d.statut,'') NOT IN ('annule','annulee','refuse'));

 SELECT coalesce(jsonb_agg(to_jsonb(s)),'[]'::jsonb) INTO v_states
 FROM public.planning_helixcar s WHERE s.preparation_id IN (SELECT (e->>'id')::uuid FROM jsonb_array_elements(v_preps)e);
 SELECT coalesce(jsonb_agg(to_jsonb(s)),'[]'::jsonb) INTO v_returns
 FROM public.planning_restitutions s WHERE s.preparation_id IN (SELECT (e->>'id')::uuid FROM jsonb_array_elements(v_preps)e);
 SELECT coalesce(jsonb_agg(to_jsonb(s)),'[]'::jsonb) INTO v_passages
 FROM public.planning_passages_clients s WHERE s.client_id IN (SELECT (e->>'id')::uuid FROM jsonb_array_elements(v_clients)e);

 SELECT coalesce(array_agg(DISTINCT id ORDER BY id),'{}'::uuid[]) INTO v_ids FROM (
  SELECT (e->>'client_id')::uuid id FROM jsonb_array_elements(v_preps)e
 UNION SELECT (e->>'id')::uuid FROM jsonb_array_elements(v_clients)e
 ) a WHERE id IS NOT NULL;
 i:=1;
 WHILE i<=cardinality(v_ids) LOOP
  v_batch:=v_ids[i:i+19];
  v_checks:=v_checks||public.hc_sources_planning_v159(v_batch);
  i:=i+20;
 END LOOP;
 RETURN jsonb_build_object('preparations',v_preps,'clients',v_clients,'states',v_states,'returns',v_returns,'passages',v_passages,'checks',v_checks);
END $function$;
REVOKE ALL ON FUNCTION public.hc_planning_snapshot_v225() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_planning_snapshot_v225() TO authenticated;
