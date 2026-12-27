-- PROPOSITION V18, recette seule. Aucun backfill.
-- Publication indépendante du partage manuel existant. Tous les états/contrôles/
-- paiements historiques restent inchangés. Seul le contrôle final admin appelle
-- la publication. Le ledger retient les UUID des versions exactes, pas les pièces.
CREATE TABLE private.hc_auto_fin_config (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  recette_seule boolean NOT NULL DEFAULT true
);
INSERT INTO private.hc_auto_fin_config(id) VALUES(true);
ALTER TABLE private.hc_auto_fin_config ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_auto_fin_config FROM PUBLIC,anon,authenticated;

CREATE TABLE private.hc_auto_fin_publications (
  mission_id uuid NOT NULL REFERENCES public.missions(id) ON DELETE CASCADE,
  controle_id uuid NOT NULL REFERENCES public.controles_fin_mission(id) ON DELETE RESTRICT,
  client_id uuid NOT NULL,
  convoyeur_id uuid NOT NULL,
  bucket text NOT NULL CHECK(bucket IN ('pieces-missions','demandes-documents-mission')),
  document_id uuid NOT NULL,
  publie_le timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(mission_id,bucket,document_id)
);
ALTER TABLE private.hc_auto_fin_publications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_auto_fin_publications FROM PUBLIC,anon,authenticated;

CREATE FUNCTION private.hc_auto_fin_active(mid uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT mid IS NOT NULL AND (
   coalesce((SELECT NOT recette_seule FROM private.hc_auto_fin_config WHERE id),false)
   OR coalesce(private.hc_notification_recette(mid,NULL::uuid),false)
 )
$$;

-- Interne uniquement. Aucun accès aux états des lieux, factures, selfies,
-- pièces libres/internes, modèles source ou historiques de corrections.
-- On exige la version courante même pour une pièce déjà publiée, afin de
-- retirer une version devenue invalide sans publier les nouvelles révisions.
CREATE FUNCTION private.hc_auto_fin_candidats(mid uuid)
RETURNS TABLE(bucket text,document_id uuid,titre text,chemin text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT 'pieces-missions'::text,p.id,
   CASE p.categorie
     WHEN 'lettre_signee' THEN CASE WHEN m.restitution THEN 'Lettre de voiture signée · Livraison' ELSE 'Lettre de voiture signée' END
     WHEN 'lettre_restitution' THEN 'Lettre de voiture signée · Restitution'
     ELSE 'Attestation de prestation signée'
   END::text,p.chemin
 FROM public.missions m
 JOIN public.convoyeurs cv ON cv.id=m.convoyeur_id
 JOIN public.pieces_mission p ON p.mission_id=m.id AND p.client_id=m.client_id
 WHERE m.id=mid AND p.auteur_role='Partenaire' AND p.auteur=cv.auth_user_id
   AND p.etat='valide'
   AND ((coalesce(m.type_mission,'convoyage')='convoyage' AND (
        (p.categorie='lettre_signee' AND m.lettre_voiture_signee_url='pieces-missions/'||p.chemin)
        OR (p.categorie='lettre_restitution' AND m.restitution IS TRUE)))
       OR (m.type_mission IN ('nettoyage','professionnel') AND p.categorie='attestation_prestation'))
   AND NOT EXISTS(SELECT 1 FROM public.pieces_mission v WHERE v.remplace_piece_id=p.id)
   AND NOT EXISTS(
     SELECT 1 FROM public.pieces_mission n
     WHERE n.mission_id=p.mission_id AND n.categorie=p.categorie
       AND n.auteur_role='Partenaire' AND n.auteur=cv.auth_user_id
       AND n.etat<>'remplace' AND NOT EXISTS(SELECT 1 FROM public.pieces_mission v WHERE v.remplace_piece_id=n.id)
       AND (n.created_at,n.id)>(p.created_at,p.id)
   )
   AND p.chemin LIKE p.client_id::text||'/'||p.auteur::text||'/%'
   AND EXISTS(SELECT 1 FROM storage.objects o JOIN storage.buckets b ON b.id=o.bucket_id
         WHERE o.bucket_id='pieces-missions' AND o.name=p.chemin AND b.public IS FALSE)
 UNION ALL
 SELECT 'demandes-documents-mission'::text,r.id,
   (d.titre||' · Document complété')::text,r.chemin
 FROM public.missions m
 JOIN public.convoyeurs cv ON cv.id=m.convoyeur_id
 JOIN public.demandes_documents_mission d ON d.mission_id=m.id
 JOIN public.retours_documents_mission r ON r.demande_id=d.id AND r.partenaire_id=m.convoyeur_id
 WHERE m.id=mid AND d.annule_le IS NULL AND r.auteur=cv.auth_user_id AND r.etat='valide'
   AND r.controle_le IS NOT NULL AND r.controle_par IS NOT NULL
   AND NOT EXISTS(SELECT 1 FROM public.retours_documents_mission n WHERE n.remplace_id=r.id)
   AND NOT EXISTS(
     SELECT 1 FROM public.retours_documents_mission n
     WHERE n.demande_id=r.demande_id AND n.partenaire_id=r.partenaire_id
       AND NOT EXISTS(SELECT 1 FROM public.retours_documents_mission v WHERE v.remplace_id=n.id)
       AND (n.envoye_le,n.id)>(r.envoye_le,r.id)
   )
   AND private.hc_doc_chemin_valide(r.chemin,'retour',d.id,r.auteur)
   AND EXISTS(SELECT 1 FROM storage.objects o JOIN storage.buckets b ON b.id=o.bucket_id
         WHERE o.bucket_id='demandes-documents-mission' AND o.name=r.chemin AND b.public IS FALSE)
$$;

CREATE FUNCTION private.hc_auto_fin_publier(mid uuid,cid uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Administration requise'; END IF;
 IF NOT private.hc_auto_fin_active(mid) THEN RETURN; END IF;
 IF NOT EXISTS(
   SELECT 1 FROM public.missions m JOIN public.controles_fin_mission c ON c.mission_id=m.id
   WHERE m.id=mid AND m.statut='terminee' AND m.validee_paiement IS TRUE
     AND c.id=cid AND c.decision='validee' AND c.auteur=auth.uid()
 ) THEN RAISE EXCEPTION 'Contrôle final requis'; END IF;
 INSERT INTO private.hc_auto_fin_publications(mission_id,controle_id,client_id,convoyeur_id,bucket,document_id)
 SELECT mid,cid,m.client_id,m.convoyeur_id,c.bucket,c.document_id FROM public.missions m CROSS JOIN LATERAL private.hc_auto_fin_candidats(m.id) c WHERE m.id=mid
 ON CONFLICT DO NOTHING;
END $$;

-- Projection minimale : ni auteur, commentaire, nom de fichier original,
-- consigne interne, ni état des lieux. Le chemin n'est transmis que pour
-- créer un lien signé temporaire du document explicitement publié.
CREATE FUNCTION private.hc_auto_fin_client(mid uuid,bfilter text,pfilter text)
RETURNS TABLE(mission_id uuid,client_id uuid,bucket text,document_id uuid,titre text,chemin text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT m.id,m.client_id,p.bucket,p.document_id,d.titre,d.chemin
 FROM private.hc_auto_fin_publications p
 JOIN public.missions m ON m.id=p.mission_id AND m.client_id=p.client_id AND m.convoyeur_id=p.convoyeur_id
 JOIN public.clients c ON c.id=m.client_id AND c.auth_user_id=auth.uid()
 JOIN public.controles_fin_mission ctl ON ctl.id=p.controle_id AND ctl.mission_id=m.id AND ctl.decision='validee'
 JOIN LATERAL private.hc_auto_fin_candidats(m.id) d ON d.bucket=p.bucket AND d.document_id=p.document_id
 WHERE auth.uid() IS NOT NULL AND private.compte_ouvert()
   AND (mid IS NULL OR m.id=mid) AND (bfilter IS NULL OR p.bucket=bfilter)
   AND (pfilter IS NULL OR d.chemin=pfilter)
   AND m.statut='terminee' AND m.validee_paiement IS TRUE
   AND private.hc_auto_fin_active(m.id)
   AND NOT EXISTS(SELECT 1 FROM public.controles_fin_mission x WHERE x.mission_id=m.id AND x.created_at>ctl.created_at AND x.decision<>'validee')
$$;
CREATE FUNCTION public.hc_documents_fin_client(mid uuid DEFAULT NULL)
RETURNS TABLE(mission_id uuid,client_id uuid,bucket text,document_id uuid,titre text,chemin text)
LANGUAGE sql STABLE SET search_path='' AS $$ SELECT * FROM private.hc_auto_fin_client(mid,NULL,NULL) $$;
CREATE FUNCTION private.hc_auto_fin_stockage(b text,p text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT b IN ('pieces-missions','demandes-documents-mission') AND
 EXISTS(SELECT 1 FROM private.hc_auto_fin_client(NULL,b,p))
$$;
-- Indication admin, aucun droit client supplémentaire.
CREATE FUNCTION private.hc_auto_fin_admin(mid uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT auth.uid() IS NOT NULL AND public.est_admin() AND private.hc_auto_fin_active(mid)
$$;
CREATE FUNCTION public.hc_documents_fin_publication_active(mid uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path='' AS $$ SELECT private.hc_auto_fin_admin(mid) $$;

REVOKE ALL ON FUNCTION private.hc_auto_fin_active(uuid),private.hc_auto_fin_candidats(uuid),private.hc_auto_fin_publier(uuid,uuid),private.hc_auto_fin_client(uuid,text,text),private.hc_auto_fin_stockage(text,text),private.hc_auto_fin_admin(uuid),public.hc_documents_fin_client(uuid),public.hc_documents_fin_publication_active(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.hc_auto_fin_client(uuid,text,text),private.hc_auto_fin_stockage(text,text),private.hc_auto_fin_admin(uuid),public.hc_documents_fin_client(uuid),public.hc_documents_fin_publication_active(uuid) TO authenticated;

-- Extension précise de la lecture uniquement; pas de modification de la table
-- pieces_mission (ses commentaires/identités restent privés).
CREATE POLICY hc_auto_fin_storage_read ON storage.objects FOR SELECT TO authenticated
 USING(bucket_id IN ('pieces-missions','demandes-documents-mission') AND private.hc_auto_fin_stockage(bucket_id,name));
-- L'ancienne politique restrictive du bucket custom doit aussi accepter
-- le document de retour exact publié. Les modèles source restent exclus et
-- tous les droits historiques, d'insertion/suppression/mise à jour, demeurent.
ALTER POLICY hc_custom_docs_read_guard ON storage.objects TO authenticated
 USING(bucket_id<>'demandes-documents-mission' OR private.hc_doc_stockage(name,'select') OR private.hc_auto_fin_stockage(bucket_id,name));

-- Fonction originale live conservée, trois additions seulement :
-- déclaration controle_id, audit RETURNING, appel de publication après validation.
CREATE OR REPLACE FUNCTION private.controler_fin_mission(mid uuid, decision text, commentaire text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m public.missions%rowtype; phases text[]; ids uuid[]; controle_id uuid;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Administration requise';end if;
 select * into m from public.missions where id=mid for update;
 if not found or m.convoyeur_id is null or m.statut not in ('edl_termine','fini','terminee') then raise exception 'Réalisation non terminée ou partenaire absent';end if;
 if m.validee_paiement then raise exception 'Mission déjà validée pour facturation';end if;
 if decision not in ('validee','a_corriger') or decision is null then raise exception 'Décision invalide';end if;
 if decision='a_corriger' and length(trim(coalesce(commentaire,'')))<3 then raise exception 'Précisez la correction attendue';end if;
 if decision='validee' then
  if coalesce(m.type_mission,'convoyage')='convoyage' then
   if nullif(trim(m.lettre_voiture_signee_url),'') is null then raise exception 'Lettre de voiture signée (aller) manquante';end if;
   if private.hc_documents_fin_actifs(mid) and m.restitution and m.statut<>'terminee' and not exists(select 1 from public.pieces_mission p where p.mission_id=mid and p.categorie='lettre_restitution' and p.etat<>'remplace' and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Lettre de voiture signée (restitution) manquante';end if;
   phases:=case when m.restitution then array['depart','arrivee','restitution_depart','restitution_arrivee'] else array['depart','arrivee'] end;
   if exists(select 1 from unnest(phases) p where not exists(select 1 from public.etats_des_lieux e where e.mission_id=mid and e.phase=p and nullif(e.signature_url,'') is not null and e.vehicule_source_id is not distinct from m.vehicule_source_id)) then raise exception 'États des lieux signés incomplets';end if;
  elsif private.hc_documents_fin_actifs(mid) and m.type_mission in ('nettoyage','professionnel') and m.statut<>'terminee' and not exists(select 1 from public.pieces_mission p where p.mission_id=mid and p.categorie='attestation_prestation' and p.etat<>'remplace' and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Attestation de prestation signée manquante';
  end if;
  if exists(select 1 from public.pieces_mission p where p.mission_id=mid and (p.obligatoire or p.categorie in ('lettre_signee','lettre_restitution','attestation_prestation')) and p.etat='a_corriger' and (p.categorie<>'lettre_signee' or 'pieces-missions/'||p.chemin=m.lettre_voiture_signee_url) and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Un document obligatoire reste à corriger';end if;
  if m.remuneration_prevue is null or m.remuneration_prevue<=0 then raise exception 'Rémunération à vérifier';end if;
 end if;
 select array_agg(id) into ids from public.etats_des_lieux where mission_id=mid;
 insert into public.controles_fin_mission(mission_id,decision,commentaire,lettre_url,edl_ids) values(mid,decision,nullif(trim(commentaire),''),m.lettre_voiture_signee_url,coalesce(ids,'{}')) returning id into controle_id;
 if decision='validee' then
  if m.statut='edl_termine' then update public.missions set statut='fini' where id=mid;end if;
  update public.missions set statut='terminee',validee_paiement=true,date_validation_paiement=now(),prestation_validee_le=now() where id=mid;
  update public.pieces_mission set etat='valide' where mission_id=mid and (obligatoire or categorie in ('lettre_signee','lettre_restitution','attestation_prestation')) and etat='recu' and (categorie<>'lettre_signee' or 'pieces-missions/'||chemin=m.lettre_voiture_signee_url);
  -- Même transaction que le contrôle, après toutes les gardes et validations existantes.
  perform private.hc_auto_fin_publier(mid,controle_id);
 end if;
end $function$;
-- Activation globale uniquement après décision explicite :
-- UPDATE private.hc_auto_fin_config SET recette_seule=false WHERE id;

-- DRAFT: corrections cycle mission. Activation recette seulement, aucun backfill,
-- aucune écriture de paiement et aucun changement aux gardes de facturation.
-- À appliquer sur environnement isolé avant toute activation globale.
CREATE TABLE private.hc_lifecycle_config(
 id boolean PRIMARY KEY DEFAULT true CHECK(id),
 recette_seule boolean NOT NULL DEFAULT true
);
INSERT INTO private.hc_lifecycle_config(id) VALUES(true);
ALTER TABLE private.hc_lifecycle_config ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_lifecycle_config FROM PUBLIC,anon,authenticated;

CREATE FUNCTION private.hc_lifecycle_active(mid uuid,cid uuid DEFAULT NULL)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT coalesce((SELECT NOT recette_seule FROM private.hc_lifecycle_config WHERE id),false)
 OR (mid IS NOT NULL AND coalesce(private.hc_notification_recette(mid,NULL::uuid),false))
 OR (mid IS NULL AND cid IS NOT NULL AND EXISTS(
   SELECT 1 FROM public.devis d WHERE d.client_id=cid AND private.hc_notification_recette(NULL::uuid,d.id)
 ))
$$;
CREATE FUNCTION private.hc_mission_cloturee(statut text, valide boolean)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT coalesce(valide,false) OR coalesce(statut IN ('terminee','annule','annulee'),false)
$$;
CREATE FUNCTION private.hc_mission_commencee(statut text, valide boolean)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT private.hc_mission_cloturee(statut,valide) OR coalesce(statut IN
 ('en_cours','restitution_requise','restitution_en_cours','edl_termine','fini'),false)
$$;
ALTER TABLE public.pieces_mission ADD COLUMN libelle text;
ALTER TABLE public.pieces_mission ADD CONSTRAINT hc_piece_libelle_taille
 CHECK(libelle IS NULL OR char_length(btrim(libelle)) BETWEEN 1 AND 100);

CREATE FUNCTION private.hc_garder_piece_cloturee() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m public.missions%rowtype; mid uuid; cid uuid; dossier_clos boolean;
BEGIN
 mid:=CASE WHEN TG_OP='DELETE' THEN OLD.mission_id ELSE NEW.mission_id END;
 cid:=CASE WHEN TG_OP='DELETE' THEN OLD.client_id ELSE NEW.client_id END;
 IF TG_OP='UPDATE' AND NEW.mission_id IS DISTINCT FROM OLD.mission_id AND
    (private.hc_lifecycle_active(OLD.mission_id,OLD.client_id) OR private.hc_lifecycle_active(mid,cid))
    AND NOT (OLD.mission_id IS NULL AND NEW.mission_id IS NOT NULL AND public.est_admin()) THEN
   RAISE EXCEPTION 'Document rattaché à sa mission : transfert impossible' USING errcode='42501';
 END IF;
 IF NOT private.hc_lifecycle_active(mid,cid) THEN IF TG_OP='DELETE' THEN RETURN OLD;ELSE RETURN NEW;END IF;END IF;
 IF mid IS NOT NULL THEN
   SELECT * INTO m FROM public.missions WHERE id=mid FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Mission introuvable'; END IF;
   IF private.hc_mission_cloturee(m.statut,m.validee_paiement) THEN
     -- Seule transition automatique du contrôle final déjà dans cette transaction.
     -- Pas de possibilité de corriger, renommer, partager ou supprimer après clôture.
     IF TG_OP='UPDATE' AND public.est_admin() AND OLD.etat='recu' AND NEW.etat='valide'
       AND (to_jsonb(NEW)-'etat')=(to_jsonb(OLD)-'etat')
       AND m.statut='terminee' AND m.validee_paiement IS TRUE
       AND m.date_validation_paiement=transaction_timestamp()
       AND EXISTS(SELECT 1 FROM public.controles_fin_mission c
          WHERE c.mission_id=m.id AND c.decision='validee' AND c.auteur=auth.uid()
          AND c.created_at=transaction_timestamp())
     THEN RETURN NEW; END IF;
     RAISE EXCEPTION 'Mission clôturée : documents consultables uniquement' USING errcode='42501';
   END IF;
 ELSIF cid IS NOT NULL THEN
   -- Un dossier client ne doit pas servir à contourner la clôture si toutes ses
   -- missions sont effectivement closes. Avant création de mission, il reste ouvert.
   SELECT EXISTS(SELECT 1 FROM public.missions x WHERE x.client_id=cid)
      AND NOT EXISTS(SELECT 1 FROM public.missions x WHERE x.client_id=cid
        AND NOT private.hc_mission_cloturee(x.statut,x.validee_paiement)) INTO dossier_clos;
   IF dossier_clos THEN RAISE EXCEPTION 'Dossier clôturé : documents consultables uniquement' USING errcode='42501'; END IF;
 END IF;
 IF TG_OP='INSERT' AND NEW.auteur_role='Client' THEN
   NEW.libelle:=nullif(btrim(NEW.libelle),'');
   IF NEW.libelle IS NULL OR char_length(NEW.libelle)>100 THEN RAISE EXCEPTION 'Indiquez le libellé du document (100 caractères maximum)'; END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER hc_a_garder_cloture_piece BEFORE INSERT OR UPDATE OR DELETE ON public.pieces_mission
 FOR EACH ROW EXECUTE FUNCTION private.hc_garder_piece_cloturee();

-- Empêche une réattribution directement sur la mission ou la réouverture d'une
-- clôture; n'empêche pas une annulation/régularisation d'une mission non commencée.
CREATE FUNCTION private.hc_garder_attribution_finale() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NOT private.hc_lifecycle_active(OLD.id,OLD.client_id) THEN RETURN NEW; END IF;
 IF (private.hc_mission_commencee(OLD.statut,OLD.validee_paiement) OR EXISTS(SELECT 1 FROM public.etats_des_lieux e WHERE e.mission_id=OLD.id AND e.phase='depart' AND nullif(btrim(e.signature_url),'') IS NOT NULL)) AND
    NEW.convoyeur_id IS DISTINCT FROM OLD.convoyeur_id THEN
    RAISE EXCEPTION 'Attribution définitive : la prestation a commencé ou est clôturée' USING errcode='42501';
 END IF;
 IF private.hc_mission_cloturee(OLD.statut,OLD.validee_paiement) AND
    (NEW.statut IS DISTINCT FROM OLD.statut OR NEW.validee_paiement IS DISTINCT FROM OLD.validee_paiement) THEN
    IF OLD.statut='terminee' AND OLD.validee_paiement IS NOT TRUE AND NEW.statut='terminee'
    AND NEW.validee_paiement IS TRUE AND public.est_admin()
    AND EXISTS(SELECT 1 FROM public.controles_fin_mission c WHERE c.mission_id=OLD.id
      AND c.decision='validee' AND c.auteur=auth.uid() AND c.created_at=transaction_timestamp())
    THEN RETURN NEW;END IF;
    RAISE EXCEPTION 'Mission clôturée : historique protégé' USING errcode='42501';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER hc_a_garde_attribution_finale BEFORE UPDATE OF convoyeur_id,statut,validee_paiement
 ON public.missions FOR EACH ROW EXECUTE FUNCTION private.hc_garder_attribution_finale();

CREATE FUNCTION private.hc_garder_selection_finale() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m public.missions%rowtype; oid uuid; change_selection boolean;
BEGIN
 oid:=CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN OLD.opportunite_id ELSE NEW.opportunite_id END;
 change_selection:=CASE WHEN TG_OP='INSERT' THEN NEW.etat='retenu' WHEN TG_OP='DELETE' THEN OLD.etat='retenu'
    ELSE OLD.etat IS DISTINCT FROM NEW.etat OR OLD.convoyeur_id IS DISTINCT FROM NEW.convoyeur_id OR OLD.opportunite_id IS DISTINCT FROM NEW.opportunite_id END;
 IF NOT change_selection THEN IF TG_OP='DELETE' THEN RETURN OLD;ELSE RETURN NEW;END IF;END IF;
 SELECT x.* INTO m FROM public.missions x JOIN public.opportunites o ON o.mission_id=x.id WHERE o.id=oid FOR UPDATE OF x;
 IF FOUND AND private.hc_lifecycle_active(m.id,m.client_id) AND (private.hc_mission_commencee(m.statut,m.validee_paiement) OR EXISTS(SELECT 1 FROM public.etats_des_lieux e WHERE e.mission_id=m.id AND e.phase='depart' AND nullif(btrim(e.signature_url),'') IS NOT NULL)) THEN
   RAISE EXCEPTION 'Sélection définitive : la prestation a commencé ou est clôturée' USING errcode='42501';
 END IF;
 IF TG_OP='UPDATE' AND NEW.opportunite_id IS DISTINCT FROM OLD.opportunite_id AND
    (private.hc_lifecycle_active(m.id,m.client_id) OR EXISTS(SELECT 1 FROM public.opportunites o JOIN public.missions x ON x.id=o.mission_id WHERE o.id=NEW.opportunite_id AND private.hc_lifecycle_active(x.id,x.client_id))) THEN
   RAISE EXCEPTION 'Une candidature ne peut pas être déplacée vers une autre mission' USING errcode='42501';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $$;
CREATE TRIGGER hc_a_garder_selection_finale BEFORE INSERT OR UPDATE OR DELETE ON public.opportunite_candidatures
 FOR EACH ROW EXECUTE FUNCTION private.hc_garder_selection_finale();

CREATE FUNCTION private.hc_garder_reouverture_opportunite() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m public.missions%rowtype;
BEGIN
 IF NEW.statut IS NOT DISTINCT FROM OLD.statut OR NEW.statut<>'a_pourvoir' OR OLD.statut='brouillon' THEN RETURN NEW;END IF;
 SELECT * INTO m FROM public.missions WHERE id=OLD.mission_id FOR UPDATE;
 IF FOUND AND private.hc_lifecycle_active(m.id,m.client_id) AND (private.hc_mission_commencee(m.statut,m.validee_paiement) OR EXISTS(SELECT 1 FROM public.etats_des_lieux e WHERE e.mission_id=m.id AND e.phase='depart' AND nullif(btrim(e.signature_url),'') IS NOT NULL)) THEN
  RAISE EXCEPTION 'Mission commencée ou clôturée : opportunité définitive' USING errcode='42501';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER hc_a_garder_reouverture_opportunite BEFORE UPDATE OF statut ON public.opportunites
 FOR EACH ROW EXECUTE FUNCTION private.hc_garder_reouverture_opportunite();

-- Conserve exactement les événements V17 et ajoute les événements documents.
ALTER TABLE public.notifications_espaces ADD COLUMN libelle_document text, ADD COLUMN reference_mission text;
ALTER TABLE public.notifications_espaces DROP CONSTRAINT notifications_espaces_evenement_check;
ALTER TABLE public.notifications_espaces ADD CONSTRAINT notifications_espaces_evenement_check CHECK(evenement IN(
 'candidature_recue','mission_attribuee','mission_planifiee','mission_demarrage','mission_a_valider','mission_terminee',
 'devis_envoye','paiement_confirme','bienvenue','document_a_corriger','document_a_signer','document_signe_recu',
 'document_signe_a_corriger','piece_obligatoire_recue','signalement_mission','signalement_reponse',
 'document_client_recu','document_client_transmis','mission_en_retard'));
ALTER TABLE public.notifications_espaces DROP CONSTRAINT notifications_espaces_piece_check;
ALTER TABLE public.notifications_espaces ADD CONSTRAINT notifications_espaces_piece_check CHECK(CASE
 WHEN evenement='document_a_corriger' THEN piece_id IS NOT NULL AND mission_id IS NOT NULL AND espace='convoyeur'
 WHEN evenement='document_client_recu' THEN piece_id IS NOT NULL AND mission_id IS NOT NULL AND espace='admin'
 WHEN evenement='document_client_transmis' THEN piece_id IS NOT NULL AND mission_id IS NOT NULL AND espace='convoyeur'
 ELSE piece_id IS NULL END);

CREATE FUNCTION private.hc_notifier_piece_client() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m public.missions%rowtype; t boolean; mode boolean;
BEGIN
 IF NEW.mission_id IS NULL OR NEW.auteur_role<>'Client' OR NOT private.hc_lifecycle_active(NEW.mission_id,NEW.client_id) THEN RETURN NEW;END IF;
 t:=coalesce(private.hc_notification_recette(NEW.mission_id,NULL::uuid),false);
 SELECT recette_seule INTO mode FROM private.hc_notifications_configuration WHERE id;
 IF coalesce(mode,true) AND NOT t THEN RETURN NEW;END IF;
 SELECT * INTO m FROM public.missions WHERE id=NEW.mission_id;
 IF TG_OP='INSERT' THEN
   INSERT INTO public.notifications_espaces(destinataire,espace,evenement,mission_id,piece_id,cle,libelle_document,reference_mission)
   SELECT DISTINCT a.auth_user_id,'admin','document_client_recu',m.id,NEW.id,'document-client-recu:'||NEW.id::text,coalesce(NEW.libelle,NEW.nom),m.reference_courte
   FROM public.admins a WHERE a.actif IS TRUE AND a.auth_user_id IS NOT NULL AND (NOT t OR lower(btrim(a.email))='helixcarpro@gmail.com')
   ON CONFLICT(destinataire,espace,cle) DO NOTHING;
 ELSIF NEW.partage_partenaire IS TRUE AND OLD.partage_partenaire IS NOT TRUE THEN
   INSERT INTO public.notifications_espaces(destinataire,espace,evenement,mission_id,piece_id,cle,libelle_document,reference_mission)
   SELECT c.auth_user_id,'convoyeur','document_client_transmis',m.id,NEW.id,'document-client-transmis:'||NEW.id::text,coalesce(NEW.libelle,NEW.nom),m.reference_courte
   FROM public.convoyeurs c WHERE c.id=m.convoyeur_id AND c.auth_user_id IS NOT NULL AND c.statut='actif' AND c.bloque IS FALSE
    AND private.mission_partenaire_recette_autorisee(m.id,c.id) AND (NOT t OR private.partenaire_recette_autorise(c.id))
   ON CONFLICT(destinataire,espace,cle) DO NOTHING;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER hc_notification_doc_client_recu AFTER INSERT ON public.pieces_mission FOR EACH ROW EXECUTE FUNCTION private.hc_notifier_piece_client();
CREATE TRIGGER hc_notification_doc_client_transmis AFTER UPDATE OF partage_partenaire ON public.pieces_mission FOR EACH ROW EXECUTE FUNCTION private.hc_notifier_piece_client();

CREATE FUNCTION private.hc_transmettre_piece_client(piece_id uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p public.pieces_mission%rowtype; m public.missions%rowtype; mid uuid;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Administration requise' USING errcode='42501';END IF;
 SELECT x.mission_id INTO mid FROM public.pieces_mission x WHERE x.id=piece_id;
 SELECT * INTO m FROM public.missions x WHERE x.id=mid FOR UPDATE;
 IF NOT FOUND OR NOT private.hc_lifecycle_active(m.id,m.client_id) OR private.hc_mission_cloturee(m.statut,m.validee_paiement)
    OR m.convoyeur_id IS NULL OR NOT private.mission_partenaire_recette_autorisee(m.id,m.convoyeur_id) THEN RAISE EXCEPTION 'Mission non attribuée ou clôturée';END IF;
 SELECT * INTO p FROM public.pieces_mission x WHERE x.id=piece_id FOR UPDATE;
 IF NOT FOUND OR p.mission_id IS DISTINCT FROM m.id OR p.client_id IS DISTINCT FROM m.client_id OR p.auteur_role<>'Client'
    OR p.etat NOT IN ('recu','valide') OR EXISTS(SELECT 1 FROM public.pieces_mission n WHERE n.remplace_piece_id=p.id) THEN RAISE EXCEPTION 'Document client courant requis';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.convoyeurs c WHERE c.id=m.convoyeur_id AND c.auth_user_id IS NOT NULL AND c.statut='actif' AND c.bloque IS FALSE)
    THEN RAISE EXCEPTION 'Partenaire indisponible';END IF;
 IF p.partage_partenaire IS TRUE THEN RETURN true;END IF;
 UPDATE public.pieces_mission SET partage_partenaire=true WHERE id=p.id;
 RETURN true;
END $$;
CREATE FUNCTION public.hc_transmettre_piece_client(piece_id uuid) RETURNS boolean
LANGUAGE sql SET search_path='' AS $$ SELECT private.hc_transmettre_piece_client(piece_id) $$;
REVOKE ALL ON FUNCTION private.hc_lifecycle_active(uuid,uuid),private.hc_mission_cloturee(text,boolean),
 private.hc_mission_commencee(text,boolean),private.hc_garder_piece_cloturee(),
 private.hc_garder_attribution_finale(),private.hc_garder_selection_finale(),private.hc_garder_reouverture_opportunite(),private.hc_notifier_piece_client(),
 private.hc_transmettre_piece_client(uuid),public.hc_transmettre_piece_client(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.hc_transmettre_piece_client(uuid),public.hc_transmettre_piece_client(uuid) TO authenticated;
-- Aucun changement de statut à l'heure prévue. Retards dérivés des créneaux
-- constatables, pas des dates reformulées dans la projection client.
CREATE FUNCTION private.hc_retard_horaire(m public.missions,phase text)
RETURNS timestamp LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT CASE
 WHEN phase='reprise' AND coalesce(m.restitution,false)
   AND m.date_restitution_depart::time<>'00:00'::time THEN m.date_restitution_depart
 WHEN phase='debut' AND coalesce(m.type_mission,'convoyage')='convoyage'
   AND m.date_prise_en_charge::time<>'00:00'::time THEN m.date_prise_en_charge
 WHEN phase='debut' AND m.type_mission IN ('nettoyage','professionnel','stockage')
   AND m.date_intervention IS NOT NULL AND m.heure_debut_intervention IS NOT NULL
   THEN m.date_intervention+m.heure_debut_intervention
 ELSE NULL END
$$;

-- Requiert les fonctions/gardes lifecycle-recette.sql.
-- Synthèse côté admin à l'actualisation de son espace, aucun e-mail/push réel,
-- et aucun cron activé. Une même échéance/phase n'est notifiée qu'une fois.
CREATE FUNCTION private.hc_actualiser_retards() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE n integer;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Administration requise' USING errcode='42501';END IF;
 INSERT INTO public.notifications_espaces(destinataire,espace,evenement,mission_id,cle,reference_mission)
 SELECT DISTINCT a.auth_user_id,'admin','mission_en_retard',m.id,
    'mission-retard:'||m.id::text||':'||r.phase||':'||r.horaire::text,m.reference_courte
 FROM public.missions m
 CROSS JOIN LATERAL (SELECT CASE WHEN m.statut='restitution_requise' THEN 'reprise' ELSE 'debut' END AS phase) s
 CROSS JOIN LATERAL (SELECT s.phase,private.hc_retard_horaire(m,s.phase) AS horaire) r
 JOIN public.admins a ON a.actif IS TRUE AND a.auth_user_id IS NOT NULL
 WHERE m.statut IN ('acceptee','restitution_requise') AND m.convoyeur_id IS NOT NULL
   AND r.horaire<(statement_timestamp() AT TIME ZONE 'Europe/Paris')
   AND NOT coalesce(m.validee_paiement,false)
   AND NOT EXISTS(SELECT 1 FROM public.etats_des_lieux e WHERE e.mission_id=m.id AND e.phase=CASE WHEN r.phase='reprise' THEN 'restitution_depart' ELSE 'depart' END AND nullif(btrim(e.signature_url),'') IS NOT NULL)
   AND private.hc_lifecycle_active(m.id,m.client_id)
   AND (NOT coalesce((SELECT recette_seule FROM private.hc_notifications_configuration WHERE id),true)
        OR private.hc_notification_recette(m.id,NULL::uuid))
   AND (NOT private.hc_notification_recette(m.id,NULL::uuid) OR lower(btrim(a.email))='helixcarpro@gmail.com')
 ON CONFLICT(destinataire,espace,cle) DO NOTHING;
 GET DIAGNOSTICS n=ROW_COUNT;
 RETURN n;
END $$;
CREATE FUNCTION public.hc_actualiser_retards() RETURNS integer
LANGUAGE sql SET search_path='' AS $$ SELECT private.hc_actualiser_retards() $$;
REVOKE ALL ON FUNCTION private.hc_retard_horaire(public.missions,text),private.hc_actualiser_retards(),public.hc_actualiser_retards() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.hc_actualiser_retards(),public.hc_actualiser_retards() TO authenticated;

-- Seul helper accordé au lecteur client. Relecture de la mission et
-- vérification de son propriétaire, pas de réutilisation d'un composite fourni.
CREATE FUNCTION private.hc_retard_client(mid uuid,phase text)
RETURNS timestamp LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT private.hc_retard_horaire(m,phase)
 FROM public.missions m JOIN public.clients c ON c.id=m.client_id
 WHERE m.id=mid AND c.auth_user_id=auth.uid() AND auth.uid() IS NOT NULL
 AND private.hc_lifecycle_active(m.id,m.client_id)
 AND ((phase='debut' AND NOT EXISTS(SELECT 1 FROM public.preparations_missions p
       WHERE p.id=m.preparation_id AND p.plan->>'kind'='apres_stockage' AND p.plan->>'retrait_veille'='true'))
   OR (phase='reprise' AND m.restitution IS TRUE AND private.hc_suivi_client_restitution_autorisee(m.id)))
$$;
REVOKE ALL ON FUNCTION private.hc_retard_client(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.hc_retard_client(uuid,text) TO authenticated;
-- Projection V17 conservée colonne pour colonne. Les deux nouveaux champs sont
-- limités au mode recette et n'exposent jamais le retrait interne veille
-- volontairement masqué au client.
CREATE OR REPLACE VIEW public.v_mes_missions AS
 SELECT m.id, m.reference, m.type_mission, m.statut, m.client_id,
 NULL::uuid AS convoyeur_id,NULL::text AS convoyeur_prenom,
 m.ville_depart,m.ville_arrivee,m.ville_intervention,
 CASE WHEN EXISTS (SELECT 1 FROM public.preparations_missions p WHERE p.id=m.preparation_id
 AND p.plan->>'kind'='apres_stockage' AND p.plan->>'retrait_veille'='true')
 THEN m.date_livraison ELSE m.date_prise_en_charge END AS date_prise_en_charge,
 m.date_livraison,m.date_intervention,m.date_fin_intervention,m.prestation,m.nb_vehicules,
 NULL::numeric AS prix_ttc,m.created_at,e.id IS NOT NULL AS evaluee,e.id AS evaluation_id,
 e.note_totale AS evaluation_note,e.created_at AS evaluee_le,m.reference_courte,m.marque_modele,m.immatriculation,
 m.adresse_depart,m.adresse_arrivee,m.adresse_intervention,m.heure_intervention,m.heure_debut_intervention,
 m.heure_fin_intervention,m.consignes,
 CASE WHEN gate.autorise THEN m.restitution ELSE NULL::boolean END AS restitution,
 CASE WHEN gate.autorise AND m.restitution IS TRUE THEN m.date_restitution_depart ELSE NULL::timestamp END AS date_restitution_depart,
 CASE WHEN gate.autorise AND m.restitution IS TRUE THEN m.date_restitution_arrivee ELSE NULL::timestamp END AS date_restitution_arrivee,
 CASE WHEN gate.autorise AND m.restitution IS TRUE THEN m.adresse_restitution ELSE NULL::text END AS adresse_restitution,
 CASE WHEN gate.autorise AND m.restitution IS TRUE THEN m.restit_marque_modele ELSE NULL::text END AS restit_marque_modele,
 CASE WHEN gate.autorise AND m.restitution IS TRUE THEN m.restit_immatriculation ELSE NULL::text END AS restit_immatriculation,
 private.hc_retard_client(m.id,'debut') AS debut_prevu_retard,
 private.hc_retard_client(m.id,'reprise') AS reprise_prevue_retard
 FROM public.missions m
 JOIN public.clients c ON c.id=m.client_id
 LEFT JOIN public.convoyeurs cv ON cv.id=m.convoyeur_id
 LEFT JOIN public.evaluations e ON e.mission_id=m.id
 CROSS JOIN LATERAL (SELECT private.hc_suivi_client_restitution_autorisee(m.id) AS autorise) gate
 WHERE c.auth_user_id=auth.uid();
