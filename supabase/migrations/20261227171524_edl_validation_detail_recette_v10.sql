-- Recette V10 uniquement : aucun rapport historique réécrit, règles non-QA inchangées.
-- La couleur est stockée seulement pour la recette si la migration historique n’est pas appliquée.
alter table public.etats_des_lieux add column if not exists couleur text;
alter table public.etats_des_lieux add column if not exists constat_detail jsonb;
-- latitude/longitude existent déjà en base réelle ; idempotent sur la fixture isolée.
alter table public.etats_des_lieux add column if not exists latitude numeric;
alter table public.etats_des_lieux add column if not exists longitude numeric;
do $migration$
declare
 def text;
 decl_old constant text:='prefixe text; ancien text;';
 decl_new constant text:='prefixe text; ancien text; strict_edl boolean := false; d jsonb; k text; c jsonb;';
 marker constant text:=$a$ancien:=current_setting('hc.validation_edl_test',true);$a$;
 checks constant text:=$b$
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
 ancien:=current_setting('hc.validation_edl_test',true);$b$;
 cols_old constant text:='signature_url,photos)';
 cols_new constant text:='signature_url,photos,constat_detail,latitude,longitude)';
 vals_old constant text:=$c$p_payload->>'signature_url',p_payload->'photos') returning id into eid;$c$;
 vals_new constant text:=$d$p_payload->>'signature_url',p_payload->'photos',case when strict_edl then d else null end,case when strict_edl then (p_payload->>'latitude')::numeric else null end,case when strict_edl then (p_payload->>'longitude')::numeric else null end) returning id into eid;$d$;
begin
 select pg_get_functiondef('private.enregistrer_edl_mission(uuid,text,uuid,jsonb)'::regprocedure) into strict def;
 if position('DETAIL_EDL_MANQUANT' in def)>0 then
   if position(cols_new in def)>0 and position(vals_new in def)>0 then return;end if;
   raise exception 'Version EDL inattendue';
 end if;
 if position('vehicule_source_id,km,carburant,couleur,etat_general,observations' in def)=0 then
    -- Installation où l'ancienne migration couleur n'est pas encore appliquée :
    -- n'enregistrer cette nouvelle donnée que pour le périmètre strict de recette.
    if (length(def)-length(replace(def,'vehicule_source_id,km,carburant,etat_general,observations','')))/length('vehicule_source_id,km,carburant,etat_general,observations')<>1
       or (length(def)-length(replace(def,$v$v_km,p_payload->>'carburant',p_payload->>'etat_general'$v$, '')))/length($v$v_km,p_payload->>'carburant',p_payload->>'etat_general'$v$)<>1 then raise exception 'Insertion couleur inattendue';end if;
    def:=replace(replace(def,'vehicule_source_id,km,carburant,etat_general,observations','vehicule_source_id,km,carburant,couleur,etat_general,observations'),$v$v_km,p_payload->>'carburant',p_payload->>'etat_general'$v$,$v$v_km,p_payload->>'carburant',case when strict_edl then nullif(left(btrim(p_payload->>'couleur'),120),'') else null end,p_payload->>'etat_general'$v$);
 end if;
 if (length(def)-length(replace(def,decl_old,'')))/length(decl_old)<>1 or
    (length(def)-length(replace(def,marker,'')))/length(marker)<>1 or
    (length(def)-length(replace(def,cols_old,'')))/length(cols_old)<>1 or
    (length(def)-length(replace(def,vals_old,'')))/length(vals_old)<>1 then raise exception 'Insertion EDL inattendue';end if;
 execute replace(replace(replace(replace(def,decl_old,decl_new),marker,checks),cols_old,cols_new),vals_old,vals_new);
end $migration$;
