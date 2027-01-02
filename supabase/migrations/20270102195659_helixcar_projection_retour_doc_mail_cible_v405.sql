-- Candidat : destination d'une demande de document personnalisé ou de son retour exact.
-- Conserve l'autorisation de lecture historique du métier, y compris le scope recette partenaire.
CREATE OR REPLACE FUNCTION private.hc_doc_mail_cible_v405(p_id uuid,p_role text,p_kind text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(x),'[]'::jsonb) FROM (
 SELECT CASE WHEN p_kind='demande' THEN d.id ELSE ret.id END id,
 d.id demande_id,m.id mission_id,CASE WHEN p_kind='retour' THEN ret.id ELSE null END retour_id,
 p_kind AS kind,p_role AS role,coalesce(m.reference_courte,m.reference) reference,
 m.statut,m.validee_paiement,m.convoyeur_id,
 (private.hc_mission_cloturee(m.statut,m.validee_paiement) OR d.annule_le IS NOT NULL) closed,
 CASE WHEN p_kind='retour' THEN ret.partenaire_id IS DISTINCT FROM m.convoyeur_id OR EXISTS(SELECT 1 FROM public.retours_documents_mission n WHERE n.remplace_id=ret.id) ELSE false END historical
 FROM public.demandes_documents_mission d JOIN public.missions m ON m.id=d.mission_id
 LEFT JOIN public.retours_documents_mission ret ON p_kind='retour' AND ret.demande_id=d.id AND ret.id=p_id
 WHERE auth.uid() IS NOT NULL AND private.hc_demande_doc_lisible(d.id)
 AND ((p_kind='demande' AND p_role='partenaire' AND d.id=p_id AND d.annule_le IS NULL)
    OR (p_kind='retour' AND ret.id=p_id AND p_role IN ('admin','partenaire')))
 AND ((p_role='admin' AND public.est_admin())
    OR (p_role='partenaire' AND d.annule_le IS NULL AND public.partenaire_actif() AND m.convoyeur_id=public.convoyeur_de_session()
        AND (p_kind='demande' OR ret.auteur=auth.uid() AND ret.partenaire_id=m.convoyeur_id)))
 AND EXISTS(SELECT 1 FROM storage.objects o JOIN storage.buckets b ON b.id=o.bucket_id WHERE o.bucket_id='demandes-documents-mission' AND o.name=d.source_chemin AND b.public IS FALSE)
 AND (p_kind<>'retour' OR EXISTS(SELECT 1 FROM storage.objects o JOIN storage.buckets b ON b.id=o.bucket_id WHERE o.bucket_id='demandes-documents-mission' AND o.name=ret.chemin AND b.public IS FALSE))
 ) x
$f$;
REVOKE ALL ON FUNCTION private.hc_doc_mail_cible_v405(uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.hc_doc_mail_cible_v405(uuid,text,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.hc_doc_mail_cible_v405(p_id uuid,p_role text,p_kind text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.hc_doc_mail_cible_v405(p_id,p_role,p_kind) $f$;
REVOKE ALL ON FUNCTION public.hc_doc_mail_cible_v405(uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_doc_mail_cible_v405(uuid,text,text) TO authenticated;
