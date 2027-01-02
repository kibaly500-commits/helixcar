-- Candidat local. Lot direct/direct seulement; ne remplace ni V1, ni V212.
CREATE TABLE private.hc_stockage_lot_scope_v226(
 client_id uuid NOT NULL REFERENCES public.clients(id), devis_id uuid NOT NULL REFERENCES public.devis(id), vehicule uuid NOT NULL REFERENCES public.vehicules(id),
 owner_uid uuid NOT NULL, expire_at timestamptz NOT NULL, projection_autorisee boolean NOT NULL DEFAULT false,
 PRIMARY KEY(client_id,devis_id,vehicule)
);
CREATE TABLE private.hc_stockage_lot_retraits_v226(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),client_id uuid NOT NULL,devis_id uuid NOT NULL,vehicule uuid NOT NULL,
 empreinte text NOT NULL,date_avant date NOT NULL,heure_avant text NOT NULL,date_souhaitee date NOT NULL,heure_souhaitee text NOT NULL,
 auteur uuid NOT NULL,cree_le timestamptz NOT NULL DEFAULT clock_timestamp(),decision text CHECK(decision IN ('confirmee','refusee')),
 decide_le timestamptz,decide_par uuid,motif text,
 FOREIGN KEY(client_id,devis_id,vehicule) REFERENCES private.hc_stockage_lot_scope_v226(client_id,devis_id,vehicule),
 CHECK(heure_avant ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' AND heure_souhaitee ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
 CHECK((date_souhaitee::text||'T'||heure_souhaitee)<(date_avant::text||'T'||heure_avant)),
 CHECK((decision IS NULL AND decide_le IS NULL AND decide_par IS NULL AND motif IS NULL) OR
       (decision IS NOT NULL AND decide_le IS NOT NULL AND decide_par IS NOT NULL AND char_length(motif) BETWEEN 3 AND 300))
);
CREATE UNIQUE INDEX hc_stockage_lot_retrait_pending_v226 ON private.hc_stockage_lot_retraits_v226(client_id,devis_id,vehicule) WHERE decision IS NULL;
CREATE INDEX hc_stockage_lot_retrait_historique_v226 ON private.hc_stockage_lot_retraits_v226(client_id,devis_id,vehicule,decide_le DESC,id DESC);
ALTER TABLE private.hc_stockage_lot_scope_v226 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_stockage_lot_retraits_v226 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_stockage_lot_scope_v226,private.hc_stockage_lot_retraits_v226 FROM PUBLIC,anon,authenticated,service_role;

-- Le contexte ne fait aucune mutation et renvoie seulement l'identité du véhicule demandé.
CREATE FUNCTION private.hc_stockage_lot_contexte_v226(cid uuid, vid uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE c public.clients%rowtype; d public.devis%rowtype; v public.vehicules%rowtype; s private.hc_stockage_lot_scope_v226%rowtype;
 a record; nb integer; fp text; base_heure text; ret text; dep text; infos jsonb; vs jsonb; source jsonb; signature text; assurance jsonb; assurance_v jsonb;
BEGIN
 SELECT * INTO c FROM public.clients WHERE id=cid;
 SELECT * INTO v FROM public.vehicules WHERE id=vid AND dossier_id=cid;
 IF c.id IS NULL OR v.id IS NULL OR c.auth_user_id IS NULL OR coalesce(c.email,'') !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR c.type_service IS DISTINCT FROM 'stockage' OR coalesce(c.statut,'') IN ('annule','annulee')
 OR c.stockage_acheminement NOT IN ('depot_client','client') OR c.stockage_acheminement IS NULL
 OR c.stockage_sortie NOT IN ('recuperation_client','client') OR c.stockage_sortie IS NULL
 OR btrim(coalesce(c.stockage_code_postal,'')) !~ '^(75|77|78|91|92|93|94|95)[0-9]{3}$'
 OR EXISTS(SELECT 1 FROM public.missions m WHERE m.client_id=cid)
 OR EXISTS(SELECT 1 FROM public.preparations_missions p WHERE p.client_id=cid)
 THEN RETURN jsonb_build_object('code','LOT_NON_ELIGIBLE');END IF;
 SELECT count(*) INTO nb FROM public.vehicules WHERE dossier_id=cid;
 IF nb<2 OR nb IS DISTINCT FROM coalesce(c.nb_vehicules,c.stockage_nb_vehicules,nb)
 OR EXISTS(SELECT 1 FROM public.vehicules x WHERE x.dossier_id=cid AND (coalesce(x.livraison_apres_stockage,false) OR coalesce(x.restitution_concernee,false)))
 THEN RETURN jsonb_build_object('code','LOT_NON_ELIGIBLE');END IF;
 SELECT * INTO d FROM public.devis WHERE client_id=cid ORDER BY date_generation DESC NULLS LAST,id DESC LIMIT 1;
 IF d.id IS NULL OR d.statut IS DISTINCT FROM 'accepte' OR d.paiement_statut IS DISTINCT FROM 'paye' OR d.annule_le IS NOT NULL OR d.expire_le IS NOT NULL
 OR d.version IS NULL OR d.version_acceptee IS DISTINCT FROM d.version OR private.hc_mode_paiement_devis(d.id) IS DISTINCT FROM 'recette'
 THEN RETURN jsonb_build_object('code','DEVIS_A_VERIFIER');END IF;
 SELECT * INTO s FROM private.hc_stockage_lot_scope_v226 WHERE client_id=cid AND devis_id=d.id AND vehicule=vid AND owner_uid=c.auth_user_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','HORS_SCOPE');END IF;
 IF EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=cid) THEN RETURN jsonb_build_object('code','LOT_NON_ELIGIBLE'); END IF;
 IF nullif(btrim(coalesce(v.vin,'')),'') IS NULL OR nullif(btrim(coalesce(v.immatriculation,'')),'') IS NULL THEN RETURN jsonb_build_object('code','VEHICULE_A_VERIFIER');END IF;
 base_heure:=left(v.heure_recuperation_client,5);
 IF c.stockage_date_debut IS NULL OR c.stockage_date_fin IS NULL OR c.stockage_date_fin<c.stockage_date_debut OR left(c.stockage_heure_entree::text,5) !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
 OR c.stockage_heure_entree IS NULL OR base_heure IS NULL OR base_heure !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
 THEN RETURN jsonb_build_object('code','DATE_A_VERIFIER');END IF;
 -- Même empreinte de validation que la vue client V95, mais sans lire les autres comptes.
 SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY i.cle),'[]'::jsonb) INTO infos FROM public.informations_demande(cid) i;
 IF jsonb_array_length(infos)=0 OR EXISTS(SELECT 1 FROM jsonb_array_elements(infos) i WHERE coalesce(i->>'statut','') NOT IN ('fournie','validee')) THEN RETURN jsonb_build_object('code','DOSSIER_NON_VALIDE');END IF;
 SELECT coalesce(jsonb_agg(CASE WHEN x.restit_recuperation_client THEN to_jsonb(x) ELSE to_jsonb(x)-'restit_recuperation_client' END ORDER BY x.position,x.id),'[]'::jsonb) INTO vs FROM public.vehicules x WHERE x.dossier_id=cid;
 source:=jsonb_build_object('client',to_jsonb(c)-'vue_admin_at'-'informations_confirmees_le'-'activite_demande_le','vehicules',vs,'devis_id',to_jsonb(d.id),'point_remise','12 rue de l’Université, 93160 Noisy-le-Grand');
 signature:=md5(jsonb_build_object('dossier',md5(source::text),'devis',d.id,'version',d.version,'version_acceptee',d.version_acceptee,'prix',d.prix,'paiement',d.paiement_confirme_le,'informations',infos)::text);
 IF NOT EXISTS(SELECT 1 FROM private.validations_preparation_dossiers x WHERE x.client_id=cid AND x.devis_id=d.id AND x.empreinte=signature) THEN RETURN jsonb_build_object('code','DOSSIER_NON_VALIDE');END IF;
 fp:=md5(jsonb_build_object('client',cid,'compte',c.auth_user_id,'devis',d.id,'version',d.version,'prix',d.prix,'paiement',d.paiement_confirme_le,
  'vehicule',vid,'vin',v.vin,'plaque',v.immatriculation,'debut',c.stockage_date_debut,'fin',c.stockage_date_fin,'heure',base_heure,'cp',c.stockage_code_postal,'ville',c.stockage_ville)::text);
 ret:='client:'||cid||':'||vid||':apres_stockage'; dep:='client:'||cid||':'||vid||':avant_stockage';
 SELECT x.id,x.empreinte,x.date_souhaitee,x.heure_souhaitee INTO a FROM private.hc_stockage_lot_retraits_v226 x WHERE x.client_id=cid AND x.devis_id=d.id AND x.vehicule=vid AND x.decision='confirmee' ORDER BY x.decide_le DESC,x.id DESC LIMIT 1;
 IF FOUND AND a.empreinte IS DISTINCT FROM fp THEN RETURN jsonb_build_object('code','AVENANT_A_RECONTROLER');END IF;
 assurance:=private.hc_stockage_assurance_contexte_v1(cid);
 IF assurance->>'code'='OK' THEN SELECT e INTO assurance_v FROM jsonb_array_elements(assurance->'vehicules') e WHERE e->>'vehicule'=vid::text;END IF;
 RETURN jsonb_build_object('code','OK','client_id',cid,'devis_id',d.id,'vehicule',vid,'modele',v.marque_modele,'immatriculation',v.immatriculation,'empreinte',fp,
 'date_initiale',c.stockage_date_fin,'heure_initiale',base_heure,'date_depot',c.stockage_date_debut,'heure_depot',left(c.stockage_heure_entree::text,5),
 'date_fin',coalesce(a.date_souhaitee,c.stockage_date_fin),'heure_fin',coalesce(a.heure_souhaitee,base_heure),'decision_id',a.id,
 'scope_ouvert',s.expire_at>clock_timestamp(),'projection_autorisee',s.projection_autorisee,
 'couverture_ok',coalesce(private.hc_stockage_assurance_vehicule_ok_v162(cid,assurance,assurance_v),false),
 'etape_retrait',ret,'etape_depot',dep,'restitution_engagee',EXISTS(SELECT 1 FROM public.planning_passages_clients WHERE client_id=cid AND evenement=ret AND cles_effectuees_le IS NOT NULL) OR EXISTS(SELECT 1 FROM private.hc_edl_stockage_v153 WHERE client_id=cid AND evenement=ret) OR EXISTS(SELECT 1 FROM private.hc_remise_stockage_codes_v154 WHERE client_id=cid AND evenement=ret));
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_lot_contexte_v226(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.hc_stockage_lot_retrait_lire_v226(p_client_id uuid,p_vehicule uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE ctx jsonb; hist jsonb;
BEGIN
 IF auth.uid() IS NULL OR (public.est_admin() IS DISTINCT FROM true AND NOT EXISTS(SELECT 1 FROM public.clients WHERE id=p_client_id AND auth_user_id=auth.uid())) THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 ctx:=private.hc_stockage_lot_contexte_v226(p_client_id,p_vehicule);
 IF ctx->>'code' IS DISTINCT FROM 'OK' THEN RETURN ctx;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',r.id,'vehicule',r.vehicule,'date_avant',r.date_avant,'heure_avant',r.heure_avant,
  'date_souhaitee',r.date_souhaitee,'heure_souhaitee',r.heure_souhaitee,'decision',coalesce(r.decision,'en_attente'),'motif',r.motif,'decide_le',r.decide_le)
 ORDER BY r.cree_le DESC,r.id DESC),'[]'::jsonb) INTO hist FROM private.hc_stockage_lot_retraits_v226 r WHERE r.client_id=p_client_id AND r.vehicule=p_vehicule AND r.devis_id::text=ctx->>'devis_id';
 RETURN ctx||jsonb_build_object('historique',hist);
END $$;

CREATE FUNCTION public.hc_stockage_lot_retrait_demander_v226(p_client_id uuid,p_vehicule uuid,p_date date,p_heure text,p_empreinte text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE ctx jsonb; r private.hc_stockage_lot_retraits_v226%rowtype; i uuid; civil timestamp; horaire timestamptz; dep timestamptz; precedent timestamptz;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.clients WHERE id=p_client_id AND auth_user_id=auth.uid()) THEN RAISE EXCEPTION 'Compte client requis' USING errcode='42501';END IF;
 PERFORM 1 FROM public.clients WHERE id=p_client_id FOR UPDATE;
 PERFORM 1 FROM public.vehicules WHERE id=p_vehicule AND dossier_id=p_client_id FOR UPDATE;
 ctx:=private.hc_stockage_lot_contexte_v226(p_client_id,p_vehicule);
 IF ctx->>'code' IS DISTINCT FROM 'OK' OR ctx->>'scope_ouvert' IS DISTINCT FROM 'true' OR ctx->>'projection_autorisee' IS DISTINCT FROM 'true' OR ctx->>'empreinte' IS DISTINCT FROM p_empreinte THEN RETURN jsonb_build_object('code','DOSSIER_A_RECONTROLER');END IF;
 IF ctx->>'restitution_engagee'='true' THEN RETURN jsonb_build_object('code','RESTITUTION_DEJA_ENGAGEE');END IF;
 IF p_date IS NULL OR p_heure IS NULL OR p_heure !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' THEN RETURN jsonb_build_object('code','DATE_INVALIDE');END IF;
 civil:=(p_date::text||' '||p_heure)::timestamp;horaire:=civil AT TIME ZONE 'Europe/Paris';
 IF horaire AT TIME ZONE 'Europe/Paris'<>civil OR (horaire-interval '1 hour') AT TIME ZONE 'Europe/Paris'=civil OR (horaire+interval '1 hour') AT TIME ZONE 'Europe/Paris'=civil THEN RETURN jsonb_build_object('code','HEURE_A_REVOIR');END IF;
 dep:=((ctx->>'date_depot')||' '||(ctx->>'heure_depot'))::timestamp AT TIME ZONE 'Europe/Paris';
 precedent:=((ctx->>'date_fin')||' '||(ctx->>'heure_fin'))::timestamp AT TIME ZONE 'Europe/Paris';
 IF horaire<=dep OR horaire<=clock_timestamp() OR horaire>=precedent THEN RETURN jsonb_build_object('code','DATE_INVALIDE');END IF;
 SELECT * INTO r FROM private.hc_stockage_lot_retraits_v226 WHERE client_id=p_client_id AND devis_id::text=ctx->>'devis_id' AND vehicule=p_vehicule AND decision IS NULL;
 IF FOUND THEN RETURN jsonb_build_object('code',CASE WHEN r.date_souhaitee=p_date AND r.heure_souhaitee=p_heure AND r.empreinte=p_empreinte THEN 'DEJA_DEMANDEE' ELSE 'DEMANDE_EN_COURS' END,'id',r.id);END IF;
 INSERT INTO private.hc_stockage_lot_retraits_v226(client_id,devis_id,vehicule,empreinte,date_avant,heure_avant,date_souhaitee,heure_souhaitee,auteur)
 VALUES(p_client_id,(ctx->>'devis_id')::uuid,p_vehicule,p_empreinte,(ctx->>'date_fin')::date,ctx->>'heure_fin',p_date,p_heure,auth.uid()) RETURNING id INTO i;
 RETURN jsonb_build_object('code','DEMANDE_ENREGISTREE','id',i);
END $$;

CREATE FUNCTION public.hc_stockage_lot_retrait_decider_v226(p_id uuid,p_decision text,p_disponibilite boolean,p_motif text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r private.hc_stockage_lot_retraits_v226%rowtype; ctx jsonb; raison text:=btrim(coalesce(p_motif,''));
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Administration requise' USING errcode='42501';END IF;
 SELECT * INTO r FROM private.hc_stockage_lot_retraits_v226 WHERE id=p_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','INTROUVABLE');END IF;
 PERFORM 1 FROM public.clients WHERE id=r.client_id FOR UPDATE;
 PERFORM 1 FROM public.vehicules WHERE id=r.vehicule AND dossier_id=r.client_id FOR UPDATE;
 SELECT * INTO r FROM private.hc_stockage_lot_retraits_v226 WHERE id=p_id FOR UPDATE;
 IF r.decision IS NOT NULL THEN RETURN jsonb_build_object('code','DEJA_TRAITEE');END IF;
 ctx:=private.hc_stockage_lot_contexte_v226(r.client_id,r.vehicule);
 IF ctx->>'code' IS DISTINCT FROM 'OK' OR ctx->>'scope_ouvert' IS DISTINCT FROM 'true' OR ctx->>'projection_autorisee' IS DISTINCT FROM 'true'
 OR ctx->>'empreinte' IS DISTINCT FROM r.empreinte OR ctx->>'devis_id' IS DISTINCT FROM r.devis_id::text OR ctx->>'vehicule' IS DISTINCT FROM r.vehicule::text
 OR ctx->>'date_fin' IS DISTINCT FROM r.date_avant::text OR ctx->>'heure_fin' IS DISTINCT FROM r.heure_avant
 THEN RETURN jsonb_build_object('code','DOSSIER_A_RECONTROLER');END IF;
 IF p_decision IS NULL OR p_decision NOT IN ('confirmee','refusee') OR char_length(raison) NOT BETWEEN 3 AND 300 THEN RETURN jsonb_build_object('code','MOTIF_REQUIS');END IF;
 IF p_decision='confirmee' THEN
  IF p_disponibilite IS DISTINCT FROM true THEN RETURN jsonb_build_object('code','DISPONIBILITE_A_CONFIRMER');END IF;
  IF ctx->>'couverture_ok' IS DISTINCT FROM 'true' THEN RETURN jsonb_build_object('code','COUVERTURE_A_VERIFIER');END IF;
  IF ctx->>'restitution_engagee'='true' THEN RETURN jsonb_build_object('code','RESTITUTION_DEJA_ENGAGEE');END IF;
  IF (r.date_souhaitee::text||' '||r.heure_souhaitee)::timestamp AT TIME ZONE 'Europe/Paris'<=clock_timestamp() THEN RETURN jsonb_build_object('code','DATE_INVALIDE');END IF;
  -- V226 ne touche aucune autre proposition. Tant qu'aucun moteur lot supplément n'est raccordé, tout conflit existant est refusé pour traitement humain.
  IF EXISTS(SELECT 1 FROM private.hc_stockage_prolongations_v1 p WHERE p.client_id=r.client_id AND p.devis_id=r.devis_id AND p.vehicule=r.vehicule AND private.hc_stockage_prolongation_etat_v1(p.id) IN ('proposee','acceptee'))
  THEN RETURN jsonb_build_object('code','PROLONGATION_A_TRAITER');END IF;
 END IF;
 UPDATE private.hc_stockage_lot_retraits_v226 SET decision=p_decision,decide_le=clock_timestamp(),decide_par=auth.uid(),motif=raison WHERE id=r.id AND decision IS NULL;
 RETURN jsonb_build_object('code',CASE WHEN p_decision='confirmee' THEN 'RETRAIT_CONFIRME' ELSE 'DEMANDE_REFUSEE' END,'vehicule',r.vehicule,'paiement','aucun_mouvement');
END $$;

CREATE FUNCTION private.hc_stockage_lot_effective_v226(cid uuid,vid uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE ctx jsonb;
BEGIN
 ctx:=private.hc_stockage_lot_contexte_v226(cid,vid);
 IF ctx->>'code' IS DISTINCT FROM 'OK' OR ctx->>'projection_autorisee' IS DISTINCT FROM 'true' OR ctx->>'decision_id' IS NULL THEN RETURN jsonb_build_object('code','PAS_AVENANT');END IF;
 RETURN jsonb_build_object('code','OK','id',ctx->>'decision_id','date_fin',ctx->>'date_fin','heure_fin',ctx->>'heure_fin');
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_lot_effective_v226(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.hc_stockage_lot_retrait_lire_v226(uuid,uuid),public.hc_stockage_lot_retrait_demander_v226(uuid,uuid,date,text,text),public.hc_stockage_lot_retrait_decider_v226(uuid,text,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_lot_retrait_lire_v226(uuid,uuid),public.hc_stockage_lot_retrait_demander_v226(uuid,uuid,date,text,text),public.hc_stockage_lot_retrait_decider_v226(uuid,text,boolean,text) TO authenticated;


CREATE FUNCTION public.hc_stockage_prolongation_projection_v3(p_client_id uuid, p_vehicule text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL OR (public.est_admin() IS DISTINCT FROM true AND
 NOT EXISTS(SELECT 1 FROM public.clients WHERE id=p_client_id AND auth_user_id=auth.uid()))
 THEN RETURN jsonb_build_object('code','NON_DISPONIBLE'); END IF;
 IF p_vehicule IS NULL OR p_vehicule !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('code','PAS_AVENANT'); END IF;
 -- V1 remains unchanged. Never mix the two scopes or cross vehicle identity.
 IF NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=p_client_id)
 AND EXISTS(SELECT 1 FROM private.hc_stockage_lot_scope_v226 s JOIN public.clients c ON c.id=s.client_id AND c.auth_user_id=s.owner_uid
   WHERE s.client_id=p_client_id AND s.vehicule=p_vehicule::uuid AND s.projection_autorisee AND coalesce(c.email,'') ~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$')
 THEN RETURN private.hc_stockage_lot_effective_v226(p_client_id,p_vehicule::uuid); END IF;
 RETURN private.hc_stockage_prolongation_effective_v1(p_client_id,p_vehicule::uuid);
END $function$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_projection_v3(uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_projection_v3(uuid,text) TO authenticated;


CREATE FUNCTION public.hc_mes_passages_stockage_v226()
 RETURNS TABLE(event_id text, dossier_reference text, jour date, heure text, etape text, marque_modele text, immatriculation text, statut text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare c public.clients%rowtype; d public.devis%rowtype; infos jsonb; vs jsonb; source jsonb; signature text;
begin
 if auth.uid() is null then return; end if;
 for c in select x.* from public.clients x
   where x.auth_user_id=auth.uid() and x.type_service='stockage'
   and coalesce(x.statut,'') not in ('annule','annulee')
 loop
  select * into d from public.devis x where x.client_id=c.id order by x.date_generation desc nulls last,x.id desc limit 1;
  if not found or d.statut is distinct from 'accepte' or d.paiement_statut is distinct from 'paye'
    or d.annule_le is not null or d.expire_le is not null
    or (d.version is not null and d.version_acceptee is not null and d.version<>d.version_acceptee)
  then continue; end if;
  if not exists(select 1 from private.validations_preparation_dossiers v where v.client_id=c.id and v.devis_id=d.id) then continue; end if;
  select coalesce(jsonb_agg(to_jsonb(i) order by i.cle),'[]'::jsonb) into infos from public.informations_demande(c.id) i;
  if jsonb_array_length(infos)=0 or exists(select 1 from jsonb_array_elements(infos) i where coalesce(i->>'statut','') not in ('fournie','validee')) then continue; end if;
  -- Same canonical source and signature; never return this source or private comments.
  select coalesce(jsonb_agg(case when v.restit_recuperation_client then to_jsonb(v) else to_jsonb(v)-'restit_recuperation_client' end order by position,id),'[]'::jsonb) into vs from public.vehicules v where v.dossier_id=c.id;
  source:=jsonb_build_object('client',to_jsonb(c)-'vue_admin_at'-'informations_confirmees_le'-'activite_demande_le',
      'vehicules',vs,'devis_id',to_jsonb(d.id),'point_remise','12 rue de l’Université, 93160 Noisy-le-Grand');
  signature:=md5(jsonb_build_object('dossier',md5(source::text),'devis',d.id,'version',d.version,'version_acceptee',d.version_acceptee,'prix',d.prix,'paiement',d.paiement_confirme_le,'informations',infos)::text);
  if not exists(select 1 from private.validations_preparation_dossiers v where v.client_id=c.id and v.devis_id=d.id and v.empreinte=signature) then continue; end if;
  return query
    with vehicles as (
      select v.id::text vehicule_id,v.marque_modele,v.immatriculation,v.livraison_apres_stockage,v.heure_recuperation_client
      from public.vehicules v where v.dossier_id=c.id
      union all select 'principal',c.marque_modele,c.immatriculation,null::boolean,null::text
      where not exists(select 1 from public.vehicules v where v.dossier_id=c.id)
    ), passages as (
      select 'client:'||c.id||':'||v.vehicule_id||':avant_stockage' as eid,c.stockage_date_debut as date_rdv,c.stockage_heure_entree::text as heure_rdv,'depot'::text as kind,v.marque_modele as modele,v.immatriculation as plaque
      from vehicles v where c.stockage_acheminement in ('depot_client','client')
      union all
      select 'client:'||c.id||':'||v.vehicule_id||':apres_stockage',coalesce((proj.val->>'date_fin')::date,c.stockage_date_fin),
      coalesce(proj.val->>'heure_fin',case when coalesce(c.nb_vehicules,c.stockage_nb_vehicules,(select count(*) from vehicles))>1 then v.heure_recuperation_client else c.stockage_heure_sortie::text end),'retrait',v.marque_modele,v.immatriculation
      from vehicles v cross join lateral (select public.hc_stockage_prolongation_projection_v3(c.id,v.vehicule_id) val) proj where v.livraison_apres_stockage is false or (v.livraison_apres_stockage is not true and c.stockage_sortie in ('recuperation_client','client'))
    )
    select p.eid,c.numero_client,p.date_rdv,left(p.heure_rdv,5),p.kind,p.modele,p.plaque,
      case when s.cles_effectuees_le is not null then 'terminee' else 'acceptee' end
      from passages p left join public.planning_passages_clients s on s.evenement=p.eid and s.client_id=c.id
      where p.date_rdv is not null and p.heure_rdv ~ '^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$';
 end loop;
end $function$;
REVOKE ALL ON FUNCTION public.hc_mes_passages_stockage_v226() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_mes_passages_stockage_v226() TO authenticated;


CREATE FUNCTION public.hc_planning_snapshot_v226()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 v_preps jsonb; v_clients jsonb; v_states jsonb; v_returns jsonb; v_passages jsonb;
 v_ids uuid[]; v_batch uuid[]; v_checks jsonb := '[]'::jsonb; i integer;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN
  RAISE EXCEPTION 'Accès réservé à HelixCar' USING errcode='42501';
 END IF;

 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'id',p.id,'client_id',p.client_id,'cle',p.cle,'empreinte',p.empreinte,'plan',p.plan,'mission_id',p.mission_id,
   'clients',CASE WHEN c.id IS NULL THEN NULL ELSE jsonb_build_object('numero_client',c.numero_client) END,
   'missions',CASE WHEN m.id IS NULL THEN NULL ELSE jsonb_build_object('reference_courte',m.reference_courte,'reference',m.reference,
      'statut',m.statut,'convoyeurs',CASE WHEN cv.id IS NULL THEN NULL ELSE jsonb_build_object('prenom',cv.prenom,'nom',cv.nom) END) END
 ) ORDER BY p.updated_at DESC),'[]'::jsonb) INTO v_preps
 FROM public.preparations_missions p
 LEFT JOIN public.clients c ON c.id=p.client_id
 LEFT JOIN public.missions m ON m.id=p.mission_id
 LEFT JOIN public.convoyeurs cv ON cv.id=m.convoyeur_id
 WHERE (m.statut IS NULL OR m.statut NOT IN ('annule','annulee'))
 AND (p.plan->>'kind' IN ('avant_stockage','apres_stockage')
  OR (jsonb_typeof(p.plan->'retour_helixcar')='object' AND p.plan->'mission'->>'restitution'='true'));

 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id',c.id,'numero_client',c.numero_client,'prenom',c.prenom,'nom',c.nom,'telephone',c.telephone,'societe',c.societe,
  'statut',c.statut,'type_service',c.type_service,'marque_modele',c.marque_modele,'immatriculation',c.immatriculation,
  'nb_vehicules',c.nb_vehicules,'stockage_nb_vehicules',c.stockage_nb_vehicules,'stockage_acheminement',c.stockage_acheminement,
  'stockage_sortie',c.stockage_sortie,'stockage_date_debut',c.stockage_date_debut,'stockage_date_fin',c.stockage_date_fin,
  'stockage_heure_entree',c.stockage_heure_entree,'stockage_heure_sortie',c.stockage_heure_sortie,
  'vehicules',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',v.id,'marque_modele',v.marque_modele,'immatriculation',v.immatriculation,
       'livraison_apres_stockage',v.livraison_apres_stockage,'heure_recuperation_client',v.heure_recuperation_client,
       'stockage_rdv_retrait',CASE WHEN proj.val->>'code'='OK' AND proj.val->>'date_fin' ~ '^\d{4}-\d{2}-\d{2}$' AND proj.val->>'heure_fin' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
       THEN jsonb_build_object('date',proj.val->>'date_fin','heure',proj.val->>'heure_fin') ELSE NULL END) ORDER BY v.position),'[]'::jsonb)
       FROM public.vehicules v
       LEFT JOIN LATERAL (SELECT public.hc_stockage_prolongation_projection_v3(c.id,v.id::text) val OFFSET 0) proj ON true
       WHERE v.dossier_id=c.id),
  'devis',(SELECT coalesce(jsonb_agg(jsonb_build_object('statut',d.statut,'paiement_statut',d.paiement_statut)),'[]'::jsonb)
       FROM public.devis d WHERE d.client_id=c.id)
 ) ORDER BY c.created_at DESC),'[]'::jsonb) INTO v_clients
 FROM public.clients c
 WHERE c.type_service='stockage' AND coalesce(c.statut,'') NOT IN ('annule','annulee')
 AND EXISTS(SELECT 1 FROM public.devis d WHERE d.client_id=c.id AND d.paiement_statut='paye' AND coalesce(d.statut,'') NOT IN ('annule','annulee','refuse'));

 SELECT coalesce(jsonb_agg(to_jsonb(s)),'[]'::jsonb) INTO v_states
 FROM public.planning_helixcar s WHERE s.preparation_id IN (SELECT (e->>'id')::uuid FROM jsonb_array_elements(v_preps)e);
 SELECT coalesce(jsonb_agg(to_jsonb(s)),'[]'::jsonb) INTO v_returns
 FROM public.planning_restitutions s WHERE s.preparation_id IN (SELECT (e->>'id')::uuid FROM jsonb_array_elements(v_preps)e);
 SELECT coalesce(jsonb_agg(to_jsonb(s)),'[]'::jsonb) INTO v_passages
 FROM public.planning_passages_clients s WHERE s.client_id IN (SELECT (e->>'id')::uuid FROM jsonb_array_elements(v_clients)e);

 SELECT coalesce(array_agg(DISTINCT id ORDER BY id),'{}'::uuid[]) INTO v_ids FROM (
  SELECT (e->>'client_id')::uuid id FROM jsonb_array_elements(v_preps)e
 UNION SELECT (e->>'id')::uuid FROM jsonb_array_elements(v_clients)e
 ) a WHERE id IS NOT NULL;
 i:=1;
 WHILE i<=cardinality(v_ids) LOOP
  v_batch:=v_ids[i:i+19];
  v_checks:=v_checks||public.hc_sources_planning_v159(v_batch);
  i:=i+20;
 END LOOP;
 RETURN jsonb_build_object('preparations',v_preps,'clients',v_clients,'states',v_states,'returns',v_returns,'passages',v_passages,'checks',v_checks);
END $function$;
REVOKE ALL ON FUNCTION public.hc_planning_snapshot_v226() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_planning_snapshot_v226() TO authenticated;


CREATE OR REPLACE FUNCTION private.hc_contexte_stockage_direct_v97(p_devis_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.devis%rowtype; ctx jsonb; c jsonb; vs jsonb; v jsonb; e jsonb:='[]'; ev text; dep text; ret text;
 dday text; rday text; hd text; hr text; hd_at timestamptz; hr_at timestamptz; nb integer; proj jsonb;
begin
 if auth.uid() is null or not public.est_admin() then return jsonb_build_object('code','ACCES_REFUSE'); end if;
 select * into d from public.devis where id=p_devis_id;
 if not found or private.hc_mode_paiement_devis(d.id) is distinct from 'recette'
  or not exists(select 1 from public.paiement_evenements pe where pe.devis_id=d.id and pe.fournisseur='test'
    and pe.type='paiement_confirme' and pe.resultat in ('PAYE','DEJA_PAYE') and pe.montant=d.prix
    and upper(pe.devise)='EUR' and pe.detail->>'version'=d.version::text and pe.detail->>'simulation'='true')
  or exists(select 1 from public.paiement_evenements pe where pe.devis_id=d.id and pe.fournisseur='stripe' and pe.detail->>'livemode'='true')
  or not exists(select 1 from private.hc_stockage_direct_scope_v97 s join public.clients cl on cl.id=s.client_id
    where s.devis_id=p_devis_id and s.client_id=d.client_id and s.actif and s.expire_at>now() and lower(cl.email)=lower(s.email)
    and s.email ~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$')
 then return jsonb_build_object('code','RECETTE_NON_AUTORISEE'); end if;
 ctx:=private.contexte_validation_preparation(d.client_id);
 if ctx->>'code' is distinct from 'A_VALIDER' or ctx->>'devis_id' is distinct from p_devis_id::text
    or not exists(select 1 from private.validations_preparation_dossiers a where a.client_id=d.client_id and a.devis_id=d.id and a.empreinte=ctx->>'empreinte') then
    return jsonb_build_object('code','DOSSIER_NON_VALIDE');
 end if;
 c:=ctx->'source'->'client'; vs:=ctx->'source'->'vehicules';
 if c->>'type_service' is distinct from 'stockage' or coalesce(c->>'statut','') in ('annule','annulee')
   or coalesce(c->>'stockage_acheminement','') not in ('depot_client','client')
   or coalesce(c->>'stockage_sortie','') not in ('recuperation_client','client')
   or exists(select 1 from public.missions m where m.client_id=d.client_id)
   or exists(select 1 from public.preparations_missions p where p.client_id=d.client_id)
 then return jsonb_build_object('code','NON_STOCKAGE_DIRECT'); end if;
 if jsonb_typeof(vs) is distinct from 'array' or jsonb_array_length(vs)=0 then
    if coalesce((c->>'nb_vehicules')::int,(c->>'stockage_nb_vehicules')::int,1)<>1 then return jsonb_build_object('code','VEHICULES_A_PRECISER');end if;
    vs:=jsonb_build_array(jsonb_build_object('id','principal'));
 end if;
 nb:=jsonb_array_length(vs);
 if nb<>coalesce((c->>'nb_vehicules')::int,(c->>'stockage_nb_vehicules')::int,nb) then return jsonb_build_object('code','VEHICULES_A_PRECISER');end if;
 dday:=c->>'stockage_date_debut';rday:=c->>'stockage_date_fin';hd:=left(c->>'stockage_heure_entree',5);
 for v in select value from jsonb_array_elements(vs) loop
   if coalesce(v->>'livraison_apres_stockage','false')='true' or coalesce(v->>'restitution_concernee','false')='true' then return jsonb_build_object('code','NON_STOCKAGE_DIRECT');end if;
   ev:=v->>'id'; if nullif(ev,'') is null then return jsonb_build_object('code','VEHICULES_A_PRECISER');end if;
   rday:=c->>'stockage_date_fin'; hr:=left(case when nb>1 then v->>'heure_recuperation_client' else c->>'stockage_heure_sortie' end,5);
   proj:=public.hc_stockage_prolongation_projection_v3(d.client_id,ev);
   IF proj->>'code'='OK' THEN rday:=proj->>'date_fin'; hr:=proj->>'heure_fin'; END IF;
   if dday is null or rday is null or hd is null or hr is null or dday !~ '^\d{4}-\d{2}-\d{2}$' or rday !~ '^\d{4}-\d{2}-\d{2}$' or hd !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or hr !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then return jsonb_build_object('code','HORAIRES_A_PRECISER');end if;
   begin hd_at:=(dday||' '||hd)::timestamp at time zone 'Europe/Paris';hr_at:=(rday||' '||hr)::timestamp at time zone 'Europe/Paris';
   exception when others then return jsonb_build_object('code','HORAIRES_A_PRECISER');end;
   if hr_at<=hd_at then return jsonb_build_object('code','HORAIRES_INCOHERENTS');end if;
   dep:='client:'||d.client_id||':'||ev||':avant_stockage'; ret:='client:'||d.client_id||':'||ev||':apres_stockage';
   e:=e||jsonb_build_array(jsonb_build_object('evenement',dep,'vehicule',ev,'etape','depot','horaire',hd_at),jsonb_build_object('evenement',ret,'vehicule',ev,'etape','retrait','horaire',hr_at));
 end loop;
 if jsonb_array_length(e)<>(select count(distinct value->>'evenement') from jsonb_array_elements(e)) then return jsonb_build_object('code','VEHICULES_A_PRECISER');end if;
 return jsonb_build_object('code','OK','client_id',d.client_id,'devis_id',d.id,'empreinte',ctx->>'empreinte','passages',e);
end $function$;

CREATE OR REPLACE FUNCTION private.hc_edl_stockage_context_v153(p_client uuid, p_event text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s private.hc_edl_stockage_scope_v153%rowtype; ctx jsonb; c jsonb; vs jsonb; v jsonb; p public.preparations_missions%rowtype;
 phase text; lot text:='principal'; vid text; civil text; at_time timestamptz; car jsonb; incoming boolean; m jsonb; proj jsonb;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'ACCES_REFUSE' using errcode='42501';end if;
 select * into s from private.hc_edl_stockage_scope_v153 where client_id=p_client and actif and expire_at>clock_timestamp();
 if not found then return jsonb_build_object('code','NON_CIBLE');end if;
 ctx:=private.contexte_validation_preparation(p_client);
 if ctx->>'code' is distinct from 'A_VALIDER' or ctx->>'devis_id' is distinct from s.devis_id::text or ctx->>'empreinte' is distinct from s.empreinte or not exists(
 select 1 from private.validations_preparation_dossiers d where d.client_id=p_client and d.devis_id=s.devis_id and d.empreinte=s.empreinte) then
 return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 c:=ctx->'source'->'client';vs:=ctx->'source'->'vehicules';
 if coalesce(lower(c->>'email'),'') !~ '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 or private.hc_mode_paiement_devis(s.devis_id) is distinct from 'recette' then return jsonb_build_object('code','RECETTE_NON_AUTORISEE');end if;
 if coalesce(c->>'statut','') in ('annule','annulee') then return jsonb_build_object('code','DOSSIER_ANNULE');end if;
 if jsonb_typeof(vs) is distinct from 'array' or jsonb_array_length(vs)=0 then
  if coalesce((c->>'nb_vehicules')::int,(c->>'stockage_nb_vehicules')::int,1)<>1 then return jsonb_build_object('code','VEHICULES_A_PRECISER');end if;vs:=jsonb_build_array(c||jsonb_build_object('id','principal'));end if;
 if jsonb_array_length(vs)<>coalesce((c->>'nb_vehicules')::int,(c->>'stockage_nb_vehicules')::int,jsonb_array_length(vs)) then return jsonb_build_object('code','VEHICULES_A_PRECISER');end if;
 if p_event ~ '^client:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}:(principal|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}):(avant_stockage|apres_stockage)$' then
 if split_part(p_event,':',2)<>p_client::text or c->>'type_service' is distinct from 'stockage' then return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 vid:=split_part(p_event,':',3);select value into v from jsonb_array_elements(vs) where value->>'id'=vid;
 if not found then return jsonb_build_object('code','VEHICULE_INCONNU');end if;
 incoming:=split_part(p_event,':',4)='avant_stockage';
 if incoming then
 if coalesce(c->>'stockage_acheminement','') not in ('depot_client','client') then return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 civil:=(c->>'stockage_date_debut')||'T'||left(c->>'stockage_heure_entree',5);
 else
 if (coalesce(v->>'livraison_apres_stockage','false')='false' and (coalesce(v->>'livraison_apres_stockage','')='false' or coalesce(c->>'stockage_sortie','') in ('recuperation_client','client'))) is not true then
 return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 civil:=(c->>'stockage_date_fin')||'T'||left(case when jsonb_array_length(vs)>1 then v->>'heure_recuperation_client' else c->>'stockage_heure_sortie' end,5);
 proj:=public.hc_stockage_prolongation_projection_v3(p_client,vid); IF proj->>'code'='OK' THEN civil:=(proj->>'date_fin')||'T'||(proj->>'heure_fin'); END IF;
 end if;
 car:=jsonb_build_object('modele',v->>'marque_modele','plaque',v->>'immatriculation','vin',v->>'vin');
 elsif p_event ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}(:retour_reception|:retour_remise)?$' then
 -- Pas de rapprochement à partir seulement d'une plaque ou d'une mission.
 select * into p from public.preparations_missions where id=split_part(p_event,':',1)::uuid and client_id=p_client and devis_id=s.devis_id;
 if not found or p.empreinte is distinct from ctx->'source'->>'empreinte' or exists(select 1 from public.missions where id=p.mission_id and statut in ('annule','annulee')) then return jsonb_build_object('code','PREPARATION_A_REVALIDER');end if;
 vid:=coalesce(p.plan->>'vehicule_id','principal');
 select value into v from jsonb_array_elements(vs) where value->>'id'=vid;
 if not found then return jsonb_build_object('code','VEHICULE_INCONNU');end if;
 m:=p.plan->'mission';
 if split_part(p_event,':',2) in ('retour_reception','retour_remise') then
 if jsonb_typeof(p.plan->'retour_helixcar') is distinct from 'object' or coalesce(m->>'restitution','false')<>'true' or (split_part(p_event,':',2)='retour_remise' and coalesce(p.plan->'retour_helixcar'->>'transfert','false')='true') then return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 incoming:=split_part(p_event,':',2)='retour_reception';lot:='retour';
 civil:=p.plan->>split_part(p_event,':',2);
 car:=jsonb_build_object('modele',m->>'restit_marque_modele','plaque',m->>'restit_immatriculation','vin',m->>'restit_vin');
 elsif p.plan->>'kind' in ('avant_stockage','apres_stockage') then
 incoming:=p.plan->>'kind'='avant_stockage';civil:=m->>case when incoming then 'date_livraison' else 'date_prise_en_charge' end;
 if coalesce(p.plan->>'restitution_secondaire','false')='true' then lot:='retour';end if;
 car:=jsonb_build_object('modele',m->>'marque_modele','plaque',m->>'immatriculation','vin',m->>'vin');
 else return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 else return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 if civil is null or civil !~ '^\d{4}-\d{2}-\d{2}[T ]([01]\d|2[0-3]):[0-5]\d(:[0-5]\d(\.\d+)?)?$' then return jsonb_build_object('code','HORAIRE_A_PRECISER');end if;
 begin at_time:=civil::timestamp at time zone 'Europe/Paris';exception when others then return jsonb_build_object('code','HORAIRE_A_PRECISER');end;
 if nullif(trim(car->>'modele'),'') is null or nullif(trim(car->>'plaque'),'') is null or nullif(trim(car->>'vin'),'') is null then return jsonb_build_object('code','VEHICULE_A_PRECISER');end if;
 phase:=case when incoming then 'reception' else 'restitution' end;
 return jsonb_build_object('code','OK','client_id',p_client,'devis_id',s.devis_id,'empreinte',s.empreinte,'evenement',p_event,
 'vehicule',vid,'lot',lot,'phase',phase,'horaire',at_time,'identite_vehicule',car,'reference',c->>'numero_client','recette',true);
end $function$;

CREATE OR REPLACE FUNCTION private.hc_remise_stockage_context_v154(p_client uuid, p_event text, p_admin boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s private.hc_remise_stockage_scope_v154%rowtype; edscope private.hc_edl_stockage_scope_v153%rowtype;
 c public.clients%rowtype; d public.devis%rowtype; infos jsonb; vs jsonb; source jsonb; empreinte_source text; signature text;
 p public.preparations_missions%rowtype; v jsonb; vid text; civil text; at_time timestamptz; car jsonb; m jsonb; proj jsonb;
begin
 if auth.uid() is null or (p_admin and not public.est_admin()) then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 select * into c from public.clients where id=p_client for update;
 if not found or (not p_admin and c.auth_user_id is distinct from auth.uid()) then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 select * into s from private.hc_remise_stockage_scope_v154 where client_id=p_client and evenement=p_event and actif and expire_at>clock_timestamp();
 if not found or c.auth_user_id is null or coalesce(lower(c.email),'') !~ '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$' or coalesce(c.statut,'') in ('annule','annulee') then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 select * into edscope from private.hc_edl_stockage_scope_v153 where client_id=p_client and devis_id=s.devis_id and empreinte=s.empreinte and actif and expire_at>clock_timestamp();
 if not found then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 select * into d from public.devis where client_id=p_client order by date_generation desc nulls last,id desc limit 1 for share;
 if not found or d.id<>s.devis_id or d.statut is distinct from 'accepte' or d.paiement_statut is distinct from 'paye' or d.annule_le is not null or d.expire_le is not null
 or (d.version is not null and d.version_acceptee is not null and d.version<>d.version_acceptee)
 or private.hc_mode_paiement_devis(d.id) is distinct from 'recette' then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 select coalesce(jsonb_agg(to_jsonb(i) order by i.cle),'[]') into infos from public.informations_demande(c.id) i;
 if jsonb_array_length(infos)=0 or exists(select 1 from jsonb_array_elements(infos) i where coalesce(i->>'statut','') not in ('fournie','validee')) then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 select coalesce(jsonb_agg(case when vv.restit_recuperation_client then to_jsonb(vv) else to_jsonb(vv)-'restit_recuperation_client' end order by position,id),'[]') into vs from public.vehicules vv where dossier_id=c.id;
 source:=jsonb_build_object('client',to_jsonb(c)-'vue_admin_at'-'informations_confirmees_le'-'activite_demande_le','vehicules',vs,'devis_id',to_jsonb(d.id),'point_remise','12 rue de l’Université, 93160 Noisy-le-Grand');
 empreinte_source:=md5(source::text);
 signature:=md5(jsonb_build_object('dossier',empreinte_source,'devis',d.id,'version',d.version,'version_acceptee',d.version_acceptee,'prix',d.prix,'paiement',d.paiement_confirme_le,'informations',infos)::text);
 if signature<>s.empreinte or not exists(select 1 from private.validations_preparation_dossiers a where a.client_id=c.id and a.devis_id=d.id and a.empreinte=signature) then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 if jsonb_array_length(vs)=0 then
 if coalesce(c.nb_vehicules,c.stockage_nb_vehicules,1)<>1 then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 vs:=jsonb_build_array(to_jsonb(c)||jsonb_build_object('id','principal'));end if;
 if jsonb_array_length(vs)<>coalesce(c.nb_vehicules,c.stockage_nb_vehicules,jsonb_array_length(vs)) then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 if p_event ~ '^client:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}:(principal|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}):apres_stockage$' then
 if c.type_service is distinct from 'stockage' or split_part(p_event,':',2)<>c.id::text then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 vid:=split_part(p_event,':',3);select value into v from jsonb_array_elements(vs) where value->>'id'=vid;
 if not found or ((coalesce(v->>'livraison_apres_stockage','false')='false') and (coalesce(v->>'livraison_apres_stockage','')='false' or coalesce(c.stockage_sortie,'') in ('recuperation_client','client'))) is not true then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 civil:=c.stockage_date_fin::text||'T'||left(case when jsonb_array_length(vs)>1 then v->>'heure_recuperation_client' else c.stockage_heure_sortie::text end,5);
 proj:=public.hc_stockage_prolongation_projection_v3(p_client,vid); IF proj->>'code'='OK' THEN civil:=(proj->>'date_fin')||'T'||(proj->>'heure_fin'); END IF;
 car:=jsonb_build_object('modele',v->>'marque_modele','plaque',v->>'immatriculation','vin',v->>'vin');
 -- L'action historique de clés ne doit pas être rejouée ou réinterprétée.
 elsif p_event ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}:retour_remise$' then
 select * into p from public.preparations_missions where id=split_part(p_event,':',1)::uuid and client_id=c.id and devis_id=d.id;
 if not found or p.empreinte is distinct from empreinte_source or jsonb_typeof(p.plan->'retour_helixcar') is distinct from 'object' or coalesce(p.plan->'retour_helixcar'->>'transfert','false')='true' or coalesce(p.plan->'mission'->>'restitution','false')<>'true'
 or exists(select 1 from public.missions where id=p.mission_id and statut in ('annule','annulee')) then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 vid:=coalesce(p.plan->>'vehicule_id','principal');
 if not exists(select 1 from jsonb_array_elements(vs) where value->>'id'=vid) then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 civil:=p.plan->>'retour_remise';m:=p.plan->'mission';
 car:=jsonb_build_object('modele',m->>'restit_marque_modele','plaque',m->>'restit_immatriculation','vin',m->>'restit_vin');
 else return jsonb_build_object('code','NON_DISPONIBLE');end if;
 if civil is null or civil !~ '^\d{4}-\d{2}-\d{2}[T ]([01]\d|2[0-3]):[0-5]\d(:[0-5]\d(\.\d+)?)?$'
 or nullif(trim(car->>'modele'),'') is null or nullif(trim(car->>'plaque'),'') is null or nullif(trim(car->>'vin'),'') is null then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 begin at_time:=civil::timestamp at time zone 'Europe/Paris';exception when others then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end;
 return jsonb_build_object('code','OK','client_id',c.id,'devis_id',d.id,'empreinte',signature,'evenement',p_event,
 'vehicule',vid,'horaire',at_time,'identite_vehicule',car,'reference',c.numero_client,'titulaire',c.auth_user_id,'nom_titulaire',concat_ws(' ',c.prenom,c.nom),
 'passage_historique',case when p_event like 'client:%' then exists(select 1 from public.planning_passages_clients k where k.evenement=p_event and k.client_id=c.id and k.cles_effectuees_le is not null)
 else exists(select 1 from public.planning_restitutions k where k.preparation_id=p.id and k.remise_effectuee_le is not null) end);
end $function$;

-- UI: only exact owner or admin can display an enrolled dossier, and only QA scope vehicles.
CREATE FUNCTION public.hc_stockage_lot_liste_v226(p_client_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r record; rows jsonb:='[]'; is_admin boolean:=public.est_admin(); ctx jsonb;
BEGIN
 IF auth.uid() IS NULL OR (is_admin IS TRUE AND p_client_id IS NULL) OR
 (is_admin IS DISTINCT FROM true AND p_client_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.clients WHERE id=p_client_id AND auth_user_id=auth.uid()))
 THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 FOR r IN SELECT s.client_id,s.vehicule,v.marque_modele,v.immatriculation
 FROM private.hc_stockage_lot_scope_v226 s JOIN public.clients c ON c.id=s.client_id AND c.auth_user_id=s.owner_uid
 JOIN public.vehicules v ON v.id=s.vehicule AND v.dossier_id=c.id
 WHERE (p_client_id IS NULL OR s.client_id=p_client_id) AND (is_admin IS TRUE OR c.auth_user_id=auth.uid())
 AND coalesce(c.email,'') ~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 ORDER BY s.client_id,v.position,v.id LIMIT 100
 LOOP
  ctx:=public.hc_stockage_lot_retrait_lire_v226(r.client_id,r.vehicule);
  rows:=rows||jsonb_build_array(ctx||jsonb_build_object('client_id',r.client_id,'vehicule',r.vehicule,'modele',r.marque_modele,'immatriculation',r.immatriculation));
 END LOOP;
 RETURN rows;
END $$;
CREATE FUNCTION public.hc_stockage_lot_boite_admin_v226()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE rows jsonb;
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Administration requise' USING errcode='42501';END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.cree_le,r.id),'[]'::jsonb) INTO rows FROM(
  SELECT q.id,q.client_id,q.vehicule,q.date_souhaitee,q.heure_souhaitee,q.cree_le,c.numero_client AS reference,v.marque_modele AS modele,v.immatriculation
  FROM private.hc_stockage_lot_retraits_v226 q JOIN private.hc_stockage_lot_scope_v226 s ON s.client_id=q.client_id AND s.devis_id=q.devis_id AND s.vehicule=q.vehicule
  JOIN public.clients c ON c.id=q.client_id AND c.auth_user_id=s.owner_uid JOIN public.vehicules v ON v.id=q.vehicule AND v.dossier_id=c.id
  WHERE q.decision IS NULL AND s.expire_at>clock_timestamp() AND s.projection_autorisee AND coalesce(c.email,'') ~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
  ORDER BY q.cree_le,q.id LIMIT 100
 ) r;
 RETURN rows;
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_lot_liste_v226(uuid),public.hc_stockage_lot_boite_admin_v226() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_lot_liste_v226(uuid),public.hc_stockage_lot_boite_admin_v226() TO authenticated;


-- Candidate: one event per decision. Never send without exact open scope and current owner.
CREATE TABLE private.hc_stockage_lot_retrait_mails_v226(
 retrait_id uuid PRIMARY KEY REFERENCES private.hc_stockage_lot_retraits_v226(id),
 client_id uuid NOT NULL,devis_id uuid NOT NULL,vehicule uuid NOT NULL,
 snapshot jsonb NOT NULL,empreinte_envoi text NOT NULL,cree_le timestamptz NOT NULL DEFAULT clock_timestamp(),
 etat text NOT NULL DEFAULT 'pending' CHECK(etat IN ('pending','claimed','accepted','failed','ambiguous')),
 claim_token uuid,premier_essai timestamptz,fournisseur_id uuid,termine_le timestamptz,
 tentatives_dispatch integer NOT NULL DEFAULT 0 CHECK(tentatives_dispatch BETWEEN 0 AND 3),dernier_dispatch timestamptz,
 FOREIGN KEY(client_id,devis_id,vehicule) REFERENCES private.hc_stockage_lot_scope_v226(client_id,devis_id,vehicule)
);
ALTER TABLE private.hc_stockage_lot_retrait_mails_v226 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_stockage_lot_retrait_mails_v226 FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.hc_stockage_lot_mail_guard_v226(pid uuid)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r private.hc_stockage_lot_retraits_v226%rowtype;c public.clients%rowtype;d public.devis%rowtype;s private.hc_stockage_lot_scope_v226%rowtype;
 vs jsonb; infos jsonb; proof jsonb; latest uuid;
BEGIN
 SELECT * INTO r FROM private.hc_stockage_lot_retraits_v226 WHERE id=pid;
 IF NOT FOUND OR r.decision IS NULL THEN RETURN NULL;END IF;
 SELECT * INTO c FROM public.clients WHERE id=r.client_id;SELECT * INTO d FROM public.devis WHERE client_id=r.client_id ORDER BY date_generation DESC NULLS LAST,id DESC LIMIT 1;
 SELECT * INTO s FROM private.hc_stockage_lot_scope_v226 WHERE client_id=r.client_id AND devis_id=r.devis_id AND vehicule=r.vehicule AND owner_uid=c.auth_user_id AND projection_autorisee AND expire_at>clock_timestamp();
 IF NOT FOUND OR d.id IS DISTINCT FROM r.devis_id OR d.statut IS DISTINCT FROM 'accepte' OR d.paiement_statut IS DISTINCT FROM 'paye' OR d.version_acceptee IS DISTINCT FROM d.version OR d.annule_le IS NOT NULL OR d.expire_le IS NOT NULL
 OR private.hc_mode_paiement_devis(d.id) IS DISTINCT FROM 'recette' OR coalesce(c.email,'') !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$' OR NOT EXISTS(SELECT 1 FROM public.vehicules WHERE id=r.vehicule AND dossier_id=r.client_id)
 OR EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=r.client_id) THEN RETURN NULL;END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.position,x.id),'[]') INTO vs FROM public.vehicules x WHERE x.dossier_id=r.client_id;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.cle),'[]') INTO infos FROM public.demande_informations_manquantes x WHERE x.client_id=r.client_id;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.empreinte),'[]') INTO proof FROM private.validations_preparation_dossiers x WHERE x.client_id=r.client_id AND x.devis_id=r.devis_id;
 IF jsonb_array_length(proof)=0 THEN RETURN NULL;END IF;
 SELECT x.id INTO latest FROM private.hc_stockage_lot_retraits_v226 x WHERE x.client_id=r.client_id AND x.devis_id=r.devis_id AND x.vehicule=r.vehicule AND x.decision='confirmee' ORDER BY x.decide_le DESC,x.id DESC LIMIT 1;
 IF r.decision='confirmee' AND latest IS DISTINCT FROM r.id THEN RETURN NULL;END IF;
 RETURN md5(jsonb_build_object('client',to_jsonb(c)-'vue_admin_at'-'informations_confirmees_le'-'activite_demande_le','devis',jsonb_build_object('id',d.id,'reference',d.reference,'version',d.version,'version_acceptee',d.version_acceptee,'prix',d.prix,'paiement',d.paiement_confirme_le),'vehicules',vs,'infos',infos,'preuve',proof,'decison',to_jsonb(r),'derniere_confirmation',latest)::text);
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_lot_mail_guard_v226(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.hc_stockage_lot_retrait_enqueue_v226(pid uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r private.hc_stockage_lot_retraits_v226%rowtype;c public.clients%rowtype;d public.devis%rowtype;v public.vehicules%rowtype;ctx jsonb;g text;
BEGIN
 SELECT * INTO r FROM private.hc_stockage_lot_retraits_v226 WHERE id=pid;
 IF NOT FOUND OR r.decision IS NULL THEN RETURN false;END IF;
 SELECT * INTO c FROM public.clients WHERE id=r.client_id;SELECT * INTO d FROM public.devis WHERE id=r.devis_id AND client_id=r.client_id;SELECT * INTO v FROM public.vehicules WHERE id=r.vehicule AND dossier_id=r.client_id;
 ctx:=private.hc_stockage_lot_contexte_v226(r.client_id,r.vehicule);
 IF ctx->>'code' IS DISTINCT FROM 'OK' OR ctx->>'scope_ouvert' IS DISTINCT FROM 'true' OR ctx->>'projection_autorisee' IS DISTINCT FROM 'true'
 OR ctx->>'empreinte' IS DISTINCT FROM r.empreinte OR ctx->>'devis_id' IS DISTINCT FROM r.devis_id::text OR coalesce(c.email,'') !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR d.reference IS NULL OR v.id IS NULL OR nullif(btrim(coalesce(v.immatriculation,'')),'') IS NULL OR
 (r.decision='confirmee' AND ctx->>'decision_id' IS DISTINCT FROM r.id::text) OR
 (r.decision='refusee' AND (ctx->>'date_fin' IS DISTINCT FROM r.date_avant::text OR ctx->>'heure_fin' IS DISTINCT FROM r.heure_avant))
 THEN RETURN false;END IF;
 g:=private.hc_stockage_lot_mail_guard_v226(pid); IF g IS NULL THEN RETURN false;END IF;
 INSERT INTO private.hc_stockage_lot_retrait_mails_v226(retrait_id,client_id,devis_id,vehicule,snapshot,empreinte_envoi)
 VALUES(r.id,r.client_id,r.devis_id,r.vehicule,jsonb_build_object('email',c.email,'prenom',split_part(btrim(coalesce(c.prenom,'')),' ',1),'reference',d.reference,
 'depot',c.stockage_date_debut,'heure_depot',left(c.stockage_heure_entree::text,5),'ancienne',r.date_avant,'heure_ancienne',r.heure_avant,'nouvelle',r.date_souhaitee,'heure_nouvelle',r.heure_souhaitee,
 'decision',r.decision,'motif',r.motif,'recette',true,'vehicule',jsonb_build_object('id',v.id,'modele',left(coalesce(v.marque_modele,''),100),'immatriculation',left(v.immatriculation,30))),g)
 ON CONFLICT DO NOTHING;RETURN FOUND;
END $$;
CREATE FUNCTION private.hc_stockage_lot_retrait_trigger_v226()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN IF new.decision IS NOT NULL AND old.decision IS NULL THEN PERFORM private.hc_stockage_lot_retrait_enqueue_v226(new.id);END IF;RETURN new;END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_lot_retrait_enqueue_v226(uuid),private.hc_stockage_lot_retrait_trigger_v226() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER hc_stockage_lot_retrait_mail_v226 AFTER UPDATE OF decision ON private.hc_stockage_lot_retraits_v226 FOR EACH ROW EXECUTE FUNCTION private.hc_stockage_lot_retrait_trigger_v226();

CREATE FUNCTION public.hc_stockage_lot_retrait_mail_claim_v226(p_id uuid,p_actor uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m private.hc_stockage_lot_retrait_mails_v226%rowtype;r private.hc_stockage_lot_retraits_v226%rowtype;c public.clients%rowtype;g text;token uuid:=gen_random_uuid();
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 SELECT * INTO m FROM private.hc_stockage_lot_retrait_mails_v226 WHERE retrait_id=p_id FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','ABSENT');END IF;
 IF m.etat<>'pending' THEN RETURN jsonb_build_object('code',upper(m.etat));END IF;
 SELECT * INTO r FROM private.hc_stockage_lot_retraits_v226 WHERE id=p_id;
 SELECT * INTO c FROM public.clients WHERE id=m.client_id;
 IF r.decision IS NULL OR r.decide_par IS DISTINCT FROM p_actor OR NOT EXISTS(SELECT 1 FROM public.admins WHERE auth_user_id=p_actor AND actif)
 OR r.vehicule IS DISTINCT FROM m.vehicule OR r.client_id IS DISTINCT FROM m.client_id OR r.devis_id IS DISTINCT FROM m.devis_id
 OR m.snapshot->>'decision' IS DISTINCT FROM r.decision OR m.snapshot->'vehicule'->>'id' IS DISTINCT FROM r.vehicule::text OR c.email IS DISTINCT FROM m.snapshot->>'email'
 THEN RETURN jsonb_build_object('code','NON_AUTORISE');END IF;
 g:=private.hc_stockage_lot_mail_guard_v226(p_id);
 IF g IS NULL OR g IS DISTINCT FROM m.empreinte_envoi THEN RETURN jsonb_build_object('code','NON_AUTORISE');END IF;
 UPDATE private.hc_stockage_lot_retrait_mails_v226 SET etat='claimed',claim_token=token,premier_essai=clock_timestamp() WHERE retrait_id=p_id;
 RETURN jsonb_build_object('code','CLAIMED','token',token,'snapshot',m.snapshot);
END $$;
CREATE FUNCTION public.hc_stockage_lot_retrait_mail_finish_v226(p_id uuid,p_token uuid,p_etat text,p_provider uuid DEFAULT NULL)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 IF p_etat NOT IN ('accepted','failed','ambiguous') OR (p_etat='accepted') IS DISTINCT FROM (p_provider IS NOT NULL) THEN RETURN false;END IF;
 UPDATE private.hc_stockage_lot_retrait_mails_v226 SET etat=p_etat,fournisseur_id=p_provider,termine_le=clock_timestamp() WHERE retrait_id=p_id AND claim_token=p_token AND etat='claimed';
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_lot_retrait_mail_claim_v226(uuid,uuid),public.hc_stockage_lot_retrait_mail_finish_v226(uuid,uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_lot_retrait_mail_claim_v226(uuid,uuid),public.hc_stockage_lot_retrait_mail_finish_v226(uuid,uuid,text,uuid) TO service_role;


CREATE OR REPLACE FUNCTION public.hc_stockage_lot_retrait_lire_v226(p_client_id uuid,p_vehicule uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE ctx jsonb; hist jsonb;
BEGIN
 IF auth.uid() IS NULL OR (public.est_admin() IS DISTINCT FROM true AND NOT EXISTS(SELECT 1 FROM public.clients WHERE id=p_client_id AND auth_user_id=auth.uid())) THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 ctx:=private.hc_stockage_lot_contexte_v226(p_client_id,p_vehicule);
 IF ctx->>'code' IS DISTINCT FROM 'OK' THEN RETURN ctx;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',r.id,'vehicule',r.vehicule,'date_avant',r.date_avant,'heure_avant',r.heure_avant,
  'date_souhaitee',r.date_souhaitee,'heure_souhaitee',r.heure_souhaitee,'decision',coalesce(r.decision,'en_attente'),'motif',r.motif,'decide_le',r.decide_le,'mail_etat',CASE WHEN public.est_admin() IS TRUE THEN coalesce(m.etat,'absent') ELSE NULL END)
 ORDER BY r.cree_le DESC,r.id DESC),'[]'::jsonb) INTO hist FROM private.hc_stockage_lot_retraits_v226 r LEFT JOIN private.hc_stockage_lot_retrait_mails_v226 m ON m.retrait_id=r.id WHERE r.client_id=p_client_id AND r.vehicule=p_vehicule AND r.devis_id::text=ctx->>'devis_id';
 RETURN ctx||jsonb_build_object('historique',hist);
END $$;


-- Prepared only. Existing cron stays unchanged until endpoint and UI are tested.
CREATE FUNCTION private.hc_stockage_lot_retrait_mail_pump_v226()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE z record;t text;n integer:=0;
BEGIN
 UPDATE private.hc_stockage_lot_retrait_mails_v226 SET etat='ambiguous',termine_le=clock_timestamp()
 WHERE etat='claimed' AND premier_essai<clock_timestamp()-interval '5 minutes';
 SELECT decrypted_secret INTO t FROM vault.decrypted_secrets WHERE name='hc_email_recette_worker_token_v44';
 IF t IS NULL OR t !~ '^[a-f0-9]{64}$' THEN RETURN 0;END IF;
 FOR z IN
 SELECT m.retrait_id,q.decide_par actor
 FROM private.hc_stockage_lot_retrait_mails_v226 m
 JOIN private.hc_stockage_lot_retraits_v226 q ON q.id=m.retrait_id AND q.decision IN ('confirmee','refusee')
 JOIN private.hc_stockage_lot_scope_v226 sc ON sc.client_id=m.client_id AND sc.devis_id=m.devis_id AND sc.vehicule=m.vehicule AND sc.projection_autorisee AND sc.expire_at>clock_timestamp()
 JOIN public.clients c ON c.id=m.client_id AND c.auth_user_id=sc.owner_uid AND c.email=m.snapshot->>'email' AND c.email ~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 WHERE m.etat='pending' AND m.tentatives_dispatch<3 AND (m.dernier_dispatch IS NULL OR m.dernier_dispatch<clock_timestamp()-interval '1 minute')
 AND private.hc_stockage_lot_mail_guard_v226(m.retrait_id)=m.empreinte_envoi
 ORDER BY m.cree_le LIMIT 4 FOR UPDATE OF m SKIP LOCKED
 LOOP
 PERFORM net.http_post(url:='https://zsetmqnmmupqbkgqbjbo.supabase.co/functions/v1/helixcar-stockage-avenant-mail-v216',
 body:=jsonb_build_object('prolongation_id',z.retrait_id,'event','lot_early_decision','actor',z.actor),
 headers:=jsonb_build_object('Content-Type','application/json','x-hc-email-worker',t));
 UPDATE private.hc_stockage_lot_retrait_mails_v226 SET tentatives_dispatch=tentatives_dispatch+1,dernier_dispatch=clock_timestamp() WHERE retrait_id=z.retrait_id;
 n:=n+1;
 END LOOP;
 RETURN n;
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_lot_retrait_mail_pump_v226() FROM PUBLIC,anon,authenticated,service_role;
