CREATE OR REPLACE FUNCTION private.mission_partenaire_recette_autorisee(p_mission uuid, p_partenaire uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select case when p_partenaire='efe55270-018e-42b1-9e25-e89a92a724b2'::uuid then
   private.hc_mode_mission(p_mission)='recette' and exists(select 1 from public.missions m where m.id=p_mission and m.devis_source_id in ('b77b3b08-b281-4396-a2bd-36fea2b8da76','c62ee750-dfc8-4996-8fe4-1648f9a349ce'))
  else case private.hc_mode_mission(p_mission)
  when 'recette' then private.partenaire_recette_autorise(p_partenaire)
  when 'reel' then true
  when 'historique' then true
  else false end end
$function$
;
