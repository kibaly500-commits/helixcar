-- Projet de migration testé isolément. Déploiement partagé uniquement après validation explicite.
CREATE OR REPLACE FUNCTION private.hc_edl_cg_active(mid uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM public.missions m WHERE m.id=mid AND coalesce(m.type_mission,'convoyage')='convoyage')
$function$;

CREATE OR REPLACE FUNCTION public.edl_identite_active(p_mission_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select auth.uid() is not null and public.partenaire_actif() and exists(
 select 1 from public.missions m join public.convoyeurs c on c.id=m.convoyeur_id
 where m.id=p_mission_id and c.auth_user_id=auth.uid() and coalesce(m.type_mission,'convoyage')='convoyage')
$function$;

CREATE OR REPLACE FUNCTION public.edl_identite_depot_autorise(p_path text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select auth.uid() is not null
 and p_path ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/(depart|arrivee|restitution_depart|restitution_arrivee)/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/visage-[0-9a-f]{64}[.](jpg|png|webp)$'
 and public.partenaire_actif()
 and exists(select 1 from public.missions m join public.convoyeurs c on c.id=m.convoyeur_id
 where m.id::text=split_part(p_path,'/',1) and c.auth_user_id=auth.uid()

 and coalesce(m.type_mission,'convoyage')='convoyage'
 and (case split_part(p_path,'/',2) when 'depart' then m.statut='acceptee' and m.date_prise_en_charge is not null and m.date_prise_en_charge<=(now() at time zone 'Europe/Paris')
 when 'arrivee' then m.statut='en_cours'
 when 'restitution_depart' then m.restitution and m.statut='restitution_requise'
 when 'restitution_arrivee' then m.restitution and m.statut='restitution_en_cours' else false end
 or exists(select 1 from public.etats_des_lieux e join public.edl_identite i on i.edl_id=e.id where e.mission_id=m.id
 and e.phase=split_part(p_path,'/',2) and e.submission_id::text=split_part(p_path,'/',3) and i.chemin=p_path)));
$function$;

CREATE OR REPLACE FUNCTION public.edl_identite_depose(p_path text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select public.edl_identite_depot_autorise(p_path)
 and exists(select 1 from storage.objects o join storage.buckets b on b.id=o.bucket_id and not b.public
 where o.bucket_id='edl-identite' and o.name=p_path and o.owner_id=auth.uid()::text
 and o.metadata->>'mimetype' in ('image/jpeg','image/png','image/webp')
 and case when o.metadata->>'size' ~ '^[0-9]+$' then (o.metadata->>'size')::numeric between 1 and 5242880 else false end);
$function$;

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
 cg_requise := true; -- toutes les nouvelles saisies de convoyage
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
 
 if p_payload->'photos' ? 'gauche' or p_payload->'photos' ? 'droit' then
   return jsonb_build_object('ok',false,'code','PHOTOS_FORMAT_INVALIDE');
 end if;
 foreach slot in array array['vin','avant','arriere','gauche_av','gauche_ar','droit_av','droit_ar','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre','cles'] loop
 
   if nullif(p_payload->'photos'->>slot,'') is null then return jsonb_build_object('ok',false,'code','PHOTOS_MANQUANTES','slot',slot); end if;
 end loop;
 for fichier in select value from jsonb_each_text(p_payload->'photos') union all select p_payload->>'signature_url' loop
   if fichier is null or left(fichier,length('edl-test/'||prefixe))<>'edl-test/'||prefixe
      or not exists(select 1 from storage.objects where bucket_id='edl-test' and name=substring(fichier from 10)) then
     return jsonb_build_object('ok',false,'code','FICHIER_NON_ENREGISTRE');
   end if;
 end loop;
 
 if nullif(p_payload->'photos'->>'cles','') is null or coalesce(p_payload->>'nombre_cles','') not in ('1','2','3','4') then
   return jsonb_build_object('ok',false,'code','CLES_MANQUANTES');
 end if;
 if nullif(p_payload->>'selfie_url','') is null then
   return jsonb_build_object('ok',false,'code','SELFIE_MANQUANT');
 end if;
 if not starts_with(p_payload->>'selfie_url','edl-identite/'||prefixe)
 or not public.edl_identite_depose(substring(p_payload->>'selfie_url' from length('edl-identite/')+1))
 then return jsonb_build_object('ok',false,'code','SELFIE_NON_ENREGISTRE');end if;
 
 strict_edl:=true;
 if strict_edl then
   d:=p_payload->'constat_detail';
   if coalesce(p_payload->>'edl_detail_version','')<>'1' or jsonb_typeof(d) is distinct from 'object' or octet_length(d::text)>65536 then return jsonb_build_object('ok',false,'code','DETAIL_EDL_MANQUANT'); end if;
   if coalesce(p_payload->>'edl_schema','')<>'demi-profils-v1' or p_payload->'photos' ? 'gauche' or p_payload->'photos' ? 'droit' then return jsonb_build_object('ok',false,'code','PHOTOS_FORMAT_INVALIDE');end if;
   if cg_requise then
     if jsonb_typeof(d->'vehicule') is distinct from 'object' or nullif(btrim(coalesce(p_payload->>'couleur','')),'') is null or nullif(btrim(coalesce(d->>'observations','')),'') is null then return jsonb_build_object('ok',false,'code','DONNEES_VEHICULE_INCOMPLETES'); end if;
     foreach k in array array['marque','modele','immatriculation','conducteur','lieu'] loop
       if jsonb_typeof(d->'vehicule'->k) is distinct from 'string' or nullif(btrim(d->'vehicule'->>k),'') is null then return jsonb_build_object('ok',false,'code','DONNEES_VEHICULE_INCOMPLETES','element',k); end if;
     end loop;
   end if;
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
 insert into public.edl_identite(edl_id,chemin)
 values(eid,substring(p_payload->>'selfie_url' from length('edl-identite/')+1));
 IF cg_requise THEN
  INSERT INTO private.hc_edl_carte_grise(edl_id,nature,chemin) VALUES(eid,cg_nature,cg_chemin);
 END IF;
update public.missions set statut=cible where id=m.id;
 perform set_config('hc.validation_edl_test',coalesce(ancien,''),true);
 return jsonb_build_object('ok',true,'code','ENREGISTRE','id',eid,'statut',cible);
end $function$;

-- Stockage privé : les clients ne consultent pas les états des lieux internes ; les rapports déjà enregistrés restent lisibles par leur convoyeur et l'administration.
CREATE OR REPLACE FUNCTION public.acces_fichier_edl_test(p_path text, p_ecriture boolean DEFAULT false)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE mid uuid; ph text;
BEGIN
 if auth.uid() is null or p_path is null then return false; end if;
 begin mid:=split_part(p_path,'/',1)::uuid; exception when invalid_text_representation then return false; end;
 if mid is null then return false; end if;
 if not p_ecriture then
  return exists(select 1 from public.missions m left join public.convoyeurs c on c.id=m.convoyeur_id
   where m.id=mid and coalesce(m.type_mission,'convoyage')='convoyage' and
   (public.est_admin() or (c.auth_user_id=auth.uid() and private.hc_portrait_valide(c.id))));
 end if;
 if p_path !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/(depart|arrivee|restitution_depart|restitution_arrivee)/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[a-z0-9_-]+-[0-9a-f]{64}[.](jpg|png)$' then return false; end if;
 ph:=split_part(p_path,'/',2);
 return public.partenaire_actif() and exists(select 1 from public.missions m join public.convoyeurs c on c.id=m.convoyeur_id
 where m.id=mid and coalesce(m.type_mission,'convoyage')='convoyage' and c.auth_user_id=auth.uid()
 and (ph not in ('restitution_depart','restitution_arrivee') or coalesce(m.restitution,false))
 and (ph<>'depart' or (m.date_prise_en_charge is not null and m.date_prise_en_charge<=(statement_timestamp() at time zone 'Europe/Paris')))
 and m.statut=case ph when 'depart' then 'acceptee' when 'arrivee' then 'en_cours' when 'restitution_depart' then 'restitution_requise' else 'restitution_en_cours' end
 and not exists(select 1 from public.etats_des_lieux e where e.mission_id=m.id and e.phase=ph));
END $function$;

-- Interdire les nouvelles écritures dans l'ancien bucket public, sans supprimer ni modifier les preuves historiques.
CREATE POLICY hc_edl_legacy_public_no_new_upload_v67 ON storage.objects AS RESTRICTIVE FOR INSERT TO anon,authenticated WITH CHECK (bucket_id <> 'edl');
