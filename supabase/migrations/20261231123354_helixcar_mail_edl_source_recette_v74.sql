-- Candidate only; no source writes and no existing job activation.
BEGIN;
CREATE FUNCTION public.hc_mission_mail_edl_source_v74(p_mission uuid,p_event text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT auth.uid() IS NULL AND p_event IN ('depart','arrivee','restitution_depart','restitution_arrivee') AND
 EXISTS(SELECT 1 FROM public.missions m
 JOIN public.etats_des_lieux ed ON ed.mission_id=m.id AND ed.phase=p_event
 JOIN private.hc_mail_source_events_v71 e ON e.source_table='etats_des_lieux' AND e.source_id=ed.id AND e.mission_id=m.id AND e.template_id=CASE p_event WHEN 'depart' THEN 'vehicle_depart' WHEN 'arrivee' THEN 'vehicle_arrival' WHEN 'restitution_depart' THEN 'return_depart' ELSE 'return_arrival' END
 WHERE m.id=p_mission AND m.type_mission='convoyage'
 AND private.hc_mode_mission(m.id)='recette' AND private.hc_mode_paiement_devis(m.devis_source_id)='recette'
 AND e.mode='recette' AND e.state='reconcilier_ancien' AND e.recipient_role='client' AND e.observed_at>=statement_timestamp()-interval '15 minutes'
 AND e.client_id=m.client_id AND e.partenaire_id=m.convoyeur_id AND e.devis_id=m.devis_source_id
 AND ed.submission_id IS NOT NULL AND nullif(btrim(ed.signature_url),'') IS NOT NULL AND ed.vehicule_source_id IS NOT DISTINCT FROM m.vehicule_source_id
 AND (CASE p_event WHEN 'depart' THEN m.statut='en_cours' WHEN 'arrivee' THEN m.statut IN ('restitution_requise','edl_termine') AND (m.statut<>'edl_termine' OR NOT coalesce(m.restitution,false)) WHEN 'restitution_depart' THEN m.statut='restitution_en_cours' WHEN 'restitution_arrivee' THEN m.statut='edl_termine' AND m.restitution IS TRUE END)
 AND EXISTS(SELECT 1 FROM private.hc_mail_source_config_v71 WHERE singleton AND mode='recette')
 AND EXISTS(SELECT 1 FROM private.hc_mail_source_scope_v71 s WHERE (s.kind,s.entity_id) IN (('mission',m.id),('devis',m.devis_source_id),('client',m.client_id),('partenaire',m.convoyeur_id)))
 AND (SELECT count(*) FROM public.notifications_mission_test n WHERE n.mission_id=m.id AND n.evenement=p_event AND n.role_destinataire IN ('client','admin') AND n.cree_le>=statement_timestamp()-interval '15 minutes' AND (n.snapshot->'mission'->>'id')=m.id::text AND (n.snapshot->'mission'->>'reference')=m.reference AND (n.snapshot->'mission'->>'ville_depart') IS NOT DISTINCT FROM m.ville_depart AND (n.snapshot->'mission'->>'ville_arrivee') IS NOT DISTINCT FROM m.ville_arrivee)=2
 AND (SELECT count(distinct role_destinataire) FROM public.notifications_mission_test n WHERE n.mission_id=m.id AND n.evenement=p_event)=2
 );
$f$;
REVOKE ALL ON FUNCTION public.hc_mission_mail_edl_source_v74(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_mission_mail_edl_source_v74(uuid,text) TO service_role;
COMMIT;
