-- Candidat : destination d'une pièce privée exacte. Aucun changement de document.
CREATE OR REPLACE FUNCTION private.hc_piece_mail_cible_v404(p_piece uuid,p_role text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(x),'[]'::jsonb) FROM (
 SELECT p.id,p.client_id,p.mission_id,
  CASE WHEN p.mission_id IS NULL THEN coalesce(nullif(c.numero_client,''),'Dossier '||left(c.id::text,8))
       ELSE coalesce(nullif(m.reference_courte,''),m.reference) END reference,
  p_role AS role,p.auteur=auth.uid() AS own,
  CASE WHEN p.mission_id IS NOT NULL THEN private.hc_mission_cloturee(m.statut,m.validee_paiement)
       ELSE (EXISTS(SELECT 1 FROM public.missions mm WHERE mm.client_id=c.id)
            AND NOT EXISTS(SELECT 1 FROM public.missions mm WHERE mm.client_id=c.id AND NOT private.hc_mission_cloturee(mm.statut,mm.validee_paiement))) END closed,
  (p.etat='remplace' OR EXISTS(SELECT 1 FROM public.pieces_mission n WHERE n.remplace_piece_id=p.id)) replaced,
  (p.mission_id IS NOT NULL AND p.categorie='document'
    AND NOT EXISTS(SELECT 1 FROM private.hc_documents_client_titres_v168 t WHERE t.piece_id=p.id)
    AND NOT EXISTS(SELECT 1 FROM private.hc_documents_client_partage_v169 t WHERE t.piece_id=p.id)
    AND NOT EXISTS(SELECT 1 FROM private.hc_stockage_assurance_declarations_v1 t WHERE t.piece_id=p.id)) generic_revision
 FROM public.pieces_mission p JOIN public.clients c ON c.id=p.client_id
 LEFT JOIN public.missions m ON m.id=p.mission_id AND m.client_id=c.id
 WHERE auth.uid() IS NOT NULL AND p.id=p_piece
 AND (p.mission_id IS NULL OR m.id IS NOT NULL)
 AND EXISTS(SELECT 1 FROM storage.objects o JOIN storage.buckets b ON b.id=o.bucket_id
   WHERE o.bucket_id='pieces-missions' AND o.name=p.chemin AND b.public IS FALSE)
 AND (
   (p_role='admin' AND public.est_admin())
   OR (p_role='client' AND p.auteur=auth.uid() AND p.auteur_role='Client' AND c.auth_user_id=auth.uid())
   OR (p_role='partenaire' AND p.auteur=auth.uid() AND p.auteur_role='Partenaire'
       AND m.id IS NOT NULL AND m.convoyeur_id=public.convoyeur_de_session() AND public.partenaire_actif()
       AND EXISTS(SELECT 1 FROM public.convoyeurs co WHERE co.id=m.convoyeur_id AND co.auth_user_id=auth.uid() AND co.statut='actif' AND NOT coalesce(co.bloque,false)))
 )
 ) x
$f$;
REVOKE ALL ON FUNCTION private.hc_piece_mail_cible_v404(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.hc_piece_mail_cible_v404(uuid,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.hc_piece_mail_cible_v404(p_piece uuid,p_role text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.hc_piece_mail_cible_v404(p_piece,p_role) $f$;
REVOKE ALL ON FUNCTION public.hc_piece_mail_cible_v404(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_piece_mail_cible_v404(uuid,text) TO authenticated;
