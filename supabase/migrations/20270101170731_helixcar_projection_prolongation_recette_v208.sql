-- Recette ciblée, toute projection désactivée par défaut. Projection strictement en recette, dossier et devis autorisés,
-- jamais de changement du devis initial, jamais de paiement, pas de réutilisation d'EDL.
CREATE OR REPLACE FUNCTION private.hc_stockage_prolongation_effective_v1(cid uuid,vid uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE s private.hc_stockage_prolongation_scope_v1%rowtype;
 c public.clients%rowtype; d public.devis%rowtype; v public.vehicules%rowtype;
 a record; fp text; base_heure text;
BEGIN
 SELECT * INTO s FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=cid AND projection_autorisee;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','PROJECTION_INACTIVE'); END IF;
 SELECT * INTO c FROM public.clients WHERE id=cid;
 SELECT * INTO d FROM public.devis WHERE client_id=cid ORDER BY date_generation DESC NULLS LAST,id DESC LIMIT 1;
 SELECT * INTO v FROM public.vehicules WHERE id=vid AND dossier_id=cid;
 IF c.id IS NULL OR d.id IS DISTINCT FROM s.devis_id OR v.id IS NULL OR c.auth_user_id IS NULL
 OR coalesce(c.email,'') !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR c.type_service IS DISTINCT FROM 'stockage' OR coalesce(c.statut,'') IN ('annule','annulee')
 OR c.stockage_acheminement NOT IN ('depot_client','client') OR c.stockage_sortie NOT IN ('recuperation_client','client')
 OR c.stockage_acheminement IS NULL OR c.stockage_sortie IS NULL
 OR coalesce(v.livraison_apres_stockage,false) OR coalesce(v.restitution_concernee,false)
 OR (SELECT count(*) FROM public.vehicules WHERE dossier_id=cid)<>1
 OR coalesce(c.nb_vehicules,c.stockage_nb_vehicules,1)<>1
 OR d.statut IS DISTINCT FROM 'accepte' OR d.paiement_statut IS DISTINCT FROM 'paye'
 OR d.annule_le IS NOT NULL OR d.expire_le IS NOT NULL
 OR d.version_acceptee IS DISTINCT FROM d.version OR private.hc_mode_paiement_devis(d.id) IS DISTINCT FROM 'recette'
 THEN RETURN jsonb_build_object('code','AVENANT_A_RECONTROLER'); END IF;
 base_heure:=left(c.stockage_heure_sortie::text,5);
 fp:=md5(jsonb_build_object('client',c.id,'compte',c.auth_user_id,'devis',d.id,'version',d.version,'prix',d.prix,
 'paiement',d.paiement_confirme_le,'vehicule',v.id,'vin',v.vin,'plaque',v.immatriculation,'debut',c.stockage_date_debut,
 'fin',c.stockage_date_fin,'heure',base_heure,'cp',c.stockage_code_postal,'ville',c.stockage_ville)::text);
 SELECT p.id,p.empreinte,p.date_apres,p.heure_apres INTO a
 FROM private.hc_stockage_prolongations_v1 p
 JOIN private.hc_stockage_prolongation_decisions_v1 e ON e.prolongation_id=p.id AND e.decision='planifiee'
 WHERE p.client_id=cid AND p.devis_id=d.id AND p.vehicule=vid
 ORDER BY e.date DESC,e.id DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','PAS_AVENANT'); END IF;
 IF fp IS DISTINCT FROM a.empreinte THEN RETURN jsonb_build_object('code','AVENANT_A_RECONTROLER'); END IF;
 -- Lecture historique persistante après restitution et expiration de la fenêtre QA.
 RETURN jsonb_build_object('code','OK','id',a.id,'date_fin',a.date_apres,'heure_fin',a.heure_apres);
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_prolongation_effective_v1(uuid,uuid) FROM public,anon,authenticated;

CREATE OR REPLACE FUNCTION public.hc_stockage_prolongation_projection_v2(p_client_id uuid,p_vehicule text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR (public.est_admin() IS DISTINCT FROM true AND
 NOT EXISTS(SELECT 1 FROM public.clients WHERE id=p_client_id AND auth_user_id=auth.uid()))
 THEN RETURN jsonb_build_object('code','NON_DISPONIBLE'); END IF;
 IF p_vehicule IS NULL OR p_vehicule !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('code','PAS_AVENANT'); END IF;
 RETURN private.hc_stockage_prolongation_effective_v1(p_client_id,p_vehicule::uuid);
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_projection_v2(uuid,text) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_projection_v2(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.hc_stockage_prolongation_planifier_v2(p_id uuid,p_disponibilite_confirmee boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p private.hc_stockage_prolongations_v1%rowtype; s private.hc_stockage_prolongation_scope_v1%rowtype;
 ctx jsonb; ass jsonb; veh jsonb; a private.hc_stockage_assurance_declarations_v1%rowtype;
 r private.hc_stockage_assurance_controles_v1%rowtype; retr text;
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Accès administration requis' USING errcode='42501'; END IF;
 IF p_disponibilite_confirmee IS DISTINCT FROM true THEN RETURN jsonb_build_object('code','DISPONIBILITE_A_CONFIRMER'); END IF;
 SELECT * INTO p FROM private.hc_stockage_prolongations_v1 WHERE id=p_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','PROPOSITION_INCONNUE'); END IF;
 PERFORM 1 FROM public.clients WHERE id=p.client_id FOR UPDATE;
 SELECT * INTO s FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=p.client_id AND devis_id=p.devis_id FOR UPDATE;
 IF NOT FOUND OR NOT s.projection_autorisee OR s.expire_at<=clock_timestamp() THEN RETURN jsonb_build_object('code','RECETTE_FERMEE'); END IF;
 IF private.hc_stockage_prolongation_etat_v1(p.id)='planifiee' THEN RETURN jsonb_build_object('code','DEJA_PLANIFIEE'); END IF;
 IF private.hc_stockage_prolongation_etat_v1(p.id) IS DISTINCT FROM 'acceptee' THEN RETURN jsonb_build_object('code','ACCORD_CLIENT_REQUIS'); END IF;
 IF (p.date_apres::text||' '||p.heure_apres)::timestamp AT TIME ZONE 'Europe/Paris' <= clock_timestamp() THEN RETURN jsonb_build_object('code','PROPOSITION_CADUQUE'); END IF;
 ctx:=private.hc_stockage_prolongation_contexte_v1(p.client_id);
 IF ctx->>'code' IS DISTINCT FROM 'OK' OR ctx->>'empreinte' IS DISTINCT FROM p.empreinte OR ctx->>'vehicule' IS DISTINCT FROM p.vehicule::text
 OR ctx->>'date_fin' IS DISTINCT FROM p.date_avant::text OR ctx->>'heure_fin' IS DISTINCT FROM p.heure_avant
 OR private.hc_contexte_stockage_direct_v97(p.devis_id)->>'code' IS DISTINCT FROM 'OK'
 THEN RETURN jsonb_build_object('code','DOSSIER_A_RECONTROLER'); END IF;
 retr:=ctx->>'etape_retrait';
 -- Ni données existantes ni codes anciens ne sont réinterprétés.
 IF EXISTS(SELECT 1 FROM public.planning_passages_clients WHERE client_id=p.client_id AND evenement=retr AND cles_effectuees_le IS NOT NULL)
 OR EXISTS(SELECT 1 FROM private.hc_edl_stockage_v153 WHERE client_id=p.client_id AND evenement=retr)
 OR EXISTS(SELECT 1 FROM private.hc_remise_stockage_codes_v154 WHERE client_id=p.client_id AND evenement=retr)
 THEN RETURN jsonb_build_object('code','RESTITUTION_DEJA_ENGAGEE'); END IF;
 ass:=private.hc_stockage_assurance_contexte_v1(p.client_id);
 SELECT value INTO veh FROM jsonb_array_elements(coalesce(ass->'vehicules','[]')) WHERE value->>'vehicule'=p.vehicule::text;
 IF ass->>'code' IS DISTINCT FROM 'OK' OR ass->>'scope_ouverte' IS DISTINCT FROM 'true'
 OR private.hc_stockage_assurance_vehicule_ok_v162(p.client_id,ass,veh) IS DISTINCT FROM true
 THEN RETURN jsonb_build_object('code','COUVERTURE_A_VERIFIER'); END IF;
 SELECT * INTO a FROM private.hc_stockage_assurance_declarations_v1 WHERE client_id=p.client_id AND devis_id=p.devis_id AND vehicule=p.vehicule::text ORDER BY id DESC LIMIT 1;
 SELECT * INTO r FROM private.hc_stockage_assurance_controles_v1 WHERE declaration_id=a.id;
 IF NOT FOUND OR r.decision<>'valide' OR r.fin<p.date_apres OR r.fin IS NULL OR
 NOT EXISTS(SELECT 1 FROM private.hc_stockage_assurance_preuves_v166 WHERE declaration_id=a.id AND client_id=p.client_id AND devis_id=p.devis_id)
 THEN RETURN jsonb_build_object('code','COUVERTURE_PROLONGEE_INSUFFISANTE'); END IF;
 -- En recette seulement : aucun encaissement, facture ou prélèvement. Le supplément reste distinct.
 INSERT INTO private.hc_stockage_prolongation_decisions_v1(prolongation_id,decision,auteur,motif)
 VALUES(p.id,'planifiee',auth.uid(),'Recette : disponibilité confirmée ; contrôle assurance historique '||a.id||' ; supplément non encaissé.')
 ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','DEJA_PLANIFIEE'); END IF;
 RETURN jsonb_build_object('code','PLANIFIEE','date_fin',p.date_apres,'heure_fin',p.heure_apres,'montant_centimes',p.montant_centimes,'paiement','non_encaisse_recette');
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_planifier_v2(uuid,boolean) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_planifier_v2(uuid,boolean) TO authenticated;
CREATE OR REPLACE FUNCTION public.hc_mes_passages_stockage_v95()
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
      from vehicles v cross join lateral (select public.hc_stockage_prolongation_projection_v2(c.id,v.vehicule_id) val) proj where v.livraison_apres_stockage is false or (v.livraison_apres_stockage is not true and c.stockage_sortie in ('recuperation_client','client'))
    )
    select p.eid,c.numero_client,p.date_rdv,left(p.heure_rdv,5),p.kind,p.modele,p.plaque,
      case when s.cles_effectuees_le is not null then 'terminee' else 'acceptee' end
      from passages p left join public.planning_passages_clients s on s.evenement=p.eid and s.client_id=c.id
      where p.date_rdv is not null and p.heure_rdv ~ '^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$';
 end loop;
end $function$
;

CREATE OR REPLACE FUNCTION public.hc_planning_snapshot_v198()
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
  'stockage_sortie',c.stockage_sortie,'stockage_date_debut',c.stockage_date_debut,'stockage_date_fin',coalesce((proj.val->>'date_fin')::date,c.stockage_date_fin),
  'stockage_heure_entree',c.stockage_heure_entree,'stockage_heure_sortie',coalesce(proj.val->>'heure_fin',c.stockage_heure_sortie::text),
  'vehicules',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',v.id,'marque_modele',v.marque_modele,'immatriculation',v.immatriculation,
       'livraison_apres_stockage',v.livraison_apres_stockage,'heure_recuperation_client',v.heure_recuperation_client) ORDER BY v.position),'[]'::jsonb)
       FROM public.vehicules v WHERE v.dossier_id=c.id),
  'devis',(SELECT coalesce(jsonb_agg(jsonb_build_object('statut',d.statut,'paiement_statut',d.paiement_statut)),'[]'::jsonb)
       FROM public.devis d WHERE d.client_id=c.id)
 ) ORDER BY c.created_at DESC),'[]'::jsonb) INTO v_clients
 FROM public.clients c
 LEFT JOIN LATERAL (SELECT public.hc_stockage_prolongation_projection_v2(c.id,v.id::text) val FROM public.vehicules v WHERE v.dossier_id=c.id ORDER BY v.position,v.id LIMIT 1) proj ON true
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
END $function$
;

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
   proj:=public.hc_stockage_prolongation_projection_v2(d.client_id,ev);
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
end $function$
;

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
 proj:=public.hc_stockage_prolongation_projection_v2(p_client,vid); IF proj->>'code'='OK' THEN civil:=(proj->>'date_fin')||'T'||(proj->>'heure_fin'); END IF;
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
end $function$
;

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
 proj:=public.hc_stockage_prolongation_projection_v2(p_client,vid); IF proj->>'code'='OK' THEN civil:=(proj->>'date_fin')||'T'||(proj->>'heure_fin'); END IF;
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
end $function$
;
