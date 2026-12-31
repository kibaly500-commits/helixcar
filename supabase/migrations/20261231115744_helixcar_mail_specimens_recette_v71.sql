-- V71 : extensions exclusivement specimens, boîte QA précédemment autorisée.
ALTER TABLE private.hc_email_outbox DROP CONSTRAINT hc_email_outbox_event_type_check;
ALTER TABLE private.hc_email_outbox ADD CONSTRAINT hc_email_outbox_event_type_check CHECK (
 event_type IN ('qa_client_confirmation','qa_admin_demande','qa_v71_contract_invite','qa_v71_referral_invite')
);
ALTER TABLE private.hc_email_outbox ADD CONSTRAINT hc_email_outbox_specimen_v71_check CHECK (
 event_type NOT IN ('qa_v71_contract_invite','qa_v71_referral_invite')
 OR coalesce(event_key LIKE 'qa-v71-specimen/%' AND payload->>'subject' LIKE '[TEST HELIXCAR] %'
 AND position('Aperçu de recette' in payload->>'html')>0
 AND NOT (payload ? 'cc' OR payload ? 'bcc' OR payload ? 'attachments'),false)
);
-- La contrainte recipient et la règle to[] d'origine restent inchangées.
-- Aucune insertion, envoi, cron, permission supplémentaire ni rattrapage.
