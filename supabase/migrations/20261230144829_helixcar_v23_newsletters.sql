-- V23, migration additionnelle LOCALE ; aucune publication ni backfill de notifications anciennes.
BEGIN;
ALTER TABLE private.hc_communications ADD COLUMN partenaire_cible uuid, ADD CONSTRAINT hc_communication_audience_unique CHECK (metier IS NULL OR partenaire_cible IS NULL);
ALTER TABLE public.notifications_espaces ADD COLUMN newsletter_id uuid REFERENCES private.hc_communications(id);
ALTER TABLE public.notifications_espaces DROP CONSTRAINT notifications_espaces_evenement_check, DROP CONSTRAINT notifications_espaces_check;
ALTER TABLE public.notifications_espaces ADD CONSTRAINT notifications_espaces_evenement_check CHECK (evenement IN ('candidature_recue','mission_attribuee','mission_planifiee','mission_demarrage','mission_a_valider','mission_terminee','devis_envoye','paiement_confirme','bienvenue','document_a_corriger','document_a_signer','document_signe_recu','document_signe_a_corriger','piece_obligatoire_recue','signalement_mission','signalement_reponse','document_client_recu','document_client_transmis','mission_en_retard','newsletter_recue')),
ADD CONSTRAINT notifications_espaces_check CHECK(CASE WHEN evenement='bienvenue' THEN espace IN ('client','convoyeur') AND mission_id IS NULL AND devis_id IS NULL WHEN evenement='newsletter_recue' THEN espace='convoyeur' AND mission_id IS NULL AND devis_id IS NULL ELSE (mission_id IS NOT NULL)::int+(devis_id IS NOT NULL)::int=1 END),
ADD CONSTRAINT notifications_espaces_newsletter_check CHECK (CASE WHEN evenement='newsletter_recue' THEN newsletter_id IS NOT NULL AND cle='newsletter:'||newsletter_id::text ELSE newsletter_id IS NULL END);
-- Contrainte notifications_espaces_piece_check et les autres restent intactes.
CREATE INDEX notifications_espaces_newsletter_idx ON public.notifications_espaces(newsletter_id) WHERE newsletter_id IS NOT NULL;
CREATE OR REPLACE FUNCTION private.hc_notification_accessible(n public.notifications_espaces)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 select n.destinataire=auth.uid() and case
 when n.evenement='newsletter_recue' then n.espace='convoyeur' AND private.hc_communication_compte_actif() AND exists(select 1 from private.hc_communication_destinataires dc join private.hc_communications a on a.id=dc.communication_id where a.id=n.newsletter_id and dc.compte_id=auth.uid() and a.publie_at is not null and a.archive_at is null)
 else case n.espace
 when 'admin' then public.est_admin()
 when 'client' then (n.evenement='bienvenue' and exists(select 1 from public.comptes_clients cc where cc.auth_user_id=auth.uid())) or exists(
   select 1 from public.clients c where c.auth_user_id=auth.uid() and
   (exists(select 1 from public.missions m where m.id=n.mission_id and m.client_id=c.id)
   or exists(select 1 from public.devis d where d.id=n.devis_id and d.client_id=c.id)))
 when 'convoyeur' then (n.evenement='bienvenue' and exists(select 1 from public.convoyeurs cp where cp.auth_user_id=auth.uid() and cp.statut='actif' and cp.bloque is false)) or exists(
   select 1 from public.convoyeurs c join public.missions m on m.id=n.mission_id
   where c.auth_user_id=auth.uid() and c.statut='actif' and c.bloque is false
     and private.mission_partenaire_recette_autorisee(m.id,c.id)
     and (m.convoyeur_id=c.id or exists(select 1 from public.opportunites o
          join public.opportunite_candidatures oc on oc.opportunite_id=o.id
          where o.mission_id=m.id and oc.convoyeur_id=c.id and oc.etat='retenu')))
 else false end end
$$;
-- Cibles actives, sécurisées et sans coordonnées personnelles inutiles.
CREATE FUNCTION public.hc_newsletters_cibles()
RETURNS TABLE(id uuid,nom text,reference text) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT c.id,concat_ws(' ',c.prenom,c.nom),c.numero_partenaire::text FROM (SELECT DISTINCT ON (p.auth_user_id) p.* FROM public.convoyeurs p WHERE p.auth_user_id IS NOT NULL AND p.statut IS DISTINCT FROM 'refuse' ORDER BY p.auth_user_id,p.created_at DESC NULLS LAST,p.id) c WHERE c.statut='actif' AND c.bloque IS FALSE ORDER BY c.nom,c.prenom,c.id;
END $$;
CREATE FUNCTION public.hc_newsletter_brouillon(p_id uuid,p_titre text,p_contenu text,p_metier text,p_partenaire uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_id uuid;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 IF p_partenaire IS NOT NULL AND (nullif(p_metier,'') IS NOT NULL OR NOT EXISTS(SELECT 1 FROM public.hc_newsletters_cibles() c WHERE c.id=p_partenaire)) THEN RAISE EXCEPTION 'Partenaire non éligible ou audience incohérente'; END IF;
 IF p_id IS NULL THEN
  INSERT INTO private.hc_communications(auteur,titre,contenu,metier,partenaire_cible) VALUES(auth.uid(),btrim(p_titre),btrim(p_contenu),nullif(p_metier,''),p_partenaire) RETURNING id INTO v_id;
 ELSE
  UPDATE private.hc_communications SET titre=btrim(p_titre),contenu=btrim(p_contenu),metier=nullif(p_metier,''),partenaire_cible=p_partenaire WHERE id=p_id AND publie_at IS NULL RETURNING id INTO v_id;
  IF v_id IS NULL THEN RAISE EXCEPTION 'Brouillon introuvable ou déjà publié'; END IF;
 END IF;
 RETURN v_id;
END $$;
-- Ancien frontend : ne pas pouvoir transformer accidentellement une cible individuelle en audience large.
CREATE OR REPLACE FUNCTION public.hc_communication_brouillon(p_id uuid,p_titre text,p_contenu text,p_metier text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_id uuid;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 IF p_id IS NULL THEN
  INSERT INTO private.hc_communications(auteur,titre,contenu,metier) VALUES(auth.uid(),btrim(p_titre),btrim(p_contenu),nullif(p_metier,'')) RETURNING id INTO v_id;
 ELSE
  UPDATE private.hc_communications SET titre=btrim(p_titre),contenu=btrim(p_contenu),metier=nullif(p_metier,'') WHERE id=p_id AND publie_at IS NULL AND partenaire_cible IS NULL RETURNING id INTO v_id;
  IF v_id IS NULL THEN RAISE EXCEPTION 'Brouillon introuvable, ciblé individuellement ou déjà publié'; END IF;
 END IF;
 RETURN v_id;
END $$;
CREATE FUNCTION public.hc_newsletters_admin()
RETURNS TABLE(id uuid,titre text,contenu text,metier text,partenaire_cible uuid,partenaire_nom text,cree_at timestamptz,publie_at timestamptz,archive_at timestamptz,destinataires bigint,recus bigint,valides bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT a.id,a.titre,a.contenu,a.metier,a.partenaire_cible,CASE WHEN a.partenaire_cible IS NOT NULL THEN coalesce(nullif(concat_ws(' ',p.prenom,p.nom,p.numero_partenaire),''),'Partenaire indisponible') END,a.cree_at,a.publie_at,a.archive_at,count(d.compte_id),count(d.recu_at),count(d.valide_at) FROM private.hc_communications a LEFT JOIN private.hc_communication_destinataires d ON d.communication_id=a.id LEFT JOIN public.convoyeurs p ON p.id=a.partenaire_cible GROUP BY a.id,p.id,p.prenom,p.nom,p.numero_partenaire ORDER BY a.cree_at DESC,a.id;
END $$;
CREATE FUNCTION private.hc_newsletter_audience(p_metier text,p_partenaire uuid)
RETURNS TABLE(compte_id uuid,partenaire_id uuid) LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
SELECT c.auth_user_id,c.id FROM (
    SELECT DISTINCT ON (p.auth_user_id) p.* FROM public.convoyeurs p WHERE p.auth_user_id IS NOT NULL AND p.statut IS DISTINCT FROM 'refuse' ORDER BY p.auth_user_id,p.created_at DESC NULLS LAST,p.id
  ) c WHERE c.statut='actif' AND c.bloque IS FALSE AND (p_partenaire IS NULL OR c.id=p_partenaire)
  AND (p_metier IS NULL OR EXISTS (SELECT 1 FROM public.professionnel_badges b WHERE b.professionnel_id=c.id AND b.metier=p_metier AND b.decision='oui' AND b.metier=ANY(c.metiers))
  OR (coalesce(cardinality(c.metiers),0)=0 AND p_metier IN ('convoyage','nettoyage') AND EXISTS(SELECT 1 FROM public.convoyeur_decisions d WHERE d.convoyeur_id=c.id AND d.activite=p_metier AND d.decision='oui')));
$$;
REVOKE ALL ON FUNCTION private.hc_newsletter_audience(text,uuid) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.hc_newsletter_apercu(p_id uuid)
RETURNS integer LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE v private.hc_communications%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 SELECT * INTO v FROM private.hc_communications WHERE id=p_id AND publie_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Brouillon introuvable ou déjà publié'; END IF;
 RETURN (SELECT count(*)::integer FROM private.hc_newsletter_audience(v.metier,v.partenaire_cible));
END $$;
REVOKE ALL ON FUNCTION public.hc_newsletter_apercu(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hc_newsletter_apercu(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.hc_communication_publier(p_id uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v private.hc_communications%ROWTYPE; n integer;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 SELECT * INTO v FROM private.hc_communications WHERE id=p_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Newsletter introuvable'; END IF;
 IF v.archive_at IS NOT NULL THEN RAISE EXCEPTION 'Newsletter archivée'; END IF;
 IF v.publie_at IS NULL THEN
  INSERT INTO private.hc_communication_destinataires(communication_id,compte_id,partenaire_id)
  SELECT v.id,a.compte_id,a.partenaire_id FROM private.hc_newsletter_audience(v.metier,v.partenaire_cible) a;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n=0 THEN RAISE EXCEPTION 'Aucun partenaire actif ne correspond à cette audience'; END IF;
  UPDATE private.hc_communications SET publie_at=now() WHERE id=v.id;
 ELSE SELECT count(*)::integer INTO n FROM private.hc_communication_destinataires WHERE communication_id=v.id; END IF;
 RETURN n;
END $$;
-- Vérification optimiste : la même transaction annule publication et notifications si le
-- nombre de comptes éligibles a changé depuis l’aperçu. Le RPC V22 reste compatible.
CREATE FUNCTION public.hc_newsletter_publier(p_id uuid,p_nombre_attendu integer)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE n integer;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RAISE EXCEPTION 'Accès refusé' USING ERRCODE='42501'; END IF;
 IF p_nombre_attendu IS NULL OR p_nombre_attendu<1 THEN RAISE EXCEPTION 'Actualisez l’aperçu des destinataires'; END IF;
 n:=public.hc_communication_publier(p_id);
 IF n<>p_nombre_attendu THEN RAISE EXCEPTION 'Le nombre de destinataires a changé. Actualisez l’aperçu avant de publier.'; END IF;
 RETURN n;
END $$;
REVOKE ALL ON FUNCTION public.hc_newsletter_publier(uuid,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hc_newsletter_publier(uuid,integer) TO authenticated;
-- Un seul événement par destinataire à la publication, transactionnelle avec l’audience. Aucun envoi externe.
CREATE FUNCTION private.hc_newsletter_notification() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF OLD.publie_at IS NULL AND NEW.publie_at IS NOT NULL THEN
  INSERT INTO public.notifications_espaces(destinataire,espace,evenement,newsletter_id,cle)
  SELECT compte_id,'convoyeur','newsletter_recue',NEW.id,'newsletter:'||NEW.id::text FROM private.hc_communication_destinataires WHERE communication_id=NEW.id
  ON CONFLICT(destinataire,espace,cle) DO NOTHING;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.hc_newsletter_notification() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER hc_newsletter_notification AFTER UPDATE OF publie_at ON private.hc_communications FOR EACH ROW EXECUTE FUNCTION private.hc_newsletter_notification();
REVOKE ALL ON FUNCTION public.hc_newsletters_cibles(),public.hc_newsletter_brouillon(uuid,text,text,text,uuid),public.hc_newsletters_admin() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hc_newsletters_cibles(),public.hc_newsletter_brouillon(uuid,text,text,text,uuid),public.hc_newsletters_admin() TO authenticated;
COMMIT;
