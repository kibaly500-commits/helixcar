-- Candidat V67 — aucune activation ni collecte réelle à l'installation.
-- Déployer après validation uniquement ; ne pas appliquer à la base partagée sans autorisation.
BEGIN;
ALTER TABLE private.hc_renouvellement_recette ADD COLUMN IF NOT EXISTS origine text NOT NULL DEFAULT 'recette' CHECK (origine IN ('recette','annuelle'));
ALTER TABLE private.hc_renouvellement_recette ADD COLUMN IF NOT EXISTS inscrit_campagne_le timestamptz;
CREATE TABLE IF NOT EXISTS private.hc_renouvellement_configuration (
 id boolean PRIMARY KEY DEFAULT true CHECK (id),
 actif boolean NOT NULL DEFAULT false,
 premiere_annee integer NOT NULL DEFAULT 2027 CHECK(premiere_annee BETWEEN 2027 AND 2100),
 active_le timestamptz
);
ALTER TABLE private.hc_renouvellement_configuration ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_renouvellement_configuration FROM PUBLIC,anon,authenticated;
INSERT INTO private.hc_renouvellement_configuration(id,actif,premiere_annee)
 VALUES(true,false,2027) ON CONFLICT(id) DO NOTHING;

-- Nouvelle inscription = campagne de décembre à venir, jamais rétroactive.
-- Le 1er décembre laisse 31 jours ; à compter du 2, première campagne à N+1.
-- En particulier le 01/01/N n'est jamais assigné à la campagne N-1.
CREATE OR REPLACE FUNCTION private.hc_renouvellement_premiere_campagne(jour date,planche integer)
RETURNS integer LANGUAGE sql IMMUTABLE SET search_path='' AS $f$
 SELECT greatest(planche,extract(year FROM jour)::int+
 CASE WHEN extract(month FROM jour)=12 AND extract(day FROM jour)>1 THEN 1 ELSE 0 END);
$f$;

-- Enregistrement automatique, non sélectionné par liste d'IDs :
-- tous les partenaires actifs, liés à leur session Auth, non bloqués,
-- dès le lancement de la campagne ou l'activation d'un nouveau profil.
-- Conserve sans modification les lignes historiques/recette, ainsi que l'année
-- déjà attribuée à un partenaire réactivé.
CREATE OR REPLACE FUNCTION private.hc_renouvellement_inscrire(pid uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE cfg private.hc_renouvellement_configuration%ROWTYPE;jour date;
BEGIN
 SELECT * INTO cfg FROM private.hc_renouvellement_configuration WHERE id FOR SHARE;
 IF NOT coalesce(cfg.actif,false) THEN RETURN; END IF;
 jour:=(current_timestamp AT TIME ZONE 'Europe/Paris')::date;
 INSERT INTO private.hc_renouvellement_recette(partenaire_id,premiere_annee,actif,origine,inscrit_campagne_le)
 SELECT c.id,private.hc_renouvellement_premiere_campagne(jour,cfg.premiere_annee),true,'annuelle',current_timestamp
 FROM public.convoyeurs c WHERE c.id=pid AND c.statut='actif' AND c.auth_user_id IS NOT NULL AND c.bloque IS FALSE
 ON CONFLICT(partenaire_id) DO NOTHING;
END;$f$;

CREATE OR REPLACE FUNCTION private.hc_renouvellement_inscrire_trg()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF NEW.statut='actif' AND NEW.auth_user_id IS NOT NULL AND NEW.bloque IS FALSE THEN
  PERFORM private.hc_renouvellement_inscrire(NEW.id);
 END IF;
 RETURN NEW;
END;$f$;
DROP TRIGGER IF EXISTS hc_renouvellement_inscrire_v67 ON public.convoyeurs;
CREATE TRIGGER hc_renouvellement_inscrire_v67 AFTER INSERT OR UPDATE OF statut,auth_user_id,bloque ON public.convoyeurs
 FOR EACH ROW EXECUTE FUNCTION private.hc_renouvellement_inscrire_trg();

-- Seule l'activation explicite ultérieure via SQL de confiance peut basculer le général.
-- Pas de fonction RPC publique d'activation, aucun envoi et aucune collecte de points.
-- Tous les profils éligibles existants sont enregistrés atomiquement, pas d'IDs manuels.
CREATE OR REPLACE FUNCTION private.hc_renouvellement_generaliser()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE cfg private.hc_renouvellement_configuration%ROWTYPE;jour date;nb integer;
BEGIN
 SELECT * INTO cfg FROM private.hc_renouvellement_configuration WHERE id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Configuration annuelle absente';END IF;
 UPDATE private.hc_renouvellement_configuration SET actif=true,active_le=coalesce(active_le,current_timestamp) WHERE id;
 jour:=(current_timestamp AT TIME ZONE 'Europe/Paris')::date;
 INSERT INTO private.hc_renouvellement_recette(partenaire_id,premiere_annee,actif,origine,inscrit_campagne_le)
 SELECT c.id,private.hc_renouvellement_premiere_campagne(jour,cfg.premiere_annee),true,'annuelle',current_timestamp
 FROM public.convoyeurs c WHERE c.statut='actif' AND c.auth_user_id IS NOT NULL AND c.bloque IS FALSE
 ON CONFLICT(partenaire_id) DO NOTHING;
 GET DIAGNOSTICS nb=ROW_COUNT;
 RETURN nb;
END;$f$;

-- Le calendrier d'origine est conservé. Une désactivation de la généralisation
-- arrête les futures campagnes de provenance annuelle, mais pas les historiques
-- de recette, ni la consultation propriétaire/admin. Pas de suppression.
-- Les pièces de l'année précédente non transmises restent nécessaires en décembre.
CREATE OR REPLACE FUNCTION private.hc_renouvellement_annee(pid uuid,jour date)
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT CASE WHEN x.a>=r.premiere_annee THEN x.a ELSE NULL END
 FROM private.hc_renouvellement_recette r
 CROSS JOIN LATERAL (SELECT extract(year FROM jour)::int-CASE WHEN extract(month FROM jour)=12 THEN 0 ELSE 1 END AS a) x
 WHERE r.partenaire_id=pid AND r.actif AND (
   r.origine='recette' OR EXISTS(SELECT 1 FROM private.hc_renouvellement_configuration c WHERE c.id AND c.actif)
 )
$f$;

-- Une campagne désactivée renvoie NULL : empêcher toute décision rétroactive.
CREATE OR REPLACE FUNCTION public.hc_renouvellement_decision_v59(p_partenaire uuid,p_piece bigint,p_decision text,p_motif text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE ligne private.hc_renouvellement_pieces%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() OR p_decision NOT IN ('valide','a_corriger') OR p_decision IS NULL
 OR (p_decision='a_corriger' AND length(btrim(coalesce(p_motif,''))) NOT BETWEEN 3 AND 500)
 OR NOT EXISTS(SELECT 1 FROM private.hc_renouvellement_recette WHERE partenaire_id=p_partenaire AND actif)
 THEN RETURN '{"ok":false,"code":"NON_AUTORISE"}'; END IF;
 PERFORM 1 FROM private.hc_renouvellement_recette WHERE partenaire_id=p_partenaire FOR UPDATE;
 SELECT * INTO ligne FROM private.hc_renouvellement_pieces WHERE id=p_piece AND partenaire_id=p_partenaire FOR UPDATE;
 IF NOT FOUND OR ligne.decision<>'en_examen' OR ligne.annee IS DISTINCT FROM private.hc_renouvellement_annee(p_partenaire,(current_timestamp AT TIME ZONE 'Europe/Paris')::date)
 OR EXISTS(SELECT 1 FROM private.hc_renouvellement_pieces p WHERE p.partenaire_id=p_partenaire AND p.annee=ligne.annee AND p.code=ligne.code AND p.id>ligne.id)
 THEN RETURN '{"ok":false,"code":"PIECE_NON_EXAMINABLE"}'; END IF;
 UPDATE private.hc_renouvellement_pieces SET decision=p_decision,motivation=CASE WHEN p_decision='a_corriger' THEN btrim(p_motif) ELSE NULL END,examine_le=now(),examine_par=auth.uid()
 WHERE id=p_piece;
 RETURN '{"ok":true,"code":"DECISION_ENREGISTREE"}';
END;$f$;

REVOKE ALL ON FUNCTION private.hc_renouvellement_premiere_campagne(date,integer),private.hc_renouvellement_inscrire(uuid),private.hc_renouvellement_inscrire_trg(),private.hc_renouvellement_generaliser() FROM PUBLIC,anon,authenticated;
COMMIT;
-- Ne PAS exécuter avant validation explicite du parent :
-- SELECT private.hc_renouvellement_generaliser();
