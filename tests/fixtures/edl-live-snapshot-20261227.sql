CREATE OR REPLACE FUNCTION private.enregistrer_edl_mission(p_mission_id uuid, p_phase text, p_submission_id uuid, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.missions%rowtype; precedent public.etats_des_lieux%rowtype; attendu text; cible text; fichier text; slot text; v_km integer; eid uuid; prefixe text; ancien text;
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
 ancien:=current_setting('hc.validation_edl_test',true);
 perform set_config('hc.validation_edl_test','1',true);
 insert into public.etats_des_lieux(mission_id,phase,submission_id,vehicule_source_id,km,carburant,etat_general,observations,dommages,signature_url,photos)
 values(m.id,p_phase,p_submission_id,m.vehicule_source_id,v_km,p_payload->>'carburant',p_payload->>'etat_general',left(p_payload->>'observations',10000),left(p_payload->>'dommages',10000),p_payload->>'signature_url',p_payload->'photos') returning id into eid;
 if m.reference like 'TEST-M-EDL-IPHONE-%-V3%' and m.devis_source_id is null and m.client_id is null then
 insert into public.edl_identite(edl_id,chemin)
 values(eid,substring(p_payload->>'selfie_url' from length('edl-identite/')+1));
 end if;
update public.missions set statut=cible where id=m.id;
 perform set_config('hc.validation_edl_test',coalesce(ancien,''),true);
 return jsonb_build_object('ok',true,'code','ENREGISTRE','id',eid,'statut',cible);
end $function$
