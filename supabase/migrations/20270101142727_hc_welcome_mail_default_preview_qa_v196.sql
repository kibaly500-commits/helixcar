CREATE FUNCTION public.hc_welcome_mail_test_optin_v196(p_email text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT CASE WHEN lower(btrim(coalesce(p_email,''))) !~ '^helixcarpro\+qa-v123-[a-z0-9-]+@gmail\.com$' THEN false
 ELSE EXISTS(
   SELECT 1 FROM private.hc_welcome_mail_scope_v123 s
   JOIN private.hc_mail_qa_run_v72 r ON r.id=s.run_id AND NOT r.closed AND clock_timestamp()<r.ends_at AND s.declared_at>=r.started_at
   WHERE s.recipient=lower(btrim(p_email))
   AND s.account_id IS NULL
   AND EXISTS(SELECT 1 FROM private.hc_mail_source_config_v71 z WHERE z.singleton AND z.mode='recette')
   AND NOT EXISTS(SELECT 1 FROM private.hc_mail_qa_run_v72 other WHERE NOT other.closed AND other.id<>r.id AND other.ends_at>clock_timestamp())
 ) END;
$$;
REVOKE ALL ON FUNCTION public.hc_welcome_mail_test_optin_v196(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.hc_welcome_mail_test_optin_v196(text) TO anon, authenticated;
COMMENT ON FUNCTION public.hc_welcome_mail_test_optin_v196(text) IS 'Recette ferme: retourne seulement un booléen pour un alias QA propriétaire pré-déclaré, jamais une donnée ou un pouvoir d’envoi. Aucun déclencheur nouveau.';