create function private.hc_stockage_retour_interval_v162(p_plans jsonb,p_vehicle jsonb,p_point text) returns jsonb
language plpgsql immutable set search_path='' as $$
declare vid text:=p_vehicle->>'id'; parent jsonb; next_leg jsonb; n_parent int; n_next int; debut timestamp; fin timestamp; livraison timestamp; date_client date; transfer boolean;
begin
 if vid is null or nullif(btrim(p_point),'') is null or jsonb_typeof(p_plans)<>'array' then return jsonb_build_object('code','PLAN_A_VERIFIER');end if;
 select count(*),coalesce(jsonb_agg(p)->0,'{}'::jsonb) into n_parent,parent from jsonb_array_elements(p_plans) p
 where p->>'vehicule_id'=vid and p->'mission'->>'restitution'='true' and (p->'retour_helixcar' is not null or p->'mission'->>'adresse_restitution'=p_point);
 select count(*),coalesce(jsonb_agg(p)->0,'{}'::jsonb) into n_next,next_leg from jsonb_array_elements(p_plans) p
 where p->>'vehicule_id'=vid and p->>'restitution_secondaire'='true';
 if n_parent=0 and n_next=0 then
  if p_vehicle->>'restitution_concernee'='true' and p_vehicle->>'restit_destination'='stockage' then return jsonb_build_object('code','RESTITUTION_A_PRECISER');end if;
  return jsonb_build_object('code','SANS_STOCKAGE_RETOUR');
 end if;
 if n_parent<>1 or p_vehicle->>'restitution_concernee' is distinct from 'true' or jsonb_typeof(parent->'retour_helixcar') is distinct from 'object' or parent->'mission'->>'adresse_restitution' is distinct from p_point
 then return jsonb_build_object('code','PLAN_RETOUR_A_VERIFIER');end if;
 transfer:=coalesce(parent->'retour_helixcar'->>'transfert','false')='true';
 if nullif(btrim(coalesce(p_vehicle->>'restit_vin','')),'') is null and nullif(btrim(coalesce(p_vehicle->>'restit_immatriculation','')),'') is null then return jsonb_build_object('code','IDENTITE_RETOUR_A_PRECISER');end if;
 if nullif(parent->'mission'->>'restit_vin','') is distinct from nullif(p_vehicle->>'restit_vin','') or nullif(parent->'mission'->>'restit_immatriculation','') is distinct from nullif(p_vehicle->>'restit_immatriculation','') then return jsonb_build_object('code','IDENTITE_RETOUR_A_PRECISER');end if;
 if transfer then
 if n_next<>1 or next_leg->>'kind' is distinct from 'apres_stockage' or next_leg->>'key' is distinct from vid||':restitution_apres_stockage' or next_leg->>'parent_retour_key' is distinct from parent->>'key'
  or next_leg->'mission'->>'adresse_depart' is distinct from p_point or p_vehicle->>'restit_recuperation_client'='true' then return jsonb_build_object('code','PLAN_RETOUR_A_VERIFIER');end if;
 if nullif(next_leg->'mission'->>'vin','') is distinct from nullif(p_vehicle->>'restit_vin','') or nullif(next_leg->'mission'->>'immatriculation','') is distinct from nullif(p_vehicle->>'restit_immatriculation','') then return jsonb_build_object('code','IDENTITE_RETOUR_A_PRECISER');end if;
 else
 if n_next<>0 or p_vehicle->>'restit_recuperation_client' is distinct from 'true' or p_vehicle->>'restit_destination' is distinct from 'stockage' then return jsonb_build_object('code','PLAN_RETOUR_A_VERIFIER');end if;
 end if;
 begin
  debut:=nullif(parent->>'retour_reception','')::timestamp; fin:=nullif(parent->>'retour_remise','')::timestamp;
  livraison:=nullif(parent->'mission'->>'date_livraison','')::timestamp; date_client:=nullif(p_vehicle->>'restit_date','')::date;
  if debut is null or fin is null or livraison is null or date_client is null or debut<=livraison or fin<=debut or (nullif(p_vehicle->>'date_livraison','') is not null and livraison::date is distinct from (p_vehicle->>'date_livraison')::date) then return jsonb_build_object('code','HORAIRES_RETOUR_A_PRECISER');end if;
  if transfer and (nullif(next_leg->'mission'->>'date_prise_en_charge','')::timestamp is distinct from fin or fin::date is distinct from date_client-1) then return jsonb_build_object('code','HORAIRES_RETOUR_A_PRECISER');end if;
  if not transfer and fin::date is distinct from date_client then return jsonb_build_object('code','HORAIRES_RETOUR_A_PRECISER');end if;
 exception when invalid_datetime_format or datetime_field_overflow then return jsonb_build_object('code','HORAIRES_RETOUR_A_PRECISER');end;
 return jsonb_build_object('code','OK','vehicule',vid||':retour','lot','retour','debut',debut::date,'fin',fin::date,
 'reception',debut,'remise',fin,'transfert',transfer,'modele',p_vehicle->>'restit_marque_modele','immatriculation',p_vehicle->>'restit_immatriculation','vin',p_vehicle->>'restit_vin');
end $$;
revoke all on function private.hc_stockage_retour_interval_v162(jsonb,jsonb,text) from public,anon,authenticated;

create function private.hc_stockage_assurance_retour_lot_v162(cid uuid,did uuid,version integer,compte uuid,plans jsonb,vr jsonb,site_ref text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare x jsonb; vid text:=vr->>'id'; point_canonique constant text:='12 rue de l’Université, 93160 Noisy-le-Grand'; identity jsonb; emp text;
begin
 x:=private.hc_stockage_retour_interval_v162(plans,vr,point_canonique);
 if x->>'code'='SANS_STOCKAGE_RETOUR' then return jsonb_build_object('ready',null,'pending',null);end if;
 -- An unplanned return is distinct from an already scheduled inbound primary car.
 if x->>'code' is distinct from 'OK' or site_ref is distinct from point_canonique then
  return jsonb_build_object('ready',null,'pending',jsonb_build_object('vehicule',vid||':retour','lot','retour','modele',vr->>'restit_marque_modele','immatriculation',vr->>'restit_immatriculation','code',case when x->>'code'='OK' then 'LIEU_RETOUR_A_VERIFIER' else x->>'code' end));
 end if;
 identity:=jsonb_build_object('id',vid||':retour','lot','retour','vin',x->>'vin','plaque',x->>'immatriculation','modele',x->>'modele');
 emp:=md5(jsonb_build_object('client',cid,'compte',compte,'devis',did,'version',version,'service','stockage_retour_v162','debut',x->>'debut','fin',x->>'fin',
 'vehicule',identity,'lieu',point_canonique,'texte',private.hc_stockage_assurance_texte_v1())::text);
 return jsonb_build_object('ready',jsonb_build_object('vehicule',vid||':retour','lot','retour','modele',x->>'modele','immatriculation',x->>'immatriculation','debut',x->>'debut','fin',x->>'fin','empreinte',emp,'horaires_precises',true),'pending',null);
end $$;
revoke all on function private.hc_stockage_assurance_retour_lot_v162(uuid,uuid,integer,uuid,jsonb,jsonb,text) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION private.hc_stockage_auto_interval_v161(p_plans jsonb, p_vehicle jsonb, p_point text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare vid text:=p_vehicle->>'id'; inbound jsonb; outbound jsonb; n_in int; n_out int; debut date; fin date; d_actual timestamp; f_actual timestamp;
begin
 if vid is null or nullif(btrim(p_point),'') is null or jsonb_typeof(p_plans)<>'array' then return jsonb_build_object('code','PLAN_A_VERIFIER');end if;
 -- Le véhicule de restitution est évalué séparément, sans emprunter ce lot.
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
end $function$
;

CREATE OR REPLACE FUNCTION private.hc_stockage_assurance_auto_contexte_v161(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients%rowtype; d public.devis%rowtype; sc private.hc_stockage_assurance_scope_v1%rowtype; plans jsonb;
 rows jsonb:='[]'; pending jsonb:='[]'; lot_retour jsonb; v public.vehicules%rowtype; vr jsonb; intervalle jsonb; identity jsonb; debut date; fin date; pc date; livraison date; emp text; 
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
  lot_retour:=private.hc_stockage_assurance_retour_lot_v162(cid,d.id,d.version,c.auth_user_id,plans,vr,sc.site_reference);
  if lot_retour->'ready' is not null and lot_retour->'ready'<>'null'::jsonb then rows:=rows||jsonb_build_array(lot_retour->'ready');end if;
  if lot_retour->'pending' is not null and lot_retour->'pending'<>'null'::jsonb then pending:=pending||jsonb_build_array(lot_retour->'pending');end if;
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
 if jsonb_array_length(rows)=0 and jsonb_array_length(pending)=0 then return jsonb_build_object('active',true,'code','PLAN_A_VERIFIER');end if;
 return jsonb_build_object('active',true,'scope_ouverte',sc.expire_at>clock_timestamp(),'code','OK','devis_id',d.id,'version',d.version,'vehicules',rows,'lots_a_preciser',pending,'origine','convoyage_stockage_auto_v161');
end $function$
;

CREATE OR REPLACE FUNCTION private.hc_stockage_assurance_contexte_v1(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients%rowtype; d public.devis%rowtype; v record; rows jsonb:='[]'; pending jsonb:='[]'; plans jsonb; lot_retour jsonb; nb integer; debut date; fin date; key text; identity jsonb; emp text; site_ref text; scope_devis uuid; scope_ouverte boolean;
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
 select coalesce(jsonb_agg(p.plan order by p.cle),'[]'::jsonb) into plans from public.preparations_missions p where p.client_id=cid and p.devis_id=d.id;
 for v in select * from public.vehicules where dossier_id=cid order by position,id loop
  if nullif(btrim(coalesce(v.vin,'')),'') is null and nullif(btrim(coalesce(v.immatriculation,'')),'') is null then return jsonb_build_object('active',true,'code','IDENTITE_VEHICULE_A_PRECISER');end if;
  -- La couverture du retour ne réutilise jamais l'identité du véhicule principal.
  lot_retour:=private.hc_stockage_assurance_retour_lot_v162(cid,d.id,d.version,c.auth_user_id,plans,to_jsonb(v),site_ref);
  if lot_retour->'ready' is not null and lot_retour->'ready'<>'null'::jsonb then rows:=rows||jsonb_build_array(lot_retour->'ready');end if;
  if lot_retour->'pending' is not null and lot_retour->'pending'<>'null'::jsonb then pending:=pending||jsonb_build_array(lot_retour->'pending');end if;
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
 return jsonb_build_object('active',true,'scope_ouverte',scope_ouverte,'code','OK','devis_id',d.id,'version',d.version,'vehicules',rows,'lots_a_preciser',pending);
end $function$
;

create function private.hc_stockage_assurance_vehicule_ok_v162(cid uuid,ctx jsonb,v jsonb) returns boolean
language plpgsql security definer set search_path='' as $$
declare a private.hc_stockage_assurance_declarations_v1%rowtype; r private.hc_stockage_assurance_controles_v1%rowtype;
begin
 if v is null or v->>'vehicule' is null or v->>'empreinte' is null then return false;end if;
 select * into a from private.hc_stockage_assurance_declarations_v1 where client_id=cid and vehicule=v->>'vehicule' order by id desc limit 1;
 if not found or a.empreinte is distinct from v->>'empreinte' or a.devis_id::text is distinct from ctx->>'devis_id' or a.decision<>'oui'
 or a.texte is distinct from private.hc_stockage_assurance_texte_v1() or a.piece_empreinte is distinct from private.hc_stockage_assurance_piece_empreinte_v1(cid,a.piece_id) or a.piece_empreinte is null then return false;end if;
 select * into r from private.hc_stockage_assurance_controles_v1 where declaration_id=a.id;
 return coalesce(found and r.decision='valide' and r.debut<=(v->>'debut')::date and r.fin>=(v->>'fin')::date and r.fin>=(clock_timestamp() at time zone 'Europe/Paris')::date,false);
end $$;
revoke all on function private.hc_stockage_assurance_vehicule_ok_v162(uuid,jsonb,jsonb) from public,anon,authenticated;

create function private.hc_stockage_assurance_verifier_v162(cid uuid,vid text,p_principaux boolean) returns boolean
language plpgsql security definer set search_path='' as $$
declare ctx jsonb; v jsonb; pending jsonb; n int:=0;
begin
 ctx:=private.hc_stockage_assurance_contexte_v1(cid);
 if ctx->>'active'='false' then return vid is null;end if;
 if ctx->>'code' is distinct from 'OK' or ctx->>'scope_ouverte' is distinct from 'true' or jsonb_typeof(ctx->'vehicules') is distinct from 'array' then return false;end if;
 pending:=coalesce(ctx->'lots_a_preciser','[]'::jsonb);
 if jsonb_typeof(pending) is distinct from 'array' then return false;end if;
 if vid is not null then
   if exists(select 1 from jsonb_array_elements(pending) x where x->>'vehicule'=vid) then return false;end if;
   select value into v from jsonb_array_elements(ctx->'vehicules') where value->>'vehicule'=vid;
   if not found then return false;end if;
   return private.hc_stockage_assurance_vehicule_ok_v162(cid,ctx,v);
 end if;
 if exists(select 1 from jsonb_array_elements(pending) x where not p_principaux or coalesce(x->>'lot','principal')<>'retour') then return false;end if;
 for v in select value from jsonb_array_elements(ctx->'vehicules') loop
  if p_principaux and coalesce(v->>'lot','principal')='retour' then continue;end if;
  n:=n+1;
  if private.hc_stockage_assurance_vehicule_ok_v162(cid,ctx,v) is distinct from true then return false;end if;
 end loop;
 return n>0 or (p_principaux and (jsonb_array_length(ctx->'vehicules')>0 or jsonb_array_length(pending)>0));
end $$;
revoke all on function private.hc_stockage_assurance_verifier_v162(uuid,text,boolean) from public,anon,authenticated;

create or replace function private.hc_stockage_assurance_ok_v1(cid uuid) returns boolean
language sql security definer set search_path='' as $$ select private.hc_stockage_assurance_verifier_v162(cid,null,false) $$;

CREATE OR REPLACE FUNCTION private.hc_stockage_assurance_garde_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; vid text; doit_verifier boolean:=false;
begin
 if tg_table_name in ('validations_preparation_dossiers','planning_passages_clients','missions') then
   cid:=new.client_id;
 end if;
 if tg_table_name='validations_preparation_dossiers' then doit_verifier:=true;
 elsif tg_table_name='planning_passages_clients' then
   vid:=split_part(new.evenement,':',3);
   doit_verifier:=new.evenement like 'client:'||cid::text||':%:avant_stockage' and new.cles_effectuees_le is not null and coalesce(new.cles_reponse,true)
       and (case when tg_op='INSERT' then true else new.cles_effectuees_le is distinct from old.cles_effectuees_le or coalesce(old.cles_reponse,true) is false or new.evenement is distinct from old.evenement or new.client_id is distinct from old.client_id end);
 elsif tg_table_name='missions' then
   -- Garde seulement démarrage du trajet entrant; permettre une restitution/sortie après révocation.
   doit_verifier:=coalesce(new.type_mission,'convoyage')='convoyage' and new.statut='en_cours'
     and (case when tg_op='INSERT' then true else new.statut is distinct from old.statut end)
     and exists(select 1 from public.preparations_missions p where p.id=new.preparation_id and p.client_id=cid and p.plan->>'kind'='avant_stockage');
   if doit_verifier then select p.plan->>'vehicule_id' into vid from public.preparations_missions p where p.id=new.preparation_id and p.client_id=cid; if vid is distinct from new.vehicule_source_id::text then vid:=null;end if;end if;
 elsif tg_table_name='planning_helixcar' then
   select p.client_id,(p.plan->>'kind'='avant_stockage'),p.plan->>'vehicule_id' into cid,doit_verifier,vid from public.preparations_missions p where p.id=new.preparation_id;
   doit_verifier:=coalesce(doit_verifier,false) and new.cles_effectuees_le is not null and coalesce(new.cles_reponse,true)
       and (case when tg_op='INSERT' then true else new.cles_effectuees_le is distinct from old.cles_effectuees_le or coalesce(old.cles_reponse,true) is false or new.preparation_id is distinct from old.preparation_id end);
 elsif tg_table_name='planning_restitutions' then
   select p.client_id,(p.plan->>'vehicule_id')||':retour' into cid,vid from public.preparations_missions p where p.id=new.preparation_id;
   doit_verifier:=new.reception_effectuee_le is not null and coalesce(new.reception_reponse,true)
       and (case when tg_op='INSERT' then true else new.reception_effectuee_le is distinct from old.reception_effectuee_le or coalesce(old.reception_reponse,true) is false or new.preparation_id is distinct from old.preparation_id end);

 end if;
 if doit_verifier and exists(select 1 from private.hc_stockage_assurance_scope_v1 where client_id=cid) then
  -- Sérialise déclaration et passage pour éviter 'oui contrôlé'→'non' simultané.
  perform 1 from public.clients where id=cid for update;
  -- La révision écrite sur chaque déclaration/contrôle impose une relecture ou une erreur de sérialisation.
  perform 1 from private.hc_stockage_assurance_scope_v1 where client_id=cid for update;
  if not found then raise exception 'Périmètre de recette clôturé : stockage non confirmé.' using errcode='23514';end if;
  -- Bloquer la révocation/mutation concurrente d'une preuve au moment de ce passage.
  perform 1 from public.pieces_mission p where p.id in
    (select d.piece_id from private.hc_stockage_assurance_declarations_v1 d where d.client_id=cid and d.piece_id is not null) for share;
  perform 1 from storage.objects o where o.bucket_id='pieces-missions' and exists(
    select 1 from public.pieces_mission p join private.hc_stockage_assurance_declarations_v1 d on d.piece_id=p.id
    where d.client_id=cid and p.chemin=o.name) for share;
  if tg_table_name='validations_preparation_dossiers' then
    if private.hc_stockage_assurance_verifier_v162(cid,null,true) is distinct from true then raise exception 'Stockage non confirmé : déclaration et justificatif à contrôler pour le véhicule principal.' using errcode='23514';end if;
  elsif nullif(vid,'') is null or private.hc_stockage_assurance_verifier_v162(cid,vid,false) is distinct from true then raise exception 'Stockage non confirmé : déclaration et justificatif à contrôler pour le véhicule concerné.' using errcode='23514';end if;
 end if;
 return new;
end $function$
;