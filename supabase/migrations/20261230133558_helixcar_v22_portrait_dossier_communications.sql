-- V22 : garde portrait, complétude du dossier, communications internes ; recette autorisée.
BEGIN;
-- Migration de préparation V21, NON APPLIQUEE. Supabase PG17.
-- Ne pas appliquer avant autorisation explicite : PR6 partage la base avec production.

CREATE OR REPLACE FUNCTION private.hc_portrait_valide(pid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT EXISTS (
   SELECT 1 FROM public.convoyeurs c
   JOIN storage.objects o ON o.bucket_id='portraits-partenaires' AND o.name=c.photo_profil_chemin
   JOIN storage.buckets b ON b.id=o.bucket_id AND b.public IS FALSE
   WHERE c.id=pid AND c.photo_profil_chemin IS NOT NULL
     AND o.metadata->>'mimetype' IN ('image/jpeg','image/png')
     AND (
       (c.auth_user_id IS NOT NULL AND split_part(c.photo_profil_chemin,'/',1)=c.auth_user_id::text)
       OR c.photo_profil_chemin ~ '^inscription/[0-9a-f-]{36}[.](jpg|png)$'
     )
 );
$$;
REVOKE ALL ON FUNCTION private.hc_portrait_valide(uuid) FROM PUBLIC, anon, authenticated;
-- L'inscription historique est attachée par le service uniquement, selon controler_portrait existant.
-- Pas de secret ni de chemin renvoyé ; booléen du profil de session seulement.
CREATE OR REPLACE FUNCTION public.hc_portrait_profil_valide()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT auth.uid() IS NOT NULL AND private.hc_portrait_valide(public.convoyeur_de_session());
$$;
REVOKE ALL ON FUNCTION public.hc_portrait_profil_valide() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hc_portrait_profil_valide() TO authenticated;

CREATE OR REPLACE FUNCTION public.partenaire_actif()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select exists (
    select 1
      from public.convoyeurs c
     where c.auth_user_id = auth.uid()
       and c.bloque is false
       and c.id=public.convoyeur_de_session()
       and private.hc_portrait_valide(c.id)
  );
$function$;

CREATE OR REPLACE FUNCTION public.activites_validees_partenaire()
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
 select coalesce(array_agg(distinct a),'{}'::text[]) from (
 select public.activite_du_metier(b.metier) a from public.convoyeurs c
 join public.professionnel_badges b on b.professionnel_id=c.id
 where c.auth_user_id=auth.uid() and c.statut='actif' and c.bloque is false and private.hc_portrait_valide(c.id) and b.decision='oui'
 and b.metier=any(c.metiers)
 union
 -- Compatibilité des dossiers historiques sans métier déclaré, sans créer de badge implicite.
 select d.activite from public.convoyeurs c join public.convoyeur_decisions d on d.convoyeur_id=c.id
 where c.auth_user_id=auth.uid() and c.statut='actif' and c.bloque is false and private.hc_portrait_valide(c.id) and d.decision='oui'
 and coalesce(cardinality(c.metiers),0)=0
 ) x
$function$;

CREATE OR REPLACE FUNCTION public.badge_autorise_mission(p_mission uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
 select exists(select 1 from public.missions m
 left join public.clients cl on cl.id=m.client_id
 join public.convoyeurs c on c.auth_user_id=auth.uid()
 where m.id=p_mission and private.mission_partenaire_recette_autorisee(m.id,c.id) and c.statut='actif' and c.bloque is false and private.hc_portrait_valide(c.id) and (
 case when m.type_mission='professionnel' then
 exists(select 1 from public.professionnel_badges b where b.professionnel_id=c.id and b.decision='oui'
 and b.metier=any(c.metiers)
 and b.metier=coalesce(nullif(cl.professionnel_details->>'specialite',''),cl.professionnel_details->>'mission'))
 else m.type_mission=any(public.activites_validees_partenaire()) end))
$function$;

CREATE OR REPLACE FUNCTION public.postuler_opportunite(p_opportunite_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  o        public.opportunites%rowtype;
  v_conv   uuid;
  v_valid  text[];
  v_id     uuid;
begin
  if auth.uid() is null then
    return jsonb_build_object('ok', false, 'code', 'NON_AUTHENTIFIE');
  end if;
  v_conv := public.convoyeur_de_session();
  -- Compte client seul, partenaire refusé ou bloqué : refus, sans
  -- rien dire de l'opportunité.
  if v_conv is not null and not private.hc_portrait_valide(v_conv) then
    return jsonb_build_object('ok',false,'code','PHOTO_PROFIL_REQUISE','message','Ajoutez votre photo professionnelle dans Mon profil avant de postuler.');
  end if;
  if v_conv is null or not public.partenaire_actif() then
    return jsonb_build_object('ok', false, 'code', 'NON_AUTORISE');
  end if;
  v_valid := public.activites_validees_partenaire();
  if coalesce(array_length(v_valid, 1), 0) = 0 then
    return jsonb_build_object('ok', false, 'code', 'NON_VALIDE');
  end if;

  -- Verrou : une clôture concurrente ne peut pas se glisser entre la
  -- lecture de l'état et l'écriture de la candidature.
  select * into o from public.opportunites where id = p_opportunite_id for update;
  -- Un brouillon n'existe pas pour un partenaire.
  if not found or o.statut = 'brouillon' then
    return jsonb_build_object('ok', false, 'code', 'INTROUVABLE');
  end if;
  if not private.mission_partenaire_recette_autorisee(o.mission_id,v_conv) then
    return jsonb_build_object('ok',false,'code','INTROUVABLE');
  end if;
  if not (o.badges_requis && v_valid) or not (o.categorie = any(v_valid)) then
    return jsonb_build_object('ok', false, 'code', 'NON_ELIGIBLE');
  end if;
  if o.statut = 'pourvue' then
    return jsonb_build_object('ok', false, 'code', 'CLOTUREE', 'statut', o.statut);
  end if;

  perform set_config('hc.decision_opportunite', '1', true);
  insert into public.opportunite_candidatures (opportunite_id, convoyeur_id, etat)
  values (p_opportunite_id, v_conv, 'a_etudier')
  on conflict (opportunite_id, convoyeur_id) do nothing
  returning id into v_id;
  perform set_config('hc.decision_opportunite', '', true);

  if v_id is null then
    return jsonb_build_object('ok', false, 'code', 'DEJA_CANDIDAT', 'statut', o.statut);
  end if;
  return jsonb_build_object('ok', true, 'code', 'CANDIDATURE_ENREGISTREE',
                            'etat', 'a_etudier', 'statut', o.statut);
end $function$;

CREATE OR REPLACE FUNCTION public.retenu_preparation_mission(p_mission_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
 select auth.uid() is not null and public.partenaire_actif() and exists(select 1 from public.opportunite_candidatures ca join public.opportunites o on o.id=ca.opportunite_id
 where o.mission_id=p_mission_id and ca.convoyeur_id=public.convoyeur_de_session() and ca.etat='retenu');
$function$;

CREATE OR REPLACE FUNCTION public.point_remise_mission(p_mission_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.missions%rowtype; c public.clients%rowtype; v public.vehicules%rowtype;
 entree boolean; sortie boolean; preparation public.preparations_missions%rowtype;
begin
 if auth.uid() is null and coalesce(auth.jwt()->>'role','')<>'service_role' then return null; end if;
 select * into m from public.missions where id=p_mission_id;
 if not found then return null; end if;
 if coalesce(auth.jwt()->>'role','')<>'service_role' and not public.est_admin() and not exists(
  select 1 from public.convoyeurs cv where cv.id=m.convoyeur_id and cv.auth_user_id=auth.uid() and private.hc_portrait_valide(cv.id)
 ) then return null; end if;
 select * into c from public.clients where id=m.client_id;
 if m.preparation_id is not null then
  select * into preparation from public.preparations_missions where id=m.preparation_id;
  if not exists(select 1 from public.devis where id=preparation.devis_id and statut='accepte' and paiement_statut='paye') then return null; end if;
  if preparation.plan->>'kind' not in ('avant_stockage','apres_stockage') then return null; end if;
  return jsonb_build_object('adresse','12 rue de l’Université, 93160 Noisy-le-Grand','arriveeAvantStockage',preparation.plan->>'kind'='avant_stockage','departApresStockage',preparation.plan->>'kind'='apres_stockage');
 end if;
 if c.type_service not in ('stockage','convoyage_stockage') then return null; end if;
 if not exists(select 1 from public.devis where client_id=c.id and statut='accepte' and paiement_statut='paye') then return null; end if;
 select * into v from public.vehicules where id=m.vehicule_source_id;
 entree:=c.stockage_acheminement='helixcar';
 sortie:=c.stockage_sortie='helixcar' and coalesce(v.livraison_apres_stockage,true);
 if not coalesce(entree,false) and not coalesce(sortie,false) then return null; end if;
 return jsonb_build_object('adresse','12 rue de l’Université, 93160 Noisy-le-Grand',
   'arriveeAvantStockage',coalesce(entree,false),'departApresStockage',coalesce(sortie,false));
end $function$;

CREATE OR REPLACE FUNCTION public.acces_fichier_edl_test(p_path text, p_ecriture boolean DEFAULT false)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare mid uuid;
begin
 if auth.uid() is null then return false; end if;
 begin mid:=split_part(p_path,'/',1)::uuid; exception when invalid_text_representation then return false; end;
 return exists(select 1 from public.missions m left join public.convoyeurs c on c.id=m.convoyeur_id left join public.clients cl on cl.id=m.client_id
 where m.id=mid and coalesce(m.type_mission,'convoyage')='convoyage' and
 (case when p_ecriture then c.auth_user_id=auth.uid() and public.partenaire_actif()
 else public.est_admin() or (c.auth_user_id=auth.uid() and private.hc_portrait_valide(c.id)) or cl.auth_user_id=auth.uid() end));
end $function$;

-- Pas de liste blanche de partenaires sans portrait. Permet de refuser/annuler une ancienne candidature.
CREATE OR REPLACE FUNCTION private.exiger_portrait_candidature()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF TG_OP='UPDATE' AND NEW.etat IS NOT DISTINCT FROM OLD.etat
    AND NEW.convoyeur_id IS NOT DISTINCT FROM OLD.convoyeur_id
    AND NEW.opportunite_id IS NOT DISTINCT FROM OLD.opportunite_id THEN RETURN NEW; END IF;
 IF NEW.etat IN ('a_etudier','preselectionne','retenu') AND NOT private.hc_portrait_valide(NEW.convoyeur_id) THEN
   RAISE EXCEPTION 'Photo professionnelle requise avant la candidature ou la sélection.' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS exiger_portrait_candidature ON public.opportunite_candidatures;
CREATE TRIGGER exiger_portrait_candidature BEFORE INSERT OR UPDATE OF etat,convoyeur_id,opportunite_id
ON public.opportunite_candidatures FOR EACH ROW EXECUTE FUNCTION private.exiger_portrait_candidature();
-- Finalisation inscription : garder les anciennes lignes inchangées ; aucune exception QA pour activation nouvelle.
CREATE OR REPLACE FUNCTION private.exiger_portrait_inscription_finale()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF TG_OP='UPDATE' AND NEW.statut IS NOT DISTINCT FROM OLD.statut THEN RETURN NEW; END IF;
 IF NEW.statut IN ('en_attente','actif') AND NOT EXISTS (
   SELECT 1 FROM storage.objects o JOIN storage.buckets b ON b.id=o.bucket_id AND b.public IS FALSE
   WHERE o.bucket_id='portraits-partenaires' AND o.name=NEW.photo_profil_chemin
        AND o.metadata->>'mimetype' IN ('image/jpeg','image/png')
        AND ((NEW.auth_user_id IS NOT NULL AND split_part(NEW.photo_profil_chemin,'/',1)=NEW.auth_user_id::text)
         OR NEW.photo_profil_chemin ~ '^inscription/[0-9a-f-]{36}[.](jpg|png)$')
 ) THEN RAISE EXCEPTION 'Ajoutez votre photo professionnelle pour finaliser votre inscription.' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
-- Restreindre les routes directes de missions sans altérer lecture du dossier client ou admin.
-- Les politiques permissives antérieures restent nécessaires ; ces gardes ne confèrent aucun accès.
DROP POLICY IF EXISTS hc_portrait_missions_lecture ON public.missions;
CREATE POLICY hc_portrait_missions_lecture ON public.missions AS RESTRICTIVE FOR SELECT TO authenticated
 USING (public.est_admin() OR public.convoyeur_de_session() IS NULL OR public.hc_portrait_profil_valide()
      OR EXISTS(SELECT 1 FROM public.clients c WHERE c.id=missions.client_id AND c.auth_user_id=auth.uid()));
DROP POLICY IF EXISTS hc_portrait_missions_modification ON public.missions;
CREATE POLICY hc_portrait_missions_modification ON public.missions AS RESTRICTIVE FOR UPDATE TO authenticated
 USING (public.est_admin() OR public.convoyeur_de_session() IS NULL OR public.hc_portrait_profil_valide())
 WITH CHECK (public.est_admin() OR public.convoyeur_de_session() IS NULL OR public.hc_portrait_profil_valide());

-- V21 complément d'éligibilité documentaire. A APPLIQUER APRES portrait-obligatoire.sql,
-- uniquement après autorisation de la base partagée. Aucune modification rétroactive des dossiers.

CREATE OR REPLACE FUNCTION private.hc_piece_dossier_valide(pid uuid, code text, ref text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT ref IS NOT NULL AND code IN ('identite','permis','kbis','rcpro') AND EXISTS (
  SELECT 1 FROM public.convoyeurs c JOIN storage.objects o ON (
   (o.bucket_id='convoyeurs-documents' AND o.name=ref
    AND ref ~ ('^'||pid::text||'/dossier/'||code||'-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.](pdf|jpg|jpeg|png)$')
    AND c.auth_user_id IS NOT NULL AND o.owner_id=c.auth_user_id::text
    AND EXISTS(SELECT 1 FROM storage.buckets b WHERE b.id=o.bucket_id AND b.public IS FALSE))
   OR (o.bucket_id='document'
    AND ref='https://zsetmqnmmupqbkgqbjbo.supabase.co/storage/v1/object/public/document/'||o.name
    AND o.name ~ ('^'||code||'_[0-9]+_[A-Za-z0-9_-]+[.](pdf|jpg|jpeg|png|PDF|JPG|JPEG|PNG)$'))
  ) WHERE c.id=pid AND o.metadata->>'mimetype' IN ('application/pdf','image/jpeg','image/png')
   AND CASE WHEN o.metadata->>'size' ~ '^[0-9]+$' THEN (o.metadata->>'size')::numeric>0 ELSE false END
 );
$$;
REVOKE ALL ON FUNCTION private.hc_piece_dossier_valide(uuid,text,text) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.hc_video_dossier_valide(pid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM public.convoyeurs c
  JOIN storage.objects o ON o.bucket_id='candidatures-videos' AND o.name=c.video_chemin
  JOIN storage.buckets b ON b.id=o.bucket_id AND b.public IS FALSE
  WHERE c.id=pid AND c.video_envoyee_le IS NOT NULL
   AND c.video_chemin LIKE 'candidatures/'||pid::text||'/verifie/%'
   AND o.metadata->>'mimetype' IN ('video/mp4','video/quicktime','video/webm'));
$$;
REVOKE ALL ON FUNCTION private.hc_video_dossier_valide(uuid) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.hc_dossier_pieces(pid uuid,categorie text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'code',a.code,'libelle',a.libelle,'obligatoire',a.obligatoire,'presente',a.presente,
   'format',CASE WHEN NOT a.presente THEN NULL WHEN a.code='video' THEN 'video'
        WHEN a.ref LIKE 'https://%' THEN 'historique' ELSE 'prive' END,
   'chemin',CASE WHEN a.presente THEN a.ref ELSE NULL END,
   'video_reprise_admin',CASE WHEN a.code='video' THEN NOT a.presente AND c.video_envoyee_le IS NOT NULL ELSE false END
 ) ORDER BY a.ordre),'[]'::jsonb)
 FROM public.convoyeurs c CROSS JOIN LATERAL (VALUES
  (1,'identite','Pièce d’identité',true,private.hc_piece_dossier_valide(c.id,'identite',c.id_url),c.id_url),
  (2,'permis','Permis de conduire',true,private.hc_piece_dossier_valide(c.id,'permis',c.permis_url),c.permis_url),
  (3,'kbis','Justificatif d’immatriculation (RNE/Kbis)',true,private.hc_piece_dossier_valide(c.id,'kbis',c.kbis_url),c.kbis_url),
  (4,'rcpro','Responsabilité civile professionnelle (RC Pro)',
      CASE WHEN categorie IS NOT NULL THEN categorie='convoyage'
      ELSE 'convoyage'=ANY(coalesce(c.activites,'{}'::text[])) OR 'convoyage'=ANY(coalesce(c.metiers,'{}'::text[])) END,
      private.hc_piece_dossier_valide(c.id,'rcpro',c.rc_pro_url),c.rc_pro_url),
  (5,'video','Vidéo de présentation',true,private.hc_video_dossier_valide(c.id),c.video_chemin)
 ) a(ordre,code,libelle,obligatoire,presente,ref) WHERE c.id=pid;
$$;
REVOKE ALL ON FUNCTION private.hc_dossier_pieces(uuid,text) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.hc_dossier_manquants(pid uuid,categorie text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',x->>'code','libelle',x->>'libelle')),'[]'::jsonb)
 FROM jsonb_array_elements(private.hc_dossier_pieces(pid,categorie)) x
 WHERE (x->>'obligatoire')::boolean AND NOT (x->>'presente')::boolean;
$$;
REVOKE ALL ON FUNCTION private.hc_dossier_manquants(uuid,text) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION private.hc_dossier_complet(pid uuid,categorie text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM public.convoyeurs c WHERE c.id=pid)
 AND private.hc_dossier_manquants(pid,categorie)='[]'::jsonb;
$$;
REVOKE ALL ON FUNCTION private.hc_dossier_complet(uuid,text) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.hc_dossier_projection(pid uuid,categorie text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT coalesce((SELECT jsonb_build_object(
 'ok',true,'statut',c.statut,'bloque',c.bloque,'dossier_complet',private.hc_dossier_complet(pid,categorie),
 'manquants',private.hc_dossier_manquants(pid,categorie),'pieces',private.hc_dossier_pieces(pid,categorie))
 FROM public.convoyeurs c WHERE c.id=pid),'{"ok":false,"code":"NON_AUTORISE"}'::jsonb);
$$;
REVOKE ALL ON FUNCTION private.hc_dossier_projection(uuid,text) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.hc_dossier_partenaire(p_categorie text DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT CASE WHEN auth.uid() IS NULL OR (p_categorie IS NOT NULL AND p_categorie NOT IN ('convoyage','nettoyage','professionnel'))
 THEN '{"ok":false,"code":"NON_AUTORISE"}'::jsonb
 ELSE private.hc_dossier_projection(public.convoyeur_de_session(),p_categorie) END;
$$;
REVOKE ALL ON FUNCTION public.hc_dossier_partenaire(text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hc_dossier_partenaire(text) TO authenticated;
CREATE OR REPLACE FUNCTION public.hc_dossier_partenaire_admin(p_partenaire uuid,p_categorie text DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT CASE WHEN auth.uid() IS NULL OR NOT public.est_admin() OR (p_categorie IS NOT NULL AND p_categorie NOT IN ('convoyage','nettoyage','professionnel'))
 THEN '{"ok":false,"code":"NON_AUTORISE"}'::jsonb
 ELSE private.hc_dossier_projection(p_partenaire,p_categorie) END;
$$;
REVOKE ALL ON FUNCTION public.hc_dossier_partenaire_admin(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hc_dossier_partenaire_admin(uuid,text) TO authenticated;

-- Dépôt privé dans le même bucket que le RIB mais préfixe spécifique, sans toucher les règles RIB.
DROP POLICY IF EXISTS hc_dossier_depot ON storage.objects;
CREATE POLICY hc_dossier_depot ON storage.objects AS PERMISSIVE FOR INSERT TO authenticated
 WITH CHECK (bucket_id='convoyeurs-documents'
  AND name ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/dossier/(identite|permis|kbis|rcpro)-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.](pdf|jpg|jpeg|png)$'
  AND EXISTS(SELECT 1 FROM public.convoyeurs c WHERE c.id::text=split_part(name,'/',1)
        AND c.auth_user_id=auth.uid() AND c.bloque IS FALSE AND c.statut IS DISTINCT FROM 'refuse'));
DROP POLICY IF EXISTS hc_dossier_lecture ON storage.objects;
CREATE POLICY hc_dossier_lecture ON storage.objects AS PERMISSIVE FOR SELECT TO authenticated
 USING (bucket_id='convoyeurs-documents' AND split_part(name,'/',2)='dossier'
   AND (public.est_admin() OR EXISTS(SELECT 1 FROM public.convoyeurs c WHERE c.id::text=split_part(name,'/',1) AND c.auth_user_id=auth.uid())));

-- Un partenaire ne peut ni rattacher un lien historique arbitraire ni falsifier un chemin privé.
-- Les liens historiques déjà attachés restent inchangés ; non-partenaire/admin/service ne reçoit pas de nouveau droit.
CREATE OR REPLACE FUNCTION private.hc_garder_piece_dossier()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE p record;
BEGIN
 FOR p IN SELECT * FROM (VALUES ('identite',NEW.id_url,OLD.id_url),('permis',NEW.permis_url,OLD.permis_url),
 ('kbis',NEW.kbis_url,OLD.kbis_url),('rcpro',NEW.rc_pro_url,OLD.rc_pro_url)) x(code,ref,avant)
 LOOP
  IF p.ref IS NOT DISTINCT FROM p.avant THEN CONTINUE; END IF;
  IF p.ref IS NULL OR p.ref='' THEN CONTINUE; END IF;
  IF auth.uid() IS NOT NULL AND NOT public.est_admin() THEN
    IF OLD.auth_user_id IS DISTINCT FROM auth.uid() OR OLD.bloque IS TRUE
      OR p.ref NOT LIKE OLD.id::text||'/dossier/%'
      OR NOT private.hc_piece_dossier_valide(OLD.id,p.code,p.ref) THEN
     RAISE EXCEPTION 'Document non autorisé. Déposez votre propre fichier depuis Mon profil.' USING ERRCODE='42501';
    END IF;
  END IF;
 END LOOP;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS hc_garder_piece_dossier ON public.convoyeurs;
CREATE TRIGGER hc_garder_piece_dossier BEFORE UPDATE OF id_url,permis_url,kbis_url,rc_pro_url ON public.convoyeurs
 FOR EACH ROW EXECUTE FUNCTION private.hc_garder_piece_dossier();
REVOKE ALL ON FUNCTION private.hc_garder_piece_dossier() FROM PUBLIC,anon,authenticated;

-- Les anciennes références publiques ne peuvent être réutilisées sur un autre dossier.
CREATE OR REPLACE FUNCTION private.hc_garder_piece_historique_unique()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r text;
BEGIN
 FOR r IN SELECT DISTINCT v FROM unnest(ARRAY[NEW.id_url,NEW.permis_url,NEW.kbis_url,NEW.rc_pro_url]) v
  WHERE v LIKE 'https://zsetmqnmmupqbkgqbjbo.supabase.co/storage/v1/object/public/document/%' ORDER BY 1
 LOOP
  IF TG_OP='UPDATE' AND r=ANY(ARRAY[OLD.id_url,OLD.permis_url,OLD.kbis_url,OLD.rc_pro_url]) THEN CONTINUE; END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hc-doc-ancienne:'||r,0));
  IF EXISTS(SELECT 1 FROM public.convoyeurs c WHERE c.id IS DISTINCT FROM NEW.id
     AND r=ANY(ARRAY[c.id_url,c.permis_url,c.kbis_url,c.rc_pro_url])) THEN
   RAISE EXCEPTION 'Document déjà rattaché à un dossier.' USING ERRCODE='23514';
  END IF;
 END LOOP;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS hc_garder_piece_historique_unique ON public.convoyeurs;
CREATE TRIGGER hc_garder_piece_historique_unique BEFORE INSERT OR UPDATE OF id_url,permis_url,kbis_url,rc_pro_url ON public.convoyeurs
 FOR EACH ROW EXECUTE FUNCTION private.hc_garder_piece_historique_unique();
REVOKE ALL ON FUNCTION private.hc_garder_piece_historique_unique() FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.hc_enregistrer_piece_partenaire(p_code text,p_chemin text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE p uuid;
BEGIN
 p:=public.convoyeur_de_session();
 IF auth.uid() IS NULL OR p IS NULL OR p_code NOT IN ('identite','permis','kbis','rcpro')
 OR NOT EXISTS(SELECT 1 FROM public.convoyeurs c WHERE c.id=p AND c.auth_user_id=auth.uid() AND c.bloque IS FALSE)
 OR p_chemin NOT LIKE p::text||'/dossier/%'
 OR NOT private.hc_piece_dossier_valide(p,p_code,p_chemin) THEN
  RETURN jsonb_build_object('ok',false,'code','DOCUMENT_INVALIDE');
 END IF;
 UPDATE public.convoyeurs SET id_url=CASE WHEN p_code='identite' THEN p_chemin ELSE id_url END,
 permis_url=CASE WHEN p_code='permis' THEN p_chemin ELSE permis_url END,
 kbis_url=CASE WHEN p_code='kbis' THEN p_chemin ELSE kbis_url END,
 rc_pro_url=CASE WHEN p_code='rcpro' THEN p_chemin ELSE rc_pro_url END
 WHERE id=p AND auth_user_id=auth.uid() AND bloque IS FALSE;
 RETURN jsonb_build_object('ok',FOUND,'code',CASE WHEN FOUND THEN 'DOCUMENT_ENREGISTRE' ELSE 'NON_AUTORISE' END);
END $$;
REVOKE ALL ON FUNCTION public.hc_enregistrer_piece_partenaire(text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hc_enregistrer_piece_partenaire(text,text) TO authenticated;

-- Pas de requalification du compte, des badges, de l'historique ou des missions déjà attribuées.
CREATE OR REPLACE FUNCTION public.postuler_opportunite(p_opportunite_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  o        public.opportunites%rowtype;
  v_conv   uuid;
  v_valid  text[];
  v_id     uuid;
begin
  if auth.uid() is null then
    return jsonb_build_object('ok', false, 'code', 'NON_AUTHENTIFIE');
  end if;
  v_conv := public.convoyeur_de_session();
  -- Compte client seul, partenaire refusé ou bloqué : refus, sans
  -- rien dire de l'opportunité.
  if v_conv is not null and not private.hc_portrait_valide(v_conv) then
 return jsonb_build_object('ok',false,'code','PHOTO_PROFIL_REQUISE','message','Ajoutez votre photo professionnelle dans Mon profil avant de postuler.'); end if;
  if v_conv is null or not public.partenaire_actif() then
    return jsonb_build_object('ok', false, 'code', 'NON_AUTORISE');
  end if;
  v_valid := public.activites_validees_partenaire();
  if coalesce(array_length(v_valid, 1), 0) = 0 then
    return jsonb_build_object('ok', false, 'code', 'NON_VALIDE');
  end if;

  -- Verrou : une clôture concurrente ne peut pas se glisser entre la
  -- lecture de l'état et l'écriture de la candidature.
  select * into o from public.opportunites where id = p_opportunite_id for update;
  -- Un brouillon n'existe pas pour un partenaire.
  if not found or o.statut = 'brouillon' then
    return jsonb_build_object('ok', false, 'code', 'INTROUVABLE');
  end if;
  if not private.mission_partenaire_recette_autorisee(o.mission_id,v_conv) then
    return jsonb_build_object('ok',false,'code','INTROUVABLE');
  end if;
  if not (o.badges_requis && v_valid) or not (o.categorie = any(v_valid)) then
    return jsonb_build_object('ok', false, 'code', 'NON_ELIGIBLE');
  end if;
  if not private.hc_dossier_complet(v_conv,o.categorie) then
 return jsonb_build_object('ok',false,'code','DOSSIER_INCOMPLET','manquants',private.hc_dossier_manquants(v_conv,o.categorie),'message','Complétez votre dossier dans Mon profil avant de postuler.'); end if;
  if o.statut = 'pourvue' then
    return jsonb_build_object('ok', false, 'code', 'CLOTUREE', 'statut', o.statut);
  end if;

  perform set_config('hc.decision_opportunite', '1', true);
  insert into public.opportunite_candidatures (opportunite_id, convoyeur_id, etat)
  values (p_opportunite_id, v_conv, 'a_etudier')
  on conflict (opportunite_id, convoyeur_id) do nothing
  returning id into v_id;
  perform set_config('hc.decision_opportunite', '', true);

  if v_id is null then
    return jsonb_build_object('ok', false, 'code', 'DEJA_CANDIDAT', 'statut', o.statut);
  end if;
  return jsonb_build_object('ok', true, 'code', 'CANDIDATURE_ENREGISTREE',
                            'etat', 'a_etudier', 'statut', o.statut);
end $function$;

-- badge_autorise_mission conditionne principalement l'accès aux opportunités inédites.
CREATE OR REPLACE FUNCTION public.badge_autorise_mission(p_mission uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
 select exists(select 1 from public.missions m
 left join public.clients cl on cl.id=m.client_id
 join public.convoyeurs c on c.auth_user_id=auth.uid()
 where m.id=p_mission and private.mission_partenaire_recette_autorisee(m.id,c.id) and c.statut='actif' and c.bloque is false and private.hc_portrait_valide(c.id) and private.hc_dossier_complet(c.id,m.type_mission) and (
 case when m.type_mission='professionnel' then
 exists(select 1 from public.professionnel_badges b where b.professionnel_id=c.id and b.decision='oui'
 and b.metier=any(c.metiers)
 and b.metier=coalesce(nullif(cl.professionnel_details->>'specialite',''),cl.professionnel_details->>'mission'))
 else m.type_mission=any(public.activites_validees_partenaire()) end))
$function$;

-- Contrôler aussi les voies directes (RPC SECURITY DEFINER, admin, service).
CREATE OR REPLACE FUNCTION private.hc_garder_candidature_dossier()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE categorie text;
BEGIN
 IF TG_OP='UPDATE' AND NEW.etat IS NOT DISTINCT FROM OLD.etat
  AND NEW.convoyeur_id IS NOT DISTINCT FROM OLD.convoyeur_id AND NEW.opportunite_id IS NOT DISTINCT FROM OLD.opportunite_id THEN RETURN NEW; END IF;
 IF NEW.etat NOT IN ('a_etudier','preselectionne','retenu') THEN RETURN NEW; END IF;
 SELECT o.categorie INTO categorie FROM public.opportunites o WHERE o.id=NEW.opportunite_id;
 IF NOT private.hc_dossier_complet(NEW.convoyeur_id,categorie) THEN
  RAISE EXCEPTION 'Dossier incomplet : compléter les pièces obligatoires avant candidature ou sélection.' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS hc_garder_candidature_dossier ON public.opportunite_candidatures;
CREATE TRIGGER hc_garder_candidature_dossier BEFORE INSERT OR UPDATE OF etat,convoyeur_id,opportunite_id ON public.opportunite_candidatures
 FOR EACH ROW EXECUTE FUNCTION private.hc_garder_candidature_dossier();
REVOKE ALL ON FUNCTION private.hc_garder_candidature_dossier() FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION private.hc_garder_attribution_dossier()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF NEW.convoyeur_id IS NULL THEN RETURN NEW; END IF;
 -- Une nouvelle attribution ou l'acceptation d'une mission non attribuée définitivement.
 IF TG_OP='UPDATE' AND NEW.convoyeur_id IS NOT DISTINCT FROM OLD.convoyeur_id
   AND NOT (OLD.statut IN ('brouillon','en_attente','proposee') AND NEW.statut IN ('acceptee','en_cours')) THEN RETURN NEW; END IF;
 -- Ne permet pas de contourner le portrait via attribution directe.
 IF NOT private.hc_portrait_valide(NEW.convoyeur_id) OR NOT private.hc_dossier_complet(NEW.convoyeur_id,coalesce(NEW.type_mission,'convoyage')) THEN
  RAISE EXCEPTION 'Photo ou dossier incomplet : nouvelle mission non attribuable.' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS hc_garder_attribution_dossier ON public.missions;
CREATE TRIGGER hc_garder_attribution_dossier BEFORE INSERT OR UPDATE OF convoyeur_id,statut ON public.missions
 FOR EACH ROW EXECUTE FUNCTION private.hc_garder_attribution_dossier();
REVOKE ALL ON FUNCTION private.hc_garder_attribution_dossier() FROM PUBLIC,anon,authenticated;

-- V22, préparation locale exclusivement ; ne pas appliquer à la base partagée sans autorisation.

CREATE TABLE private.hc_communications (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), auteur uuid NOT NULL,
 titre text NOT NULL CHECK (char_length(btrim(titre)) BETWEEN 1 AND 120),
 contenu text NOT NULL CHECK (char_length(btrim(contenu)) BETWEEN 1 AND 8000),
 metier text CHECK (metier IS NULL OR metier IN ('convoyage','nettoyage','jockey','accueil_preparation','soutien_administratif','mecanique','carrosserie','diagnostic')),
 cree_at timestamptz NOT NULL DEFAULT now(), publie_at timestamptz, archive_at timestamptz,
 CHECK (archive_at IS NULL OR publie_at IS NOT NULL)
);
CREATE TABLE private.hc_communication_destinataires (
 communication_id uuid NOT NULL REFERENCES private.hc_communications(id),
 compte_id uuid NOT NULL, partenaire_id uuid NOT NULL,
 recu_at timestamptz, valide_at timestamptz,
 PRIMARY KEY(communication_id,compte_id), CHECK(valide_at IS NULL OR recu_at IS NOT NULL)
);
CREATE INDEX ON private.hc_communication_destinataires(compte_id,communication_id);
CREATE INDEX ON private.hc_communication_destinataires(partenaire_id,communication_id);
ALTER TABLE private.hc_communications ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_communication_destinataires ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_communications,private.hc_communication_destinataires FROM PUBLIC,anon,authenticated;
-- Pas de politique directe : seules les RPC ci-dessous sont autorisées.
CREATE FUNCTION public.hc_communication_brouillon(p_id uuid,p_titre text,p_contenu text,p_metier text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_id uuid;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 IF p_id IS NULL THEN
  INSERT INTO private.hc_communications(auteur,titre,contenu,metier) VALUES(auth.uid(),btrim(p_titre),btrim(p_contenu),nullif(p_metier,'')) RETURNING id INTO v_id;
 ELSE
  UPDATE private.hc_communications SET titre=btrim(p_titre),contenu=btrim(p_contenu),metier=nullif(p_metier,'') WHERE id=p_id AND publie_at IS NULL RETURNING id INTO v_id;
  IF v_id IS NULL THEN RAISE EXCEPTION 'Brouillon introuvable ou déjà publié'; END IF;
 END IF;
 RETURN v_id;
END $$;
CREATE FUNCTION public.hc_communication_publier(p_id uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v private.hc_communications%ROWTYPE; n integer;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 SELECT * INTO v FROM private.hc_communications WHERE id=p_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Communication introuvable'; END IF;
 IF v.archive_at IS NOT NULL THEN RAISE EXCEPTION 'Communication archivée'; END IF;
 IF v.publie_at IS NULL THEN
  INSERT INTO private.hc_communication_destinataires(communication_id,compte_id,partenaire_id)
  SELECT v.id,c.auth_user_id,c.id FROM (
    SELECT DISTINCT ON (p.auth_user_id) p.* FROM public.convoyeurs p WHERE p.auth_user_id IS NOT NULL AND p.statut IS DISTINCT FROM 'refuse' ORDER BY p.auth_user_id,p.created_at DESC NULLS LAST,p.id
  ) c WHERE c.statut='actif' AND c.bloque IS FALSE
  AND (v.metier IS NULL OR EXISTS (SELECT 1 FROM public.professionnel_badges b WHERE b.professionnel_id=c.id AND b.metier=v.metier AND b.decision='oui' AND b.metier=ANY(c.metiers))
  OR (coalesce(cardinality(c.metiers),0)=0 AND v.metier IN ('convoyage','nettoyage') AND EXISTS(SELECT 1 FROM public.convoyeur_decisions d WHERE d.convoyeur_id=c.id AND d.activite=v.metier AND d.decision='oui')));
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n=0 THEN RAISE EXCEPTION 'Aucun partenaire actif ne correspond à cette audience'; END IF;
  UPDATE private.hc_communications SET publie_at=now() WHERE id=v.id;
 ELSE SELECT count(*)::integer INTO n FROM private.hc_communication_destinataires WHERE communication_id=v.id; END IF;
 RETURN n;
END $$;
CREATE FUNCTION public.hc_communication_archiver(p_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 UPDATE private.hc_communications SET archive_at=coalesce(archive_at,now()) WHERE id=p_id AND publie_at IS NOT NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Communication publiée introuvable'; END IF;
END $$;
CREATE FUNCTION public.hc_communications_admin()
RETURNS TABLE(id uuid,titre text,contenu text,metier text,cree_at timestamptz,publie_at timestamptz,archive_at timestamptz,destinataires bigint,recus bigint,valides bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT a.id,a.titre,a.contenu,a.metier,a.cree_at,a.publie_at,a.archive_at,count(d.compte_id),count(d.recu_at),count(d.valide_at) FROM private.hc_communications a LEFT JOIN private.hc_communication_destinataires d ON d.communication_id=a.id GROUP BY a.id ORDER BY a.cree_at DESC,a.id;
END $$;
CREATE FUNCTION public.hc_communications_partenaire_admin(p_partenaire uuid)
RETURNS TABLE(id uuid,titre text,publie_at timestamptz,archive_at timestamptz,recu_at timestamptz,valide_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT a.id,a.titre,a.publie_at,a.archive_at,d.recu_at,d.valide_at FROM private.hc_communication_destinataires d JOIN private.hc_communications a ON a.id=d.communication_id WHERE d.partenaire_id=p_partenaire ORDER BY a.publie_at DESC,a.id;
END $$;
CREATE FUNCTION private.hc_communication_compte_actif()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT auth.uid() IS NOT NULL AND EXISTS (SELECT 1 FROM public.convoyeurs c WHERE c.id=public.convoyeur_de_session() AND c.auth_user_id=auth.uid() AND c.statut='actif' AND c.bloque IS FALSE)
$$;
REVOKE ALL ON FUNCTION private.hc_communication_compte_actif() FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.hc_communications_mes_annonces()
RETURNS TABLE(id uuid,titre text,contenu text,publie_at timestamptz,recu_at timestamptz,valide_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NOT private.hc_communication_compte_actif() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT a.id,a.titre,a.contenu,a.publie_at,d.recu_at,d.valide_at FROM private.hc_communication_destinataires d JOIN private.hc_communications a ON a.id=d.communication_id WHERE d.compte_id=auth.uid() AND a.publie_at IS NOT NULL AND a.archive_at IS NULL ORDER BY a.publie_at DESC,a.id;
END $$;
CREATE FUNCTION public.hc_communication_reception(p_id uuid,p_valider boolean DEFAULT false)
RETURNS TABLE(recu_at timestamptz,valide_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NOT private.hc_communication_compte_actif() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 -- Même verrou que l’archivage : aucune nouvelle prise de connaissance après l’archive.
 PERFORM 1 FROM private.hc_communications a WHERE a.id=p_id AND a.publie_at IS NOT NULL AND a.archive_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Communication indisponible'; END IF;
 RETURN QUERY UPDATE private.hc_communication_destinataires d SET recu_at=coalesce(d.recu_at,now()),valide_at=CASE WHEN p_valider IS TRUE THEN coalesce(d.valide_at,now()) ELSE d.valide_at END WHERE d.communication_id=p_id AND d.compte_id=auth.uid() RETURNING d.recu_at,d.valide_at;
 IF NOT FOUND THEN RAISE EXCEPTION 'Communication indisponible'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.hc_communication_brouillon(uuid,text,text,text),public.hc_communication_publier(uuid),public.hc_communication_archiver(uuid),public.hc_communications_admin(),public.hc_communications_partenaire_admin(uuid),public.hc_communications_mes_annonces(),public.hc_communication_reception(uuid,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hc_communication_brouillon(uuid,text,text,text),public.hc_communication_publier(uuid),public.hc_communication_archiver(uuid),public.hc_communications_admin(),public.hc_communications_partenaire_admin(uuid),public.hc_communications_mes_annonces(),public.hc_communication_reception(uuid,boolean) TO authenticated;

COMMIT;
