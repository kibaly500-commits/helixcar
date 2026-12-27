-- Le visage est une preuve d'identité à consulter MANUELLEMENT par HelixCar.
-- Ne jamais inclure son chemin dans le JSON photos du rapport accessible au client.
-- Recette uniquement : référence TEST-M-EDL-IPHONE-...-V3, sans changer les constats existants.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('edl-identite','edl-identite',false,5242880,array['image/jpeg','image/png','image/webp'])
on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;
create table if not exists public.edl_identite (
 edl_id uuid primary key references public.etats_des_lieux(id) on delete cascade,
 chemin text not null unique,
 created_at timestamptz not null default now()
);
alter table public.edl_identite enable row level security;
revoke all on public.edl_identite from public,anon,authenticated;
grant select on public.edl_identite to authenticated;
drop policy if exists edl_identite_admin on public.edl_identite;
create policy edl_identite_admin on public.edl_identite for select to authenticated using ((select public.est_admin()));

-- Validation du chemin, du partenaire affecté et de la phase. Aucun accès
-- client, aucune lecture de l'image par le partenaire après dépôt.
create or replace function public.edl_identite_depot_autorise(p_path text)
returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null
 and p_path ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/(depart|arrivee|restitution_depart|restitution_arrivee)/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/visage-[0-9a-f]{64}[.](jpg|png|webp)$'
 and public.partenaire_actif()
 and exists(select 1 from public.missions m join public.convoyeurs c on c.id=m.convoyeur_id
 where m.id::text=split_part(p_path,'/',1) and c.auth_user_id=auth.uid()
 and m.reference like 'TEST-M-EDL-IPHONE-%-V3%' and m.devis_source_id is null and m.client_id is null
 and coalesce(m.type_mission,'convoyage')='convoyage'
 and (case split_part(p_path,'/',2) when 'depart' then m.statut='acceptee' and m.date_prise_en_charge is not null and m.date_prise_en_charge<=(now() at time zone 'Europe/Paris')
 when 'arrivee' then m.statut='en_cours'
 when 'restitution_depart' then m.restitution and m.statut='restitution_requise'
 when 'restitution_arrivee' then m.restitution and m.statut='restitution_en_cours' else false end
 or exists(select 1 from public.etats_des_lieux e join public.edl_identite i on i.edl_id=e.id where e.mission_id=m.id
 and e.phase=split_part(p_path,'/',2) and e.submission_id::text=split_part(p_path,'/',3) and i.chemin=p_path)));
$$;
revoke all on function public.edl_identite_depot_autorise(text) from public,anon;
grant execute on function public.edl_identite_depot_autorise(text) to authenticated;
create or replace function public.edl_identite_depose(p_path text)
returns boolean language sql stable security definer set search_path='' as $$
 select public.edl_identite_depot_autorise(p_path)
 and exists(select 1 from storage.objects where bucket_id='edl-identite' and name=p_path);
$$;
revoke all on function public.edl_identite_depose(text) from public,anon;
grant execute on function public.edl_identite_depose(text) to authenticated;
create or replace function public.edl_identite_active()
returns boolean language sql stable set search_path='' as $$select false$$;
revoke all on function public.edl_identite_active() from public,anon;
grant execute on function public.edl_identite_active() to authenticated;
create or replace function public.edl_identite_active(p_mission_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and public.partenaire_actif() and exists(
 select 1 from public.missions m join public.convoyeurs c on c.id=m.convoyeur_id
 where m.id=p_mission_id and c.auth_user_id=auth.uid() and m.reference like 'TEST-M-EDL-IPHONE-%-V3%'
 and m.devis_source_id is null and m.client_id is null and m.type_mission='convoyage')
$$;
revoke all on function public.edl_identite_active(uuid) from public,anon;
grant execute on function public.edl_identite_active(uuid) to authenticated;

drop policy if exists edl_identite_lecture on storage.objects;
create policy edl_identite_lecture on storage.objects for select to authenticated
using(bucket_id='edl-identite' and (select public.est_admin()) and exists(select 1 from public.edl_identite e where e.chemin=name));
drop policy if exists edl_identite_lecture_restric on storage.objects;
create policy edl_identite_lecture_restric on storage.objects as restrictive for select to authenticated
using(bucket_id<>'edl-identite' or ((select public.est_admin()) and exists(select 1 from public.edl_identite e where e.chemin=name)));
drop policy if exists edl_identite_depot on storage.objects;
create policy edl_identite_depot on storage.objects for insert to authenticated
with check(bucket_id='edl-identite' and public.edl_identite_depot_autorise(name));
drop policy if exists edl_identite_depot_restric on storage.objects;
create policy edl_identite_depot_restric on storage.objects as restrictive for insert to authenticated
with check(bucket_id<>'edl-identite' or public.edl_identite_depot_autorise(name));
drop policy if exists edl_identite_modification_interdite on storage.objects;
create policy edl_identite_modification_interdite on storage.objects as restrictive for update to authenticated
using(bucket_id<>'edl-identite') with check(bucket_id<>'edl-identite');
drop policy if exists edl_identite_suppression_interdite on storage.objects;
create policy edl_identite_suppression_interdite on storage.objects as restrictive for delete to authenticated
using(bucket_id<>'edl-identite');
-- Défense supplémentaire contre toute ancienne politique permissive anonyme.
drop policy if exists edl_identite_anonyme_interdit on storage.objects;
create policy edl_identite_anonyme_interdit on storage.objects as restrictive for all to anon
using(bucket_id<>'edl-identite') with check(bucket_id<>'edl-identite');

-- Extension additive de la validation atomique existante. Les anciens
-- rapports et répétitions idempotentes restent valides, sans selfie rétroactif.
do $migration$
declare def text;
  point_avant constant text := 'ancien:=current_setting(''hc.validation_edl_test'',true);';
  point_apres constant text := 'update public.missions set statut=cible where id=m.id;';
  verif constant text := $s$
 if m.reference like 'TEST-M-EDL-IPHONE-%-V3%' and m.devis_source_id is null and m.client_id is null then
 if nullif(p_payload->'photos'->>'cles','') is null or coalesce(p_payload->>'nombre_cles','') not in ('1','2','3','4') then
   return jsonb_build_object('ok',false,'code','CLES_MANQUANTES');
 end if;
 if nullif(p_payload->>'selfie_url','') is null then
   return jsonb_build_object('ok',false,'code','SELFIE_MANQUANT');
 end if;
 if not starts_with(p_payload->>'selfie_url','edl-identite/'||prefixe)
 or not public.edl_identite_depose(substring(p_payload->>'selfie_url' from length('edl-identite/')+1))
 then return jsonb_build_object('ok',false,'code','SELFIE_NON_ENREGISTRE');end if;
 end if;
 $s$;
  insertion constant text := $s$if m.reference like 'TEST-M-EDL-IPHONE-%-V3%' and m.devis_source_id is null and m.client_id is null then
 insert into public.edl_identite(edl_id,chemin)
 values(eid,substring(p_payload->>'selfie_url' from length('edl-identite/')+1));
 end if;$s$;
begin
 select pg_get_functiondef('private.enregistrer_edl_mission(uuid,text,uuid,jsonb)'::regprocedure) into def;
 if position('SELFIE_MANQUANT' in def)>0 and position('insert into public.edl_identite' in def)>0 then
 if position('TEST-M-EDL-IPHONE-%-V3%' in def)>0 and position('CLES_MANQUANTES' in def)>0 then return;end if;
 raise exception 'Contrôle identité déjà présent dans une version inattendue : migration interrompue.';
 end if;
 if (length(def)-length(replace(def,point_avant,'')))/length(point_avant)<>1
 or (length(def)-length(replace(def,point_apres,'')))/length(point_apres)<>1
 then raise exception 'Validation EDL inattendue : migration interrompue';end if;
 execute replace(replace(def,point_avant,verif||point_avant),point_apres,insertion||chr(10)||point_apres);
end $migration$;
