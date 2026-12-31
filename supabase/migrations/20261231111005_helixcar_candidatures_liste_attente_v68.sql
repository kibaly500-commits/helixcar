-- V68 : migration activée après autorisation. Aucun envoi réel.
BEGIN;
CREATE TABLE IF NOT EXISTS private.hc_candidatures_statuts_historique (
  operation uuid PRIMARY KEY,
  candidature_id uuid NOT NULL REFERENCES public.convoyeurs(id) ON DELETE CASCADE,
  ancien_statut text NOT NULL,
  nouveau_statut text NOT NULL,
  motif text NOT NULL CHECK (char_length(btrim(motif)) BETWEEN 3 AND 500),
  administrateur_id uuid NOT NULL,
  cree_le timestamptz NOT NULL DEFAULT now(),
  courriel_intention text,
  courriel_etat text NOT NULL CHECK (courriel_etat IN ('non_envoye_recette','sans_envoi')),
  CHECK ((ancien_statut,nouveau_statut) IN (('en_attente','liste_attente'),('refuse','liste_attente'),('liste_attente','en_attente'))),
  CHECK ((nouveau_statut='liste_attente' AND courriel_intention IS NOT DISTINCT FROM 'candidature_liste_attente' AND courriel_etat='non_envoye_recette') OR
         (nouveau_statut='en_attente' AND courriel_intention IS NULL AND courriel_etat='sans_envoi'))
);
ALTER TABLE private.hc_candidatures_statuts_historique ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.hc_candidatures_statuts_historique FROM PUBLIC, anon, authenticated;
CREATE INDEX IF NOT EXISTS hc_candidatures_statuts_historique_dossier
  ON private.hc_candidatures_statuts_historique(candidature_id,cree_le DESC,operation);

-- Les anciennes interfaces ne peuvent plus faire disparaître un dossier via PATCH refuse.
-- Les transitions liste_attente doivent correspondre à une opération administrative journalisée.
CREATE OR REPLACE FUNCTION private.hc_garde_liste_attente()
RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $$
DECLARE v_operation uuid;
BEGIN
  IF NEW.statut='liste_attente' AND NEW.auth_user_id IS NOT NULL THEN
    RAISE EXCEPTION 'Une candidature en liste d’attente ne peut pas activer de compte.' USING ERRCODE='42501';
  END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.statut IN ('refuse','liste_attente') THEN
      RAISE EXCEPTION 'Utilisez la gestion de candidature.' USING ERRCODE='42501';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.statut IS NOT DISTINCT FROM OLD.statut THEN RETURN NEW; END IF;
  IF NEW.statut='refuse' THEN
    RAISE EXCEPTION 'Le refus définitif a été retiré : utilisez la liste d’attente.' USING ERRCODE='42501';
  END IF;
  IF NEW.statut='liste_attente' OR OLD.statut IN ('liste_attente','refuse') THEN
    IF current_user <> 'postgres' OR auth.uid() IS NULL OR NOT public.est_admin() THEN
      RAISE EXCEPTION 'Transition réservée au parcours administratif de candidature.' USING ERRCODE='42501';
    END IF;
    BEGIN
      v_operation := nullif(current_setting('hc.candidature_attente_operation',true),'')::uuid;
    EXCEPTION WHEN invalid_text_representation THEN v_operation := NULL; END;
    IF v_operation IS NULL OR NOT EXISTS (
      SELECT 1 FROM private.hc_candidatures_statuts_historique h
      WHERE h.operation=v_operation AND h.candidature_id=OLD.id
        AND h.ancien_statut=OLD.statut AND h.nouveau_statut=NEW.statut
        AND h.administrateur_id=auth.uid()
    ) THEN
      RAISE EXCEPTION 'Le motif et le journal de transition sont obligatoires.' USING ERRCODE='42501';
    END IF;
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.hc_garde_liste_attente() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS hc_garde_liste_attente ON public.convoyeurs;
CREATE TRIGGER hc_garde_liste_attente
  BEFORE INSERT OR UPDATE OF statut,auth_user_id ON public.convoyeurs
  FOR EACH ROW EXECUTE FUNCTION private.hc_garde_liste_attente();

CREATE OR REPLACE FUNCTION public.hc_reclasser_candidature(
  p_candidature uuid, p_statut_attendu text, p_nouveau_statut text, p_motif text, p_operation uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_motif text := btrim(p_motif);
  v_candidat public.convoyeurs%ROWTYPE;
  v_operation private.hc_candidatures_statuts_historique%ROWTYPE;
BEGIN
  IF v_uid IS NULL OR NOT public.est_admin() THEN
    RAISE EXCEPTION 'Accès administrateur requis.' USING ERRCODE='42501';
  END IF;
  IF p_candidature IS NULL OR p_operation IS NULL OR v_motif IS NULL OR char_length(v_motif) NOT BETWEEN 3 AND 500
     OR NOT coalesce((p_statut_attendu,p_nouveau_statut) IN (('en_attente','liste_attente'),('refuse','liste_attente'),('liste_attente','en_attente')),false) THEN
    RETURN jsonb_build_object('ok',false,'code','PARAMETRES_INVALIDES');
  END IF;
  SELECT * INTO v_candidat FROM public.convoyeurs WHERE id=p_candidature FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok',false,'code','INTROUVABLE'); END IF;
  SELECT * INTO v_operation FROM private.hc_candidatures_statuts_historique WHERE operation=p_operation;
  IF FOUND THEN
    IF v_operation.candidature_id=p_candidature AND v_operation.ancien_statut=p_statut_attendu
       AND v_operation.nouveau_statut=p_nouveau_statut AND v_operation.motif=v_motif AND v_operation.administrateur_id=v_uid THEN
      RETURN jsonb_build_object('ok',true,'code','DEJA_ENREGISTREE','statut',v_candidat.statut,'courriel_etat',v_operation.courriel_etat);
    END IF;
    RETURN jsonb_build_object('ok',false,'code','OPERATION_INCOHERENTE');
  END IF;
  IF v_candidat.statut IS DISTINCT FROM p_statut_attendu OR v_candidat.auth_user_id IS NOT NULL
     OR coalesce(v_candidat.bloque,false) THEN
    RETURN jsonb_build_object('ok',false,'code','ETAT_MODIFIE');
  END IF;
  -- Historique et statut sont atomiques. Aucune adresse, aucun envoi ni outbox de livraison.
  INSERT INTO private.hc_candidatures_statuts_historique(
    operation,candidature_id,ancien_statut,nouveau_statut,motif,administrateur_id,courriel_intention,courriel_etat
  ) VALUES(p_operation,p_candidature,p_statut_attendu,p_nouveau_statut,v_motif,v_uid,
    CASE WHEN p_nouveau_statut='liste_attente' THEN 'candidature_liste_attente' END,
    CASE WHEN p_nouveau_statut='liste_attente' THEN 'non_envoye_recette' ELSE 'sans_envoi' END)
  ON CONFLICT(operation) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok',false,'code','OPERATION_INCOHERENTE'); END IF;
  PERFORM set_config('hc.candidature_attente_operation',p_operation::text,true);
  UPDATE public.convoyeurs SET statut=p_nouveau_statut WHERE id=p_candidature;
  PERFORM set_config('hc.candidature_attente_operation','',true);
  RETURN jsonb_build_object('ok',true,'code','ENREGISTREE','statut',p_nouveau_statut,
    'courriel_etat',CASE WHEN p_nouveau_statut='liste_attente' THEN 'non_envoye_recette' ELSE 'sans_envoi' END);
END $$;
ALTER FUNCTION public.hc_reclasser_candidature(uuid,text,text,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.hc_reclasser_candidature(uuid,text,text,text,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.hc_reclasser_candidature(uuid,text,text,text,uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.hc_historique_candidature(p_candidature uuid)
RETURNS TABLE(ancien_statut text,nouveau_statut text,motif text,cree_le timestamptz,courriel_etat text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.est_admin() THEN
    RAISE EXCEPTION 'Accès administrateur requis.' USING ERRCODE='42501';
  END IF;
  RETURN QUERY SELECT h.ancien_statut,h.nouveau_statut,h.motif,h.cree_le,h.courriel_etat
    FROM private.hc_candidatures_statuts_historique h WHERE h.candidature_id=p_candidature
    ORDER BY h.cree_le DESC,h.operation;
END $$;
ALTER FUNCTION public.hc_historique_candidature(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.hc_historique_candidature(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.hc_historique_candidature(uuid) TO authenticated;

-- Défense complémentaire : une candidature en attente n'est pas un espace professionnel.
CREATE OR REPLACE FUNCTION public.convoyeur_de_session()
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $$
  select c.id from public.convoyeurs c
  where c.auth_user_id=auth.uid() and c.statut is distinct from 'refuse' and c.statut is distinct from 'liste_attente'
  order by c.created_at desc limit 1
$$;
CREATE OR REPLACE FUNCTION public.roles_utilisateur()
RETURNS TABLE(role text) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $$
  select 'admin'::text where exists(select 1 from public.admins a where a.auth_user_id=auth.uid() and a.actif is true)
  union all
  select 'partenaire'::text where exists(select 1 from public.convoyeurs c where c.auth_user_id=auth.uid()
    and c.statut is distinct from 'refuse' and c.statut is distinct from 'liste_attente')
  union all
  select 'client'::text where exists(select 1 from public.clients cl where cl.auth_user_id=auth.uid())
$$;

-- Reprendre un ancien dossier sans portrait ne l'active pas. Les autres contrôles restent identiques.
CREATE OR REPLACE FUNCTION private.exiger_portrait_inscription_finale()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF TG_OP='UPDATE' AND NEW.statut IS NOT DISTINCT FROM OLD.statut THEN RETURN NEW; END IF;
 -- Retour administratif au réexamen uniquement ; la garde journalisée valide la transition.
 IF TG_OP='UPDATE' AND OLD.statut='liste_attente' AND NEW.statut='en_attente' THEN RETURN NEW; END IF;
 IF NEW.statut IN ('en_attente','actif') AND NOT EXISTS (
   SELECT 1 FROM storage.objects o JOIN storage.buckets b ON b.id=o.bucket_id AND b.public IS FALSE
   WHERE o.bucket_id='portraits-partenaires' AND o.name=NEW.photo_profil_chemin
        AND o.metadata->>'mimetype' IN ('image/jpeg','image/png')
        AND ((NEW.auth_user_id IS NOT NULL AND split_part(NEW.photo_profil_chemin,'/',1)=NEW.auth_user_id::text)
         OR NEW.photo_profil_chemin ~ '^inscription/[0-9a-f-]{36}[.](jpg|png)$')
 ) THEN RAISE EXCEPTION 'Ajoutez votre photo professionnelle pour finaliser votre inscription.' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $function$
;

-- Refuser le rattachement au compte avec une réponse métier, sans créer de rôle.
CREATE OR REPLACE FUNCTION public.ajouter_role_partenaire(p_convoyeur_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_uid    uuid := auth.uid();
  v_email  text;
  v_conf   timestamptz;
  v_fiche  public.convoyeurs%rowtype;
  v_deja   uuid;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'code', 'NON_AUTHENTIFIE');
  end if;

  select u.email, u.email_confirmed_at into v_email, v_conf
    from auth.users u where u.id = v_uid;
  if v_conf is null then
    return jsonb_build_object('ok', false, 'code', 'ADRESSE_NON_CONFIRMEE');
  end if;

  select * into v_fiche from public.convoyeurs c where c.id = p_convoyeur_id;
  -- Réponse IDENTIQUE pour « la fiche n'existe pas » et « elle ne vous
  -- appartient pas » : sans quoi, essayer des identifiants renseignerait
  -- sur l'existence des candidatures.
  if not found or lower(coalesce(v_fiche.email, '')) is distinct from lower(coalesce(v_email, '')) then
    return jsonb_build_object('ok', false, 'code', 'INTROUVABLE');
  end if;

  if v_fiche.statut = 'liste_attente' then
    return jsonb_build_object('ok', false, 'code', 'CANDIDATURE_LISTE_ATTENTE');
  end if;
  if v_fiche.auth_user_id = v_uid then
    return jsonb_build_object('ok', true, 'code', 'DEJA_RATTACHEE', 'convoyeur_id', v_fiche.id);
  end if;
  if v_fiche.auth_user_id is not null then
    return jsonb_build_object('ok', false, 'code', 'DEJA_RATTACHEE_AILLEURS');
  end if;

  -- Une identité ne porte qu'UNE fiche partenaire.
  select c.id into v_deja from public.convoyeurs c
   where c.auth_user_id = v_uid and c.statut is distinct from 'refuse'
   limit 1;
  if v_deja is not null then
    return jsonb_build_object('ok', false, 'code', 'ROLE_DEJA_PRESENT', 'convoyeur_id', v_deja);
  end if;

  begin
    update public.convoyeurs set auth_user_id = v_uid where id = p_convoyeur_id;
  exception when unique_violation then
    -- Deux appels simultanés : le second constate que le premier a
    -- gagné, et ne crée surtout pas une seconde fiche.
    return jsonb_build_object('ok', false, 'code', 'ROLE_DEJA_PRESENT');
  end;

  return jsonb_build_object('ok', true, 'code', 'RATTACHEE', 'convoyeur_id', p_convoyeur_id);
end $function$
;

-- Les ACL des fonctions préexistantes restent inchangées avec CREATE OR REPLACE.
COMMIT;
