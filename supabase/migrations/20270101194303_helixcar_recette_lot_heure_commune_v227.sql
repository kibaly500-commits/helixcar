CREATE OR REPLACE FUNCTION private.hc_stockage_lot_contexte_v226(cid uuid, vid uuid)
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
 base_heure:=left(coalesce(nullif(btrim(v.heure_recuperation_client),''),c.stockage_heure_sortie::text),5);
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

CREATE OR REPLACE FUNCTION public.hc_mes_passages_stockage_v226()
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
      coalesce(proj.val->>'heure_fin',case when coalesce(c.nb_vehicules,c.stockage_nb_vehicules,(select count(*) from vehicles))>1 then coalesce(nullif(btrim(v.heure_recuperation_client),''),case when c.stockage_sortie in ('recuperation_client','client') then c.stockage_heure_sortie::text end) else c.stockage_heure_sortie::text end),'retrait',v.marque_modele,v.immatriculation
      from vehicles v cross join lateral (select public.hc_stockage_prolongation_projection_v3(c.id,v.vehicule_id) val) proj where v.livraison_apres_stockage is false or (v.livraison_apres_stockage is not true and c.stockage_sortie in ('recuperation_client','client'))
    )
    select p.eid,c.numero_client,p.date_rdv,left(p.heure_rdv,5),p.kind,p.modele,p.plaque,
      case when s.cles_effectuees_le is not null then 'terminee' else 'acceptee' end
      from passages p left join public.planning_passages_clients s on s.evenement=p.eid and s.client_id=c.id
      where p.date_rdv is not null and p.heure_rdv ~ '^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$';
 end loop;
end $function$;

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
   rday:=c->>'stockage_date_fin'; hr:=left(case when nb>1 then coalesce(nullif(btrim(v->>'heure_recuperation_client'),''),case when c->>'stockage_sortie' in ('recuperation_client','client') then c->>'stockage_heure_sortie' end) else c->>'stockage_heure_sortie' end,5);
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
 civil:=(c->>'stockage_date_fin')||'T'||left(case when jsonb_array_length(vs)>1 then coalesce(nullif(btrim(v->>'heure_recuperation_client'),''),case when c->>'stockage_sortie' in ('recuperation_client','client') then c->>'stockage_heure_sortie' end) else c->>'stockage_heure_sortie' end,5);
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
 civil:=c.stockage_date_fin::text||'T'||left(case when jsonb_array_length(vs)>1 then coalesce(nullif(btrim(v->>'heure_recuperation_client'),''),case when c.stockage_sortie in ('recuperation_client','client') then c.stockage_heure_sortie::text end) else c.stockage_heure_sortie::text end,5);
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