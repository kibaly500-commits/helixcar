CREATE OR REPLACE FUNCTION private.hc_documents_client_contexte_v168(cid uuid)
 RETURNS TABLE(devis_id uuid, version integer, compte uuid, vehicule_id uuid, lot text, rang integer, libelle text, identite text)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select d.id,d.version,c.auth_user_id,v.id,x.lot,v.position,
  'Carte grise / titre de circulation · véhicule '||v.position,
  md5(jsonb_build_array(d.id,d.version,v.id,x.lot,x.vin,x.plaque)::text)
 from private.hc_documents_client_scope_v168 s join public.clients c on c.id=s.client_id
 join auth.users u on u.id=c.auth_user_id
 join public.devis d on d.id=s.devis_id and d.client_id=c.id and d.version=s.version and d.version_acceptee=s.version
 join public.vehicules v on v.dossier_id=c.id
 cross join lateral (select 'aller'::text lot,v.vin vin,v.immatriculation plaque) x
 where s.client_id=cid and s.expire_le>now() and u.email~*'^helixcarpro\+qa[-a-z0-9]*@gmail\.com$'
 and d.statut='accepte' and d.date_acceptation is not null and d.annule_le is null
 and exists(select 1 from jsonb_array_elements(case when jsonb_typeof(d.snapshot_devis->'vehicules')='array' then d.snapshot_devis->'vehicules' else '[]'::jsonb end) sv where sv->>'position'=v.position::text and sv->'trajet'->>'mode_transport'='standard')
 and d.snapshot_devis->>'type_service'='convoyage'
$function$;
revoke all on function private.hc_documents_client_contexte_v168(uuid) from public,anon,authenticated;
