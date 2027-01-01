CREATE OR REPLACE FUNCTION public.hc_stockage_prolongation_boite_admin_v4()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE r record; out_rows jsonb;
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Administration requise' USING errcode='42501'; END IF;
 out_rows:=public.hc_stockage_prolongation_boite_admin_v3();
 FOR r IN SELECT p.id,p.client_id,c.numero_client,d.reference,p.date_apres,p.heure_apres,m.etat, m.cree_le
 FROM private.hc_stockage_prolongation_mails_v210 m JOIN private.hc_stockage_prolongations_v1 p ON p.id=m.prolongation_id
 JOIN private.hc_stockage_prolongation_scope_v1 s ON s.client_id=p.client_id AND s.devis_id=p.devis_id
 JOIN public.clients c ON c.id=p.client_id JOIN public.devis d ON d.id=p.devis_id
 WHERE (s.expire_at>now() OR m.etat IN ('claimed','failed','ambiguous')) AND m.etat<>'accepted'
 AND private.hc_stockage_prolongation_etat_v1(p.id)='planifiee'
 ORDER BY m.cree_le,p.id LIMIT 100
 LOOP
 out_rows:=out_rows||jsonb_build_array(jsonb_build_object('id',r.id,'client_id',r.client_id,'reference',r.numero_client,'devis_reference',r.reference,
 'date_souhaitee',r.date_apres,'heure_souhaitee',r.heure_apres,'etat','mail_en_attente','mail_etat',r.etat,'traitable',r.etat='pending'));
 END LOOP;
 RETURN out_rows;
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_boite_admin_v4() FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_boite_admin_v4() TO authenticated;
