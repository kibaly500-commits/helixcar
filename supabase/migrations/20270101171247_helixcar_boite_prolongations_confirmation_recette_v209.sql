CREATE OR REPLACE FUNCTION public.hc_stockage_prolongation_boite_admin_v3()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE r record; ctx jsonb; out_rows jsonb;
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Administration requise' USING errcode='42501'; END IF;
 out_rows:=public.hc_stockage_prolongation_boite_admin_v2();
 FOR r IN SELECT p.*,c.numero_client,d.reference,s.projection_autorisee
 FROM private.hc_stockage_prolongations_v1 p
 JOIN private.hc_stockage_prolongation_scope_v1 s ON s.client_id=p.client_id AND s.devis_id=p.devis_id
 JOIN public.clients c ON c.id=p.client_id JOIN public.devis d ON d.id=p.devis_id
 WHERE s.expire_at>now() AND private.hc_stockage_prolongation_etat_v1(p.id)='acceptee'
 ORDER BY p.cree_le,p.id LIMIT 100
 LOOP
 ctx:=private.hc_stockage_prolongation_contexte_v1(r.client_id);
 out_rows:=out_rows||jsonb_build_array(jsonb_build_object('id',r.id,'client_id',r.client_id,'reference',r.numero_client,'devis_reference',r.reference,
 'date_initiale',r.date_avant,'heure_initiale',r.heure_avant,'date_souhaitee',r.date_apres,'heure_souhaitee',r.heure_apres,
 'etat','a_confirmer','traitable',ctx->>'code'='OK' AND ctx->>'scope_ouvert'='true' AND ctx->>'empreinte'=r.empreinte AND r.projection_autorisee));
 END LOOP;
 RETURN out_rows;
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_boite_admin_v3() FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_boite_admin_v3() TO authenticated;
