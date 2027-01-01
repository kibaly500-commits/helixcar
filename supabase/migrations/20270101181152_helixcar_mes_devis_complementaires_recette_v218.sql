CREATE FUNCTION public.hc_stockage_avenants_mes_v218()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'id',a.prolongation_id,'reference',a.reference,'devis_initial',a.snapshot->>'devis_initial',
   'montant_centimes',(a.snapshot->>'montant_centimes')::bigint,'date',a.cree_le,
   'etat',CASE WHEN private.hc_stockage_prolongation_etat_v1(a.prolongation_id)='proposee' AND a.valable_jusqua<=clock_timestamp() THEN 'expiree' ELSE private.hc_stockage_prolongation_etat_v1(a.prolongation_id) END,
   'paye',private.hc_stockage_prolongation_payment_ok_v213(a.prolongation_id),
   'client_id',a.client_id
 ) ORDER BY a.cree_le DESC),'[]'::jsonb)
 FROM (SELECT a.* FROM private.hc_stockage_avenants_v215 a
 JOIN public.clients c ON c.id=a.client_id AND c.auth_user_id=auth.uid()
 WHERE auth.uid() IS NOT NULL AND private.hc_mode_paiement_devis(a.devis_id)='recette'
 ORDER BY a.cree_le DESC LIMIT 100) a;
$$;
REVOKE ALL ON FUNCTION public.hc_stockage_avenants_mes_v218() FROM public,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_avenants_mes_v218() TO authenticated;
