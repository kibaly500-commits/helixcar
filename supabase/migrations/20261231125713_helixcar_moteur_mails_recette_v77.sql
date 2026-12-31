BEGIN;
-- V73 standalone replacement candidate: local/mock only; no external transport or legacy outbox.

CREATE TABLE private.hc_mail_qa_run_v72 (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 ends_at timestamptz NOT NULL DEFAULT clock_timestamp()+interval '30 minutes', closed boolean NOT NULL DEFAULT false,
 CHECK(ends_at>started_at AND ends_at<=started_at+interval '1 hour')
);
CREATE TABLE private.hc_mail_qa_queue_v72 (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), run_id uuid NOT NULL REFERENCES private.hc_mail_qa_run_v72(id),
 event_id uuid NOT NULL UNIQUE REFERENCES private.hc_mail_source_events_v71(id),
 identity_fingerprint text NOT NULL,
 status text NOT NULL DEFAULT 'queued' CHECK(status IN ('queued','retry','mock_delivered','mock_failed','ambiguous','obsolete')),
 attempts integer NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 3), next_attempt timestamptz NOT NULL DEFAULT clock_timestamp(),
 mock_receipt text UNIQUE, CHECK(mock_receipt IS NULL OR mock_receipt='mock:'||id::text)
);
ALTER TABLE private.hc_mail_qa_run_v72 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_mail_qa_queue_v72 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_mail_qa_run_v72,private.hc_mail_qa_queue_v72 FROM PUBLIC,anon,authenticated;
-- Return identity binding only from current business rows; never real address or name.
-- No previously observed/legacy events, no ordinary observation, no real payments.
CREATE TABLE private.hc_mail_qa_mission_change_v73 (
 event_id uuid PRIMARY KEY REFERENCES private.hc_mail_source_events_v71(id), mission_id uuid NOT NULL,
 appointment timestamp WITHOUT time zone NOT NULL, recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(), invalidated boolean NOT NULL DEFAULT false
);
ALTER TABLE private.hc_mail_qa_mission_change_v73 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_mail_qa_mission_change_v73 FROM PUBLIC,anon,authenticated;
-- Trigger after V71 by alphabetical order. No address, text, before-snapshot or PII retained.
-- Every relevant revision invalidates prior evidence, even when scope has since been revoked.
CREATE FUNCTION private.hc_mail_qa_record_change_v73() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE slot timestamp WITHOUT time zone;
BEGIN
 -- No active recipe and no existing recipe evidence: do not touch ordinary missions.
 IF NOT EXISTS(SELECT 1 FROM private.hc_mail_qa_run_v72 WHERE NOT closed AND clock_timestamp()<ends_at)
 AND NOT EXISTS(SELECT 1 FROM private.hc_mail_qa_mission_change_v73 WHERE mission_id=NEW.id AND NOT invalidated) THEN RETURN NEW; END IF;
 IF (NEW.date_prise_en_charge,NEW.date_livraison,NEW.date_restitution_depart,NEW.date_restitution_arrivee,NEW.date_intervention,NEW.date_fin_intervention,NEW.heure_debut_intervention,NEW.heure_fin_intervention,NEW.adresse_depart,NEW.adresse_arrivee,NEW.adresse_restitution,NEW.adresse_intervention,NEW.client_id,NEW.convoyeur_id,NEW.devis_source_id)
 IS NOT DISTINCT FROM (OLD.date_prise_en_charge,OLD.date_livraison,OLD.date_restitution_depart,OLD.date_restitution_arrivee,OLD.date_intervention,OLD.date_fin_intervention,OLD.heure_debut_intervention,OLD.heure_fin_intervention,OLD.adresse_depart,OLD.adresse_arrivee,OLD.adresse_restitution,OLD.adresse_intervention,OLD.client_id,OLD.convoyeur_id,OLD.devis_source_id) AND NEW.statut IS NOT DISTINCT FROM OLD.statut THEN RETURN NEW; END IF;
 UPDATE private.hc_mail_qa_mission_change_v73 SET invalidated=true WHERE mission_id=NEW.id AND NOT invalidated;
 IF NEW.statut<>'acceptee' OR NEW.client_id IS DISTINCT FROM OLD.client_id OR NEW.convoyeur_id IS DISTINCT FROM OLD.convoyeur_id OR NEW.devis_source_id IS DISTINCT FROM OLD.devis_source_id THEN RETURN NEW;END IF;
 slot:=private.hc_retard_horaire(NEW,'debut');IF slot IS NULL THEN RETURN NEW;END IF;
 INSERT INTO private.hc_mail_qa_mission_change_v73(event_id,mission_id,appointment)
 SELECT e.id,NEW.id,slot FROM private.hc_mail_source_events_v71 e
 WHERE e.source_id=NEW.id AND e.template_id='mission_changed' AND e.mode='recette' AND e.state='a_verifier'
 AND e.event_key LIKE 'mission_changed/missions/'||NEW.id::text||'/'||txid_current()::text||'/%'
 ON CONFLICT(event_id) DO UPDATE SET appointment=excluded.appointment,invalidated=false,recorded_at=clock_timestamp();
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN RETURN NEW; -- no business-side dependency on QA
END;$f$;
CREATE TRIGGER zz_hc_mail_v73_change AFTER UPDATE ON public.missions FOR EACH ROW EXECUTE FUNCTION private.hc_mail_qa_record_change_v73();
REVOKE ALL ON FUNCTION private.hc_mail_qa_record_change_v73() FROM PUBLIC,anon,authenticated;
CREATE FUNCTION private.hc_mail_qa_proof_v72(rid uuid,eid uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE e private.hc_mail_source_events_v71%ROWTYPE; r private.hc_mail_qa_run_v72%ROWTYPE;
 d public.devis%ROWTYPE; m public.missions%ROWTYPE; c public.clients%ROWTYPE; p public.convoyeurs%ROWTYPE;
 ok boolean:=false; local_slot timestamp without time zone; retard_phase text; due timestamptz; t0 timestamptz; trigger_at timestamptz; phase text; ident text;
BEGIN
 SELECT * INTO r FROM private.hc_mail_qa_run_v72 WHERE id=rid AND NOT closed AND clock_timestamp()<ends_at;
 IF NOT FOUND THEN RETURN NULL;END IF;
 SELECT * INTO e FROM private.hc_mail_source_events_v71 WHERE id=eid AND mode='recette' AND state='a_verifier' AND observed_at>=r.started_at AND observed_at<r.ends_at;
 IF NOT EXISTS(SELECT 1 FROM private.hc_mail_source_config_v71 WHERE singleton AND mode='recette') THEN RETURN NULL;END IF;
 IF e.id IS NULL OR private.hc_mail_source_mode_v71(e.source_table,e.source_id,e.client_id,e.partenaire_id,e.devis_id,e.mission_id,e.compte_id) IS DISTINCT FROM 'recette' THEN RETURN NULL;END IF;
 IF e.devis_id IS NOT NULL THEN
  SELECT * INTO d FROM public.devis WHERE id=e.devis_id;
  IF NOT FOUND OR (e.client_id IS NOT NULL AND d.client_id IS DISTINCT FROM e.client_id) OR private.hc_mode_paiement_devis(d.id)='reel' OR EXISTS(SELECT 1 FROM public.paiement_evenements pe WHERE pe.devis_id=d.id AND pe.fournisseur='stripe' AND pe.detail->>'livemode'='true') THEN RETURN NULL;END IF;
 END IF;
 IF e.client_id IS NOT NULL THEN SELECT * INTO c FROM public.clients WHERE id=e.client_id;IF NOT FOUND THEN RETURN NULL;END IF;END IF;
 IF e.partenaire_id IS NOT NULL THEN SELECT * INTO p FROM public.convoyeurs WHERE id=e.partenaire_id;IF NOT FOUND OR coalesce(p.bloque,false) THEN RETURN NULL;END IF;END IF;
 IF e.mission_id IS NOT NULL THEN
  SELECT * INTO m FROM public.missions WHERE id=e.mission_id;
  IF NOT FOUND OR m.client_id IS DISTINCT FROM e.client_id OR m.convoyeur_id IS DISTINCT FROM e.partenaire_id OR m.devis_source_id IS DISTINCT FROM e.devis_id THEN RETURN NULL;END IF;
 END IF;
 -- Source scope must still explicitly exist even if observation_ordinaire mode changed.
 IF NOT EXISTS(SELECT 1 FROM private.hc_mail_source_scope_v71 s WHERE (s.kind,s.entity_id) IN (('client',e.client_id),('partenaire',e.partenaire_id),('devis',e.devis_id),('mission',e.mission_id),('compte',e.compte_id),('recontact',CASE WHEN e.source_table='recontacts' THEN e.source_id END))) THEN RETURN NULL;END IF;
 IF e.recipient_role='client' AND NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=coalesce(c.auth_user_id,e.compte_id) AND u.email_confirmed_at IS NOT NULL AND u.deleted_at IS NULL AND (c.auth_user_id IS NOT NULL OR (e.template_id='loyalty_threshold' AND EXISTS(SELECT 1 FROM public.comptes_clients cc WHERE cc.auth_user_id=e.compte_id)))) THEN RETURN NULL;END IF;
 IF e.recipient_role='partenaire' AND (p.statut<>'actif' OR p.auth_user_id IS NULL OR NOT EXISTS(SELECT 1 FROM auth.users WHERE id=p.auth_user_id AND email_confirmed_at IS NOT NULL AND deleted_at IS NULL)) THEN RETURN NULL;END IF;
 IF e.recipient_role='parrain' AND NOT EXISTS(SELECT 1 FROM public.comptes_clients cc JOIN auth.users u ON cc.auth_user_id=u.id WHERE u.id=e.compte_id AND u.email_confirmed_at IS NOT NULL AND u.deleted_at IS NULL) THEN RETURN NULL;END IF;
 CASE e.template_id
 WHEN 'callback_admin' THEN ok:= e.source_table='recontacts' AND EXISTS(SELECT 1 FROM public.recontacts WHERE id=e.source_id AND nullif(btrim(telephone),'') IS NOT NULL);
 WHEN 'application_admin' THEN ok:=e.source_table='convoyeurs' AND p.id=e.source_id AND p.statut='en_attente';
 WHEN 'quote_accepted' THEN ok:=e.source_table='devis' AND d.id=e.source_id AND d.statut='accepte' AND d.annule_le IS NULL AND d.date_acceptation IS NOT NULL AND d.version=e.source_version AND d.version_acceptee=d.version AND d.version_envoyee=d.version;
 WHEN 'quote_expired' THEN ok:=e.source_table='devis' AND d.id=e.source_id AND d.expire_le IS NOT NULL AND d.date_acceptation IS NULL AND d.annule_le IS NULL AND d.version=e.source_version AND d.version_envoyee=d.version AND d.date_expiration_token<=clock_timestamp();
 WHEN 'payment_failed' THEN ok:=e.source_table='paiement_evenements' AND d.statut='accepte' AND d.annule_le IS NULL AND d.paiement_statut<>'paye' AND d.version=e.source_version AND EXISTS(SELECT 1 FROM public.paiement_evenements WHERE id=e.source_id AND devis_id=d.id AND fournisseur='test' AND type='echec' AND resultat='PAIEMENT_REFUSE');
 WHEN 'info_received_admin' THEN ok:=e.source_table='demande_informations_manquantes' AND EXISTS(SELECT 1 FROM public.demande_informations_manquantes WHERE id=e.source_id AND client_id=c.id AND statut='transmise' AND transmise_le IS NOT NULL);
 WHEN 'info_correction_client' THEN ok:=e.source_table='demande_informations_manquantes' AND EXISTS(SELECT 1 FROM public.demande_informations_manquantes WHERE id=e.source_id AND client_id=c.id AND statut='a_corriger');
 WHEN 'mission_assigned_admin' THEN ok:=e.source_table='missions' AND m.id=e.source_id AND private.hc_mail_source_active_v71(m.id,c.id,p.id);
 WHEN 'onsite_start' THEN ok:=e.source_table='missions' AND m.id=e.source_id AND m.type_mission IN ('nettoyage','professionnel') AND m.statut='en_cours' AND private.hc_mail_source_active_v71(m.id,c.id,p.id);
 WHEN 'onsite_finish' THEN ok:=e.source_table='missions' AND m.id=e.source_id AND m.type_mission IN ('nettoyage','professionnel') AND m.statut='fini';
 WHEN 'mission_control_admin' THEN ok:=e.source_table='missions' AND m.id=e.source_id AND m.statut='fini';
 WHEN 'mission_cancelled_client','mission_cancelled_partner' THEN ok:=e.source_table='missions' AND m.id=e.source_id AND m.statut='annulee';
 WHEN 'mission_reminder_24_neutral','mission_reminder_3h','mission_reminder_30m','cleaning_partner_reminder','staffing_partner_reminder','client_appointment_reminder' THEN
   IF m.type_mission='convoyage' THEN due:=m.date_prise_en_charge AT TIME ZONE 'Europe/Paris';
   ELSIF m.type_mission IN ('nettoyage','professionnel') THEN due:=(m.date_intervention+m.heure_debut_intervention) AT TIME ZONE 'Europe/Paris';END IF;
   SELECT max(observed_at) INTO t0 FROM private.hc_mail_source_events_v71 WHERE mission_id=m.id AND partenaire_id=p.id AND template_id='mission_assigned_partner' AND state<>'obsolete';
   trigger_at:=CASE WHEN due-t0>=interval '24 hours' THEN due-interval '24 hours' WHEN due-t0>=interval '3 hours' THEN due-interval '3 hours' WHEN due-t0>=interval '30 minutes' THEN due-interval '30 minutes' END;
   ok:=e.source_table='missions' AND m.id=e.source_id AND m.statut='acceptee' AND private.hc_mail_source_active_v71(m.id,c.id,p.id) AND due>clock_timestamp() AND t0 IS NOT NULL
       AND e.event_key LIKE '%/start/'||extract(epoch from due)::text||'/%'
       AND clock_timestamp()>=trigger_at AND clock_timestamp()<trigger_at+interval '15 minutes' AND clock_timestamp()<e.observed_at+interval '15 minutes'
       AND (CASE e.template_id WHEN 'cleaning_partner_reminder' THEN m.type_mission='nettoyage' WHEN 'staffing_partner_reminder' THEN m.type_mission='professionnel' WHEN 'client_appointment_reminder' THEN private.hc_mail_source_paid_v71(d.id,c.id) AND private.hc_mode_paiement_devis(d.id)='recette' ELSE m.type_mission='convoyage' AND e.template_id=CASE WHEN due-t0>=interval '24 hours' THEN 'mission_reminder_24_neutral' WHEN due-t0>=interval '3 hours' THEN 'mission_reminder_3h' ELSE 'mission_reminder_30m' END END);
 WHEN 'document_request' THEN ok:=e.source_table='demandes_documents_mission' AND private.hc_mail_source_active_v71(m.id,c.id,p.id) AND EXISTS(SELECT 1 FROM public.demandes_documents_mission dd JOIN public.admins a ON a.auth_user_id=dd.auteur AND a.actif JOIN storage.objects so ON so.name=dd.source_chemin AND so.bucket_id='demandes-documents-mission' JOIN storage.buckets sb ON sb.id=so.bucket_id AND sb.public IS FALSE WHERE dd.id=e.source_id AND dd.mission_id=m.id AND dd.annule_le IS NULL AND NOT EXISTS(SELECT 1 FROM public.retours_documents_mission rr WHERE rr.demande_id=dd.id AND rr.partenaire_id=p.id AND rr.etat IN ('recu','valide')));
 WHEN 'document_received','document_correction','document_validated' THEN
  phase:=CASE e.template_id WHEN 'document_received' THEN 'recu' WHEN 'document_correction' THEN 'a_corriger' ELSE 'valide' END;
  ok:= (e.source_table='pieces_mission' AND EXISTS(SELECT 1 FROM public.pieces_mission x JOIN storage.objects so ON so.name=x.chemin AND so.bucket_id='pieces-missions' JOIN storage.buckets sb ON sb.id=so.bucket_id AND sb.public IS FALSE WHERE x.id=e.source_id AND x.client_id=c.id AND x.mission_id IS NOT DISTINCT FROM e.mission_id AND x.etat=phase AND ((lower(x.auteur_role)='client' AND x.auteur=c.auth_user_id) OR (lower(x.auteur_role) IN ('convoyeur','partenaire') AND x.auteur=p.auth_user_id)) AND NOT EXISTS(SELECT 1 FROM public.pieces_mission n WHERE n.remplace_piece_id=x.id)))
 OR (e.source_table='retours_documents_mission' AND EXISTS(SELECT 1 FROM public.retours_documents_mission x JOIN public.demandes_documents_mission dd ON dd.id=x.demande_id AND dd.mission_id=m.id AND dd.annule_le IS NULL JOIN storage.objects so ON so.name=x.chemin AND so.bucket_id='demandes-documents-mission' JOIN storage.buckets sb ON sb.id=so.bucket_id AND sb.public IS FALSE WHERE x.id=e.source_id AND x.partenaire_id=p.id AND x.auteur=p.auth_user_id AND x.etat=phase AND NOT EXISTS(SELECT 1 FROM public.retours_documents_mission n WHERE n.remplace_id=x.id)));
 WHEN 'partner_invoice_admin','partner_invoice_correction','partner_invoice_approved' THEN
  phase:=CASE e.template_id WHEN 'partner_invoice_admin' THEN 'en_attente' WHEN 'partner_invoice_correction' THEN 'a_corriger' ELSE 'validee' END;
  ok:=e.source_table='factures_convoyeur' AND EXISTS(SELECT 1 FROM public.factures_convoyeur f WHERE f.id=e.source_id AND f.convoyeur_id=p.id AND f.statut=phase AND jsonb_typeof(f.mission_ids)='array' AND jsonb_array_length(f.mission_ids)>0 AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements_text(f.mission_ids) x(id) WHERE NOT EXISTS(SELECT 1 FROM public.missions mm WHERE mm.id::text=x.id AND mm.convoyeur_id=p.id AND mm.statut='terminee' AND mm.validee_paiement AND mm.prestation_validee_le IS NOT NULL AND private.hc_mode_paiement_devis(mm.devis_source_id)='recette')));
 WHEN 'mission_changed' THEN
  local_slot:=private.hc_retard_horaire(m,'debut');
  ok:=e.source_table='missions' AND m.id=e.source_id AND m.statut='acceptee' AND private.hc_mail_source_active_v71(m.id,c.id,p.id)
    AND local_slot>(clock_timestamp() AT TIME ZONE 'Europe/Paris')
    AND EXISTS(SELECT 1 FROM private.hc_mail_qa_mission_change_v73 x WHERE x.event_id=e.id AND x.mission_id=m.id AND NOT x.invalidated AND x.appointment=local_slot);
 WHEN 'mission_delay_admin' THEN
  retard_phase:=CASE WHEN m.statut='restitution_requise' THEN 'reprise' ELSE 'debut' END;
  local_slot:=private.hc_retard_horaire(m,retard_phase);
  ok:=e.source_table='notifications_espaces' AND m.statut IN ('acceptee','restitution_requise') AND m.convoyeur_id IS NOT NULL AND private.hc_lifecycle_active(m.id,m.client_id)
    AND local_slot<(clock_timestamp() AT TIME ZONE 'Europe/Paris') AND NOT coalesce(m.validee_paiement,false)
    AND EXISTS(SELECT 1 FROM public.notifications_espaces n JOIN public.admins a ON a.auth_user_id=n.destinataire AND a.actif WHERE n.id=e.source_id AND n.mission_id=m.id AND n.espace='admin' AND n.evenement='mission_en_retard' AND n.cle='mission-retard:'||m.id::text||':'||retard_phase||':'||local_slot::text)
    AND NOT EXISTS(SELECT 1 FROM public.etats_des_lieux ed WHERE ed.mission_id=m.id AND ed.phase=CASE WHEN retard_phase='reprise' THEN 'restitution_depart' ELSE 'depart' END AND nullif(btrim(ed.signature_url),'') IS NOT NULL);
 WHEN 'billing_partner' THEN
  ok:=e.source_table='controles_fin_mission' AND m.statut='terminee' AND m.validee_paiement IS TRUE AND m.prestation_validee_le IS NOT NULL AND m.remuneration_prevue>0
    AND private.hc_mode_paiement_devis(d.id)='recette' AND private.hc_mail_source_paid_v71(d.id,c.id)
    AND (m.type_mission<>'convoyage' OR nullif(btrim(m.lettre_voiture_signee_url),'') IS NOT NULL)
    AND EXISTS(SELECT 1 FROM public.controles_fin_mission f JOIN public.admins a ON a.auth_user_id=f.auteur AND a.actif WHERE f.id=e.source_id AND f.mission_id=m.id AND f.decision='validee')
    AND NOT EXISTS(SELECT 1 FROM public.factures_convoyeur f WHERE f.mission_ids @> jsonb_build_array(m.id::text))
    AND NOT EXISTS(SELECT 1 FROM public.factures_convoyeur f WHERE f.convoyeur_id=p.id AND clock_timestamp()<private.jours_ouvres_apres(f.date_generation,5))
    AND EXISTS(SELECT 1 FROM private.hc_auto_fin_publications pub WHERE pub.mission_id=m.id AND pub.controle_id=e.source_id AND pub.client_id=c.id);
 WHEN 'referral_reward' THEN
  ok:=e.source_table='parrainage_liens_verifies' AND private.hc_mode_paiement_devis(d.id)='recette' AND private.hc_mail_source_paid_v71(d.id,d.client_id)
    AND EXISTS(SELECT 1 FROM public.parrainage_liens_verifies l JOIN public.clients cc ON cc.id=d.client_id AND cc.auth_user_id=l.filleul_compte
      JOIN public.parrainage_avantages av ON av.lien_id=l.id AND av.beneficiaire=l.parrain_compte AND av.nature='parrain' AND av.etat='disponible' AND av.disponible_le IS NOT NULL
      WHERE l.id=e.source_id AND l.parrain_compte=e.compte_id AND l.etat='acquis' AND l.acquis_le IS NOT NULL AND l.annule_le IS NULL AND l.devis_qualifiant_id=d.id
      AND EXISTS(SELECT 1 FROM public.fidelite_mouvements fm WHERE fm.auth_user_id=e.compte_id AND fm.motif='parrainage_bonus' AND fm.reference_type='devis' AND fm.reference_id=d.id AND fm.cle_dedoublonnage='parrainage:'||l.id::text||':bonus' AND fm.points=200)
      AND NOT EXISTS(SELECT 1 FROM public.fidelite_mouvements fm WHERE fm.auth_user_id=e.compte_id AND fm.reference_type='devis' AND fm.reference_id=d.id AND fm.points<0))
    AND EXISTS(SELECT 1 FROM public.missions mm WHERE mm.devis_source_id=d.id AND mm.client_id=d.client_id AND mm.statut='terminee' AND mm.validee_paiement AND mm.prestation_validee_le IS NOT NULL)
    AND NOT EXISTS(SELECT 1 FROM public.missions mm WHERE mm.client_id=d.client_id AND (mm.devis_source_id IS NULL OR (mm.devis_source_id=d.id AND (mm.statut<>'terminee' OR mm.validee_paiement IS NOT TRUE OR mm.prestation_validee_le IS NULL))))
    AND NOT EXISTS(SELECT 1 FROM public.preparations_missions pp WHERE pp.devis_id=d.id AND pp.client_id=d.client_id AND NOT EXISTS(SELECT 1 FROM public.missions mm WHERE mm.id=pp.mission_id AND mm.preparation_id=pp.id AND mm.devis_source_id=d.id AND mm.client_id=d.client_id AND mm.statut='terminee'));
 WHEN 'loyalty_threshold' THEN
  ok:=e.source_table='fidelite_recompenses' AND EXISTS(SELECT 1 FROM public.fidelite_recompenses rr WHERE rr.id=e.source_id AND rr.auth_user_id=e.compte_id AND rr.statut='a_preparer' AND rr.debloquee_le IS NOT NULL AND rr.seuil>0
   AND (SELECT coalesce(sum(fm.points),0) FROM public.fidelite_mouvements fm WHERE fm.auth_user_id=e.compte_id)>=rr.seuil
   AND EXISTS(SELECT 1 FROM public.fidelite_mouvements fm JOIN public.devis dd ON dd.id=fm.reference_id WHERE fm.auth_user_id=e.compte_id AND fm.motif IN ('prestation_payee','parrainage_bonus') AND fm.reference_type='devis' AND fm.points>0 AND fm.created_at>=rr.debloquee_le-interval '5 seconds' AND fm.created_at<=e.observed_at AND private.hc_mode_paiement_devis(dd.id)='recette' AND private.hc_mail_source_paid_v71(dd.id,dd.client_id)));
 ELSE ok:=false;END CASE;
 IF ok IS NOT TRUE THEN RETURN NULL;END IF;
 -- Refuse superseded same-source current-role events, even when current status has cycled.
 IF EXISTS(SELECT 1 FROM private.hc_mail_source_events_v71 n WHERE n.source_table=e.source_table AND n.source_id=e.source_id AND n.template_id=e.template_id AND n.recipient_role=e.recipient_role AND n.observed_at>e.observed_at) THEN RETURN NULL;END IF;
 ident:=md5(concat_ws('/',e.event_key,e.client_id,c.auth_user_id,e.partenaire_id,p.auth_user_id,e.compte_id,e.devis_id,e.mission_id,e.source_version));
 RETURN ident;
END;$f$;
CREATE FUNCTION private.hc_mail_qa_enqueue_v72(rid uuid,eid uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE fp text; q uuid;
BEGIN
 fp:=private.hc_mail_qa_proof_v72(rid,eid);IF fp IS NULL THEN RETURN NULL;END IF;
 INSERT INTO private.hc_mail_qa_queue_v72(run_id,event_id,identity_fingerprint) VALUES(rid,eid,fp) ON CONFLICT(event_id) DO NOTHING;
 SELECT id INTO q FROM private.hc_mail_qa_queue_v72 WHERE event_id=eid AND run_id=rid;RETURN q;
END;$f$;
-- No provider webhook, no delivery assertion; mock receipt only. Explicit run and job IDs.
CREATE FUNCTION private.hc_mail_qa_step_v72(rid uuid,qid uuid,outcome text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE q private.hc_mail_qa_queue_v72%ROWTYPE; s text; fp text;
BEGIN
 SELECT * INTO q FROM private.hc_mail_qa_queue_v72 WHERE id=qid AND run_id=rid FOR UPDATE;
 IF NOT FOUND THEN RETURN NULL;END IF;
 IF q.status NOT IN ('queued','retry') THEN RETURN q.status;END IF;
 IF outcome NOT IN ('ok','temporary','permanent','ambiguous') OR clock_timestamp()<q.next_attempt THEN RETURN q.status;END IF;
 fp:=private.hc_mail_qa_proof_v72(rid,q.event_id);
 IF fp IS DISTINCT FROM q.identity_fingerprint THEN UPDATE private.hc_mail_qa_queue_v72 SET status='obsolete' WHERE id=q.id;RETURN 'obsolete';END IF;
 s:=CASE WHEN outcome='ok' THEN 'mock_delivered' WHEN outcome='ambiguous' THEN 'ambiguous' WHEN outcome='temporary' AND q.attempts<2 THEN 'retry' ELSE 'mock_failed' END;
 UPDATE private.hc_mail_qa_queue_v72 SET status=s,attempts=attempts+1,next_attempt=clock_timestamp()+interval '5 seconds',mock_receipt=CASE WHEN s='mock_delivered' THEN 'mock:'||id::text END WHERE id=q.id;
 RETURN s;
END;$f$;
REVOKE ALL ON FUNCTION private.hc_mail_qa_proof_v72(uuid,uuid),private.hc_mail_qa_enqueue_v72(uuid,uuid),private.hc_mail_qa_step_v72(uuid,uuid,text) FROM PUBLIC,anon,authenticated;

-- V77 additive, requires V71 source observations, V73 proof bridge and V76 signed webhook.
-- No activation, no generic outbox, no historic import. Recipe-only explicit cohort.

CREATE TABLE private.hc_mail_qa_cohort_v77 (
 run_id uuid NOT NULL REFERENCES private.hc_mail_qa_run_v72(id),source_table text NOT NULL,source_id uuid NOT NULL,
 template_id text NOT NULL REFERENCES private.hc_mail_source_manifest_v71(template_id),recipient_role text NOT NULL,
 declared_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(run_id,source_table,source_id,template_id,recipient_role),
 CHECK(template_id IN ('callback_admin','application_admin','quote_accepted','quote_expired','payment_failed','info_received_admin','info_correction_client','mission_assigned_admin','onsite_start','onsite_finish','mission_control_admin','mission_cancelled_client','mission_cancelled_partner','mission_reminder_24_neutral','mission_reminder_3h','mission_reminder_30m','cleaning_partner_reminder','staffing_partner_reminder','client_appointment_reminder','document_request','document_received','document_correction','document_validated','partner_invoice_admin','partner_invoice_correction','partner_invoice_approved','mission_changed','mission_delay_admin','billing_partner','referral_reward','loyalty_threshold'))
);
CREATE TABLE private.hc_mail_qa_queue_v77 (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),run_id uuid NOT NULL REFERENCES private.hc_mail_qa_run_v72(id),
 event_id uuid NOT NULL UNIQUE REFERENCES private.hc_mail_source_events_v71(id),identity_fingerprint text NOT NULL,
 state text NOT NULL DEFAULT 'queued' CHECK(state IN ('queued','claimed','accepted','delivered','failed','ambiguous','obsolete','expired')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),claimed_at timestamptz,claim_token uuid UNIQUE,dispatch_confirmed_at timestamptz,
 provider_id text UNIQUE CHECK(provider_id IS NULL OR provider_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
 accepted_at timestamptz,delivery_at timestamptz,
 CHECK((claimed_at IS NULL)=(claim_token IS NULL)),CHECK((provider_id IS NULL)=(accepted_at IS NULL))
);
CREATE TABLE private.hc_mail_qa_provider_events_v77 (
 event_id text PRIMARY KEY CHECK(length(event_id) BETWEEN 1 AND 200),
 queue_id uuid NOT NULL REFERENCES private.hc_mail_qa_queue_v77(id),provider_id text NOT NULL,
 event_type text NOT NULL CHECK(event_type IN ('delivered','bounced','complained','failed','suppressed')),
 occurred_at timestamptz NOT NULL,received_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE private.hc_mail_qa_cohort_v77 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_mail_qa_queue_v77 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_mail_qa_provider_events_v77 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_mail_qa_cohort_v77,private.hc_mail_qa_queue_v77,private.hc_mail_qa_provider_events_v77 FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.hc_mail_qa_proof_v77(p_run uuid,p_event uuid) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT private.hc_mail_qa_proof_v72(p_run,p_event)
 FROM private.hc_mail_source_events_v71 e JOIN private.hc_mail_qa_cohort_v77 s ON s.run_id=p_run AND s.source_table=e.source_table AND s.source_id=e.source_id AND s.template_id=e.template_id AND s.recipient_role=e.recipient_role
 JOIN private.hc_mail_source_manifest_v71 mf ON mf.template_id=e.template_id AND e.recipient_role=ANY(mf.roles)
 JOIN private.hc_mail_qa_run_v72 r ON r.id=s.run_id
 WHERE e.id=p_event AND mf.classe IN ('observe','planifie') AND e.mode='recette' AND e.state='a_verifier' AND NOT e.autorisation_envoi
 AND s.declared_at>=r.started_at AND s.declared_at<e.observed_at AND e.observed_at>=clock_timestamp()-interval '10 minutes'
$f$;
CREATE FUNCTION public.hc_mail_qa_enqueue_v77(p_run uuid,p_event uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE fp text; q uuid;
BEGIN
 IF auth.uid() IS NOT NULL THEN RETURN NULL;END IF;
 fp:=private.hc_mail_qa_proof_v77(p_run,p_event);IF fp IS NULL THEN RETURN NULL;END IF;
 INSERT INTO private.hc_mail_qa_queue_v77(run_id,event_id,identity_fingerprint) VALUES(p_run,p_event,fp) ON CONFLICT(event_id) DO NOTHING;
 SELECT id INTO q FROM private.hc_mail_qa_queue_v77 WHERE run_id=p_run AND event_id=p_event AND state='queued';RETURN q;
END;$f$;
CREATE FUNCTION public.hc_mail_qa_claim_v77(p_run uuid,p_queue uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE q private.hc_mail_qa_queue_v77%ROWTYPE; e private.hc_mail_source_events_v71%ROWTYPE; token uuid; metier text;
BEGIN
 IF auth.uid() IS NOT NULL THEN RETURN NULL;END IF;
 SELECT * INTO q FROM private.hc_mail_qa_queue_v77 WHERE id=p_queue AND run_id=p_run FOR UPDATE;
 IF NOT FOUND OR q.state<>'queued' THEN RETURN NULL;END IF;
 IF NOT EXISTS(SELECT 1 FROM private.hc_mail_qa_run_v72 WHERE id=p_run AND NOT closed AND clock_timestamp()<ends_at) THEN UPDATE private.hc_mail_qa_queue_v77 SET state='expired' WHERE id=q.id;RETURN NULL;END IF;
 IF private.hc_mail_qa_proof_v77(p_run,q.event_id) IS DISTINCT FROM q.identity_fingerprint THEN UPDATE private.hc_mail_qa_queue_v77 SET state='obsolete' WHERE id=q.id;RETURN NULL;END IF;
 SELECT * INTO e FROM private.hc_mail_source_events_v71 WHERE id=q.event_id;
 SELECT coalesce((SELECT m.type_mission FROM public.missions m WHERE m.id=e.mission_id),(SELECT c.type_service FROM public.clients c WHERE c.id=e.client_id)) INTO metier;
 -- Only category enum, opaque event ID and template. No addresses, real business data or body.
 IF metier IS NULL OR metier NOT IN ('convoyage','nettoyage','professionnel','stockage','convoyage_stockage') THEN metier:='recette';END IF;
 token:=gen_random_uuid();UPDATE private.hc_mail_qa_queue_v77 SET state='claimed',claim_token=token,claimed_at=clock_timestamp() WHERE id=q.id;
 RETURN jsonb_build_object('queue_id',q.id,'run_id',q.run_id,'event_id',q.event_id,'claim_token',token,'template_id',e.template_id,'metier',metier,'role',e.recipient_role);
END;$f$;
-- Check immediately before sending, never restore queued even if scope is revoked.
CREATE FUNCTION public.hc_mail_qa_confirm_claim_v77(p_run uuid,p_queue uuid,p_claim uuid) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE q private.hc_mail_qa_queue_v77%ROWTYPE;
BEGIN
 IF auth.uid() IS NOT NULL THEN RETURN false;END IF;
 SELECT * INTO q FROM private.hc_mail_qa_queue_v77 WHERE id=p_queue AND run_id=p_run AND claim_token=p_claim AND state='claimed' FOR UPDATE;
 IF NOT FOUND OR q.dispatch_confirmed_at IS NOT NULL THEN RETURN false;END IF;
 IF q.claimed_at<clock_timestamp()-interval '2 minutes' OR private.hc_mail_qa_proof_v77(p_run,q.event_id) IS DISTINCT FROM q.identity_fingerprint THEN UPDATE private.hc_mail_qa_queue_v77 SET state='obsolete' WHERE id=q.id;RETURN false;END IF;
 UPDATE private.hc_mail_qa_queue_v77 SET dispatch_confirmed_at=clock_timestamp() WHERE id=q.id;RETURN true;
END;$f$;
CREATE FUNCTION public.hc_mail_qa_finish_v77(p_run uuid,p_queue uuid,p_claim uuid,p_state text,p_provider text DEFAULT NULL) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF auth.uid() IS NOT NULL OR p_state IS NULL OR p_state NOT IN ('accepted','failed','ambiguous') OR (p_state='accepted' AND (p_provider IS NULL OR p_provider !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')) OR (p_state<>'accepted' AND p_provider IS NOT NULL) THEN RETURN false;END IF;
 IF p_provider IS NOT NULL AND (EXISTS(SELECT 1 FROM private.hc_email_outbox WHERE provider_id=p_provider) OR EXISTS(SELECT 1 FROM private.hc_callback_qa_run_v75 WHERE provider_id=p_provider) OR EXISTS(SELECT 1 FROM private.hc_mail_qa_queue_v77 WHERE provider_id=p_provider AND id<>p_queue)) THEN
  UPDATE private.hc_mail_qa_queue_v77 SET state='ambiguous' WHERE id=p_queue AND run_id=p_run AND claim_token=p_claim AND state='claimed';RETURN false;
 END IF;
 UPDATE private.hc_mail_qa_queue_v77 SET state=p_state,provider_id=p_provider,accepted_at=CASE WHEN p_state='accepted' THEN clock_timestamp() END WHERE id=p_queue AND run_id=p_run AND claim_token=p_claim AND state='claimed' AND (p_state<>'accepted' OR dispatch_confirmed_at IS NOT NULL);RETURN FOUND;
END;$f$;
CREATE FUNCTION private.hc_mail_qa_record_webhook_v77(p_event text,p_provider text,p_type text,p_time timestamptz) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE q private.hc_mail_qa_queue_v77%ROWTYPE; dup private.hc_mail_qa_provider_events_v77%ROWTYPE; last_at timestamptz;
BEGIN
 IF auth.uid() IS NOT NULL OR p_event IS NULL OR length(p_event) NOT BETWEEN 1 AND 200 OR p_provider IS NULL OR p_type IS NULL OR p_type NOT IN ('delivered','bounced','complained','failed','suppressed') OR p_time IS NULL OR p_time>clock_timestamp()+interval '5 minutes' THEN RETURN false;END IF;
 SELECT * INTO q FROM private.hc_mail_qa_queue_v77 WHERE provider_id=p_provider AND accepted_at IS NOT NULL AND state IN ('accepted','delivered','failed') FOR UPDATE;
 IF NOT FOUND OR q.dispatch_confirmed_at IS NULL OR p_time<q.dispatch_confirmed_at-interval '2 minutes' THEN RETURN false;END IF;
 IF EXISTS(SELECT 1 FROM private.hc_email_provider_events WHERE event_id=p_event) OR EXISTS(SELECT 1 FROM private.hc_callback_qa_provider_events_v76 WHERE event_id=p_event) THEN RETURN false;END IF;
 SELECT * INTO dup FROM private.hc_mail_qa_provider_events_v77 WHERE event_id=p_event;
 IF FOUND THEN RETURN dup.queue_id=q.id AND dup.provider_id=p_provider AND dup.event_type=p_type AND dup.occurred_at=p_time;END IF;
 SELECT max(occurred_at) INTO last_at FROM private.hc_mail_qa_provider_events_v77 WHERE queue_id=q.id;
 INSERT INTO private.hc_mail_qa_provider_events_v77(event_id,queue_id,provider_id,event_type,occurred_at) VALUES(p_event,q.id,p_provider,p_type,p_time) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN
  SELECT * INTO dup FROM private.hc_mail_qa_provider_events_v77 WHERE event_id=p_event;
  RETURN dup.queue_id=q.id AND dup.provider_id=p_provider AND dup.event_type=p_type AND dup.occurred_at=p_time;
 END IF;
 IF q.state<>'delivered' AND (last_at IS NULL OR p_time>=last_at) THEN UPDATE private.hc_mail_qa_queue_v77 SET state=CASE WHEN p_type='delivered' THEN 'delivered' ELSE 'failed' END,delivery_at=p_time WHERE id=q.id;END IF;
 RETURN true;
END;$f$;
REVOKE ALL ON FUNCTION private.hc_mail_qa_proof_v77(uuid,uuid),private.hc_mail_qa_record_webhook_v77(text,text,text,timestamptz) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.hc_mail_qa_enqueue_v77(uuid,uuid),public.hc_mail_qa_claim_v77(uuid,uuid),public.hc_mail_qa_confirm_claim_v77(uuid,uuid,uuid),public.hc_mail_qa_finish_v77(uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_mail_qa_enqueue_v77(uuid,uuid),public.hc_mail_qa_claim_v77(uuid,uuid),public.hc_mail_qa_confirm_claim_v77(uuid,uuid,uuid),public.hc_mail_qa_finish_v77(uuid,uuid,uuid,text,text) TO service_role;
CREATE OR REPLACE FUNCTION public.hc_record_email_recette_webhook_event(p_event_id text, p_provider_id text, p_type text, p_time timestamp with time zone, p_recipient text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if p_recipient is distinct from 'helixcarpro+qa-mail-v44-2031@gmail.com'
    or p_event_id is null or length(p_event_id) not between 1 and 200
    or p_provider_id is null or length(p_provider_id) not between 1 and 100
    or p_time is null or p_type is null
    or p_type not in ('sent','delayed','delivered','bounced','complained','failed','suppressed') then
   return false;
 end if;
 -- V76: existing outbox remains primary. A separate exact singleton V75 is only
 -- considered when the legacy provider ID has no accepted outbox match.
 if not exists(select 1 from private.hc_email_outbox 
    where provider_id=p_provider_id and recipient=p_recipient and state='accepted') then
   -- If the provider callback wins the race against saving its ID, retry rather than storing an unlinked event.
   if exists(select 1 from private.hc_callback_qa_run_v75 r where r.provider_id=p_provider_id and r.accepted_at is not null and r.state in ('accepted','delivered','failed')) then
     return private.hc_callback_qa_record_webhook_v76(p_event_id,p_provider_id,p_type,p_time);
   end if;
   if exists(select 1 from private.hc_mail_qa_queue_v77 q where q.provider_id=p_provider_id and q.accepted_at is not null and q.state in ('accepted','delivered','failed')) then
     return private.hc_mail_qa_record_webhook_v77(p_event_id,p_provider_id,p_type,p_time);
   end if;
   if p_type in ('delivered','bounced','complained','failed','suppressed') and exists(
     select 1 from private.hc_mail_qa_queue_v77 q where q.state='claimed' and q.provider_id is null and q.dispatch_confirmed_at>=clock_timestamp()-interval '2 minutes' and p_time>=q.dispatch_confirmed_at-interval '2 minutes' and p_time<=clock_timestamp()+interval '5 minutes') then
     raise exception 'HC_QA_PROVIDER_PENDING';
   end if;
   if p_type in ('delivered','bounced','complained','failed','suppressed')
      and exists(select 1 from private.hc_callback_qa_run_v75 r where r.state='claimed' and r.provider_id is null and r.claimed_at>=clock_timestamp()-interval '15 minutes' and p_time>=r.claimed_at-interval '2 minutes' and p_time<=clock_timestamp()+interval '5 minutes') then
     raise exception 'HC_QA_PROVIDER_PENDING';
   end if;
   if exists(select 1 from private.hc_email_outbox where recipient=p_recipient and state='sending') then
     raise exception 'HC_QA_PROVIDER_PENDING';
   end if;
   return false;
 end if;
 perform public.hc_record_email_event(p_event_id,p_provider_id,p_type,p_time);
 update private.hc_email_outbox set last_delivery_check=now(),delivery_check_error=null
 where provider_id=p_provider_id and recipient=p_recipient;
 return true;
end $function$;
REVOKE ALL ON FUNCTION public.hc_record_email_recette_webhook_event(text,text,text,timestamptz,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_record_email_recette_webhook_event(text,text,text,timestamptz,text) TO service_role;

COMMIT;