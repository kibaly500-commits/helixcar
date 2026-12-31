-- V59 / recette : aucun partenaire activé au déploiement, aucun e-mail envoyé.
-- Activer individuellement APRÈS autorisation en insérant dans private.hc_renouvellement_recette.
-- Aucun remplacement des documents d'inscription, aucune collecte de solde de points.
BEGIN;
CREATE TABLE IF NOT EXISTS private.hc_renouvellement_recette (
 partenaire_id uuid PRIMARY KEY REFERENCES public.convoyeurs(id) ON DELETE CASCADE,
 premiere_annee integer NOT NULL CHECK (premiere_annee BETWEEN 2026 AND 2100),
 actif boolean NOT NULL DEFAULT false
);
CREATE TABLE IF NOT EXISTS private.hc_renouvellement_pieces (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 partenaire_id uuid NOT NULL REFERENCES private.hc_renouvellement_recette(partenaire_id) ON DELETE CASCADE,
 annee integer NOT NULL CHECK (annee BETWEEN 2026 AND 2100),
 code text NOT NULL CHECK(code IN ('identite','permis','kbis','rcpro','adcs','profil','rib')),
 chemin text UNIQUE,
 date_document date,
 inchangée boolean NOT NULL DEFAULT false,
 transmis_le timestamptz NOT NULL DEFAULT now(),
 decision text NOT NULL DEFAULT 'en_examen' CHECK(decision IN ('en_examen','valide','a_corriger')),
 motivation text,
 examine_le timestamptz,
 examine_par uuid,
 CHECK ((chemin IS NOT NULL AND inchangée=false) OR (chemin IS NULL AND inchangée=true))
);
CREATE INDEX IF NOT EXISTS hc_renouvellement_pieces_derniere_v59
 ON private.hc_renouvellement_pieces(partenaire_id,annee,code,id DESC);
ALTER TABLE private.hc_renouvellement_recette ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_renouvellement_pieces ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_renouvellement_recette,private.hc_renouvellement_pieces FROM PUBLIC,anon,authenticated;

-- Existence de l'activité convoyage : prescription ADCS réservée aux missions de conduite,
-- sans collecte de points, ni relevé intégral. Les autres métiers gardent le dossier initial.
CREATE OR REPLACE FUNCTION private.hc_renouvellement_codes(pid uuid,categorie text)
RETURNS TABLE(code text,libelle text,modalite text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT t.code,t.libelle,t.modalite
 FROM public.convoyeurs c CROSS JOIN LATERAL (VALUES
 ('identite','Pièce d’identité : document valide','confirmation_ou_document',true),
 ('permis','Permis de conduire : document valide','confirmation_ou_document',true),
 ('kbis','Justificatif d’immatriculation récent (RNE/Kbis)','document',true),
 ('rcpro','Attestation RC Pro en cours de validité','confirmation_ou_document',
  categorie='convoyage' OR (categorie IS NULL AND ('convoyage'=ANY(coalesce(c.activites,'{}'::text[])) OR 'convoyage'=ANY(coalesce(c.metiers,'{}'::text[]))))),
 ('adcs','Attestation de droits à conduire sécurisée (ADCS)','document',
  categorie='convoyage' OR (categorie IS NULL AND ('convoyage'=ANY(coalesce(c.activites,'{}'::text[])) OR 'convoyage'=ANY(coalesce(c.metiers,'{}'::text[]))))),
 ('profil','Vidéo et photo de profil : confirmer ou actualiser dans Mon profil','confirmation',true),
 ('rib','Coordonnées bancaires : confirmer ou actualiser dans Mon profil','confirmation',true)
 ) t(code,libelle,modalite,requis) WHERE c.id=pid AND t.requis IS TRUE;
$f$;

-- Au 1 décembre, campagne du nouvel exercice. Entre janvier et novembre,
-- dernière campagne de décembre. Le jour d'échéance reste ouvert inclusivement.
CREATE OR REPLACE FUNCTION private.hc_renouvellement_annee(pid uuid,jour date)
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT CASE WHEN x.a>=r.premiere_annee THEN x.a ELSE NULL END
 FROM private.hc_renouvellement_recette r
 CROSS JOIN LATERAL (SELECT extract(year FROM jour)::int-CASE WHEN extract(month FROM jour)=12 THEN 0 ELSE 1 END AS a) x
 WHERE r.partenaire_id=pid AND r.actif
$f$;

CREATE OR REPLACE FUNCTION private.hc_renouvellement_etat(pid uuid,categorie text,jour date)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 WITH campagne AS (SELECT private.hc_renouvellement_annee(pid,jour) a),
 lignes AS (
 SELECT c.code,c.libelle,c.modalite,coalesce(p.decision,'a_transmettre') etat,p.id,p.chemin,p.date_document,p.transmis_le,p.motivation,p.examine_le
 FROM campagne ca CROSS JOIN LATERAL private.hc_renouvellement_codes(pid,categorie) c
 LEFT JOIN LATERAL (
 SELECT x.* FROM private.hc_renouvellement_pieces x
 WHERE x.partenaire_id=pid AND x.annee=ca.a AND x.code=c.code ORDER BY x.id DESC LIMIT 1
 ) p ON true WHERE ca.a IS NOT NULL
 )
 SELECT CASE WHEN ca.a IS NULL THEN jsonb_build_object('ok',true,'active',false)
 ELSE jsonb_build_object('ok',true,'active',true,'annee',ca.a,'ouverture',make_date(ca.a,12,1),
 'echeance',make_date(ca.a,12,31),'retard',jour>make_date(ca.a,12,31),
 'pieces',coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY CASE l.code WHEN 'identite' THEN 1 WHEN 'permis' THEN 2 WHEN 'adcs' THEN 3 WHEN 'kbis' THEN 4 WHEN 'rcpro' THEN 5 WHEN 'profil' THEN 6 ELSE 7 END) FROM lignes l),'[]'::jsonb),
 'manquant',coalesce((SELECT count(*) FROM lignes WHERE etat IN ('a_transmettre','a_corriger')),0),
 'a_examiner',coalesce((SELECT count(*) FROM lignes WHERE etat='en_examen'),0))
 END FROM campagne ca;
$f$;

CREATE OR REPLACE FUNCTION private.hc_renouvellement_manquants(pid uuid,categorie text,jour date)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 WITH e AS (SELECT private.hc_renouvellement_etat(pid,categorie,jour) d,
  private.hc_renouvellement_etat(pid,categorie,make_date(extract(year FROM jour)::int,11,30)) precedent)
 SELECT coalesce((SELECT jsonb_agg(jsonb_build_object('code','renouvellement_'||(x->>'code'),'libelle','Renouvellement annuel : '||(x->>'libelle')))
 FROM jsonb_array_elements(d->'pieces') x WHERE x->>'etat' IN ('a_transmettre','a_corriger')
 AND (coalesce((d->>'retard')::boolean,false) OR
      (extract(month FROM jour)=12 AND EXISTS(
       SELECT 1 FROM jsonb_array_elements(precedent->'pieces') z WHERE z->>'code'=x->>'code' AND z->>'etat' IN ('a_transmettre','a_corriger')
      )))),'[]'::jsonb) FROM e;
$f$;

-- Préserve toutes les exigences initiales. Le renouvellement est inactif pour
-- chaque compte non autorisé. Après le 31/12, seuls les dossiers avec pièces
-- non transmises / à corriger sont incomplets ; ne pas pénaliser l'attente de l'administration.
CREATE OR REPLACE FUNCTION private.hc_dossier_manquants(pid uuid,categorie text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',x->>'code','libelle',x->>'libelle')),'[]'::jsonb)
 ||private.hc_renouvellement_manquants(pid,categorie,(current_timestamp AT TIME ZONE 'Europe/Paris')::date)
 FROM jsonb_array_elements(private.hc_dossier_pieces(pid,categorie)) x
 WHERE (x->>'obligatoire')::boolean AND NOT (x->>'presente')::boolean;
$f$;

-- Bucket séparé et strictement privé : pas de policy UPDATE ni DELETE pour
-- les usagers. Les justificatifs soumis antérieurement restent auditables.
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 VALUES('renouvellements-partenaires-v59','renouvellements-partenaires-v59',false,10485760,ARRAY['application/pdf','image/jpeg','image/png'])
 ON CONFLICT(id) DO NOTHING;
DO $b$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM storage.buckets WHERE id='renouvellements-partenaires-v59' AND public IS FALSE) THEN RAISE EXCEPTION 'Bucket de renouvellement non privé'; END IF;
END$b$;

CREATE OR REPLACE FUNCTION private.hc_renouvellement_upload_autorise(nom text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT auth.uid() IS NOT NULL AND EXISTS(
 SELECT 1 FROM public.convoyeurs c JOIN private.hc_renouvellement_recette r ON r.partenaire_id=c.id AND r.actif
 WHERE c.id=public.convoyeur_de_session() AND c.auth_user_id=auth.uid() AND c.bloque IS FALSE AND c.statut='actif'
 AND split_part($1,'/',1)=c.id::text
 AND length(split_part($1,'/',2))=4
 AND split_part($1,'/',2)=private.hc_renouvellement_annee(c.id,(current_timestamp AT TIME ZONE 'Europe/Paris')::date)::text
 AND EXISTS(SELECT 1 FROM private.hc_renouvellement_codes(c.id,NULL) z
 WHERE z.modalite IN ('confirmation_ou_document','document')
 AND $1 ~ ('^'||c.id::text||'/'||split_part($1,'/',2)||'/'||z.code||'-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.](pdf|jpg|png)$')));
$f$;
CREATE OR REPLACE FUNCTION private.hc_renouvellement_lecture_autorisee(nom text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT auth.uid() IS NOT NULL AND (public.est_admin() OR EXISTS(
 SELECT 1 FROM public.convoyeurs c JOIN private.hc_renouvellement_recette r ON r.partenaire_id=c.id AND r.actif
 WHERE c.id=public.convoyeur_de_session() AND c.auth_user_id=auth.uid() AND split_part($1,'/',1)=c.id::text));
$f$;
DROP POLICY IF EXISTS hc_renouvellement_upload_v59 ON storage.objects;
CREATE POLICY hc_renouvellement_upload_v59 ON storage.objects FOR INSERT TO authenticated
 WITH CHECK(bucket_id='renouvellements-partenaires-v59' AND private.hc_renouvellement_upload_autorise(name));
DROP POLICY IF EXISTS hc_renouvellement_lecture_v59 ON storage.objects;
CREATE POLICY hc_renouvellement_lecture_v59 ON storage.objects FOR SELECT TO authenticated
 USING(bucket_id='renouvellements-partenaires-v59' AND private.hc_renouvellement_lecture_autorisee(name));
-- Défense contre une éventuelle policy permissive générale présente ou future.
DROP POLICY IF EXISTS hc_renouvellement_anon_v59 ON storage.objects;
CREATE POLICY hc_renouvellement_anon_v59 ON storage.objects AS RESTRICTIVE FOR ALL TO anon
 USING(bucket_id<>'renouvellements-partenaires-v59') WITH CHECK(bucket_id<>'renouvellements-partenaires-v59');
DROP POLICY IF EXISTS hc_renouvellement_insert_guard_v59 ON storage.objects;
CREATE POLICY hc_renouvellement_insert_guard_v59 ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
 WITH CHECK(bucket_id<>'renouvellements-partenaires-v59' OR private.hc_renouvellement_upload_autorise(name));
DROP POLICY IF EXISTS hc_renouvellement_read_guard_v59 ON storage.objects;
CREATE POLICY hc_renouvellement_read_guard_v59 ON storage.objects AS RESTRICTIVE FOR SELECT TO authenticated
 USING(bucket_id<>'renouvellements-partenaires-v59' OR private.hc_renouvellement_lecture_autorisee(name));
DROP POLICY IF EXISTS hc_renouvellement_update_guard_v59 ON storage.objects;
CREATE POLICY hc_renouvellement_update_guard_v59 ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated
 USING(bucket_id<>'renouvellements-partenaires-v59') WITH CHECK(bucket_id<>'renouvellements-partenaires-v59');
DROP POLICY IF EXISTS hc_renouvellement_delete_guard_v59 ON storage.objects;
CREATE POLICY hc_renouvellement_delete_guard_v59 ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated
 USING(bucket_id<>'renouvellements-partenaires-v59');

CREATE OR REPLACE FUNCTION public.hc_renouvellement_v59(p_partenaire uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE pid uuid;
BEGIN
 IF auth.uid() IS NULL THEN RETURN '{"ok":false,"code":"NON_AUTORISE"}'; END IF;
 IF p_partenaire IS NULL THEN pid:=public.convoyeur_de_session();
 ELSIF public.est_admin() THEN pid:=p_partenaire;
 ELSE RETURN '{"ok":false,"code":"NON_AUTORISE"}'; END IF;
 IF pid IS NULL OR NOT EXISTS(SELECT 1 FROM public.convoyeurs c WHERE c.id=pid) THEN RETURN '{"ok":false,"code":"NON_AUTORISE"}'; END IF;
 RETURN private.hc_renouvellement_etat(pid,NULL,(current_timestamp AT TIME ZONE 'Europe/Paris')::date);
END;$f$;

CREATE OR REPLACE FUNCTION public.hc_renouvellement_transmettre_v59(p_code text,p_chemin text DEFAULT NULL,p_date_document date DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE pid uuid; an integer; jour date:=(current_timestamp AT TIME ZONE 'Europe/Paris')::date; mode_piece text; derniere text;
BEGIN
 pid:=public.convoyeur_de_session(); an:=private.hc_renouvellement_annee(pid,jour);
 IF auth.uid() IS NULL OR an IS NULL OR NOT EXISTS(SELECT 1 FROM public.convoyeurs c WHERE c.id=pid AND c.statut='actif' AND c.auth_user_id=auth.uid() AND c.bloque IS FALSE) THEN RETURN '{"ok":false,"code":"NON_AUTORISE"}'; END IF;
 PERFORM 1 FROM private.hc_renouvellement_recette WHERE partenaire_id=pid FOR UPDATE;
 SELECT modalite INTO mode_piece FROM private.hc_renouvellement_codes(pid,NULL) WHERE code=p_code;
 IF mode_piece IS NULL THEN RETURN '{"ok":false,"code":"PIECE_NON_DEMANDEE"}'; END IF;
 SELECT decision INTO derniere FROM private.hc_renouvellement_pieces WHERE partenaire_id=pid AND annee=an AND code=p_code ORDER BY id DESC LIMIT 1;
 IF derniere='en_examen' THEN RETURN '{"ok":false,"code":"DEJA_EN_EXAMEN"}'; END IF;
 IF p_chemin IS NULL THEN
  IF mode_piece='document' OR p_date_document IS NOT NULL THEN RETURN '{"ok":false,"code":"DOCUMENT_REQUIS"}'; END IF;
  IF p_code='rcpro' AND NOT EXISTS(SELECT 1 FROM public.convoyeurs c WHERE c.id=pid AND private.hc_piece_dossier_valide(c.id,'rcpro',c.rc_pro_url)) THEN RETURN '{"ok":false,"code":"DOCUMENT_REQUIS"}'; END IF;
 ELSE
  IF mode_piece='confirmation' OR NOT private.hc_renouvellement_upload_autorise(p_chemin)
  OR split_part(p_chemin,'/',3) NOT LIKE p_code||'-%'
  OR EXISTS(SELECT 1 FROM private.hc_renouvellement_pieces WHERE chemin=p_chemin)
  OR NOT EXISTS(SELECT 1 FROM storage.objects o JOIN storage.buckets b ON b.id=o.bucket_id AND b.public IS FALSE
  WHERE o.bucket_id='renouvellements-partenaires-v59' AND o.name=p_chemin AND o.owner_id=auth.uid()::text
  AND o.metadata->>'mimetype' IN ('application/pdf','image/jpeg','image/png')
  AND CASE WHEN o.metadata->>'size' ~ '^[0-9]+$' THEN (o.metadata->>'size')::numeric BETWEEN 1 AND 10485760 ELSE false END)
  THEN RETURN '{"ok":false,"code":"DOCUMENT_INVALIDE"}'; END IF;
  IF p_date_document IS NOT NULL AND p_date_document>jour THEN RETURN '{"ok":false,"code":"DATE_INVALIDE"}'; END IF;
  -- RNE récent : preuve d'immatriculation actualisée depuis 3 mois.
  -- ADCS : édition récente (depuis le 1 décembre de la campagne, et <=4 mois).
  IF p_code='kbis' AND (p_date_document IS NULL OR p_date_document < (jour-interval '3 months')::date) THEN RETURN '{"ok":false,"code":"RNE_RECENT_REQUIS"}'; END IF;
  IF p_code='adcs' AND (p_date_document IS NULL OR p_date_document<make_date(an,12,1) OR p_date_document<(jour-interval '4 months')::date) THEN RETURN '{"ok":false,"code":"ADCS_RECENTE_REQUISE"}'; END IF;
 END IF;
 INSERT INTO private.hc_renouvellement_pieces(partenaire_id,annee,code,chemin,date_document,inchangée)
 VALUES(pid,an,p_code,p_chemin,p_date_document,p_chemin IS NULL);
 RETURN '{"ok":true,"code":"TRANSMIS"}';
END;$f$;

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
 IF NOT FOUND OR ligne.decision<>'en_examen' OR ligne.annee<>private.hc_renouvellement_annee(p_partenaire,(current_timestamp AT TIME ZONE 'Europe/Paris')::date)
 OR EXISTS(SELECT 1 FROM private.hc_renouvellement_pieces p WHERE p.partenaire_id=p_partenaire AND p.annee=ligne.annee AND p.code=ligne.code AND p.id>ligne.id)
 THEN RETURN '{"ok":false,"code":"PIECE_NON_EXAMINABLE"}'; END IF;
 UPDATE private.hc_renouvellement_pieces SET decision=p_decision,motivation=CASE WHEN p_decision='a_corriger' THEN btrim(p_motif) ELSE NULL END,examine_le=now(),examine_par=auth.uid()
 WHERE id=p_piece;
 RETURN '{"ok":true,"code":"DECISION_ENREGISTREE"}';
END;$f$;

-- Aucune transmission externe. Projection des rappels que le serveur mails
-- pourra utiliser (1, 15, 28 décembre et le 1 janvier) après raccordement distinct.
-- Les clés idempotentes restent à journaliser chez le transport d'e-mail.
CREATE OR REPLACE FUNCTION public.hc_renouvellement_rappels_recette_v59()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE jour date:=(current_timestamp AT TIME ZONE 'Europe/Paris')::date;
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RETURN '{"ok":false,"code":"NON_AUTORISE"}'; END IF;
 RETURN jsonb_build_object('ok',true,'simulation',true,'rappels',coalesce((
 SELECT jsonb_agg(jsonb_build_object('partenaire_id',r.partenaire_id,'annee',d->>'annee','manquants',d->'manquant',
 'cle',r.partenaire_id::text||':'||(d->>'annee')||':'||jalon,'jalon',jalon))
 FROM private.hc_renouvellement_recette r JOIN public.convoyeurs c ON c.id=r.partenaire_id AND c.statut='actif' AND c.bloque IS FALSE
 CROSS JOIN LATERAL (SELECT private.hc_renouvellement_etat(r.partenaire_id,NULL,jour) d) e
 CROSS JOIN LATERAL (SELECT CASE WHEN extract(month FROM jour)=12 THEN CASE WHEN extract(day FROM jour)>=28 THEN 'J-3' WHEN extract(day FROM jour)>=15 THEN 'J-16' ELSE 'OUVERTURE' END WHEN jour>make_date((d->>'annee')::int,12,31) THEN 'ECHEANCE' END jalon) j
 WHERE r.actif AND coalesce((d->>'active')::boolean,false) AND (d->>'manquant')::int>0 AND jalon IS NOT NULL
 ),'[]'::jsonb));
END;$f$;

REVOKE ALL ON FUNCTION private.hc_renouvellement_codes(uuid,text),private.hc_renouvellement_annee(uuid,date),private.hc_renouvellement_etat(uuid,text,date),private.hc_renouvellement_manquants(uuid,text,date),private.hc_renouvellement_upload_autorise(text),private.hc_renouvellement_lecture_autorisee(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.hc_renouvellement_upload_autorise(text),private.hc_renouvellement_lecture_autorisee(text) TO authenticated;
REVOKE ALL ON FUNCTION public.hc_renouvellement_v59(uuid),public.hc_renouvellement_transmettre_v59(text,text,date),public.hc_renouvellement_decision_v59(uuid,bigint,text,text),public.hc_renouvellement_rappels_recette_v59() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_renouvellement_v59(uuid),public.hc_renouvellement_transmettre_v59(text,text,date),public.hc_renouvellement_decision_v59(uuid,bigint,text,text),public.hc_renouvellement_rappels_recette_v59() TO authenticated;
COMMIT;
