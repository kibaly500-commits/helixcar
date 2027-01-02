-- Candidat recette uniquement. Aucun déclencheur/envoi ni modification de données.
-- Ne pas installer avant recette des restitutions et validation du périmètre.
CREATE OR REPLACE FUNCTION public.hc_mail_qa_mission_route_v385(p_run uuid,p_queue uuid,p_claim uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
  SELECT jsonb_build_object('id',m.id,'reference',coalesce(m.reference_courte,m.reference),
    'role',e.recipient_role,'template_id',e.template_id,
    'date_heure',pg_catalog.to_char(private.hc_retard_horaire(m,CASE WHEN e.template_id='mission_delay_admin' AND m.statut='restitution_requise' THEN 'reprise' ELSE 'debut' END),'DD/MM/YYYY "à" HH24:MI'))
  FROM private.hc_mail_qa_queue_v77 q
  JOIN private.hc_mail_qa_run_v72 r ON r.id=q.run_id
  JOIN private.hc_mail_source_events_v71 e ON e.id=q.event_id
  JOIN public.missions m ON m.id=e.mission_id
  WHERE auth.uid() IS NULL
    AND q.id=p_queue AND q.run_id=p_run AND q.claim_token=p_claim
    AND q.state='claimed' AND q.dispatch_confirmed_at IS NULL
    AND q.claimed_at>=clock_timestamp()-interval '2 minutes'
    AND NOT r.closed AND r.ends_at>clock_timestamp()
    AND e.mode='recette' AND e.state='a_verifier'
    AND private.hc_mail_qa_proof_v77(p_run,q.event_id)=q.identity_fingerprint
    AND m.client_id IS NOT DISTINCT FROM e.client_id
    AND m.convoyeur_id IS NOT DISTINCT FROM e.partenaire_id
    AND m.devis_source_id IS NOT DISTINCT FROM e.devis_id
    AND coalesce(m.reference_courte,m.reference) ~ '^HC-[0-9]{4}-[0-9]{4,8}$'
    AND e.recipient_role='admin' AND e.template_id IN ('mission_assigned_admin','mission_control_admin','mission_delay_admin')
$f$;
REVOKE ALL ON FUNCTION public.hc_mail_qa_mission_route_v385(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_mail_qa_mission_route_v385(uuid,uuid,uuid) TO service_role;
-- Lecture seule de la preuve de mail recette déjà réclamée, sans création d'événement ni d'envoi.
CREATE OR REPLACE FUNCTION public.hc_mail_qa_account_route_v392(p_run uuid,p_queue uuid,p_claim uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE e private.hc_mail_source_events_v71%ROWTYPE; out jsonb;
BEGIN
 IF auth.uid() IS NOT NULL THEN RETURN NULL;END IF;
 SELECT ev.* INTO e FROM private.hc_mail_qa_queue_v77 q
 JOIN private.hc_mail_qa_run_v72 r ON r.id=q.run_id
 JOIN private.hc_mail_source_events_v71 ev ON ev.id=q.event_id
 WHERE q.id=p_queue AND q.run_id=p_run AND q.claim_token=p_claim
 AND q.state='claimed' AND q.dispatch_confirmed_at IS NULL AND q.claimed_at>=clock_timestamp()-interval '2 minutes'
 AND NOT r.closed AND r.ends_at>clock_timestamp() AND ev.mode='recette' AND ev.state='a_verifier'
 AND private.hc_mail_qa_proof_v77(p_run,q.event_id)=q.identity_fingerprint;
 IF NOT FOUND THEN RETURN NULL;END IF;
 IF e.recipient_role='client' AND e.template_id='loyalty_threshold' AND e.source_table='fidelite_recompenses' THEN
  SELECT jsonb_build_object('target','fidelite','threshold',r.seuil,'points',(SELECT coalesce(sum(f.points),0) FROM public.fidelite_mouvements f WHERE f.auth_user_id=e.compte_id)) INTO out
  FROM public.fidelite_recompenses r WHERE r.id=e.source_id AND r.auth_user_id=e.compte_id AND r.statut='a_preparer' AND r.debloquee_le IS NOT NULL AND r.seuil>0;
 ELSIF e.recipient_role='parrain' AND e.template_id='referral_sponsor' AND e.source_table='hc_partages_parrainage_personnel' THEN
  SELECT jsonb_build_object('target','parrainage','code',l.code) INTO out FROM private.hc_partages_parrainage_personnel l WHERE l.id=e.source_id AND l.parrain_compte=e.compte_id;
 ELSIF e.recipient_role='parrain' AND e.template_id='referral_reward' AND e.source_table='parrainage_liens_verifies' THEN
  SELECT jsonb_build_object('target','parrainage','discount',a.remise_pct,'points',f.points) INTO out FROM public.parrainage_liens_verifies l
  JOIN public.parrainage_avantages a ON a.lien_id=l.id AND a.beneficiaire=l.parrain_compte AND a.nature='parrain' AND a.etat='disponible'
  JOIN public.fidelite_mouvements f ON f.auth_user_id=l.parrain_compte AND f.reference_id=l.devis_qualifiant_id AND f.reference_type='devis' AND f.motif='parrainage_bonus' AND f.cle_dedoublonnage='parrainage:'||l.id::text||':bonus'
  WHERE l.id=e.source_id AND l.parrain_compte=e.compte_id AND l.etat='acquis' AND l.devis_qualifiant_id=e.devis_id AND l.annule_le IS NULL;
 END IF;
 IF out IS NULL THEN RETURN NULL;END IF;
 RETURN out||jsonb_build_object('template_id',e.template_id,'role',e.recipient_role);
END $f$;
REVOKE ALL ON FUNCTION public.hc_mail_qa_account_route_v392(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_mail_qa_account_route_v392(uuid,uuid,uuid) TO service_role;
