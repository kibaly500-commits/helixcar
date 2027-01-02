-- Exact read-only projection used by the preview mail buttons and the admin mission detail.
-- It never creates or activates missions; the server role & relationship authorize each lookup.
CREATE OR REPLACE FUNCTION private.hc_mission_lien_cible_v390(p_mission uuid,p_role text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE mo public.missions%ROWTYPE; cid uuid; result jsonb; prep jsonb; quoteid uuid;
BEGIN
 IF auth.uid() IS NULL OR p_mission IS NULL THEN RETURN jsonb_build_object('code','ACCES_REFUSE'); END IF;
 IF p_role='admin' THEN
  IF NOT public.est_admin() THEN RETURN jsonb_build_object('code','ACCES_REFUSE'); END IF;
  SELECT * INTO mo FROM public.missions WHERE id=p_mission;
  IF NOT FOUND THEN RETURN jsonb_build_object('code','ABSENT'); END IF;
  SELECT jsonb_build_object('id',p.id,'devis_id',p.devis_id,'plan',p.plan) INTO prep
  FROM public.preparations_missions p WHERE p.id=mo.preparation_id AND p.client_id=mo.client_id AND p.mission_id=mo.id;
  IF prep->>'devis_id' IS NOT NULL AND mo.devis_source_id IS NOT NULL AND (prep->>'devis_id')::uuid<>mo.devis_source_id THEN RETURN jsonb_build_object('code','DOSSIER_A_REVALIDER'); END IF;
  quoteid:=coalesce(nullif(prep->>'devis_id','')::uuid,mo.devis_source_id);
  SELECT jsonb_build_object(
   'code','OK','role','admin','id',mo.id,
   'mission',to_jsonb(mo)||jsonb_build_object('documents_fin_actifs',private.hc_documents_fin_actifs(mo.id)),
   'opportunite',(SELECT to_jsonb(o) FROM public.v_opportunites_admin o WHERE o.mission_id=mo.id ORDER BY o.created_at DESC,o.id LIMIT 1),
   'client',(SELECT jsonb_build_object('id',c.id,'prenom',c.prenom,'nom',c.nom,'numero_client',c.numero_client,'type_service',c.type_service) FROM public.clients c WHERE c.id=mo.client_id),
   'partenaire',(SELECT jsonb_build_object('id',p.id,'prenom',p.prenom,'nom',p.nom,'numero_partenaire',p.numero_partenaire,'nb_missions',p.nb_missions,'note',p.note) FROM public.convoyeurs p WHERE p.id=mo.convoyeur_id),
   'devis',(SELECT jsonb_build_object('id',d.id,'client_id',d.client_id,'reference',d.reference,'prix',d.prix,'statut',d.statut,'paiement_statut',d.paiement_statut,'date_generation',d.date_generation) FROM public.devis d WHERE d.id=quoteid AND d.client_id=mo.client_id),
   'preparation',prep,
   'avis',coalesce((SELECT jsonb_agg(jsonb_build_object('convoyeur_id',e.convoyeur_id,'note_totale',e.note_totale)) FROM public.evaluations e WHERE e.convoyeur_id=mo.convoyeur_id),'[]'::jsonb),
   'a_devis',exists(SELECT 1 FROM public.devis d WHERE d.client_id=mo.client_id)
  ) INTO result;
  RETURN result;
 ELSIF p_role='partenaire' THEN
  cid:=public.convoyeur_de_session();
  IF cid IS NULL OR public.partenaire_actif() IS NOT TRUE OR NOT EXISTS(SELECT 1 FROM public.convoyeurs c WHERE c.id=cid AND c.auth_user_id=auth.uid() AND c.statut='actif' AND c.bloque IS FALSE) THEN RETURN jsonb_build_object('code','ACCES_REFUSE'); END IF;
  -- Same relationship as missions_du_partenaire(), no client price, contacts or documents here.
  SELECT * INTO mo FROM public.missions m WHERE m.id=p_mission
    AND m.statut IN ('en_attente','proposee','acceptee','en_cours','restitution_requise','restitution_en_cours','edl_termine','fini','terminee','annulee')
    AND (m.convoyeur_id=cid OR EXISTS(SELECT 1 FROM public.opportunite_candidatures c JOIN public.opportunites o ON o.id=c.opportunite_id WHERE o.mission_id=m.id AND c.convoyeur_id=cid AND c.etat='retenu'));
  IF NOT FOUND THEN RETURN jsonb_build_object('code','ABSENT'); END IF;
  -- Projection de carte limitée aux champs déjà autorisés du parcours
  -- Mes missions. Aucun prix client, clé, code ou jeton de devis.
  SELECT coalesce(jsonb_object_agg(e.key,e.value),'{}'::jsonb) INTO result
    FROM jsonb_each(to_jsonb(mo)) e
   WHERE e.key=ANY(ARRAY['id','reference','reference_courte','type_mission','statut','convoyeur_id','date_prise_en_charge','date_livraison','restitution','date_restitution_depart','date_restitution_arrivee','date_intervention','date_fin_intervention','heure_intervention','heure_debut_intervention','heure_fin_intervention','ville_depart','ville_arrivee','marque_modele','immatriculation','prestation','ville_intervention','remuneration_prevue','validee_paiement','prestation_validee_le'])
      OR mo.convoyeur_id=cid AND e.key=ANY(ARRAY['adresse_intervention','code_postal_intervention','contact_nom','contact_tel','nb_vehicules','consignes','adresse_depart','adresse_arrivee','contact_depart_nom','contact_depart_tel','contact_arrivee_nom','contact_arrivee_tel','vin','adresse_restitution','restit_marque_modele','restit_immatriculation','notes','lettre_voiture_signee_url','lettre_voiture_signee_date']);
  RETURN jsonb_build_object('code','OK','role','partenaire','id',mo.id,'partenaire_id',cid,
   'mission',result||jsonb_build_object('partenaire_retenu',true,'documents_fin_actifs',private.hc_documents_fin_actifs(mo.id)));
 END IF;
 RETURN jsonb_build_object('code','ACCES_REFUSE');
END $f$;
REVOKE ALL ON FUNCTION private.hc_mission_lien_cible_v390(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.hc_mission_lien_cible_v390(uuid,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.hc_mission_lien_cible_v390(p_mission uuid,p_role text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.hc_mission_lien_cible_v390(p_mission,p_role) $f$;
REVOKE ALL ON FUNCTION public.hc_mission_lien_cible_v390(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_mission_lien_cible_v390(uuid,text) TO authenticated;
