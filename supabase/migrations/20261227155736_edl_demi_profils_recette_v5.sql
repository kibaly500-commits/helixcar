-- Recette V5 : quatre demi-profils distincts. Aucune réécriture des anciens rapports.
-- Les missions non QA conservent leurs deux profils et leur validation historique.
DO $migration$
DECLARE
 def text;
 ancienne CONSTANT text := $s$foreach slot in array array['vin','avant','arriere','gauche','droit','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre'] loop$s$;
 nouvelle CONSTANT text := $s$
 if m.reference like 'TEST-M-EDL-IPHONE-%-V3%' and m.devis_source_id is null and m.client_id is null
    and (p_payload->>'edl_schema'='demi-profils-v1' or m.reference like 'TEST-M-EDL-IPHONE-%-V3-V5%')
    and (p_payload->'photos' ? 'gauche' or p_payload->'photos' ? 'droit') then
   return jsonb_build_object('ok',false,'code','PHOTOS_FORMAT_INVALIDE');
 end if;
 foreach slot in array (case when m.reference like 'TEST-M-EDL-IPHONE-%-V3%' and m.devis_source_id is null and m.client_id is null
    and (p_payload->>'edl_schema'='demi-profils-v1' or m.reference like 'TEST-M-EDL-IPHONE-%-V3-V5%')
 then array['vin','avant','arriere','gauche_av','gauche_ar','droit_av','droit_ar','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre']
 else array['vin','avant','arriere','gauche','droit','avg','avd','arg','ard','pag','pad','prg','prd','tenue','parebrise','hab-av','hab-ar','tableau','coffre'] end) loop
 $s$;
BEGIN
 SELECT pg_get_functiondef('private.enregistrer_edl_mission(uuid,text,uuid,jsonb)'::regprocedure) INTO STRICT def;
 IF position('PHOTOS_FORMAT_INVALIDE' in def)>0 THEN
   IF position('demi-profils-v1' in def)>0 AND position('gauche_av' in def)>0 THEN RETURN; END IF;
   RAISE EXCEPTION 'Validation format inattendue : opération interrompue.';
 END IF;
 IF (length(def)-length(replace(def,ancienne,'')))/length(ancienne)<>1 OR position('CLES_MANQUANTES' in def)=0 THEN
   RAISE EXCEPTION 'Validation EDL inattendue : opération interrompue.';
 END IF;
 EXECUTE replace(def,ancienne,nouvelle);
END $migration$;
