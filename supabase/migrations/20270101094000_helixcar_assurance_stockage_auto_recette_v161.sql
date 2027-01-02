create function private.hc_stockage_auto_interval_v161(p_plans jsonb,p_vehicle jsonb,p_point text) returns jsonb
language plpgsql immutable set search_path='' as $$
declare vid text:=p_vehicle->>'id'; inbound jsonb; outbound jsonb; n_in int; n_out int; debut date; fin date; d_actual timestamp; f_actual timestamp;
begin
 if vid is null or nullif(btrim(p_point),'') is null or jsonb_typeof(p_plans)<>'array' then return jsonb_build_object('code','PLAN_A_VERIFIER');end if;
 -- A separate car recovered on return must never borrow the outgoing car's coverage.
 if exists(select 1 from jsonb_array_elements(p_plans) p where p->>'vehicule_id'=vid and (p->'retour_helixcar' is not null or p->>'restitution_secondaire'='true' or (p->'mission'->>'restitution'='true' and p->'mission'->>'adresse_restitution'=p_point))) then
  return jsonb_build_object('code','RESTITUTION_A_VERIFIER');
 end if;
 select count(*),coalesce(jsonb_agg(p)->0,'{}'::jsonb) into n_in,inbound from jsonb_array_elements(p_plans) p
 where p->>'vehicule_id'=vid and p->>'kind'='avant_stockage';
 select count(*),coalesce(jsonb_agg(p)->0,'{}'::jsonb) into n_out,outbound from jsonb_array_elements(p_plans) p
 where p->>'vehicule_id'=vid and p->>'kind'='apres_stockage' and coalesce(p->>'restitution_secondaire','false')='false';
 if n_in=0 and n_out=0 then return jsonb_build_object('code','SANS_STOCKAGE_HELIXCAR');end if;
 if exists(select 1 from jsonb_array_elements(p_plans) p where p->>'vehicule_id'=vid and p->>'kind'='direct') then return jsonb_build_object('code','PLAN_A_VERIFIER');end if;
 if n_in<>1 or n_out<>1 or inbound->>'key' is distinct from vid||':avant_stockage' or outbound->>'key' is distinct from vid||':apres_stockage'
 or inbound->'organisation'->>'longBefore' is distinct from 'true' or outbound->'organisation'->>'longBefore' is distinct from 'true'
 or inbound->'organisation'->>'before' is distinct from 'false' or outbound->'organisation'->>'before' is distinct from 'false'
 or inbound->'mission'->>'adresse_arrivee' is distinct from p_point or outbound->'mission'->>'adresse_depart' is distinct from p_point
 then return jsonb_build_object('code','PLAN_A_VERIFIER');end if;
 if nullif(btrim(coalesce(p_vehicle->>'vin','')),'') is null and nullif(btrim(coalesce(p_vehicle->>'immatriculation','')),'') is null then return jsonb_build_object('code','IDENTITE_VEHICULE_A_PRECISER');end if;
 if nullif(inbound->'mission'->>'vin','') is distinct from nullif(p_vehicle->>'vin','') or nullif(outbound->'mission'->>'vin','') is distinct from nullif(p_vehicle->>'vin','')
 or nullif(inbound->'mission'->>'immatriculation','') is distinct from nullif(p_vehicle->>'immatriculation','') or nullif(outbound->'mission'->>'immatriculation','') is distinct from nullif(p_vehicle->>'immatriculation','')
 then return jsonb_build_object('code','IDENTITE_VEHICULE_A_PRECISER');end if;
 begin
  debut:=nullif(inbound->>'date_fin','')::date;fin:=nullif(outbound->>'date_debut','')::date;
  d_actual:=nullif(inbound->'mission'->>'date_livraison','')::timestamp;f_actual:=nullif(outbound->'mission'->>'date_prise_en_charge','')::timestamp;
 exception when invalid_datetime_format or datetime_field_overflow then return jsonb_build_object('code','DATES_A_PRECISER');end;
 if debut is null or fin is null or fin<debut or (d_actual is not null and d_actual::date<>debut) or (f_actual is not null and f_actual::date<>fin) or (d_actual is not null and f_actual is not null and f_actual<d_actual) then return jsonb_build_object('code','DATES_A_PRECISER');end if;
 return jsonb_build_object('code','OK','vehicule',vid,'debut',debut,'fin',fin,'horaires_precises',d_actual is not null and f_actual is not null,'modele',p_vehicle->>'marque_modele','immatriculation',p_vehicle->>'immatriculation');
end $$;
revoke all on function private.hc_stockage_auto_interval_v161(jsonb,jsonb,text) from public,anon,authenticated;
create function private.hc_stockage_assurance_auto_contexte_v161(cid uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c public.clients%rowtype; d public.devis%rowtype; sc private.hc_stockage_assurance_scope_v1%rowtype; plans jsonb;
 rows jsonb:='[]'; v public.vehicules%rowtype; vr jsonb; intervalle jsonb; identity jsonb; debut date; fin date; pc date; livraison date; emp text; 
 -- Keep identical to the canonical server source; this is the current approved handover point, not a parking recommendation.
 point_canonique constant text:='12 rue de l’Université, 93160 Noisy-le-Grand';
begin
 select * into c from public.clients where id=cid;
 if not found or c.type_service is distinct from 'convoyage' then return jsonb_build_object('active',false);end if;
 select * into sc from private.hc_stockage_assurance_scope_v1 where client_id=cid;
 if not found then return jsonb_build_object('active',false);end if;
 -- A scope alone cannot turn a direct convoyage into storage. Inspect current and scoped quote paths so a replacement quote cannot bypass a stale scope.
 select * into d from public.devis where client_id=cid order by date_generation desc nulls last,id desc limit 1;
 select coalesce(jsonb_agg(p.plan order by p.cle),'[]'::jsonb) into plans from public.preparations_missions p where p.client_id=cid and (p.devis_id=sc.devis_id or p.devis_id=d.id);
 if not exists(select 1 from jsonb_array_elements(plans) p where p->>'kind' in ('avant_stockage','apres_stockage') or
   p->'retour_helixcar' is not null or p->>'restitution_secondaire'='true' or (p->'mission'->>'restitution'='true' and p->'mission'->>'adresse_restitution'=point_canonique))
 then return jsonb_build_object('active',false);end if;
 if lower(sc.email) is distinct from lower(c.email) or sc.email !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
  or sc.site_reference is distinct from point_canonique then return jsonb_build_object('active',true,'code','SCOPE_INVALIDE');end if;
 if d.id is null or d.id is distinct from sc.devis_id or private.hc_mode_paiement_devis(d.id) is distinct from 'recette' or d.statut is distinct from 'accepte'
  or d.paiement_statut is distinct from 'paye' or d.annule_le is not null or d.expire_le is not null or d.version is null
  or d.version_acceptee is distinct from d.version or c.statut in ('annule','annulee') then return jsonb_build_object('active',true,'code','DEVIS_A_VERIFIER');end if;
 if exists(select 1 from public.preparations_missions p where p.client_id=cid and p.devis_id=d.id and (p.cle is distinct from p.plan->>'key' or (p.plan->>'kind' in ('avant_stockage','apres_stockage') and not exists(select 1 from public.vehicules x where x.dossier_id=cid and x.id::text=p.plan->>'vehicule_id'))))
 then return jsonb_build_object('active',true,'code','PLAN_A_VERIFIER');end if;
 for v in select * from public.vehicules where dossier_id=cid order by position,id loop
  vr:=to_jsonb(v);
  if c.trajet_commun is true then
   vr:=vr||jsonb_build_object('vin',coalesce(nullif(v.vin,''),c.vin),'immatriculation',coalesce(nullif(v.immatriculation,''),c.immatriculation),'marque_modele',coalesce(nullif(v.marque_modele,''),c.marque_modele));
  end if;
  if v.restitution_concernee and v.restit_destination='stockage' then return jsonb_build_object('active',true,'code','RESTITUTION_A_VERIFIER');end if;
  intervalle:=private.hc_stockage_auto_interval_v161(plans,vr,point_canonique);
  if intervalle->>'code'='SANS_STOCKAGE_HELIXCAR' then continue;end if;
  if intervalle->>'code' is distinct from 'OK' then return jsonb_build_object('active',true,'code',intervalle->>'code');end if;
  debut:=(intervalle->>'debut')::date;fin:=(intervalle->>'fin')::date;
  -- Match the saved legs to the current source dates, not a client-supplied plan alone.
  begin
   pc:=coalesce(v.date_prise_en_charge,case when c.trajet_commun is true then nullif(left(c.date_prise_en_charge,10),'')::date end);
   livraison:=coalesce(v.date_livraison,case when c.trajet_commun is true then nullif(left(c.date_livraison,10),'')::date end);
  exception when invalid_datetime_format or datetime_field_overflow then return jsonb_build_object('active',true,'code','DATES_A_PRECISER');end;
  if pc is null or livraison is null or livraison-pc<=5 or debut is distinct from pc or fin is distinct from livraison-1 then
    return jsonb_build_object('active',true,'code','DATES_A_PRECISER');end if;
  identity:=jsonb_build_object('id',v.id,'vin',vr->>'vin','plaque',vr->>'immatriculation','modele',vr->>'marque_modele');
  emp:=md5(jsonb_build_object('client',cid,'compte',c.auth_user_id,'devis',d.id,'version',d.version,'service','convoyage_stockage_auto_v161','debut',debut,'fin',fin,
    'vehicule',identity,'lieu',point_canonique,'texte',private.hc_stockage_assurance_texte_v1())::text);
  rows:=rows||jsonb_build_array(jsonb_build_object('vehicule',v.id::text,'modele',vr->>'marque_modele','immatriculation',vr->>'immatriculation',
    'debut',debut,'fin',fin,'empreinte',emp,'horaires_precises',intervalle->'horaires_precises'));
 end loop;
 if jsonb_array_length(rows)=0 then return jsonb_build_object('active',true,'code','PLAN_A_VERIFIER');end if;
 return jsonb_build_object('active',true,'scope_ouverte',sc.expire_at>clock_timestamp(),'code','OK','devis_id',d.id,'version',d.version,'vehicules',rows,'origine','convoyage_stockage_auto_v161');
end $$;
revoke all on function private.hc_stockage_assurance_auto_contexte_v161(uuid) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION private.hc_stockage_assurance_contexte_v1(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients%rowtype; d public.devis%rowtype; v record; rows jsonb:='[]'; nb integer; debut date; fin date; key text; identity jsonb; emp text; site_ref text; scope_devis uuid; scope_ouverte boolean;
begin
 select * into c from public.clients where id=cid;
 if not found then return jsonb_build_object('active',false);end if;
 if c.type_service='convoyage' then return private.hc_stockage_assurance_auto_contexte_v161(cid);end if;
 if c.type_service not in ('stockage','convoyage_stockage') or c.type_service is null then return jsonb_build_object('active',false);end if;
 if not exists(select 1 from private.hc_stockage_assurance_scope_v1 s where s.client_id=cid) then return jsonb_build_object('active',false);end if;
 select s.site_reference,s.devis_id,s.expire_at>clock_timestamp() into site_ref,scope_devis,scope_ouverte from private.hc_stockage_assurance_scope_v1 s where s.client_id=cid;
 -- Expiration interdit une nouvelle écriture mais ne relâche PAS la protection.
 if not exists(select 1 from private.hc_stockage_assurance_scope_v1 s where s.client_id=cid and lower(s.email)=lower(c.email)
 and s.email ~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$') then return jsonb_build_object('active',true,'code','SCOPE_INVALIDE');end if;
 select * into d from public.devis where client_id=cid order by date_generation desc nulls last,id desc limit 1;
 if not found or d.id is distinct from scope_devis or private.hc_mode_paiement_devis(d.id) is distinct from 'recette' or d.statut not in ('envoye','accepte') or d.annule_le is not null or d.expire_le is not null
 or d.version is null or (d.statut='accepte' and d.version_acceptee is distinct from d.version)
 or c.statut in ('annule','annulee') then return jsonb_build_object('active',true,'code','DEVIS_A_VERIFIER');end if;
 debut:=c.stockage_date_debut; fin:=c.stockage_date_fin;
 if debut is null or fin is null or fin<debut then return jsonb_build_object('active',true,'code','DATES_A_PRECISER');end if;
 select count(*) into nb from public.vehicules where dossier_id=cid;
 if nb=0 or nb<>coalesce(c.nb_vehicules,c.stockage_nb_vehicules,nb) then
  return jsonb_build_object('active',true,'code','VEHICULES_A_PRECISER');
 end if;
 for v in select * from public.vehicules where dossier_id=cid order by position,id loop
  if nullif(btrim(coalesce(v.vin,'')),'') is null and nullif(btrim(coalesce(v.immatriculation,'')),'') is null then return jsonb_build_object('active',true,'code','IDENTITE_VEHICULE_A_PRECISER');end if;
  -- Un stockage de restitution concerne éventuellement un second véhicule, non couvert par cette V1.
  if v.restitution_concernee and v.restit_destination='stockage' then return jsonb_build_object('active',true,'code','RESTITUTION_A_VERIFIER');end if;
  -- Date de remise après stockage peut prolonger la garde prévue.
  if coalesce(v.livraison_apres_stockage,c.stockage_sortie='helixcar',false) and v.date_livraison is null then
   return jsonb_build_object('active',true,'code','DATE_SORTIE_A_PRECISER');end if;
  fin:=greatest(c.stockage_date_fin,case when coalesce(v.livraison_apres_stockage,c.stockage_sortie='helixcar',false) then v.date_livraison::date end);
  identity:=jsonb_build_object('id',v.id,'vin',v.vin,'plaque',v.immatriculation,'modele',v.marque_modele);
  emp:=md5(jsonb_build_object('client',cid,'compte',c.auth_user_id,'devis',d.id,'version',d.version,'service',c.type_service,
    'debut',debut,'fin',fin,'vehicule',identity,'lieu',site_ref,'texte',private.hc_stockage_assurance_texte_v1())::text);
  rows:=rows||jsonb_build_array(jsonb_build_object('vehicule',v.id::text,'modele',v.marque_modele,'immatriculation',v.immatriculation,
    'debut',debut,'fin',fin,'empreinte',emp));
 end loop;
 return jsonb_build_object('active',true,'scope_ouverte',scope_ouverte,'code','OK','devis_id',d.id,'version',d.version,'vehicules',rows);
end $function$
;