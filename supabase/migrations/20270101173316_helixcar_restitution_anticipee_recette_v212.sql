-- Recette directe mono-véhicule. Demande de restitution plus tôt, sans débit ni remboursement.
CREATE TABLE private.hc_stockage_retrait_anticipe_v212(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),client_id uuid NOT NULL REFERENCES public.clients(id),
 devis_id uuid NOT NULL REFERENCES public.devis(id),vehicule uuid NOT NULL REFERENCES public.vehicules(id),empreinte text NOT NULL,
 date_avant date NOT NULL,heure_avant text NOT NULL,date_souhaitee date NOT NULL,heure_souhaitee text NOT NULL,
 auteur uuid NOT NULL,cree_le timestamptz NOT NULL DEFAULT now(),
 decision text CHECK(decision IN ('confirmee','refusee')),decide_le timestamptz,decide_par uuid,motif text,
 CHECK(heure_avant ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' AND heure_souhaitee ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
 CHECK((date_souhaitee::text||'T'||heure_souhaitee)<(date_avant::text||'T'||heure_avant)),
 CHECK((decision IS NULL AND decide_le IS NULL AND decide_par IS NULL AND motif IS NULL) OR
 (decision IS NOT NULL AND decide_le IS NOT NULL AND decide_par IS NOT NULL AND motif IS NOT NULL))
);
CREATE UNIQUE INDEX hc_retrait_une_demande_en_attente_v212 ON private.hc_stockage_retrait_anticipe_v212(client_id) WHERE decision IS NULL;
ALTER TABLE private.hc_stockage_retrait_anticipe_v212 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_stockage_retrait_anticipe_v212 FROM public,anon,authenticated,service_role;

CREATE FUNCTION public.hc_stockage_retrait_anticipe_lire_v212(p_client_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE ctx jsonb; rows jsonb;
BEGIN
 IF auth.uid() IS NULL OR (public.est_admin() IS DISTINCT FROM true AND NOT EXISTS(SELECT 1 FROM public.clients WHERE id=p_client_id AND auth_user_id=auth.uid()))
 THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 ctx:=private.hc_stockage_prolongation_contexte_v1(p_client_id);
 IF ctx->>'code'='HORS_SCOPE' THEN RETURN jsonb_build_object('code','HORS_SCOPE'); END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',r.id,'date_avant',r.date_avant,'heure_avant',r.heure_avant,'date_souhaitee',r.date_souhaitee,
 'heure_souhaitee',r.heure_souhaitee,'decision',coalesce(r.decision,'en_attente'),'motif',r.motif,'cree_le',r.cree_le,'decide_le',r.decide_le)
 ORDER BY r.cree_le DESC,r.id DESC),'[]') INTO rows FROM private.hc_stockage_retrait_anticipe_v212 r WHERE r.client_id=p_client_id;
 RETURN jsonb_build_object('code',ctx->>'code','scope_ouvert',ctx->>'scope_ouvert'='true' AND ctx->>'projection_autorisee'='true',
 'date_fin',ctx->>'date_fin','heure_fin',ctx->>'heure_fin','empreinte',ctx->>'empreinte','historique',rows);
END $$;

CREATE FUNCTION public.hc_stockage_retrait_anticipe_demander_v212(p_client_id uuid,p_date date,p_heure text,p_empreinte text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE ctx jsonb; c public.clients%rowtype; r record; ret timestamptz; dep timestamptz; ancien timestamptz; rid uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501'; END IF;
 SELECT * INTO c FROM public.clients WHERE id=p_client_id AND auth_user_id=auth.uid() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 ctx:=private.hc_stockage_prolongation_contexte_v1(p_client_id);
 IF ctx->>'code' IS DISTINCT FROM 'OK' OR ctx->>'scope_ouvert' IS DISTINCT FROM 'true' OR ctx->>'projection_autorisee' IS DISTINCT FROM 'true'
 OR p_empreinte IS DISTINCT FROM ctx->>'empreinte' THEN RETURN jsonb_build_object('code','DOSSIER_A_RECONTROLER'); END IF;
 IF p_date IS NULL OR p_heure IS NULL OR p_heure !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' THEN RETURN jsonb_build_object('code','DATE_INVALIDE');END IF;
 ret:=(p_date::text||' '||p_heure)::timestamp AT TIME ZONE 'Europe/Paris';
 dep:=(c.stockage_date_debut::text||' '||left(c.stockage_heure_entree::text,5))::timestamp AT TIME ZONE 'Europe/Paris';
 ancien:=((ctx->>'date_fin')||' '||(ctx->>'heure_fin'))::timestamp AT TIME ZONE 'Europe/Paris';
 IF dep IS NULL OR ret<=dep OR ret<=clock_timestamp() OR ret>=ancien THEN RETURN jsonb_build_object('code','DATE_INVALIDE');END IF;
 SELECT * INTO r FROM private.hc_stockage_retrait_anticipe_v212 WHERE client_id=p_client_id AND decision IS NULL;
 IF FOUND THEN RETURN jsonb_build_object('code',CASE WHEN r.date_souhaitee=p_date AND r.heure_souhaitee=p_heure THEN 'DEJA_DEMANDEE' ELSE 'DEMANDE_EN_COURS' END,'id',r.id);END IF;
 INSERT INTO private.hc_stockage_retrait_anticipe_v212(client_id,devis_id,vehicule,empreinte,date_avant,heure_avant,date_souhaitee,heure_souhaitee,auteur)
 VALUES(p_client_id,(ctx->>'devis_id')::uuid,(ctx->>'vehicule')::uuid,p_empreinte,(ctx->>'date_fin')::date,ctx->>'heure_fin',p_date,p_heure,auth.uid())
 RETURNING id INTO rid;
 RETURN jsonb_build_object('code','DEMANDE_ENREGISTREE','id',rid);
END $$;

CREATE FUNCTION public.hc_stockage_retrait_anticipe_decider_v212(p_id uuid,p_decision text,p_disponibilite boolean,p_motif text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r private.hc_stockage_retrait_anticipe_v212%rowtype; ctx jsonb; retr text; raison text:=btrim(coalesce(p_motif,''));
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Administration requise' USING errcode='42501'; END IF;
 SELECT * INTO r FROM private.hc_stockage_retrait_anticipe_v212 WHERE id=p_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','INTROUVABLE'); END IF;
 PERFORM 1 FROM public.clients WHERE id=r.client_id FOR UPDATE;
 SELECT * INTO r FROM private.hc_stockage_retrait_anticipe_v212 WHERE id=p_id FOR UPDATE;
 IF r.decision IS NOT NULL THEN RETURN jsonb_build_object('code','DEJA_TRAITEE');END IF;
 ctx:=private.hc_stockage_prolongation_contexte_v1(r.client_id);
 IF ctx->>'code' IS DISTINCT FROM 'OK' OR ctx->>'scope_ouvert' IS DISTINCT FROM 'true' OR ctx->>'projection_autorisee' IS DISTINCT FROM 'true'
 OR ctx->>'empreinte' IS DISTINCT FROM r.empreinte OR ctx->>'devis_id' IS DISTINCT FROM r.devis_id::text OR ctx->>'vehicule' IS DISTINCT FROM r.vehicule::text
 OR ctx->>'date_fin' IS DISTINCT FROM r.date_avant::text OR ctx->>'heure_fin' IS DISTINCT FROM r.heure_avant
 THEN RETURN jsonb_build_object('code','DOSSIER_A_RECONTROLER'); END IF;
 IF p_decision NOT IN ('confirmee','refusee') OR p_decision IS NULL OR char_length(raison) NOT BETWEEN 3 AND 300 THEN RETURN jsonb_build_object('code','MOTIF_REQUIS');END IF;
 IF p_decision='confirmee' THEN
  IF p_disponibilite IS DISTINCT FROM true THEN RETURN jsonb_build_object('code','DISPONIBILITE_A_CONFIRMER');END IF;
  IF (r.date_souhaitee::text||' '||r.heure_souhaitee)::timestamp AT TIME ZONE 'Europe/Paris' <= clock_timestamp() THEN RETURN jsonb_build_object('code','DATE_INVALIDE'); END IF;
  retr:=ctx->>'etape_retrait';
  IF EXISTS(SELECT 1 FROM public.planning_passages_clients WHERE client_id=r.client_id AND evenement=retr AND cles_effectuees_le IS NOT NULL)
   OR EXISTS(SELECT 1 FROM private.hc_edl_stockage_v153 WHERE client_id=r.client_id AND evenement=retr)
   OR EXISTS(SELECT 1 FROM private.hc_remise_stockage_codes_v154 WHERE client_id=r.client_id AND evenement=retr)
  THEN RETURN jsonb_build_object('code','RESTITUTION_DEJA_ENGAGEE');END IF;
  -- Ne pas laisser une proposition de prolongation obsolète en cours.
  INSERT INTO private.hc_stockage_prolongation_decisions_v1(prolongation_id,decision,auteur,motif)
  SELECT p.id,'retiree',auth.uid(),'Supplantée par la demande de restitution anticipée du client.'
  FROM private.hc_stockage_prolongations_v1 p WHERE p.client_id=r.client_id AND p.devis_id=r.devis_id AND private.hc_stockage_prolongation_etat_v1(p.id) IN ('proposee','acceptee')
  ON CONFLICT DO NOTHING;
  UPDATE private.hc_stockage_prolongation_demandes_v2 SET refuse_le=clock_timestamp(),refuse_par=auth.uid(),
    motif_refus='Demande devenue caduque : restitution anticipée confirmée à la demande du client.'
  WHERE client_id=r.client_id AND devis_id=r.devis_id AND proposition_id IS NULL AND refuse_le IS NULL;
 END IF;
 UPDATE private.hc_stockage_retrait_anticipe_v212 SET decision=p_decision,decide_le=clock_timestamp(),decide_par=auth.uid(),motif=raison WHERE id=r.id AND decision IS NULL;
 RETURN jsonb_build_object('code',CASE WHEN p_decision='confirmee' THEN 'RETRAIT_CONFIRME' ELSE 'DEMANDE_REFUSEE' END,'paiement','aucun_mouvement');
END $$;

REVOKE ALL ON FUNCTION public.hc_stockage_retrait_anticipe_lire_v212(uuid),public.hc_stockage_retrait_anticipe_demander_v212(uuid,date,text,text),public.hc_stockage_retrait_anticipe_decider_v212(uuid,text,boolean,text) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_retrait_anticipe_lire_v212(uuid),public.hc_stockage_retrait_anticipe_demander_v212(uuid,date,text,text),public.hc_stockage_retrait_anticipe_decider_v212(uuid,text,boolean,text) TO authenticated;

CREATE FUNCTION public.hc_stockage_prolongation_boite_admin_v5()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE r record; out_rows jsonb;
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Administration requise' USING errcode='42501'; END IF;
 out_rows:=public.hc_stockage_prolongation_boite_admin_v4();
 FOR r IN SELECT q.id,q.client_id,c.numero_client,d.reference,q.date_souhaitee,q.heure_souhaitee
 FROM private.hc_stockage_retrait_anticipe_v212 q JOIN private.hc_stockage_prolongation_scope_v1 s ON s.client_id=q.client_id AND s.devis_id=q.devis_id
 JOIN public.clients c ON c.id=q.client_id JOIN public.devis d ON d.id=q.devis_id
 WHERE q.decision IS NULL AND s.expire_at>now() ORDER BY q.cree_le,q.id LIMIT 100
 LOOP out_rows:=out_rows||jsonb_build_array(jsonb_build_object('id',r.id,'client_id',r.client_id,'reference',r.numero_client,'devis_reference',r.reference,
 'date_souhaitee',r.date_souhaitee,'heure_souhaitee',r.heure_souhaitee,'etat','retrait_anticipe','traitable',true)); END LOOP;
 FOR r IN SELECT q.id,q.client_id,c.numero_client,d.reference,q.date_souhaitee,q.heure_souhaitee,m.etat
 FROM private.hc_stockage_retrait_anticipe_mails_v212 m JOIN private.hc_stockage_retrait_anticipe_v212 q ON q.id=m.retrait_id
 JOIN private.hc_stockage_prolongation_scope_v1 s ON s.client_id=q.client_id AND s.devis_id=q.devis_id
 JOIN public.clients c ON c.id=q.client_id JOIN public.devis d ON d.id=q.devis_id
 WHERE (s.expire_at>now() OR m.etat IN ('claimed','failed','ambiguous')) AND m.etat<>'accepted' AND q.decision='confirmee'
 ORDER BY m.cree_le,q.id LIMIT 100
 LOOP out_rows:=out_rows||jsonb_build_array(jsonb_build_object('id',r.id,'client_id',r.client_id,'reference',r.numero_client,'devis_reference',r.reference,
 'date_souhaitee',r.date_souhaitee,'heure_souhaitee',r.heure_souhaitee,'etat','retrait_mail','mail_etat',r.etat,'traitable',r.etat='pending'));END LOOP;
 RETURN out_rows;
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_prolongation_boite_admin_v5() FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_prolongation_boite_admin_v5() TO authenticated;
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
 SELECT z.id,z.empreinte,z.date_apres,z.heure_apres INTO a FROM (
 SELECT p.id,p.empreinte,p.date_apres,p.heure_apres,e.date decision_le
 FROM private.hc_stockage_prolongations_v1 p JOIN private.hc_stockage_prolongation_decisions_v1 e ON e.prolongation_id=p.id AND e.decision='planifiee'
 WHERE p.client_id=cid AND p.devis_id=d.id AND p.vehicule=vid
 UNION ALL
 SELECT r.id,r.empreinte,r.date_souhaitee,r.heure_souhaitee,r.decide_le
 FROM private.hc_stockage_retrait_anticipe_v212 r WHERE r.client_id=cid AND r.devis_id=d.id AND r.vehicule=vid AND r.decision='confirmee'
 ) z ORDER BY z.decision_le DESC,z.id DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','PAS_AVENANT'); END IF;
 IF fp IS DISTINCT FROM a.empreinte THEN RETURN jsonb_build_object('code','AVENANT_A_RECONTROLER'); END IF;
 -- Lecture historique persistante après restitution et expiration de la fenêtre QA.
 RETURN jsonb_build_object('code','OK','id',a.id,'date_fin',a.date_apres,'heure_fin',a.heure_apres);
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_prolongation_effective_v1(uuid,uuid) FROM public,anon,authenticated;


CREATE OR REPLACE FUNCTION private.hc_stockage_prolongation_contexte_v1(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients%rowtype; d public.devis%rowtype; v public.vehicules%rowtype; s private.hc_stockage_prolongation_scope_v1%rowtype;
 a record; nb integer; fp text; jour date; heure text; base_heure text; retrait text; depot text; proj jsonb;
begin
 select * into s from private.hc_stockage_prolongation_scope_v1 where client_id=cid;
 if not found then return jsonb_build_object('code','HORS_SCOPE');end if;
 select * into c from public.clients where id=cid;
 if not found or coalesce(c.email,'') !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$' or c.auth_user_id is null
 or c.type_service is distinct from 'stockage' or coalesce(c.statut,'') in ('annule','annulee')
 or c.stockage_acheminement not in ('depot_client','client') or c.stockage_acheminement is null
 or c.stockage_sortie not in ('recuperation_client','client') or c.stockage_sortie is null
 or trim(coalesce(c.stockage_code_postal,'')) !~ '^(75|77|78|91|92|93|94|95)[0-9]{3}$'
 or exists(select 1 from public.missions m where m.client_id=cid)
 or exists(select 1 from public.preparations_missions p where p.client_id=cid)
 then return jsonb_build_object('code','STOCKAGE_DIRECT_NON_ELIGIBLE');end if;
 select * into d from public.devis where client_id=cid order by date_generation desc nulls last,id desc limit 1;
 if not found or d.id<>s.devis_id or d.statut is distinct from 'accepte' or d.paiement_statut is distinct from 'paye'
 or d.annule_le is not null or d.expire_le is not null or d.version is null or d.version_acceptee is distinct from d.version
 or private.hc_mode_paiement_devis(d.id) is distinct from 'recette'
 then return jsonb_build_object('code','DEVIS_A_VERIFIER');end if;
 select count(*) into nb from public.vehicules where dossier_id=cid;
 -- V1 volontairement mono véhicule, pas de fausse prolongation des autres voitures.
 if nb<>1 or coalesce(c.nb_vehicules,c.stockage_nb_vehicules,1)<>1 then return jsonb_build_object('code','LOT_A_TRAITER_SEPAREMENT');end if;
 select * into v from public.vehicules where dossier_id=cid;
 if coalesce(v.livraison_apres_stockage,false) or coalesce(v.restitution_concernee,false)
 or nullif(btrim(coalesce(v.vin,'')),'') is null or nullif(btrim(coalesce(v.immatriculation,'')),'') is null
 then return jsonb_build_object('code','VEHICULE_A_VERIFIER');end if;
 jour:=c.stockage_date_fin; base_heure:=left(c.stockage_heure_sortie::text,5);heure:=base_heure;
 if jour is null or c.stockage_date_debut is null or base_heure is null or c.stockage_date_debut>jour or base_heure !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
 return jsonb_build_object('code','DATE_A_VERIFIER');end if;
 fp:=md5(jsonb_build_object('client',c.id,'compte',c.auth_user_id,'devis',d.id,'version',d.version,'prix',d.prix,
 'paiement',d.paiement_confirme_le,'vehicule',v.id,'vin',v.vin,'plaque',v.immatriculation,'debut',c.stockage_date_debut,
 'fin',jour,'heure',base_heure,'cp',c.stockage_code_postal,'ville',c.stockage_ville)::text);
 retrait:='client:'||cid||':'||v.id||':apres_stockage'; depot:='client:'||cid||':'||v.id||':avant_stockage';
 if exists(select 1 from public.planning_passages_clients k where k.client_id=cid and k.evenement=retrait and k.cles_effectuees_le is not null and coalesce(k.cles_reponse,true)) then
 return jsonb_build_object('code','VEHICULE_RESTITUE');end if;
 proj:=private.hc_stockage_prolongation_effective_v1(c.id,v.id);
 IF proj->>'code'='AVENANT_A_RECONTROLER' THEN RETURN jsonb_build_object('code','AVENANT_A_RECONTROLER'); END IF;
 IF proj->>'code'='OK' THEN jour:=(proj->>'date_fin')::date;heure:=proj->>'heure_fin'; END IF;
 return jsonb_build_object('code','OK','client_id',cid,'devis_id',d.id,'vehicule',v.id,'empreinte',fp,'date_fin',jour,'heure_fin',heure,
 'date_initiale',c.stockage_date_fin,'heure_initiale',base_heure,'etape_retrait',retrait,'etape_depot',depot,
 'projection_autorisee',s.projection_autorisee,'scope_ouvert',s.expire_at>now(),
 'rappel',case when exists(select 1 from public.planning_passages_clients k where k.client_id=cid and k.evenement=depot and k.cles_effectuees_le is not null and coalesce(k.cles_reponse,true))
 and (jour::text||' '||heure)::timestamp at time zone 'Europe/Paris' between now() and now()+interval '24 hours' then true else false end);
end $function$
;
-- Recette uniquement. File isolée et événement métier unique, aucune somme encaissée.
CREATE TABLE private.hc_stockage_retrait_anticipe_mails_v212(
 retrait_id uuid PRIMARY KEY REFERENCES private.hc_stockage_retrait_anticipe_v212(id),
 client_id uuid NOT NULL REFERENCES public.clients(id), devis_id uuid NOT NULL REFERENCES public.devis(id),
 snapshot jsonb NOT NULL, cree_le timestamptz NOT NULL DEFAULT now(),
 etat text NOT NULL DEFAULT 'pending' CHECK(etat IN ('pending','claimed','accepted','failed','ambiguous')),
 claim_token uuid, premier_essai timestamptz, fournisseur_id uuid, termine_le timestamptz
);
ALTER TABLE private.hc_stockage_retrait_anticipe_mails_v212 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_stockage_retrait_anticipe_mails_v212 FROM public,anon,authenticated,service_role;

CREATE FUNCTION private.hc_stockage_retrait_anticipe_enqueue_mail_v212(pid uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p private.hc_stockage_retrait_anticipe_v212%rowtype; c public.clients%rowtype; d public.devis%rowtype; x jsonb;
BEGIN
 SELECT * INTO p FROM private.hc_stockage_retrait_anticipe_v212 WHERE id=pid;
 IF NOT FOUND OR p.decision IS DISTINCT FROM 'confirmee'
 OR NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=p.client_id AND devis_id=p.devis_id AND projection_autorisee)
 THEN RETURN false; END IF;
 SELECT * INTO c FROM public.clients WHERE id=p.client_id;
 SELECT * INTO d FROM public.devis WHERE id=p.devis_id AND client_id=p.client_id;
 x:=private.hc_stockage_prolongation_effective_v1(p.client_id,p.vehicule);
 IF x->>'code' IS DISTINCT FROM 'OK' OR x->>'id' IS DISTINCT FROM p.id::text
 OR c.email !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR private.hc_mode_paiement_devis(d.id) IS DISTINCT FROM 'recette' THEN RETURN false; END IF;
 INSERT INTO private.hc_stockage_retrait_anticipe_mails_v212(retrait_id,client_id,devis_id,snapshot)
 VALUES(p.id,p.client_id,p.devis_id,jsonb_build_object('email',c.email,'prenom',split_part(btrim(coalesce(c.prenom,'')),' ',1),'reference',d.reference,
 'depot',c.stockage_date_debut,'heure_depot',left(c.stockage_heure_entree::text,5),'ancienne',p.date_avant,'heure_ancienne',p.heure_avant,
 'nouvelle',p.date_souhaitee,'heure_nouvelle',p.heure_souhaitee,'recette',true))
 ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_retrait_anticipe_enqueue_mail_v212(uuid) FROM public,anon,authenticated,service_role;
CREATE FUNCTION private.hc_stockage_retrait_anticipe_mail_trigger_v212()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN IF new.decision='confirmee' AND old.decision IS DISTINCT FROM 'confirmee' THEN PERFORM private.hc_stockage_retrait_anticipe_enqueue_mail_v212(new.id); END IF; RETURN new; END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_retrait_anticipe_mail_trigger_v212() FROM public,anon,authenticated,service_role;
CREATE TRIGGER hc_stockage_retrait_anticipe_mail_v212 AFTER UPDATE OF decision ON private.hc_stockage_retrait_anticipe_v212
FOR EACH ROW EXECUTE FUNCTION private.hc_stockage_retrait_anticipe_mail_trigger_v212();

CREATE FUNCTION public.hc_stockage_retrait_anticipe_mail_claim_v212(p_id uuid,p_admin uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m private.hc_stockage_retrait_anticipe_mails_v212%rowtype; p private.hc_stockage_retrait_anticipe_v212%rowtype; x jsonb; token uuid:=gen_random_uuid();
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 SELECT * INTO m FROM private.hc_stockage_retrait_anticipe_mails_v212 WHERE retrait_id=p_id FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','ABSENT'); END IF;
 SELECT * INTO p FROM private.hc_stockage_retrait_anticipe_v212 WHERE id=p_id;
 IF p.decision IS DISTINCT FROM 'confirmee' OR p.decide_par IS DISTINCT FROM p_admin
 OR NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=m.client_id AND devis_id=m.devis_id AND projection_autorisee AND expire_at>clock_timestamp())
 THEN RETURN jsonb_build_object('code','NON_AUTORISE'); END IF;
 IF m.etat<>'pending' THEN RETURN jsonb_build_object('code',upper(m.etat)); END IF;
 IF m.snapshot->>'email' !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR NOT EXISTS(SELECT 1 FROM public.clients WHERE id=m.client_id AND email=m.snapshot->>'email')
 OR private.hc_mode_paiement_devis(m.devis_id) IS DISTINCT FROM 'recette'
 THEN RETURN jsonb_build_object('code','NON_AUTORISE'); END IF;
 x:=private.hc_stockage_prolongation_effective_v1(p.client_id,p.vehicule);
 IF x->>'code' IS DISTINCT FROM 'OK' OR x->>'id' IS DISTINCT FROM p_id::text THEN RETURN jsonb_build_object('code','OBSOLETE'); END IF;
 UPDATE private.hc_stockage_retrait_anticipe_mails_v212 SET etat='claimed',claim_token=token,premier_essai=clock_timestamp() WHERE retrait_id=p_id;
 RETURN jsonb_build_object('code','CLAIMED','token',token,'snapshot',m.snapshot);
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_retrait_anticipe_mail_claim_v212(uuid,uuid) FROM public,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_retrait_anticipe_mail_claim_v212(uuid,uuid) TO service_role;
CREATE FUNCTION public.hc_stockage_retrait_anticipe_mail_finish_v212(p_id uuid,p_token uuid,p_etat text,p_provider uuid DEFAULT NULL)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 IF p_etat NOT IN ('accepted','failed','ambiguous') OR (p_etat='accepted') IS DISTINCT FROM (p_provider IS NOT NULL) THEN RETURN false;END IF;
 UPDATE private.hc_stockage_retrait_anticipe_mails_v212 SET etat=p_etat,fournisseur_id=p_provider,termine_le=clock_timestamp() WHERE retrait_id=p_id AND claim_token=p_token AND etat='claimed';
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_retrait_anticipe_mail_finish_v212(uuid,uuid,text,uuid) FROM public,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.hc_stockage_retrait_anticipe_mail_finish_v212(uuid,uuid,text,uuid) TO service_role;

CREATE FUNCTION public.hc_stockage_retrait_anticipe_mail_status_v212(p_id uuid)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE result text;
BEGIN
 IF auth.uid() IS NULL OR public.est_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 SELECT etat INTO result FROM private.hc_stockage_retrait_anticipe_mails_v212 WHERE retrait_id=p_id;
 RETURN coalesce(result,'absent');
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_retrait_anticipe_mail_status_v212(uuid) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_retrait_anticipe_mail_status_v212(uuid) TO authenticated;
