-- V71 CANDIDAT / OBSERVATION UNIQUEMENT. Ne pas appliquer au serveur sans validation.
-- Aucun email, outbox, réseau, adresse, message, payload, lien ou détail personnel.
-- Aucun backfill. Recette avec périmètre explicitement configuré uniquement au départ.
BEGIN;
CREATE TABLE private.hc_mail_source_config_v71 (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 mode text NOT NULL DEFAULT 'recette' CHECK(mode IN ('off','recette','observation_ordinaire'))
);
INSERT INTO private.hc_mail_source_config_v71 DEFAULT VALUES;
CREATE TABLE private.hc_mail_source_scope_v71 (
 kind text NOT NULL CHECK(kind IN ('client','partenaire','devis','mission','recontact','compte')),
 entity_id uuid NOT NULL,
 PRIMARY KEY(kind,entity_id)
);
CREATE TABLE private.hc_mail_source_manifest_v71 (
 template_id text PRIMARY KEY,classe text NOT NULL CHECK(classe IN ('specialise','observe_ancien','observe','bloque','planifie')),
 roles text[] NOT NULL
);
CREATE TABLE private.hc_mail_source_events_v71 (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 event_key text NOT NULL UNIQUE,
 template_id text NOT NULL REFERENCES private.hc_mail_source_manifest_v71(template_id),
 source_table text NOT NULL CHECK(source_table IN ('clients','recontacts','devis','paiement_evenements','convoyeurs','missions','etats_des_lieux','controles_fin_mission','demande_informations_manquantes','opportunite_notifications','demandes_documents_mission','retours_documents_mission','pieces_mission','factures_convoyeur','hc_partages_parrainage_personnel','parrainage_liens_verifies','fidelite_recompenses','notifications_espaces')),
 source_id uuid NOT NULL,
 client_id uuid, partenaire_id uuid, devis_id uuid, mission_id uuid, compte_id uuid,
 recipient_role text NOT NULL CHECK(recipient_role IN ('client','admin','partenaire','prospect','parrain')),
 source_version integer,
 observed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 mode text NOT NULL CHECK(mode IN ('recette','observation_ordinaire')),
 state text NOT NULL CHECK(state IN ('a_verifier','reconcilier_ancien','obsolete')),
 -- Observations jamais autorisées à déclencher transport ou relance.
 autorisation_envoi boolean NOT NULL DEFAULT false CHECK(autorisation_envoi IS FALSE),
 CHECK(recipient_role<>'client' OR client_id IS NOT NULL OR compte_id IS NOT NULL),
 CHECK(recipient_role<>'partenaire' OR partenaire_id IS NOT NULL),
 CHECK(recipient_role<>'parrain' OR compte_id IS NOT NULL),
 CHECK(recipient_role<>'prospect' OR source_table='recontacts')
);
CREATE TABLE private.hc_mail_source_observer_errors_v71 (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),source_table text NOT NULL,source_id uuid,sqlstate text NOT NULL,observed_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE private.hc_mail_source_observer_errors_v71 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_mail_source_observer_errors_v71 FROM PUBLIC,anon,authenticated;
CREATE INDEX hc_mail_source_events_v71_source ON private.hc_mail_source_events_v71(source_table,source_id);
CREATE INDEX hc_mail_source_events_v71_mission ON private.hc_mail_source_events_v71(mission_id) WHERE mission_id IS NOT NULL;
ALTER TABLE private.hc_mail_source_config_v71 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_mail_source_scope_v71 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_mail_source_manifest_v71 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_mail_source_events_v71 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_mail_source_config_v71,private.hc_mail_source_scope_v71,private.hc_mail_source_manifest_v71,private.hc_mail_source_events_v71 FROM PUBLIC,anon,authenticated;
INSERT INTO private.hc_mail_source_manifest_v71(template_id,classe,roles) VALUES
('auth_activation','specialise',ARRAY['client']::text[]),
('auth_reset','specialise',ARRAY['client','partenaire']::text[]),
('auth_change_email','specialise',ARRAY['client','partenaire']::text[]),
('account_welcome','observe_ancien',ARRAY['client']::text[]),
('request_client','observe_ancien',ARRAY['client']::text[]),
('request_admin','observe_ancien',ARRAY['admin']::text[]),
('callback_client','observe_ancien',ARRAY['prospect','client']::text[]),
('callback_admin','observe',ARRAY['admin']::text[]),
('info_client','bloque',ARRAY['client']::text[]),
('info_received_admin','observe',ARRAY['admin']::text[]),
('info_correction_client','observe',ARRAY['client']::text[]),
('quote','observe_ancien',ARRAY['client']::text[]),
('quote_revised','observe_ancien',ARRAY['client']::text[]),
('client_contract_available','bloque',ARRAY['client']::text[]),
('client_contract_copy','bloque',ARRAY['client']::text[]),
('partner_contract_invite','bloque',ARRAY['partenaire']::text[]),
('partner_contract_copy','bloque',ARRAY['partenaire']::text[]),
('quote_accepted','observe',ARRAY['admin']::text[]),
('quote_expired','observe',ARRAY['client']::text[]),
('payment_client','observe_ancien',ARRAY['client']::text[]),
('payment_admin','observe_ancien',ARRAY['admin']::text[]),
('payment_failed','observe',ARRAY['client']::text[]),
('invoice_client','bloque',ARRAY['client']::text[]),
('refund_client','bloque',ARRAY['client']::text[]),
('application_partner','observe_ancien',ARRAY['partenaire']::text[]),
('application_admin','observe',ARRAY['admin']::text[]),
('application_missing','bloque',ARRAY['partenaire']::text[]),
('partner_approved','specialise',ARRAY['partenaire']::text[]),
('partner_waitlisted','observe',ARRAY['partenaire']::text[]),
('opportunity','observe_ancien',ARRAY['partenaire']::text[]),
('mission_assigned_partner','observe_ancien',ARRAY['partenaire']::text[]),
('mission_assigned_client','observe_ancien',ARRAY['client']::text[]),
('mission_assigned_admin','observe',ARRAY['admin']::text[]),
('mission_reminder_48','bloque',ARRAY['partenaire']::text[]),
('mission_reminder','bloque',ARRAY['partenaire']::text[]),
('mission_reminder_24_neutral','planifie',ARRAY['partenaire']::text[]),
('mission_reminder_3h','planifie',ARRAY['partenaire']::text[]),
('mission_reminder_30m','planifie',ARRAY['partenaire']::text[]),
('mission_reminder_immediate','bloque',ARRAY['partenaire']::text[]),
('cleaning_partner_reminder','planifie',ARRAY['partenaire']::text[]),
('staffing_partner_reminder','planifie',ARRAY['partenaire']::text[]),
('storage_client_reminder','bloque',ARRAY['client']::text[]),
('convoyage_mileage_reminder','bloque',ARRAY['partenaire']::text[]),
('client_appointment_reminder','planifie',ARRAY['client']::text[]),
('storage_access','specialise',ARRAY['client']::text[]),
('vehicle_depart','observe_ancien',ARRAY['client']::text[]),
('vehicle_arrival','observe_ancien',ARRAY['client']::text[]),
('return_depart','observe_ancien',ARRAY['client']::text[]),
('return_arrival','observe_ancien',ARRAY['client']::text[]),
('onsite_start','observe',ARRAY['client']::text[]),
('onsite_finish','observe',ARRAY['client']::text[]),
('mission_closed_client','observe_ancien',ARRAY['client']::text[]),
('mission_closed_partner','observe_ancien',ARRAY['partenaire']::text[]),
('mission_control_admin','observe',ARRAY['admin']::text[]),
('mission_changed','observe',ARRAY['client','partenaire']::text[]),
('mission_cancelled_client','observe',ARRAY['client']::text[]),
('mission_cancelled_partner','observe',ARRAY['partenaire']::text[]),
('convoyage_cancelled_compensation','bloque',ARRAY['partenaire']::text[]),
('convoyage_withdrawal_proof','bloque',ARRAY['partenaire']::text[]),
('convoyage_withdrawal_admin','bloque',ARRAY['admin']::text[]),
('convoyage_proof_accepted','bloque',ARRAY['partenaire']::text[]),
('convoyage_proof_rejected','bloque',ARRAY['partenaire']::text[]),
('convoyage_offset_recorded','bloque',ARRAY['partenaire']::text[]),
('penalty_mission_decided','bloque',ARRAY['partenaire']::text[]),
('penalty_plan_proposed','bloque',ARRAY['partenaire']::text[]),
('penalty_plan_confirmed','bloque',ARRAY['partenaire']::text[]),
('penalty_mandate_required','bloque',ARRAY['partenaire']::text[]),
('penalty_debit_notice','bloque',ARRAY['partenaire']::text[]),
('penalty_receipt','bloque',ARRAY['partenaire']::text[]),
('penalty_debit_failed','bloque',ARRAY['partenaire']::text[]),
('penalty_payment_reversed','bloque',ARRAY['partenaire']::text[]),
('penalty_settled','bloque',ARRAY['partenaire']::text[]),
('mission_delay_admin','observe',ARRAY['admin']::text[]),
('document_request','observe',ARRAY['client','partenaire']::text[]),
('document_received','observe',ARRAY['admin']::text[]),
('document_correction','observe',ARRAY['client','partenaire']::text[]),
('document_validated','observe',ARRAY['client','partenaire']::text[]),
('billing_partner','observe',ARRAY['partenaire']::text[]),
('partner_invoice_admin','observe',ARRAY['admin']::text[]),
('partner_invoice_correction','observe',ARRAY['partenaire']::text[]),
('partner_invoice_approved','observe',ARRAY['partenaire']::text[]),
('partner_payment_confirmed','bloque',ARRAY['partenaire']::text[]),
('referral_invite','bloque',ARRAY['filleul']::text[]),
('referral_sponsor','observe_ancien',ARRAY['parrain']::text[]),
('referral_reward','observe',ARRAY['parrain']::text[]),
('loyalty_threshold','observe',ARRAY['client']::text[]),
('review_request','bloque',ARRAY['client']::text[]),
('mail_admin_alert','bloque',ARRAY['admin']::text[])
ON CONFLICT(template_id) DO NOTHING;
CREATE FUNCTION private.hc_mail_source_mode_v71(p_source text,p_id uuid,p_client uuid,p_partner uuid,p_devis uuid,p_mission uuid,p_compte uuid)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE cfg text;scoped boolean;test_source boolean;subject_client uuid;subject_partner uuid;
BEGIN
 SELECT mode INTO cfg FROM private.hc_mail_source_config_v71 WHERE singleton;
 IF cfg IS NULL OR cfg='off' THEN RETURN NULL;END IF;
 SELECT EXISTS(SELECT 1 FROM private.hc_mail_source_scope_v71 s WHERE (s.kind,s.entity_id) IN (
 ('client',p_client),('partenaire',p_partner),('devis',p_devis),('mission',p_mission),('compte',p_compte),
 ('recontact',CASE WHEN p_source='recontacts' THEN p_id END))) INTO scoped;
 -- Une simulation ne doit jamais être requalifiée en dossier ordinaire.
 SELECT scoped OR coalesce(private.devis_est_recette(p_devis),false)
 OR coalesce(private.hc_notification_recette(p_mission,p_devis),false)
 OR (p_source='factures_convoyeur' AND EXISTS(SELECT 1 FROM public.factures_convoyeur f JOIN public.missions m ON f.mission_ids @> jsonb_build_array(m.id::text) WHERE f.id=p_id AND private.hc_notification_recette(m.id,m.devis_source_id)))
 INTO test_source;
 IF cfg='recette' THEN IF NOT scoped THEN RETURN NULL;END IF;RETURN 'recette';END IF;
 IF cfg='observation_ordinaire' THEN
  IF test_source THEN IF scoped THEN RETURN 'recette'; END IF;RETURN NULL;END IF;
  RETURN 'observation_ordinaire';
 END IF;
 RETURN NULL;
END;$f$;

CREATE FUNCTION private.hc_mail_source_append_v71(p_template text,p_source text,p_id uuid,p_occurrence text,p_role text,
 p_client uuid DEFAULT NULL,p_partner uuid DEFAULT NULL,p_devis uuid DEFAULT NULL,p_mission uuid DEFAULT NULL,p_compte uuid DEFAULT NULL,p_version integer DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE origin text;cl text;rs text[];k text;
BEGIN
 IF p_id IS NULL OR p_occurrence IS NULL OR p_occurrence !~ '^[A-Za-z0-9_:/.-]{1,200}$' THEN RETURN;END IF;
 SELECT classe,roles INTO cl,rs FROM private.hc_mail_source_manifest_v71 WHERE template_id=p_template;
 IF NOT FOUND OR cl NOT IN ('observe','observe_ancien','planifie') OR NOT(p_role=ANY(rs)) THEN RETURN;END IF;
 IF (p_role='client' AND p_client IS NULL AND p_compte IS NULL) OR (p_role='partenaire' AND p_partner IS NULL) OR (p_role='parrain' AND p_compte IS NULL) THEN RETURN;END IF;
 origin:=private.hc_mail_source_mode_v71(p_source,p_id,p_client,p_partner,p_devis,p_mission,p_compte);
 IF origin IS NULL THEN RETURN;END IF;
 -- Même source/transitions/acteur, jamais dupliquer. Les circuits déjà existants
 -- restent à rapprocher même s'ils n'ont pas répondu : aucun renvoi automatique.
 k:=p_template||'/'||
 CASE WHEN p_template IN ('vehicle_depart','vehicle_arrival','return_depart','return_arrival','mission_delay_admin') THEN 'missions/'||p_mission::text
      WHEN p_template='account_welcome' THEN 'comptes_clients/'||p_compte::text WHEN p_template IN ('info_received_admin','info_correction_client') THEN 'clients/'||p_client::text ELSE p_source||'/'||p_id::text END||'/'||p_occurrence||'/'||p_role||
 CASE WHEN p_role='partenaire' THEN '/'||p_partner::text WHEN p_role='parrain' THEN '/'||p_compte::text ELSE '' END;
 INSERT INTO private.hc_mail_source_events_v71(event_key,template_id,source_table,source_id,client_id,partenaire_id,devis_id,mission_id,compte_id,recipient_role,source_version,mode,state)
 VALUES(k,p_template,p_source,p_id,p_client,p_partner,p_devis,p_mission,p_compte,p_role,p_version,origin,CASE WHEN cl='observe_ancien' THEN 'reconcilier_ancien' ELSE 'a_verifier' END)
 ON CONFLICT(event_key) DO NOTHING;
END;$f$;

CREATE FUNCTION private.hc_mail_source_paid_v71(did uuid,cid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.devis d JOIN public.paiement_evenements e ON e.devis_id=d.id
 WHERE d.id=did AND d.client_id=cid AND d.paiement_statut='paye' AND d.statut='accepte'
 AND d.annule_le IS NULL AND d.version_acceptee=d.version_envoyee AND d.version_acceptee=d.version
 AND d.paiement_confirme_le IS NOT NULL AND e.type='paiement_confirme' AND e.resultat='PAYE'
 AND e.fournisseur IN ('stripe','test') AND upper(e.devise)='EUR' AND e.montant=d.prix
 AND private.hc_mode_paiement_devis(d.id) IN ('recette','reel'));
$f$;
CREATE FUNCTION private.hc_mail_source_active_v71(mid uuid,cid uuid,pid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.missions m JOIN public.convoyeurs c ON c.id=m.convoyeur_id
 WHERE m.id=mid AND m.client_id IS NOT DISTINCT FROM cid AND m.convoyeur_id=pid
 AND m.statut IN ('acceptee','en_cours','restitution_requise','restitution_en_cours')
 AND c.statut='actif' AND c.auth_user_id IS NOT NULL AND NOT coalesce(c.bloque,false));
$f$;
CREATE FUNCTION private.hc_mail_source_edl_v71(mid uuid,phase_edl text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.etats_des_lieux e JOIN public.missions m ON m.id=e.mission_id
 WHERE e.mission_id=mid AND e.phase=phase_edl AND nullif(btrim(e.signature_url),'') IS NOT NULL
 AND e.vehicule_source_id IS NOT DISTINCT FROM m.vehicule_source_id AND e.submission_id IS NOT NULL);
$f$;

-- Un seul source primaire par événement. Triggers génériques ne lisant que les
-- données commits des tables réelles, pas les champs de formulaire ou navigateur.
CREATE FUNCTION private.hc_mail_source_observe_v71()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t text:=TG_TABLE_NAME; j jsonb:=to_jsonb(NEW); o jsonb; sid uuid; cid uuid; did uuid; mid uuid; pid uuid; uid uuid; vers int;
 ds text; ann text; st text; before_st text; phase text; templ text; role text; key text:=txid_current()::text;
 m public.missions%ROWTYPE; d public.devis%ROWTYPE; p public.convoyeurs%ROWTYPE; r public.demandes_documents_mission%ROWTYPE;
 h private.hc_candidatures_statuts_historique%ROWTYPE; op uuid; x record;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM private.hc_mail_source_config_v71 WHERE singleton AND mode<>'off'
 AND (mode<>'recette' OR EXISTS(SELECT 1 FROM private.hc_mail_source_scope_v71))) THEN RETURN NEW;END IF;
 IF TG_OP='UPDATE' THEN o:=to_jsonb(OLD); ELSE o:='{}'::jsonb; END IF;
 sid:=nullif(j->>'id','')::uuid;cid:=nullif(j->>'client_id','')::uuid;did:=nullif(j->>'devis_id','')::uuid;mid:=nullif(j->>'mission_id','')::uuid;
 pid:=nullif(coalesce(j->>'convoyeur_id',j->>'partenaire_id'),'')::uuid;
 st:=coalesce(j->>'statut',j->>'etat');before_st:=coalesce(o->>'statut',o->>'etat');
 IF t='clients' AND TG_OP='INSERT' THEN
  IF j->>'type_service' IN ('convoyage','stockage','convoyage_stockage','nettoyage','professionnel') AND st<>'compte_cree' AND nullif(j->>'numero_client','') IS NOT NULL THEN
   PERFORM private.hc_mail_source_append_v71('request_client',t,sid,'created','client',sid);
   PERFORM private.hc_mail_source_append_v71('request_admin',t,sid,'created','admin',sid);
  END IF;
 ELSIF t='recontacts' AND TG_OP='INSERT' THEN
  IF nullif(btrim(j->>'telephone'),'') IS NOT NULL THEN
   PERFORM private.hc_mail_source_append_v71('callback_admin',t,sid,'created','admin');
   IF nullif(btrim(j->>'email'),'') IS NOT NULL THEN PERFORM private.hc_mail_source_append_v71('callback_client',t,sid,'created','prospect');END IF;
  END IF;
 ELSIF t='devis' AND TG_OP='UPDATE' THEN
  vers:=nullif(j->>'version_envoyee','')::int;
  IF vers IS NOT NULL AND j->>'version_envoyee' IS DISTINCT FROM o->>'version_envoyee' AND nullif(j->>'pdf_path','') IS NOT NULL AND j->'snapshot_devis'<>'null'::jsonb AND j->>'date_envoi' IS NOT NULL THEN
   PERFORM private.hc_mail_source_append_v71(CASE WHEN o->>'version_envoyee' IS NULL THEN 'quote' ELSE 'quote_revised' END,t,sid,'v'||vers,'client',cid,NULL,sid,NULL,NULL,vers);
  END IF;
  IF st='accepte' AND j->>'date_acceptation' IS NOT NULL AND j->>'date_acceptation' IS DISTINCT FROM o->>'date_acceptation' AND j->>'version_acceptee'=j->>'version_envoyee' AND j->>'version_acceptee'=j->>'version' THEN
   PERFORM private.hc_mail_source_append_v71('quote_accepted',t,sid,'v'||vers,'admin',cid,NULL,sid,NULL,NULL,vers);
  END IF;
  IF j->>'expire_le' IS NOT NULL AND j->>'expire_le' IS DISTINCT FROM o->>'expire_le' AND j->>'date_acceptation' IS NULL AND vers IS NOT NULL AND j->>'date_expiration_token' IS NOT NULL AND (j->>'date_expiration_token')::timestamptz<=transaction_timestamp() THEN
   PERFORM private.hc_mail_source_append_v71('quote_expired',t,sid,'v'||vers,'client',cid,NULL,sid,NULL,NULL,vers);
  END IF;
  -- Anciennes versions obsolètes, jamais renvoyées via cette table.
  IF j->>'version_envoyee' IS DISTINCT FROM o->>'version_envoyee' OR j->>'annule_le' IS NOT NULL OR j->>'date_acceptation' IS NOT NULL THEN
   UPDATE private.hc_mail_source_events_v71 e SET state='obsolete' WHERE e.devis_id=sid AND e.state<>'obsolete'
   AND ((e.template_id IN ('quote','quote_revised') AND e.source_version IS DISTINCT FROM vers) OR (e.template_id='quote_expired' AND j->>'date_acceptation' IS NOT NULL) OR (j->>'annule_le' IS NOT NULL AND e.template_id IN ('quote','quote_revised','quote_expired','payment_failed')));
  END IF;
 ELSIF t='paiement_evenements' THEN
  IF j->>'resultat' IS NULL OR j->>'resultat' IS NOT DISTINCT FROM o->>'resultat' THEN RETURN NEW;END IF;
  SELECT * INTO d FROM public.devis WHERE id=did;
  IF NOT FOUND OR d.version_acceptee IS NULL OR d.version_acceptee IS DISTINCT FROM d.version_envoyee THEN RETURN NEW;END IF;
  cid:=d.client_id;vers:=d.version_acceptee;
  IF j->>'type'='paiement_confirme' AND j->>'resultat'='PAYE' AND private.hc_mail_source_paid_v71(did,cid) THEN
   PERFORM private.hc_mail_source_append_v71('payment_client',t,sid,'v'||vers,'client',cid,NULL,did,NULL,NULL,vers);
   PERFORM private.hc_mail_source_append_v71('payment_admin',t,sid,'v'||vers,'admin',cid,NULL,did,NULL,NULL,vers);
   UPDATE private.hc_mail_source_events_v71 SET state='obsolete' WHERE devis_id=did AND template_id='payment_failed';
  ELSIF j->>'type'='echec' AND j->>'resultat'='PAIEMENT_REFUSE' AND j->>'fournisseur'='test' AND d.statut='accepte' AND d.paiement_statut<>'paye' THEN
   PERFORM private.hc_mail_source_append_v71('payment_failed',t,sid,'confirmed_failure','client',cid,NULL,did,NULL,NULL,vers);
  END IF;
 ELSIF t='demande_informations_manquantes' THEN
  IF st IS DISTINCT FROM before_st OR (st='transmise' AND j->>'transmise_le' IS DISTINCT FROM o->>'transmise_le') THEN
   IF st='transmise' AND j->>'transmise_le' IS NOT NULL THEN PERFORM private.hc_mail_source_append_v71('info_received_admin',t,sid,key,'admin',cid);
   ELSIF st='a_corriger' THEN PERFORM private.hc_mail_source_append_v71('info_correction_client',t,sid,key,'client',cid);
   END IF;
  END IF;
 ELSIF t='convoyeurs' THEN
  pid:=sid;
  IF st='en_attente' AND (TG_OP='INSERT' OR before_st='video_attendue') THEN
   PERFORM private.hc_mail_source_append_v71('application_partner',t,sid,'created','partenaire',NULL,pid);
   PERFORM private.hc_mail_source_append_v71('application_admin',t,sid,'created','admin',NULL,pid);
  ELSIF TG_OP='UPDATE' AND st='liste_attente' AND before_st IS DISTINCT FROM st AND j->>'auth_user_id' IS NULL THEN
   BEGIN op:=nullif(current_setting('hc.candidature_attente_operation',true),'')::uuid;EXCEPTION WHEN invalid_text_representation THEN op:=NULL;END;
   SELECT * INTO h FROM private.hc_candidatures_statuts_historique WHERE operation=op AND candidature_id=pid AND nouveau_statut='liste_attente' AND ancien_statut=before_st AND courriel_intention='candidature_liste_attente';
   IF FOUND AND h.administrateur_id=auth.uid() THEN PERFORM private.hc_mail_source_append_v71('partner_waitlisted',t,sid,h.operation::text,'partenaire',NULL,pid);END IF;
  ELSIF TG_OP='UPDATE' AND before_st='liste_attente' AND st IS DISTINCT FROM before_st THEN
   UPDATE private.hc_mail_source_events_v71 SET state='obsolete' WHERE source_table=t AND source_id=sid AND template_id='partner_waitlisted';
  END IF;
 ELSIF t='missions' THEN
  mid:=sid;did:=nullif(j->>'devis_source_id','')::uuid;ds:=j->>'type_mission';IF ds NOT IN ('convoyage','nettoyage','professionnel') THEN RETURN NEW;END IF;
  IF st IN ('acceptee','en_cours','restitution_requise','restitution_en_cours') AND pid IS NOT NULL
  AND (j->>'convoyeur_id' IS DISTINCT FROM o->>'convoyeur_id' OR before_st IN ('brouillon','en_attente','proposee'))
  AND private.hc_mail_source_active_v71(mid,cid,pid) THEN
   PERFORM private.hc_mail_source_append_v71('mission_assigned_partner',t,sid,key,'partenaire',cid,pid,did,mid);
   PERFORM private.hc_mail_source_append_v71('mission_assigned_admin',t,sid,key,'admin',cid,pid,did,mid);
   IF private.hc_mail_source_paid_v71(did,cid) THEN PERFORM private.hc_mail_source_append_v71('mission_assigned_client',t,sid,key,'client',cid,pid,did,mid);END IF;
   FOR x IN SELECT dd.id FROM public.demandes_documents_mission dd
    JOIN public.admins a ON a.auth_user_id=dd.auteur
    WHERE dd.mission_id=mid AND dd.annule_le IS NULL AND EXISTS(
      SELECT 1 FROM storage.objects so JOIN storage.buckets sb ON sb.id=so.bucket_id AND sb.public IS FALSE
      WHERE so.bucket_id='demandes-documents-mission' AND so.name=dd.source_chemin
    ) LOOP
    PERFORM private.hc_mail_source_append_v71('document_request','demandes_documents_mission',x.id,'assignment','partenaire',cid,pid,did,mid);
   END LOOP;
  END IF;
  IF TG_OP='UPDATE' AND st IS DISTINCT FROM before_st THEN
   IF st='en_cours' AND ds IN ('nettoyage','professionnel') THEN
    PERFORM private.hc_mail_source_append_v71('onsite_start',t,sid,'start','client',cid,pid,did,mid);
   ELSIF st='fini' AND pid IS NOT NULL THEN
    IF ds IN ('nettoyage','professionnel') THEN PERFORM private.hc_mail_source_append_v71('onsite_finish',t,sid,'finish','client',cid,pid,did,mid);END IF;
    PERFORM private.hc_mail_source_append_v71('mission_control_admin',t,sid,'control','admin',cid,pid,did,mid);
   ELSIF st='annulee' THEN
    IF cid IS NOT NULL THEN PERFORM private.hc_mail_source_append_v71('mission_cancelled_client',t,sid,key,'client',cid,pid,did,mid);END IF;
    IF pid IS NOT NULL THEN PERFORM private.hc_mail_source_append_v71('mission_cancelled_partner',t,sid,key,'partenaire',cid,pid,did,mid);END IF;
    UPDATE private.hc_mail_source_events_v71 SET state='obsolete' WHERE mission_id=mid AND (template_id LIKE '%reminder%' OR template_id IN ('mission_assigned_client','mission_assigned_partner','document_request','opportunity'));
   END IF;
  END IF;
  IF TG_OP='UPDATE' AND private.hc_mail_source_active_v71(mid,cid,pid)
  AND j->>'convoyeur_id' IS NOT DISTINCT FROM o->>'convoyeur_id'
  AND (j->>'date_prise_en_charge',j->>'date_livraison',j->>'date_restitution_depart',j->>'date_restitution_arrivee',j->>'date_intervention',j->>'date_fin_intervention',j->>'heure_debut_intervention',j->>'heure_fin_intervention',j->>'adresse_depart',j->>'adresse_arrivee',j->>'adresse_restitution',j->>'adresse_intervention')
  IS DISTINCT FROM (o->>'date_prise_en_charge',o->>'date_livraison',o->>'date_restitution_depart',o->>'date_restitution_arrivee',o->>'date_intervention',o->>'date_fin_intervention',o->>'heure_debut_intervention',o->>'heure_fin_intervention',o->>'adresse_depart',o->>'adresse_arrivee',o->>'adresse_restitution',o->>'adresse_intervention') THEN
   PERFORM private.hc_mail_source_append_v71('mission_changed',t,sid,key,'client',cid,pid,did,mid);
   PERFORM private.hc_mail_source_append_v71('mission_changed',t,sid,key,'partenaire',cid,pid,did,mid);
   UPDATE private.hc_mail_source_events_v71 SET state='obsolete' WHERE mission_id=mid AND template_id LIKE '%reminder%' AND state<>'obsolete';
  END IF;
 ELSIF t='etats_des_lieux' THEN
  SELECT * INTO m FROM public.missions WHERE id=mid;
  IF NOT FOUND OR coalesce(m.type_mission,'convoyage')<>'convoyage' OR m.client_id IS NULL OR m.statut='annulee' THEN RETURN NEW;END IF;
  phase:=j->>'phase';
  IF phase IN ('depart','arrivee','restitution_depart','restitution_arrivee') AND private.hc_mail_source_edl_v71(mid,phase)
    AND (phase NOT LIKE 'restitution_%' OR m.restitution) AND (TG_OP='INSERT' OR nullif(o->>'signature_url','') IS NULL OR o->>'submission_id' IS DISTINCT FROM j->>'submission_id') THEN
   templ:=CASE phase WHEN 'depart' THEN 'vehicle_depart' WHEN 'arrivee' THEN 'vehicle_arrival' WHEN 'restitution_depart' THEN 'return_depart' ELSE 'return_arrival' END;
   -- Identité métier de phase : source mission plutôt qu'une soumission remplaçable.
   PERFORM private.hc_mail_source_append_v71(templ,t,sid,phase,'client',m.client_id,m.convoyeur_id,m.devis_source_id,mid);
  END IF;
 ELSIF t='controles_fin_mission' THEN
  SELECT * INTO m FROM public.missions WHERE id=mid;
  IF j->>'decision'='validee' AND FOUND AND m.statut='terminee' AND m.validee_paiement AND m.prestation_validee_le IS NOT NULL AND m.convoyeur_id IS NOT NULL
   AND EXISTS(SELECT 1 FROM public.admins a WHERE a.auth_user_id=nullif(j->>'auteur','')::uuid AND a.actif) THEN
   IF EXISTS(SELECT 1 FROM private.hc_auto_fin_publications pub WHERE pub.mission_id=mid AND pub.controle_id=sid AND pub.client_id=m.client_id) THEN
    PERFORM private.hc_mail_source_append_v71('mission_closed_client',t,sid,'validated','client',m.client_id,m.convoyeur_id,m.devis_source_id,mid);
   END IF;
   PERFORM private.hc_mail_source_append_v71('mission_closed_partner',t,sid,'validated','partenaire',m.client_id,m.convoyeur_id,m.devis_source_id,mid);
   IF m.remuneration_prevue>0 THEN PERFORM private.hc_mail_source_append_v71('billing_partner',t,sid,'authorized','partenaire',m.client_id,m.convoyeur_id,m.devis_source_id,mid);END IF;
  END IF;
 ELSIF t='opportunite_notifications' AND TG_OP='INSERT' AND j->>'evenement'='publiee' THEN
  SELECT mm.* INTO m FROM public.opportunites oo JOIN public.missions mm ON mm.id=oo.mission_id
   WHERE oo.id=(j->>'opportunite_id')::uuid AND oo.statut='a_pourvoir';
  IF FOUND AND pid IS NOT NULL AND private.mission_partenaire_recette_autorisee(m.id,pid) AND private.hc_portrait_valide(pid) AND private.hc_dossier_complet(pid,m.type_mission) THEN
   PERFORM private.hc_mail_source_append_v71('opportunity',t,sid,'published','partenaire',m.client_id,pid,m.devis_source_id,m.id);
  END IF;
 ELSIF t='demandes_documents_mission' THEN
  IF mid IS NOT NULL AND j->>'annule_le' IS NULL AND (TG_OP='INSERT' OR j->>'mission_id' IS DISTINCT FROM o->>'mission_id') THEN
   SELECT * INTO m FROM public.missions WHERE id=mid;
   IF FOUND AND private.hc_mail_source_active_v71(mid,m.client_id,m.convoyeur_id)
   AND EXISTS(SELECT 1 FROM public.admins a WHERE a.auth_user_id=(j->>'auteur')::uuid)
   AND EXISTS(SELECT 1 FROM storage.objects so JOIN storage.buckets sb ON sb.id=so.bucket_id AND sb.public IS FALSE WHERE so.bucket_id='demandes-documents-mission' AND so.name=j->>'source_chemin') THEN
    PERFORM private.hc_mail_source_append_v71('document_request',t,sid,'assignment','partenaire',m.client_id,m.convoyeur_id,m.devis_source_id,mid);
   END IF;
  ELSIF j->>'annule_le' IS NOT NULL THEN
   UPDATE private.hc_mail_source_events_v71 SET state='obsolete' WHERE source_table=t AND source_id=sid AND template_id='document_request';
  END IF;
 ELSIF t IN ('pieces_mission','retours_documents_mission') THEN
  IF t='retours_documents_mission' THEN
   SELECT * INTO r FROM public.demandes_documents_mission WHERE id=(j->>'demande_id')::uuid AND annule_le IS NULL;
   IF NOT FOUND THEN RETURN NEW;END IF;mid:=r.mission_id;
   SELECT * INTO m FROM public.missions WHERE id=mid;
   IF NOT FOUND OR pid IS DISTINCT FROM m.convoyeur_id OR NOT EXISTS(
    SELECT 1 FROM public.convoyeurs cv WHERE cv.id=pid AND cv.auth_user_id=(j->>'auteur')::uuid
   ) THEN RETURN NEW;END IF;cid:=m.client_id;did:=m.devis_source_id;role:='partenaire';
   IF NOT EXISTS(SELECT 1 FROM storage.objects so JOIN storage.buckets sb ON sb.id=so.bucket_id AND sb.public IS FALSE WHERE so.bucket_id='demandes-documents-mission' AND so.name=j->>'chemin') THEN RETURN NEW;END IF;
  ELSE
   IF mid IS NOT NULL THEN SELECT * INTO m FROM public.missions WHERE id=mid;IF NOT FOUND OR m.client_id IS DISTINCT FROM cid THEN RETURN NEW;END IF;did:=m.devis_source_id;pid:=m.convoyeur_id;END IF;
   role:=CASE WHEN lower(j->>'auteur_role')='client' THEN 'client' WHEN lower(j->>'auteur_role') IN ('convoyeur','partenaire') THEN 'partenaire' END;
   IF role IS NULL OR (role='client' AND NOT EXISTS(SELECT 1 FROM public.clients cc WHERE cc.id=cid AND cc.auth_user_id=(j->>'auteur')::uuid))
   OR (role='partenaire' AND NOT EXISTS(SELECT 1 FROM public.convoyeurs cv WHERE cv.id=pid AND cv.auth_user_id=(j->>'auteur')::uuid)) THEN RETURN NEW;END IF;
   IF NOT EXISTS(SELECT 1 FROM storage.objects so JOIN storage.buckets sb ON sb.id=so.bucket_id AND sb.public IS FALSE WHERE so.bucket_id='pieces-missions' AND so.name=j->>'chemin') THEN RETURN NEW;END IF;
  END IF;
  IF TG_OP='INSERT' AND st='recu' THEN PERFORM private.hc_mail_source_append_v71('document_received',t,sid,'received','admin',cid,pid,did,mid);
  ELSIF TG_OP='UPDATE' AND st IS DISTINCT FROM before_st AND st IN ('a_corriger','valide') THEN
   PERFORM private.hc_mail_source_append_v71(CASE WHEN st='a_corriger' THEN 'document_correction' ELSE 'document_validated' END,t,sid,key,role,cid,pid,did,mid);
  END IF;
 ELSIF t='factures_convoyeur' THEN
  IF pid IS NULL OR nullif(j->>'reference','') IS NULL THEN RETURN NEW;END IF;
  IF jsonb_typeof(j->'mission_ids') IS DISTINCT FROM 'array' OR jsonb_array_length(j->'mission_ids')=0 THEN RETURN NEW;END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements_text(j->'mission_ids') a(id) WHERE NOT EXISTS(SELECT 1 FROM public.missions mm WHERE mm.id::text=a.id AND mm.convoyeur_id=pid AND mm.statut='terminee' AND mm.validee_paiement AND mm.prestation_validee_le IS NOT NULL)) THEN RETURN NEW;END IF;
  IF st='en_attente' AND (TG_OP='INSERT' OR before_st='a_corriger') THEN PERFORM private.hc_mail_source_append_v71('partner_invoice_admin',t,sid,key,'admin',NULL,pid);
  ELSIF TG_OP='UPDATE' AND before_st='en_attente' AND st='a_corriger' AND length(btrim(j->>'correction_commentaire'))>=3 THEN PERFORM private.hc_mail_source_append_v71('partner_invoice_correction',t,sid,key,'partenaire',NULL,pid);
  ELSIF TG_OP='UPDATE' AND before_st='en_attente' AND st='validee' AND j->>'date_validation' IS NOT NULL THEN PERFORM private.hc_mail_source_append_v71('partner_invoice_approved',t,sid,key,'partenaire',NULL,pid);
  END IF;
 ELSIF t='hc_partages_parrainage_personnel' AND TG_OP='INSERT' THEN
  uid:=(j->>'parrain_compte')::uuid;
  IF uid=auth.uid() AND EXISTS(SELECT 1 FROM public.comptes_clients cc JOIN auth.users u ON u.id=cc.auth_user_id WHERE cc.auth_user_id=uid AND u.email_confirmed_at IS NOT NULL AND u.deleted_at IS NULL) THEN
   PERFORM private.hc_mail_source_append_v71('referral_sponsor',t,sid,'share_recorded','parrain',NULL,NULL,NULL,NULL,uid);
  END IF;
 ELSIF t='parrainage_liens_verifies' THEN
  uid:=(j->>'parrain_compte')::uuid;
  IF TG_OP='INSERT' AND st='attente_prestation' AND
  EXISTS(SELECT 1 FROM public.admins a WHERE a.auth_user_id=(j->>'valide_par')::uuid AND a.actif) AND
  NOT EXISTS(SELECT 1 FROM private.hc_partages_parrainage_personnel psp
    JOIN auth.users u ON u.id=(j->>'filleul_compte')::uuid
    WHERE psp.parrain_compte=uid AND lower(btrim(psp.filleul_email))=lower(btrim(u.email))) THEN
   PERFORM private.hc_mail_source_append_v71('referral_sponsor',t,sid,'verified_link','parrain',NULL,NULL,NULL,NULL,uid);
  ELSIF st='acquis' AND before_st IS DISTINCT FROM st AND j->>'acquis_le' IS NOT NULL THEN
   did:=(j->>'devis_qualifiant_id')::uuid;
   SELECT * INTO d FROM public.devis WHERE id=did;
   IF FOUND AND private.hc_mail_source_paid_v71(did,d.client_id)
   AND EXISTS(SELECT 1 FROM public.clients cc WHERE cc.id=d.client_id AND cc.auth_user_id=(j->>'filleul_compte')::uuid)
   AND EXISTS(SELECT 1 FROM auth.users u WHERE u.id=uid AND u.email_confirmed_at IS NOT NULL AND u.deleted_at IS NULL)
   AND EXISTS(SELECT 1 FROM public.missions mm WHERE mm.devis_source_id=did AND mm.client_id=d.client_id AND mm.statut='terminee' AND mm.validee_paiement AND mm.prestation_validee_le IS NOT NULL)
   AND NOT EXISTS(SELECT 1 FROM public.missions mm WHERE mm.devis_source_id=did AND mm.client_id=d.client_id AND (mm.statut<>'terminee' OR mm.validee_paiement IS NOT TRUE))
   AND EXISTS(SELECT 1 FROM public.fidelite_mouvements fm WHERE fm.auth_user_id=uid AND fm.motif='parrainage_bonus' AND fm.reference_id=did AND fm.reference_type='devis' AND fm.cle_dedoublonnage='parrainage:'||sid::text||':bonus' AND fm.points=200) THEN
    PERFORM private.hc_mail_source_append_v71('referral_reward',t,sid,'acquired','parrain',NULL,NULL,did,NULL,uid);
   END IF;
  ELSIF st='annule' THEN UPDATE private.hc_mail_source_events_v71 SET state='obsolete' WHERE source_table=t AND source_id=sid AND template_id='referral_reward';END IF;
 ELSIF t='fidelite_recompenses' AND TG_OP='INSERT' THEN
  uid:=(j->>'auth_user_id')::uuid;
  IF st='a_preparer' AND j->>'debloquee_le' IS NOT NULL AND (j->>'seuil')::int>0 AND
  (SELECT coalesce(sum(fm.points),0) FROM public.fidelite_mouvements fm WHERE fm.auth_user_id=uid)>=(j->>'seuil')::int
  AND EXISTS(SELECT 1 FROM public.fidelite_mouvements fm WHERE fm.auth_user_id=uid AND fm.motif IN ('prestation_payee','parrainage_bonus') AND fm.points>0 AND fm.created_at>=transaction_timestamp()) THEN
   PERFORM private.hc_mail_source_append_v71('loyalty_threshold',t,sid,'threshold','client',NULL,NULL,NULL,NULL,uid);
  END IF;
 ELSIF t='notifications_espaces' AND TG_OP='INSERT' THEN
  IF j->>'evenement'='bienvenue' AND j->>'espace'='client' THEN
   uid:=(j->>'destinataire')::uuid;
   IF EXISTS(SELECT 1 FROM public.comptes_clients cc JOIN auth.users u ON u.id=cc.auth_user_id WHERE cc.auth_user_id=uid AND u.email_confirmed_at IS NOT NULL AND u.deleted_at IS NULL)
    AND NOT EXISTS(SELECT 1 FROM public.clients c WHERE c.auth_user_id=uid AND c.type_service IS NOT NULL AND c.statut<>'compte_cree') THEN
    PERFORM private.hc_mail_source_append_v71('account_welcome',t,sid,'welcome','client',NULL,NULL,NULL,NULL,uid);
   END IF;
  ELSIF j->>'evenement'='mission_en_retard' AND j->>'espace'='admin' AND mid IS NOT NULL THEN
   SELECT * INTO m FROM public.missions WHERE id=mid;
   IF FOUND AND m.statut IN ('acceptee','restitution_requise') THEN
    -- Une seule intention admin, même si plusieurs admins ont reçu la notification :
    -- identifiant métier mission + occurrence horaire prouvée.
    PERFORM private.hc_mail_source_append_v71('mission_delay_admin',t,sid,CASE WHEN m.statut='restitution_requise' THEN 'reprise/'||coalesce(extract(epoch from m.date_restitution_depart)::text,'unknown') ELSE 'debut/'||coalesce(extract(epoch from coalesce(m.date_prise_en_charge,m.date_intervention::timestamp))::text,'unknown') END,'admin',m.client_id,m.convoyeur_id,m.devis_source_id,mid);
   END IF;
  END IF;
 END IF;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 -- Ne pas annuler un acte métier à cause du diagnostic mail. Aucune valeur
 -- privée ni message d'erreur SQL stocké, seulement le code SQLSTATE et la référence.
 BEGIN INSERT INTO private.hc_mail_source_observer_errors_v71(source_table,source_id,sqlstate) VALUES(TG_TABLE_NAME,sid,SQLSTATE);
 EXCEPTION WHEN OTHERS THEN NULL; END;
 RETURN NEW;
END;$f$;

-- Après écriture métier, la seule conséquence est l'observation. Pas de backfill.
-- Contraintes différées pour contrôle final / EDL : la transaction métier
-- doit avoir terminé ses validations et pièces avant résolution des preuves.
CREATE TRIGGER hc_mail_v71_clients AFTER INSERT ON public.clients FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_recontacts AFTER INSERT ON public.recontacts FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_devis AFTER UPDATE ON public.devis FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_paiements AFTER INSERT OR UPDATE OF resultat ON public.paiement_evenements FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_infos AFTER INSERT OR UPDATE OF statut ON public.demande_informations_manquantes FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_partenaires AFTER INSERT OR UPDATE OF statut ON public.convoyeurs FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_missions AFTER INSERT OR UPDATE ON public.missions FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE CONSTRAINT TRIGGER hc_mail_v71_edl AFTER INSERT OR UPDATE ON public.etats_des_lieux DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE CONSTRAINT TRIGGER hc_mail_v71_final AFTER INSERT ON public.controles_fin_mission DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_opportunites AFTER INSERT ON public.opportunite_notifications FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_doc_demandes AFTER INSERT OR UPDATE OF mission_id,annule_le ON public.demandes_documents_mission FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_doc_pieces AFTER INSERT OR UPDATE OF etat ON public.pieces_mission FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_doc_retours AFTER INSERT OR UPDATE OF etat ON public.retours_documents_mission FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_factures AFTER INSERT OR UPDATE OF statut ON public.factures_convoyeur FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_partages AFTER INSERT ON private.hc_partages_parrainage_personnel FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE TRIGGER hc_mail_v71_liens AFTER INSERT OR UPDATE OF etat ON public.parrainage_liens_verifies FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE CONSTRAINT TRIGGER hc_mail_v71_fidelite AFTER INSERT ON public.fidelite_recompenses DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();
CREATE CONSTRAINT TRIGGER hc_mail_v71_notifs AFTER INSERT ON public.notifications_espaces DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION private.hc_mail_source_observe_v71();

-- Planification de recette, aucun cron. Appel privé explicite du serveur de confiance.
-- Seules futures missions dont l'attribution a été observée depuis l'installation.
-- Rendez-vous exact et toujours actif ; rappels contractuels 48h/24h clause
-- pénalité, stockage et immédiat sont exclus de ce calcul en l'absence de preuve.
CREATE FUNCTION private.hc_mail_source_observer_rappels_v71(p_now timestamptz DEFAULT transaction_timestamp())
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE row record;due timestamptz;start_at timestamptz;delta interval;templ text; nb0 int;nb1 int;
BEGIN
 IF p_now IS NULL OR NOT EXISTS(SELECT 1 FROM private.hc_mail_source_config_v71 WHERE singleton AND mode<>'off') THEN RETURN 0;END IF;
 SELECT count(*) INTO nb0 FROM private.hc_mail_source_events_v71;
 FOR row IN
  SELECT m.*,a.attribution FROM public.missions m
  CROSS JOIN LATERAL (SELECT max(e.observed_at) attribution FROM private.hc_mail_source_events_v71 e
    WHERE e.mission_id=m.id AND e.partenaire_id=m.convoyeur_id AND e.template_id='mission_assigned_partner' AND e.state<>'obsolete') a
  WHERE m.statut='acceptee' AND a.attribution IS NOT NULL AND private.hc_mail_source_active_v71(m.id,m.client_id,m.convoyeur_id)
 LOOP
  IF row.type_mission='convoyage' THEN start_at:=row.date_prise_en_charge AT TIME ZONE 'Europe/Paris';
  ELSIF row.type_mission IN ('nettoyage','professionnel') AND row.date_intervention IS NOT NULL AND row.heure_debut_intervention IS NOT NULL THEN
   start_at:=(row.date_intervention+row.heure_debut_intervention) AT TIME ZONE 'Europe/Paris';
  ELSE CONTINUE;END IF;
  IF start_at IS NULL OR start_at<=p_now OR start_at<=row.attribution THEN CONTINUE;END IF;
  delta:=start_at-row.attribution;
  due:=CASE WHEN delta>=interval '24 hours' THEN start_at-interval '24 hours'
            WHEN delta>=interval '3 hours' THEN start_at-interval '3 hours'
            WHEN delta>=interval '30 minutes' THEN start_at-interval '30 minutes' END;
  IF due IS NULL OR p_now<due OR p_now>=due+interval '15 minutes' THEN CONTINUE;END IF;
  templ:=CASE WHEN row.type_mission='nettoyage' THEN 'cleaning_partner_reminder' WHEN row.type_mission='professionnel' THEN 'staffing_partner_reminder'
    WHEN delta>=interval '24 hours' THEN 'mission_reminder_24_neutral' WHEN delta>=interval '3 hours' THEN 'mission_reminder_3h' ELSE 'mission_reminder_30m' END;
  PERFORM private.hc_mail_source_append_v71(templ,'missions',row.id,'start/'||extract(epoch from start_at)::text,'partenaire',row.client_id,row.convoyeur_id,row.devis_source_id,row.id);
  IF private.hc_mail_source_paid_v71(row.devis_source_id,row.client_id) THEN
   PERFORM private.hc_mail_source_append_v71('client_appointment_reminder','missions',row.id,'start/'||extract(epoch from start_at)::text,'client',row.client_id,row.convoyeur_id,row.devis_source_id,row.id);
  END IF;
 END LOOP;
 SELECT count(*) INTO nb1 FROM private.hc_mail_source_events_v71;
 RETURN greatest(nb1-nb0,0);
END;$f$;

REVOKE ALL ON FUNCTION private.hc_mail_source_mode_v71(text,uuid,uuid,uuid,uuid,uuid,uuid),
 private.hc_mail_source_append_v71(text,text,uuid,text,text,uuid,uuid,uuid,uuid,uuid,integer),
 private.hc_mail_source_paid_v71(uuid,uuid),private.hc_mail_source_active_v71(uuid,uuid,uuid),private.hc_mail_source_edl_v71(uuid,text),
 private.hc_mail_source_observe_v71(),private.hc_mail_source_observer_rappels_v71(timestamptz)
 FROM PUBLIC,anon,authenticated;
COMMIT;
