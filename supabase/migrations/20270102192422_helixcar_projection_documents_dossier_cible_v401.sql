-- Candidat : lecture du dossier client exact, même autorisation que contextes_documents.
-- Jamais de liste de clients ou de pièces, ni mutation.
CREATE OR REPLACE FUNCTION private.hc_documents_dossier_cible_v401(p_client_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(x),'[]'::jsonb) FROM (
 SELECT null::uuid mission_id, c.id client_id,
 coalesce(nullif(c.numero_client,''),'Dossier '||left(c.id::text,8))||' · '||
 coalesce(c.type_service,'Demande')||' · '||coalesce(c.prenom,'')||' '||
 coalesce(c.nom,'')||' · '||to_char(c.created_at,'DD/MM/YYYY') reference,
 'demande'::text type_mission,false documents_fin_actifs,
 (EXISTS (SELECT 1 FROM public.missions m WHERE m.client_id=c.id)
  AND NOT EXISTS (SELECT 1 FROM public.missions m WHERE m.client_id=c.id
       AND NOT (coalesce(m.validee_paiement,false) OR coalesce(m.statut IN ('terminee','annule','annulee'),false)))) lecture_seule
 FROM public.clients c
 WHERE auth.uid() IS NOT NULL AND c.id=p_client_id AND c.auth_user_id=auth.uid()
 ) x
$f$;
REVOKE ALL ON FUNCTION private.hc_documents_dossier_cible_v401(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.hc_documents_dossier_cible_v401(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.hc_documents_dossier_cible_v401(p_client_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.hc_documents_dossier_cible_v401(p_client_id) $f$;
REVOKE ALL ON FUNCTION public.hc_documents_dossier_cible_v401(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_documents_dossier_cible_v401(uuid) TO authenticated;
