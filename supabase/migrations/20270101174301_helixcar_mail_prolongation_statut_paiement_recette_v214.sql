CREATE OR REPLACE FUNCTION private.hc_stockage_prolongation_enqueue_mail_v210(pid uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p private.hc_stockage_prolongations_v1%rowtype; c public.clients%rowtype; d public.devis%rowtype; x jsonb;
BEGIN
 SELECT * INTO p FROM private.hc_stockage_prolongations_v1 WHERE id=pid;
 IF NOT FOUND OR private.hc_stockage_prolongation_etat_v1(pid)<>'planifiee'
 OR NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=p.client_id AND devis_id=p.devis_id AND projection_autorisee)
 THEN RETURN false; END IF;
 SELECT * INTO c FROM public.clients WHERE id=p.client_id;
 SELECT * INTO d FROM public.devis WHERE id=p.devis_id AND client_id=p.client_id;
 x:=private.hc_stockage_prolongation_effective_v1(p.client_id,p.vehicule);
 IF x->>'code' IS DISTINCT FROM 'OK' OR x->>'id' IS DISTINCT FROM p.id::text
 OR c.email !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR private.hc_mode_paiement_devis(d.id) IS DISTINCT FROM 'recette' THEN RETURN false; END IF;
 INSERT INTO private.hc_stockage_prolongation_mails_v210(prolongation_id,client_id,devis_id,snapshot)
 VALUES(p.id,p.client_id,p.devis_id,jsonb_build_object('email',c.email,'prenom',split_part(btrim(coalesce(c.prenom,'')),' ',1),'reference',d.reference,
 'depot',c.stockage_date_debut,'heure_depot',left(c.stockage_heure_entree::text,5),'ancienne',p.date_avant,'heure_ancienne',p.heure_avant,
 'nouvelle',p.date_apres,'heure_nouvelle',p.heure_apres,'supplement',p.montant_centimes,'supplement_paye_recette',private.hc_stockage_prolongation_payment_ok_v213(p.id),'recette',true))
 ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_prolongation_enqueue_mail_v210(uuid) FROM public,anon,authenticated,service_role;
