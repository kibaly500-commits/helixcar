-- Recette V60 : aucune mission activée par défaut. Aucun stockage public.
-- À installer seulement avec autorisation explicite sur une base partagée.
BEGIN;
CREATE TABLE IF NOT EXISTS private.hc_edl_cg_recette (
 mission_id uuid PRIMARY KEY REFERENCES public.missions(id) ON DELETE CASCADE,
 actif boolean NOT NULL DEFAULT false
);
CREATE TABLE IF NOT EXISTS private.hc_edl_carte_grise (
 edl_id uuid PRIMARY KEY REFERENCES public.etats_des_lieux(id) ON DELETE CASCADE,
 nature text NOT NULL CHECK(nature IN ('original','copie')),
 chemin text NOT NULL UNIQUE,
 transmis_le timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.hc_edl_cg_recette ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.hc_edl_carte_grise ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_edl_cg_recette,private.hc_edl_carte_grise FROM PUBLIC,anon,authenticated;
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 VALUES('edl-carte-grise-v60','edl-carte-grise-v60',false,5242880,ARRAY['image/jpeg'])
 ON CONFLICT(id) DO NOTHING;
DO $b$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM storage.buckets WHERE id='edl-carte-grise-v60' AND NOT public) THEN
   RAISE EXCEPTION 'Le justificatif carte grise doit rester privé';
 END IF;
END$b$;

CREATE OR REPLACE FUNCTION private.hc_edl_cg_active(mid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT EXISTS(SELECT 1 FROM private.hc_edl_cg_recette r JOIN public.missions m ON m.id=r.mission_id
  WHERE r.mission_id=mid AND r.actif AND coalesce(m.type_mission,'convoyage')='convoyage')
$f$;
CREATE OR REPLACE FUNCTION public.edl_carte_grise_active(p_mission_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT auth.uid() IS NOT NULL AND private.hc_edl_cg_active(p_mission_id) AND (
 public.est_admin() OR (public.partenaire_actif() AND EXISTS(
 SELECT 1 FROM public.missions m JOIN public.convoyeurs c ON c.id=m.convoyeur_id
 WHERE m.id=p_mission_id AND c.auth_user_id=auth.uid())))
$f$;
-- Le fichier est attribué au convoyeur de cette mission et au créneau de phase exact.
-- Le chemin ne contient aucune donnée du véhicule ni du titulaire de la carte.
CREATE OR REPLACE FUNCTION private.hc_edl_cg_upload(p_path text)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE mid uuid; ph text; sub uuid;
BEGIN
 IF auth.uid() IS NULL OR NOT public.partenaire_actif() THEN RETURN false; END IF;
 IF p_path IS NULL OR p_path !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/(depart|arrivee|restitution_depart|restitution_arrivee)/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/carte-grise-[0-9a-f]{64}[.]jpg$' THEN RETURN false; END IF;
 mid:=split_part(p_path,'/',1)::uuid;ph:=split_part(p_path,'/',2);sub:=split_part(p_path,'/',3)::uuid;
 RETURN private.hc_edl_cg_active(mid) AND EXISTS(
 SELECT 1 FROM public.missions m JOIN public.convoyeurs c ON c.id=m.convoyeur_id
 WHERE m.id=mid AND c.auth_user_id=auth.uid()
 AND (ph NOT IN ('restitution_depart','restitution_arrivee') OR coalesce(m.restitution,false))
 AND (ph<>'depart' OR (m.date_prise_en_charge IS NOT NULL AND (statement_timestamp() AT TIME ZONE 'Europe/Paris')>=m.date_prise_en_charge))
 AND m.statut=CASE ph WHEN 'depart' THEN 'acceptee' WHEN 'arrivee' THEN 'en_cours' WHEN 'restitution_depart' THEN 'restitution_requise' ELSE 'restitution_en_cours' END
 AND NOT EXISTS(SELECT 1 FROM public.etats_des_lieux e WHERE e.mission_id=mid AND e.phase=ph));
END;$f$;
CREATE OR REPLACE FUNCTION private.hc_edl_cg_depose(p_path text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT private.hc_edl_cg_upload(p_path) AND EXISTS(SELECT 1 FROM storage.objects o JOIN storage.buckets b ON b.id=o.bucket_id AND NOT b.public
  WHERE o.bucket_id='edl-carte-grise-v60' AND o.name=p_path AND o.owner_id=auth.uid()::text
  AND o.metadata->>'mimetype'='image/jpeg'
  AND CASE WHEN o.metadata->>'size' ~ '^[0-9]+$' THEN (o.metadata->>'size')::numeric BETWEEN 1 AND 5242880 ELSE false END)
$f$;
CREATE OR REPLACE FUNCTION public.edl_carte_grise_depose(p_path text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT auth.uid() IS NOT NULL AND private.hc_edl_cg_depose(p_path)
$f$;
-- La consultation de la pièce signée est réservée à l'administration.
-- Le convoyeur voit uniquement sa capture locale avant transmission.
CREATE OR REPLACE FUNCTION private.hc_edl_cg_read(p_path text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT auth.uid() IS NOT NULL AND public.est_admin() AND EXISTS(
 SELECT 1 FROM private.hc_edl_carte_grise r WHERE r.chemin=p_path)
$f$;
CREATE OR REPLACE FUNCTION public.edl_carte_grise_lire(p_mission_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF auth.uid() IS NULL OR NOT public.est_admin() THEN RETURN '{"ok":false,"code":"NON_AUTORISE"}'; END IF;
 RETURN jsonb_build_object('ok',true,'pieces',coalesce((
 SELECT jsonb_agg(jsonb_build_object('edl_id',r.edl_id,'nature',r.nature,'chemin',r.chemin) ORDER BY e.created_at)
 FROM private.hc_edl_carte_grise r JOIN public.etats_des_lieux e ON e.id=r.edl_id
 WHERE e.mission_id=p_mission_id),'[]'::jsonb));
END;$f$;

DROP POLICY IF EXISTS hc_edl_cg_upload_v60 ON storage.objects;
CREATE POLICY hc_edl_cg_upload_v60 ON storage.objects FOR INSERT TO authenticated
 WITH CHECK(bucket_id='edl-carte-grise-v60' AND private.hc_edl_cg_upload(name));
DROP POLICY IF EXISTS hc_edl_cg_read_v60 ON storage.objects;
CREATE POLICY hc_edl_cg_read_v60 ON storage.objects FOR SELECT TO authenticated
 USING(bucket_id='edl-carte-grise-v60' AND private.hc_edl_cg_read(name));
-- Ces gardes ne modifient aucun accès aux autres buckets. Elles neutralisent une éventuelle policy permissive générale.
DROP POLICY IF EXISTS hc_edl_cg_anon_guard_v60 ON storage.objects;
CREATE POLICY hc_edl_cg_anon_guard_v60 ON storage.objects AS RESTRICTIVE FOR ALL TO anon
 USING(bucket_id<>'edl-carte-grise-v60') WITH CHECK(bucket_id<>'edl-carte-grise-v60');
DROP POLICY IF EXISTS hc_edl_cg_insert_guard_v60 ON storage.objects;
CREATE POLICY hc_edl_cg_insert_guard_v60 ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
 WITH CHECK(bucket_id<>'edl-carte-grise-v60' OR private.hc_edl_cg_upload(name));
DROP POLICY IF EXISTS hc_edl_cg_read_guard_v60 ON storage.objects;
CREATE POLICY hc_edl_cg_read_guard_v60 ON storage.objects AS RESTRICTIVE FOR SELECT TO authenticated
 USING(bucket_id<>'edl-carte-grise-v60' OR private.hc_edl_cg_read(name));
DROP POLICY IF EXISTS hc_edl_cg_update_guard_v60 ON storage.objects;
CREATE POLICY hc_edl_cg_update_guard_v60 ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated
 USING(bucket_id<>'edl-carte-grise-v60') WITH CHECK(bucket_id<>'edl-carte-grise-v60');
DROP POLICY IF EXISTS hc_edl_cg_delete_guard_v60 ON storage.objects;
CREATE POLICY hc_edl_cg_delete_guard_v60 ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated
 USING(bucket_id<>'edl-carte-grise-v60');
REVOKE ALL ON FUNCTION private.hc_edl_cg_active(uuid),private.hc_edl_cg_upload(text),private.hc_edl_cg_depose(text),private.hc_edl_cg_read(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.hc_edl_cg_upload(text),private.hc_edl_cg_read(text) TO authenticated;
REVOKE ALL ON FUNCTION public.edl_carte_grise_active(uuid),public.edl_carte_grise_depose(text),public.edl_carte_grise_lire(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.edl_carte_grise_active(uuid),public.edl_carte_grise_depose(text),public.edl_carte_grise_lire(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION private.enregistrer_edl_mission(p_mission_id uuid, p_phase text, p_submission_id uuid, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.missions%rowtype; precedent public.etats_des_lieux%rowtype; attendu text; cible text; fichier text; slot text; v_km integer; eid uuid; prefixe text; ancien text; strict_edl boolean := false; d jsonb; k text; c jsonb; cg_requise boolean := false; cg_nature text; cg_chemin text; obs_finales text;
begin
 select * into m from public.missions where id=p_mission_id for update;
 if not found or coalesce(m.type_mission,'convoyage')<>'convoyage' or auth.uid() is null or not public.partenaire_actif()
 or not exists(select 1 from public.convoyeurs c where c.id=m.convoyeur_id and c.auth_user_id=auth.uid()) then
 return jsonb_build_object('ok',false,'code','NON_AUTORISE'); end if;
 if p_submission_id is null or p_payload is null or p_phase not in ('depart','arrivee','restitution_depart','restitution_arrivee') or p_phase is null then
 return jsonb_build_object('ok',false,'code','DONNEES_INVALIDES'); end if;
 if p_phase in ('restitution_depart','restitution_arrivee') and not coalesce(m.restitution,false) then return jsonb_build_object('ok',false,'code','ORDRE_INVALIDE'); end if;
 select * into precedent from public.etats_des_lieux where mission_id=m.id and phase=p_phase;
 if found then
   return jsonb_build_object('ok',coalesce(precedent.submission_id=p_submission_id,false),'code',case when precedent.submission_id=p_submission_id then 'DEJA_ENREGISTRE' else 'PHASE_DEJA_VALIDEE' end,'id',precedent.id);
 end if;
 attendu:=case p_phase when 'depart' then 'acceptee' when 'arrivee' then 'en_cours' when 'restitution_depart' then 'restitution_requise' else 'restitution_en_cours' end;
 cible:=case p_phase when 'depart' then 'en_cours' when 'arrivee' then case when m.restitution then 'restitution_requise' else 'edl_termine' end when 'restitution_depart' then 'restitution_en_cours' else 'edl_termine' end;
 if m.statut<>attendu then return jsonb_build_object('ok',false,'code','ORDRE_INVALIDE'); end if;
 -- Le créneau de prise en charge est une heure civile Europe/Paris.
 -- Vérifier après l'idempotence, avant toute nouvelle écriture.
 if p_phase='depart' then
   if m.date_prise_en_charge is null then
     return jsonb_build_object('ok',false,'code','DATE_DEPART_MANQUANTE');
   end if;
   if (statement_timestamp() at time zone 'Europe/Paris') < m.date_prise_en_charge then
     return jsonb_build_object('ok',false,'code','DEPART_TROP_TOT','date_prise_en_charge',m.date_prise_en_charge);
   end if;
 end if;
 if coalesce(p_payload->>'km','')!~'^[0-9]+$' or length(p_payload->>'km')>9 or nullif(p_payload->>'carburant','') is null
 or coalesce(p_payload->>'etat_general','') not in ('mauvais','acceptable','bon','excellent') then return jsonb_build_object('ok',false,'code','DONNEES_INVALIDES'); end if;
 v_km:=(p_payload->>'km')::integer;
 if p_phase in ('arrivee','restitution_arrivee') and exists(select 1 from public.etats_des_lieux e where e.mission_id=m.id and e.phase=case p_phase when 'arrivee' then 'depart' else 'restitution_depart' end and e.km>v_km) then
 return jsonb_build_object('ok',false,'code','KILOMETRAGE_INCOHERENT'); end if;
 prefixe:=m.id::text||'/'||p_phase||'/'||p_submission_id::text||'/';
 if jsonb_typeof(p_payload->'photos') is distinct from 'object' then return jsonb_build_object('ok',false,'code','PHOTOS_MANQUANTES'); end if;
 -- La pièce privée n'est jamais placée dans le JSON ordinaire de photos, ni exposée par les rapports client.
 cg_requise := private.hc_edl_cg_active(m.id);
 obs_finales := left(p_payload->>'observations',10000);
 IF cg_requise THEN
   cg_nature:=p_payload->>'carte_grise_type';
   IF coalesce(cg_nature,'') NOT IN ('original','copie') THEN
     RETURN jsonb_build_object('ok',false,'code','CARTE_GRISE_TYPE_MANQUANT');
   END IF;
   IF nullif(p_payload->>'carte_grise_url','') IS NULL THEN
     RETURN jsonb_build_object('ok',false,'code','CARTE_GRISE_MANQUANTE');
   END IF;
   IF NOT starts_with(p_payload->>'carte_grise_url','edl-carte-grise-v60/'||prefixe) THEN
     RETURN jsonb_build_object('ok',false,'code','CARTE_GRISE_NON_ENREGISTREE');
   END IF;
   cg_chemin:=substring(p_payload->>'carte_grise_url' from length('edl-carte-grise-v60/')+1);
   IF NOT private.hc_edl_cg_depose(cg_chemin) THEN RETURN jsonb_build_object('ok',false,'code','CARTE_GRISE_NON_ENREGISTREE'); END IF;
   obs_finales:=left('Carte grise présentée : '||CASE cg_nature WHEN 'original' THEN 'Original' ELSE 'Copie' END||' · photo conservée en accès privé HelixCar'||E'\n\n'||coalesce(obs_finales,''),10000);
 END IF;
 
 if m.reference like 'TEST-M-EDL-IPHONE-%-V3%' and m.devis_source_id is null and m.client_id is null
    and (p_payload->>'edl_schema'='demi-profils-v1' or m.reference like 'TEST-M-EDL-IPHONE-%-V3-V5%')
    and (p_payload->'photos' ? 'gauche' or p_payload->'photos' ? 'droit') then
   return jsonb_build_object('ok',false,'code','PHOTOS_FORMAT_INVALIDE');
 end if;
 foreach slot in array (case when m.reference like 'TEST-M-EDL-IPHONE-%-V3%' and m.devis_source_id is null and m.client_id is null
    and (p_payload->>'edl_schema'='demi-profils-v1' or m.reference like 'TEST-M-EDL-IPHONE-%-V3-V5%')
 then array['vin','avant','arriere','gauche_av','gauche_ar','droit_av','droit_ar','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre']
 else array['vin','avant','arriere','gauche','droit','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre'] end) loop
 
   if nullif(p_payload->'photos'->>slot,'') is null then return jsonb_build_object('ok',false,'code','PHOTOS_MANQUANTES','slot',slot); end if;
 end loop;
 for fichier in select value from jsonb_each_text(p_payload->'photos') union all select p_payload->>'signature_url' loop
   if fichier is null or left(fichier,length('edl-test/'||prefixe))<>'edl-test/'||prefixe
      or not exists(select 1 from storage.objects where bucket_id='edl-test' and name=substring(fichier from 10)) then
     return jsonb_build_object('ok',false,'code','FICHIER_NON_ENREGISTRE');
   end if;
 end loop;
 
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
 
 strict_edl:=m.reference like 'TEST-M-EDL-IPHONE-%-V3%' and m.devis_source_id is null and m.client_id is null
   and (coalesce(p_payload->>'edl_detail_version','')='1' or m.reference like 'TEST-M-EDL-IPHONE-%-V3-V10%');
 if strict_edl then
   d:=p_payload->'constat_detail';
   if coalesce(p_payload->>'edl_detail_version','')<>'1' or jsonb_typeof(d) is distinct from 'object' or octet_length(d::text)>65536 then return jsonb_build_object('ok',false,'code','DETAIL_EDL_MANQUANT'); end if;
   if coalesce(p_payload->>'edl_schema','')<>'demi-profils-v1' or p_payload->'photos' ? 'gauche' or p_payload->'photos' ? 'droit' then return jsonb_build_object('ok',false,'code','PHOTOS_FORMAT_INVALIDE');end if;
   if p_payload->>'carburant' not in ('Essence','Diesel','Hybride','Hybride rechargeable','Électrique','GPL','Autre') then return jsonb_build_object('ok',false,'code','DONNEES_INVALIDES'); end if;
   if p_payload->>'carburant' IN ('Électrique','Hybride rechargeable') then
     if coalesce(d->>'charge_batterie','') !~ '^(0|[1-9][0-9]?|100)$' then return jsonb_build_object('ok',false,'code','ENERGIE_INVALIDE'); end if;
   elsif d->>'charge_batterie' is not null then return jsonb_build_object('ok',false,'code','ENERGIE_INVALIDE'); end if;
   if p_payload->>'carburant' <> 'Électrique' then
     if coalesce(d->>'niveau_carburant','') not in ('Vide / réserve','1/4','1/2','3/4','Plein') then return jsonb_build_object('ok',false,'code','ENERGIE_INVALIDE'); end if;
   elsif d->>'niveau_carburant' is not null then return jsonb_build_object('ok',false,'code','ENERGIE_INVALIDE'); end if;
   if jsonb_typeof(d->'equipements') is distinct from 'object' or coalesce(d->>'nombre_cles','') is distinct from p_payload->>'nombre_cles' then return jsonb_build_object('ok',false,'code','INVENTAIRE_INVALIDE'); end if;
   foreach k in array array['documents','gilet','roue','cric','tapis','cable','adaptateur','autres'] loop
     if coalesce(d->'equipements'->>k,'') not in ('Présent','Absent','Non concerné') then return jsonb_build_object('ok',false,'code','INVENTAIRE_INVALIDE','element',k); end if;
   end loop;
   if d->'equipements'->>'autres'='Présent' and nullif(btrim(coalesce(d->>'precisions','')),'') is null then return jsonb_build_object('ok',false,'code','INVENTAIRE_INVALIDE'); end if;
   if (select count(*)<>count(distinct value) from (select value from jsonb_each_text(p_payload->'photos') union all select p_payload->>'signature_url') f) then return jsonb_build_object('ok',false,'code','PHOTOS_DUPLIQUEES'); end if;
   if jsonb_typeof(d->'constats') is distinct from 'array' then return jsonb_build_object('ok',false,'code','CONSTATS_INVALIDES'); end if;
   if jsonb_array_length(d->'constats')>100 then return jsonb_build_object('ok',false,'code','CONSTATS_INVALIDES'); end if;
   for c in select value from jsonb_array_elements(d->'constats') loop
     if jsonb_typeof(c) is distinct from 'object' or coalesce(c->>'slot','') not in ('avant','arriere','gauche_av','gauche_ar','droit_av','droit_ar','avg','avd','arg','ard','pag','pad','prg','prd','parebrise','hab-av','hab-ar','coffre')
       or nullif(btrim(coalesce(c->>'type','')),'') is null or length(c->>'type')>200
       or coalesce(c->>'photo_key','') !~ ('^'||(c->>'slot')||'_degat_[1-9][0-9]*$')
       or not (p_payload->'photos' ? (c->>'photo_key'))
       or coalesce(c->>'x','') !~ '^[0-9]{1,3}(\.[0-9]{1,3})?$' or coalesce(c->>'y','') !~ '^[0-9]{1,3}(\.[0-9]{1,3})?$' then return jsonb_build_object('ok',false,'code','CONSTATS_INVALIDES'); end if;
     if (c->>'x')::numeric>100 or (c->>'y')::numeric>100 then return jsonb_build_object('ok',false,'code','CONSTATS_INVALIDES'); end if;
   end loop;
   if (select count(*)<>count(distinct value->>'photo_key') from jsonb_array_elements(d->'constats')) or
      (select count(*) from jsonb_each_text(p_payload->'photos') where key ~ '_degat_[1-9][0-9]*$')<>jsonb_array_length(d->'constats') then return jsonb_build_object('ok',false,'code','CONSTATS_INVALIDES'); end if;
   if (p_payload->>'latitude' is null)<>(p_payload->>'longitude' is null) then return jsonb_build_object('ok',false,'code','DONNEES_INVALIDES'); end if;
   if p_payload->>'latitude' is not null then
     if jsonb_typeof(p_payload->'latitude') is distinct from 'number' or jsonb_typeof(p_payload->'longitude') is distinct from 'number' then return jsonb_build_object('ok',false,'code','DONNEES_INVALIDES'); end if;
     if abs((p_payload->>'latitude')::numeric)>90 or abs((p_payload->>'longitude')::numeric)>180 then return jsonb_build_object('ok',false,'code','DONNEES_INVALIDES'); end if;
   end if;
 end if;
 ancien:=current_setting('hc.validation_edl_test',true);
 perform set_config('hc.validation_edl_test','1',true);
 insert into public.etats_des_lieux(mission_id,phase,submission_id,vehicule_source_id,km,carburant,couleur,etat_general,observations,dommages,signature_url,photos,constat_detail,latitude,longitude)
 values(m.id,p_phase,p_submission_id,m.vehicule_source_id,v_km,p_payload->>'carburant',case when strict_edl then nullif(left(btrim(p_payload->>'couleur'),120),'') else null end,p_payload->>'etat_general',obs_finales,left(p_payload->>'dommages',10000),p_payload->>'signature_url',p_payload->'photos',case when strict_edl then d else null end,case when strict_edl then (p_payload->>'latitude')::numeric else null end,case when strict_edl then (p_payload->>'longitude')::numeric else null end) returning id into eid;
 if m.reference like 'TEST-M-EDL-IPHONE-%-V3%' and m.devis_source_id is null and m.client_id is null then
 insert into public.edl_identite(edl_id,chemin)
 values(eid,substring(p_payload->>'selfie_url' from length('edl-identite/')+1));
 end if;
 IF cg_requise THEN
  INSERT INTO private.hc_edl_carte_grise(edl_id,nature,chemin) VALUES(eid,cg_nature,cg_chemin);
 END IF;
update public.missions set statut=cible where id=m.id;
 perform set_config('hc.validation_edl_test',coalesce(ancien,''),true);
 return jsonb_build_object('ok',true,'code','ENREGISTRE','id',eid,'statut',cible);
end $function$;
COMMIT;
