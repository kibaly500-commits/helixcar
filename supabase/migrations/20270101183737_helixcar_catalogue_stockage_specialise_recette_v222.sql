-- Catalogue de recette : cinq modèles distincts servis par les passerelles
-- spécialisées V210 / V212 / V216. Aucun déclencheur, destinataire ni envoi ajouté.
INSERT INTO private.hc_mail_source_manifest_v71(template_id,classe,roles) VALUES
 ('storage_extension_quote_available','specialise',ARRAY['client']::text[]),
 ('storage_extension_payment_received','specialise',ARRAY['client']::text[]),
 ('storage_extension_confirmed','specialise',ARRAY['client']::text[]),
 ('storage_early_return_refused','specialise',ARRAY['client']::text[]),
 ('storage_early_return_confirmed','specialise',ARRAY['client']::text[])
ON CONFLICT(template_id) DO NOTHING;