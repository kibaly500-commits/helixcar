-- V70 : classification serveur, protections de paiement et de recette conservées ; migration autorisée.
BEGIN;
-- CANDIDAT DE MIGRATION, RECETTE ISOLEE UNIQUEMENT. Aucun paiement, ni ajout
-- de mission, ni reprise historique à l'installation. Le mode réel exige
-- une preuve de paiement enregistrée côté serveur (pas seulement un statut).

create function private.hc_mode_paiement_devis(p_devis uuid) returns text
language sql stable security definer set search_path='' as $$
 select case
  when p_devis is null then 'indetermine'
  when private.devis_est_recette(p_devis) then 'recette'
  when exists(select 1 from public.devis d join public.paiement_evenements e on e.devis_id=d.id
    where d.id=p_devis and d.paiement_confirme_le is not null
      and e.fournisseur='stripe' and e.type='paiement_confirme' and e.resultat in ('PAYE','DEJA_PAYE')
      and e.detail->>'livemode'='true' and e.detail->>'simulation' is distinct from 'true'
      and e.detail->>'version'=d.version::text and e.montant=d.prix and upper(e.devise)='EUR')
    then 'reel'
  else 'indetermine' end
$$;
revoke all on function private.hc_mode_paiement_devis(uuid) from public,anon,authenticated;

-- Provenance indépendante de l'état courant (les documents historiques
-- d'une vraie mission remboursée restent lisibles). Vérifier que les
-- sources éventuelles appartiennent à ce dossier et ne se contredisent pas.
create function private.hc_mode_mission(p_mission uuid) returns text
language sql stable security definer set search_path='' as $$
 select coalesce((select case
   when m.preparation_id is not null and (p.id is null or p.client_id is distinct from m.client_id) then 'indetermine'
   when m.devis_source_id is not null and p.id is not null and m.devis_source_id is distinct from p.devis_id then 'indetermine'
   when coalesce(m.devis_source_id,p.devis_id) is not null and not exists(
      select 1 from public.devis d where d.id=coalesce(m.devis_source_id,p.devis_id) and d.client_id=m.client_id) then 'indetermine'
   when upper(coalesce(m.reference,'')) like 'TEST-%'
      or private.devis_est_recette(m.devis_source_id) or private.devis_est_recette(p.devis_id) then 'recette'
   when coalesce(m.devis_source_id,p.devis_id) is null then 'historique'
   else private.hc_mode_paiement_devis(coalesce(m.devis_source_id,p.devis_id)) end
 from public.missions m left join public.preparations_missions p on p.id=m.preparation_id where m.id=p_mission),'indetermine')
$$;
revoke all on function private.hc_mode_mission(uuid) from public,anon,authenticated;

-- Existing badge, portrait, dossier, activation and assignment checks still
-- apply in the callers; this function only classifies payment provenance.
create or replace function private.mission_partenaire_recette_autorisee(p_mission uuid,p_partenaire uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select case private.hc_mode_mission(p_mission)
  when 'recette' then private.partenaire_recette_autorise(p_partenaire)
  when 'reel' then true
  when 'historique' then true
  else false end
$$;

CREATE OR REPLACE FUNCTION public.publier_preparation_mission(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare p public.preparations_missions%rowtype; src jsonb; m public.missions%rowtype; ancien public.missions%rowtype;
 safe jsonb; oid uuid; rep jsonb; desc_pub text; cols text; is_test boolean; mode_paiement text; veh_id uuid;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Accès réservé à HelixCar'; end if;
 select * into p from public.preparations_missions where id=p_id;
 if not found then raise exception 'Brouillon introuvable'; end if;
 perform 1 from public.clients where id=p.client_id for update;
 select * into p from public.preparations_missions where id=p_id for update;
 if p.mission_id is not null then
  select id into oid from public.opportunites where mission_id=p.mission_id;
  return jsonb_build_object('ok',true,'code','DEJA_PUBLIEE','opportunite_id',oid);
 end if;
 src:=public.source_preparation_missions(p.client_id);
 if p.empreinte is distinct from src->>'empreinte' then raise exception 'La demande a changé. Rouvrez la préparation.'; end if;
 -- The validation is for this exact quote, never the latest unrelated paid
 -- quote or a browser-supplied source. Lock it in the existing client order.
 if (src->>'devis_id') is distinct from p.devis_id::text then
  raise exception 'Le devis source ne correspond pas au dossier validé';
 end if;
 perform 1 from public.devis d where d.id=p.devis_id and d.client_id=p.client_id
  and d.statut='accepte' and d.paiement_statut='paye' and d.version_acceptee=d.version
  and d.annule_le is null and d.expire_le is null and d.paiement_confirme_le is not null for share;
 if not found then raise exception 'Le devis source ne correspond pas au paiement validé'; end if;
 mode_paiement:=private.hc_mode_paiement_devis(p.devis_id);
 if mode_paiement not in ('reel','recette') then
  raise exception 'La provenance du paiement doit être confirmée avant publication';
 end if;
 is_test:=mode_paiement='recette';
 if is_test and not exists(select 1 from public.paiement_evenements e join public.devis d on d.id=e.devis_id
   where e.devis_id=p.devis_id and e.type='paiement_confirme' and e.resultat in ('PAYE','DEJA_PAYE')
   and e.montant=d.prix and upper(e.devise)='EUR'
   and (e.fournisseur='test' or e.detail->>'simulation'='true' or e.detail->>'livemode'='false')
   and (e.detail->>'version' is null or e.detail->>'version'=d.version::text)) then
  raise exception 'Le paiement de recette n''est pas confirmé';
 end if;
 veh_id:=nullif(p.plan->>'vehicule_id','')::uuid;
 if veh_id is not null and not exists(select 1 from public.vehicules v where v.id=veh_id and v.dossier_id=p.client_id) then
  raise exception 'Véhicule hors dossier';
 end if;

 if exists(select 1 from public.informations_demande(p.client_id) where statut not in ('fournie','validee')) then raise exception 'Informations manquantes ou en attente de validation'; end if;
 if jsonb_array_length(coalesce(p.plan->'missing','[]'::jsonb))>0 then raise exception 'Complétez les informations de préparation'; end if;
 if coalesce((p.plan->>'remuneration')::numeric,0)<=0 then raise exception 'Renseignez le prix total de la mission'; end if;
 if p.plan->>'category'='convoyage' and (nullif(p.plan->>'motorisation','') is null or coalesce((p.plan->>'distance')::numeric,-1)<0) then raise exception 'Complétez la distance et la motorisation'; end if;
 if p.plan->'mission'->>'restitution'='true' and nullif(p.plan->>'restit_motorisation','') is null then raise exception 'Complétez la motorisation du véhicule à restituer'; end if;
 if p.plan->>'category'='convoyage' and (nullif(p.plan->'mission'->>'date_prise_en_charge','') is null or nullif(p.plan->'mission'->>'date_livraison','') is null or (p.plan->'mission'->>'date_livraison')::timestamp < (p.plan->'mission'->>'date_prise_en_charge')::timestamp) then raise exception 'Complétez les horaires et vérifiez la chronologie du trajet'; end if;
 if p.plan->>'date_debut' is null or p.plan->>'date_fin' is null or (p.plan->>'date_fin')::date<(p.plan->>'date_debut')::date then raise exception 'Vérifiez les dates'; end if;
 select coalesce(jsonb_object_agg(key,value),'{}'::jsonb) into safe from jsonb_each(p.plan->'mission') where key=any(array[
 'type_mission','ville_depart','ville_arrivee','type_vehicule','marque_modele','immatriculation','vin','adresse_depart','adresse_arrivee','contact_depart_nom','contact_depart_tel','contact_arrivee_nom','contact_arrivee_tel','date_prise_en_charge','date_livraison','plateau','consignes','nb_vehicules','restitution','adresse_restitution','restit_contact_nom','restit_contact_tel','restit_marque_modele','restit_immatriculation','restit_vin','restit_info','date_restitution_depart','prestation','adresse_intervention','code_postal_intervention','ville_intervention','contact_nom','contact_tel','date_intervention','date_fin_intervention','heure_intervention','heure_debut_intervention','heure_fin_intervention']);
 if coalesce(safe->>'type_mission','') not in ('convoyage','nettoyage','professionnel') then raise exception 'Type de mission invalide'; end if;
 if not coalesce(case when safe->>'type_mission'='professionnel' then p.plan->>'category' in ('renfort','technicien')
    else p.plan->>'category'=safe->>'type_mission' end,false) then raise exception 'Métier incohérent'; end if;
 -- Réutilisation d'un ancien brouillon payé ou du nettoyage créé par le serveur.
 select * into ancien from public.missions x where x.client_id=p.client_id and x.preparation_id is null and x.statut<>'annulee'
 and ((safe->>'type_mission'='nettoyage' and x.type_mission='nettoyage'
       and (x.devis_source_id is null or x.devis_source_id=p.devis_id)) or
 (safe->>'type_mission'='convoyage' and x.vehicule_source_id=veh_id and x.devis_source_id=p.devis_id))
 order by created_at limit 1 for update;
 if ancien.id is not null then
  if ancien.convoyeur_id is not null or ancien.statut not in ('brouillon','en_attente') or exists(select 1 from public.opportunites where mission_id=ancien.id and statut<>'brouillon') then raise exception 'Une mission est déjà engagée pour ce véhicule. Ouvrez son opportunité existante.'; end if;
  -- Historical drafts with another quote, several candidate drafts, or an
  -- old paid quote cannot be silently reattached. A lone unassigned cleaning
  -- draft from this first paid dossier may acquire its exact source.
  if not is_test and upper(coalesce(ancien.reference,'')) like 'TEST-%' then
   raise exception 'Un brouillon de recette ne peut pas être publié en réel';
  end if;
  if ancien.vehicule_source_id is distinct from veh_id then raise exception 'Source véhicule incohérente'; end if;
  if ancien.devis_source_id is null and (
    exists(select 1 from public.devis d where d.client_id=p.client_id and d.id<>p.devis_id
      and (d.paiement_confirme_le is not null or d.paiement_statut in ('paye','rembourse','rembourse_partiel')))
    or exists(select 1 from public.missions x where x.id<>ancien.id and x.client_id=p.client_id
      and x.preparation_id is null and x.type_mission=ancien.type_mission and x.statut<>'annulee')
  ) then raise exception 'Brouillon historique ambigu : contrôle manuel requis'; end if;
  safe:=to_jsonb(ancien)||safe;
 end if;

 safe:=safe||jsonb_build_object('id',coalesce(ancien.id,gen_random_uuid()),'reference',coalesce(ancien.reference,case when is_test then 'TEST-' else '' end||'M-'||substr(replace(p.id::text,'-',''),1,16)),
 'ville_depart',coalesce(safe->>'ville_depart',''),'ville_arrivee',coalesce(safe->>'ville_arrivee',''),'client_id',p.client_id,'preparation_id',p.id,'vehicule_source_id',nullif(p.plan->>'vehicule_id','')::uuid,'statut','brouillon',
 'created_at',coalesce(ancien.created_at,now()::timestamp),'remuneration_prevue',(p.plan->>'remuneration')::numeric,'distance_km',nullif(p.plan->>'distance','')::int);
 if p.plan->>'kind'='avant_stockage' then safe:=safe||jsonb_build_object('ville_arrivee','Noisy-le-Grand','adresse_arrivee',src->>'point_remise'); end if;
 if p.plan->>'kind'='apres_stockage' then safe:=safe||jsonb_build_object('ville_depart','Noisy-le-Grand','adresse_depart',src->>'point_remise'); end if;
 safe:=safe||jsonb_build_object('electrique',p.plan->>'motorisation'='Électrique','motorisation',p.plan->>'motorisation','restit_motorisation',case when p.plan->'mission'->>'restitution'='true' then p.plan->>'restit_motorisation' else null end);
 -- Both real and test preparations retain the verified quote source. The
 -- existing unique (quote, vehicle) index is preserved in this core patch.
 -- Multiple legs require the separately reviewed semantic-slot migration.
 if veh_id is not null and exists(select 1 from public.missions x
    where x.devis_source_id=p.devis_id and x.vehicule_source_id=veh_id
      and x.id is distinct from ancien.id) then
   raise exception 'Autre trajet déjà rattaché à ce véhicule : rattachement multi-trajets à contrôler';
 end if;
 safe:=safe||jsonb_build_object('devis_source_id',p.devis_id);
 select * into m from jsonb_populate_record(null::public.missions,safe);
 if ancien.id is null then insert into public.missions select m.*;
 else
  select string_agg(format('%I=(jsonb_populate_record(null::public.missions,$1)).%I',key,key),',') into cols
   from jsonb_object_keys(safe) as keys(key) where key not in ('id','vehicule_source_id','client_id','reference','created_at');
  execute 'update public.missions set '||cols||' where id=$2' using safe,ancien.id;
 end if;
 select id into oid from public.opportunites where mission_id=m.id;
 if oid is null then rep:=public.creer_brouillon_opportunite(m.id);oid:=(rep->>'id')::uuid; end if;
 if oid is null then raise exception 'Opportunité introuvable'; end if;
 select string_agg((value->>'label')||' : '||(value->>'value'),E'\n') into desc_pub from jsonb_array_elements(p.annonce->'rows');
 update public.opportunites set intitule=p.annonce->>'title',categorie=p.plan->>'category',
 date_debut=(p.plan->>'date_debut')::date,date_fin=(p.plan->>'date_fin')::date,zone_generale=public.texte_public_preparation(p.plan->>'zone',src),
 nb_professionnels=greatest(1,(p.plan->>'nb_professionnels')::int),badges_requis=array[p.plan->>'category'],description_publique=desc_pub,duree_texte=null
 where id=oid;
 rep:=public.publier_opportunite(oid);
 if not coalesce((rep->>'ok')::boolean,false) then raise exception 'Publication refusée : %',rep->>'code'; end if;
 update public.missions set statut='en_attente' where id=m.id and statut='brouillon';
 update public.preparations_missions set mission_id=m.id,updated_at=now() where id=p.id;
 return rep||jsonb_build_object('opportunite_id',oid,'mission_id',m.id);
end $function$;

-- Avoid treating all linked missions as QA in the old notification filter.
-- For receipts, retain the prior suppression; unknown sources fail closed.
create or replace function public.filtrer_notification_opportunite_test() returns trigger
language plpgsql security definer set search_path='public','pg_temp' as $$
begin
 if new.convoyeur_id is not null and exists(select 1 from public.opportunites o
 where o.id=new.opportunite_id and not private.mission_partenaire_recette_autorisee(o.mission_id,new.convoyeur_id)) then
 return null; end if;
 if exists(select 1 from public.opportunites o where o.id=new.opportunite_id
    and private.hc_mode_mission(o.mission_id) in ('recette','indetermine')) then
  return null;
 end if;
 return new;
end $$;



-- CANDIDAT OPTIONNEL MULTI-TRAJETS, à examiner APRÈS migration-candidate.sql.
-- Ne pas installer sur base partagée. La transformation échoue si le contrat
-- de la fonction QA a changé; ne reproduit aucune adresse de test privée.

set local lock_timeout='5s';
create unique index hc_missions_preparation_unique on public.missions(preparation_id) where preparation_id is not null;
create unique index hc_missions_devis_vehicule_brouillon_unique
 on public.missions(devis_source_id,vehicule_source_id) where devis_source_id is not null and preparation_id is null;

do $$
declare def text;
begin
 select pg_get_functiondef('public.preparer_suite_paiement_test(uuid)'::regprocedure) into def;
 if position(' for v in select * from public.vehicules where dossier_id=c.id order by position,id loop' in def)=0
 or position('on conflict(devis_source_id,vehicule_source_id) where devis_source_id is not null do nothing' in def)=0 then
    raise exception 'Contrat de création des brouillons de recette inattendu';
 end if;
 -- Existing quote is locked in the original function; never recreate a
 -- draft consumed by an already prepared real/QA mission on replay.
 def:=replace(def,' for v in select * from public.vehicules where dossier_id=c.id order by position,id loop',
                 ' for v in select * from public.vehicules where dossier_id=c.id order by position,id loop
 if exists(select 1 from public.missions m where m.devis_source_id=d.id and m.vehicule_source_id=v.id) then continue; end if;');
 def:=replace(def,'on conflict(devis_source_id,vehicule_source_id) where devis_source_id is not null do nothing',
                  'on conflict(devis_source_id,vehicule_source_id) where devis_source_id is not null and preparation_id is null do nothing');
 execute def;
end $$;
-- The two new keys are now present and the sole conflict-target consumer
-- has been adapted. This is a DDL review gate, never an isolated DROP.
drop index public.missions_devis_vehicule_unique;

CREATE OR REPLACE FUNCTION public.publier_preparation_mission(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare p public.preparations_missions%rowtype; src jsonb; m public.missions%rowtype; ancien public.missions%rowtype;
 safe jsonb; oid uuid; rep jsonb; desc_pub text; cols text; is_test boolean; mode_paiement text; veh_id uuid; trajet text; cle_trajet text;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Accès réservé à HelixCar'; end if;
 select * into p from public.preparations_missions where id=p_id;
 if not found then raise exception 'Brouillon introuvable'; end if;
 perform 1 from public.clients where id=p.client_id for update;
 select * into p from public.preparations_missions where id=p_id for update;
 if p.mission_id is not null then
  select id into oid from public.opportunites where mission_id=p.mission_id;
  return jsonb_build_object('ok',true,'code','DEJA_PUBLIEE','opportunite_id',oid);
 end if;
 src:=public.source_preparation_missions(p.client_id);
 if p.empreinte is distinct from src->>'empreinte' then raise exception 'La demande a changé. Rouvrez la préparation.'; end if;
 -- The validation is for this exact quote, never the latest unrelated paid
 -- quote or a browser-supplied source. Lock it in the existing client order.
 if (src->>'devis_id') is distinct from p.devis_id::text then
  raise exception 'Le devis source ne correspond pas au dossier validé';
 end if;
 perform 1 from public.devis d where d.id=p.devis_id and d.client_id=p.client_id
  and d.statut='accepte' and d.paiement_statut='paye' and d.version_acceptee=d.version
  and d.annule_le is null and d.expire_le is null and d.paiement_confirme_le is not null for share;
 if not found then raise exception 'Le devis source ne correspond pas au paiement validé'; end if;
 mode_paiement:=private.hc_mode_paiement_devis(p.devis_id);
 if mode_paiement not in ('reel','recette') then
  raise exception 'La provenance du paiement doit être confirmée avant publication';
 end if;
 is_test:=mode_paiement='recette';
 if is_test and not exists(select 1 from public.paiement_evenements e join public.devis d on d.id=e.devis_id
   where e.devis_id=p.devis_id and e.type='paiement_confirme' and e.resultat in ('PAYE','DEJA_PAYE')
   and e.montant=d.prix and upper(e.devise)='EUR'
   and (e.fournisseur='test' or e.detail->>'simulation'='true' or e.detail->>'livemode'='false')
   and (e.detail->>'version' is null or e.detail->>'version'=d.version::text)) then
  raise exception 'Le paiement de recette n''est pas confirmé';
 end if;
 veh_id:=nullif(p.plan->>'vehicule_id','')::uuid;
 if veh_id is not null and not exists(select 1 from public.vehicules v where v.id=veh_id and v.dossier_id=p.client_id) then
  raise exception 'Véhicule hors dossier';
 end if;

 if exists(select 1 from public.informations_demande(p.client_id) where statut not in ('fournie','validee')) then raise exception 'Informations manquantes ou en attente de validation'; end if;
 if jsonb_array_length(coalesce(p.plan->'missing','[]'::jsonb))>0 then raise exception 'Complétez les informations de préparation'; end if;
 if coalesce((p.plan->>'remuneration')::numeric,0)<=0 then raise exception 'Renseignez le prix total de la mission'; end if;
 if p.plan->>'category'='convoyage' and (nullif(p.plan->>'motorisation','') is null or coalesce((p.plan->>'distance')::numeric,-1)<0) then raise exception 'Complétez la distance et la motorisation'; end if;
 if p.plan->'mission'->>'restitution'='true' and nullif(p.plan->>'restit_motorisation','') is null then raise exception 'Complétez la motorisation du véhicule à restituer'; end if;
 if p.plan->>'category'='convoyage' and (nullif(p.plan->'mission'->>'date_prise_en_charge','') is null or nullif(p.plan->'mission'->>'date_livraison','') is null or (p.plan->'mission'->>'date_livraison')::timestamp < (p.plan->'mission'->>'date_prise_en_charge')::timestamp) then raise exception 'Complétez les horaires et vérifiez la chronologie du trajet'; end if;
 if p.plan->>'date_debut' is null or p.plan->>'date_fin' is null or (p.plan->>'date_fin')::date<(p.plan->>'date_debut')::date then raise exception 'Vérifiez les dates'; end if;
 select coalesce(jsonb_object_agg(key,value),'{}'::jsonb) into safe from jsonb_each(p.plan->'mission') where key=any(array[
 'type_mission','ville_depart','ville_arrivee','type_vehicule','marque_modele','immatriculation','vin','adresse_depart','adresse_arrivee','contact_depart_nom','contact_depart_tel','contact_arrivee_nom','contact_arrivee_tel','date_prise_en_charge','date_livraison','plateau','consignes','nb_vehicules','restitution','adresse_restitution','restit_contact_nom','restit_contact_tel','restit_marque_modele','restit_immatriculation','restit_vin','restit_info','date_restitution_depart','prestation','adresse_intervention','code_postal_intervention','ville_intervention','contact_nom','contact_tel','date_intervention','date_fin_intervention','heure_intervention','heure_debut_intervention','heure_fin_intervention']);
 if coalesce(safe->>'type_mission','') not in ('convoyage','nettoyage','professionnel') then raise exception 'Type de mission invalide'; end if;
 if not coalesce(case when safe->>'type_mission'='professionnel' then p.plan->>'category' in ('renfort','technicien')
    else p.plan->>'category'=safe->>'type_mission' end,false) then raise exception 'Métier incohérent'; end if;
 -- Réutilisation d'un ancien brouillon payé ou du nettoyage créé par le serveur.
 select * into ancien from public.missions x where x.client_id=p.client_id and x.preparation_id is null and x.statut<>'annulee'
 and ((safe->>'type_mission'='nettoyage' and x.type_mission='nettoyage'
       and (x.devis_source_id is null or x.devis_source_id=p.devis_id)) or
 (safe->>'type_mission'='convoyage' and x.vehicule_source_id=veh_id and x.devis_source_id=p.devis_id))
 order by created_at limit 1 for update;
 if ancien.id is not null then
  if ancien.convoyeur_id is not null or ancien.statut not in ('brouillon','en_attente') or exists(select 1 from public.opportunites where mission_id=ancien.id and statut<>'brouillon') then raise exception 'Une mission est déjà engagée pour ce véhicule. Ouvrez son opportunité existante.'; end if;
  -- Historical drafts with another quote, several candidate drafts, or an
  -- old paid quote cannot be silently reattached. A lone unassigned cleaning
  -- draft from this first paid dossier may acquire its exact source.
  if not is_test and upper(coalesce(ancien.reference,'')) like 'TEST-%' then
   raise exception 'Un brouillon de recette ne peut pas être publié en réel';
  end if;
  if ancien.vehicule_source_id is distinct from veh_id then raise exception 'Source véhicule incohérente'; end if;
  if ancien.devis_source_id is null and (
    exists(select 1 from public.devis d where d.client_id=p.client_id and d.id<>p.devis_id
      and (d.paiement_confirme_le is not null or d.paiement_statut in ('paye','rembourse','rembourse_partiel')))
    or exists(select 1 from public.missions x where x.id<>ancien.id and x.client_id=p.client_id
      and x.preparation_id is null and x.type_mission=ancien.type_mission and x.statut<>'annulee')
  ) then raise exception 'Brouillon historique ambigu : contrôle manuel requis'; end if;
  safe:=to_jsonb(ancien)||safe;
 end if;

 safe:=safe||jsonb_build_object('id',coalesce(ancien.id,gen_random_uuid()),'reference',coalesce(ancien.reference,case when is_test then 'TEST-' else '' end||'M-'||substr(replace(p.id::text,'-',''),1,16)),
 'ville_depart',coalesce(safe->>'ville_depart',''),'ville_arrivee',coalesce(safe->>'ville_arrivee',''),'client_id',p.client_id,'preparation_id',p.id,'vehicule_source_id',nullif(p.plan->>'vehicule_id','')::uuid,'statut','brouillon',
 'created_at',coalesce(ancien.created_at,now()::timestamp),'remuneration_prevue',(p.plan->>'remuneration')::numeric,'distance_km',nullif(p.plan->>'distance','')::int);
 if p.plan->>'kind'='avant_stockage' then safe:=safe||jsonb_build_object('ville_arrivee','Noisy-le-Grand','adresse_arrivee',src->>'point_remise'); end if;
 if p.plan->>'kind'='apres_stockage' then safe:=safe||jsonb_build_object('ville_depart','Noisy-le-Grand','adresse_depart',src->>'point_remise'); end if;
 safe:=safe||jsonb_build_object('electrique',p.plan->>'motorisation'='Électrique','motorisation',p.plan->>'motorisation','restit_motorisation',case when p.plan->'mission'->>'restitution'='true' then p.plan->>'restit_motorisation' else null end);
 -- Trajets issus du plan existant : véhicule:direct OU avant/après,
 -- avec une restitution secondaire spécifique. Un autre identifiant
 -- improvisé ne crée pas une seconde mission pour le même trajet.
 if safe->>'type_mission'='convoyage' then
   trajet:=case when p.plan->>'restitution_secondaire'='true' and p.plan->>'kind'='apres_stockage'
        then 'restitution_apres_stockage' else p.plan->>'kind' end;
   if trajet is null or trajet not in ('direct','avant_stockage','apres_stockage','restitution_apres_stockage')
      or (p.plan->>'restitution_secondaire'='true' and trajet<>'restitution_apres_stockage') then
     raise exception 'Créneau de trajet incohérent';
   end if;
   cle_trajet:=coalesce(veh_id::text,'principal')||':'||trajet;
   if p.cle is distinct from cle_trajet then raise exception 'Clé de trajet incohérente'; end if;
   if trajet='restitution_apres_stockage' and not exists(
      select 1 from public.preparations_missions pa
      where pa.client_id=p.client_id and pa.devis_id=p.devis_id and pa.cle=p.plan->>'parent_retour_key'
      and pa.cle in (coalesce(veh_id::text,'principal')||':direct',coalesce(veh_id::text,'principal')||':apres_stockage')
      and pa.plan->'retour_helixcar'->>'transfert'='true'
      and nullif(pa.plan->>'vehicule_id','')::uuid is not distinct from veh_id) then
     raise exception 'Trajet de restitution sans mission source';
   end if;
   if exists(select 1 from public.missions x left join public.preparations_missions px on px.id=x.preparation_id
      where x.devis_source_id=p.devis_id and x.type_mission='convoyage'
      and x.vehicule_source_id is not distinct from veh_id and x.id is distinct from ancien.id
      and (px.id is null or px.client_id is distinct from p.client_id or px.devis_id is distinct from p.devis_id
       or px.cle not in (coalesce(veh_id::text,'principal')||':direct',
                         coalesce(veh_id::text,'principal')||':avant_stockage',
                         coalesce(veh_id::text,'principal')||':apres_stockage',
                         coalesce(veh_id::text,'principal')||':restitution_apres_stockage')
       or px.cle=cle_trajet
       or (trajet='direct' and px.cle in (coalesce(veh_id::text,'principal')||':avant_stockage',coalesce(veh_id::text,'principal')||':apres_stockage'))
       or (trajet in ('avant_stockage','apres_stockage') and px.cle=coalesce(veh_id::text,'principal')||':direct')))
    then raise exception 'Trajet déjà enregistré ou incompatible avec la préparation'; end if;
 end if;
 safe:=safe||jsonb_build_object('devis_source_id',p.devis_id);
 select * into m from jsonb_populate_record(null::public.missions,safe);
 if ancien.id is null then insert into public.missions select m.*;
 else
  select string_agg(format('%I=(jsonb_populate_record(null::public.missions,$1)).%I',key,key),',') into cols
   from jsonb_object_keys(safe) as keys(key) where key not in ('id','vehicule_source_id','client_id','reference','created_at');
  execute 'update public.missions set '||cols||' where id=$2' using safe,ancien.id;
 end if;
 select id into oid from public.opportunites where mission_id=m.id;
 if oid is null then rep:=public.creer_brouillon_opportunite(m.id);oid:=(rep->>'id')::uuid; end if;
 if oid is null then raise exception 'Opportunité introuvable'; end if;
 select string_agg((value->>'label')||' : '||(value->>'value'),E'\n') into desc_pub from jsonb_array_elements(p.annonce->'rows');
 update public.opportunites set intitule=p.annonce->>'title',categorie=p.plan->>'category',
 date_debut=(p.plan->>'date_debut')::date,date_fin=(p.plan->>'date_fin')::date,zone_generale=public.texte_public_preparation(p.plan->>'zone',src),
 nb_professionnels=greatest(1,(p.plan->>'nb_professionnels')::int),badges_requis=array[p.plan->>'category'],description_publique=desc_pub,duree_texte=null
 where id=oid;
 rep:=public.publier_opportunite(oid);
 if not coalesce((rep->>'ok')::boolean,false) then raise exception 'Publication refusée : %',rep->>'code'; end if;
 update public.missions set statut='en_attente' where id=m.id and statut='brouillon';
 update public.preparations_missions set mission_id=m.id,updated_at=now() where id=p.id;
 return rep||jsonb_build_object('opportunite_id',oid,'mission_id',m.id);
end $function$;


CREATE OR REPLACE FUNCTION public.crediter_points_prestation(p_devis_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  d           public.devis%rowtype;
  v_compte    uuid;
  v_missions  integer;
  v_restantes integer;
  v_points    integer;
  v_cle       text;
  v_id        uuid;
begin
  select * into d from public.devis dv where dv.id = p_devis_id;
  if not found then
    return jsonb_build_object('ok', false, 'code', 'DEVIS_INTROUVABLE');
  end if;

  -- (a) Payé. Cet état est posé par le serveur ou un administrateur,
  -- jamais par le navigateur d'un client (garde-fou § 6).
  if d.paiement_statut is distinct from 'paye' or d.statut is distinct from 'accepte' or d.annule_le is not null then
    return jsonb_build_object('ok', false, 'code', 'NON_PAYE');
  end if;

  -- (b) Terminé. « terminee » n'est atteignable que par l'administrateur
  -- (migration 97) : un partenaire ne peut pas déclencher un crédit.
  -- A paid real quote must initially wait for its own published missions.
  -- With current prepared/linked work, no points before every recorded
  -- preparation is attached to an actually finished mission.
  if private.hc_mode_paiement_devis(d.id)='reel'
     or exists(select 1 from public.missions m where m.devis_source_id=d.id and m.client_id=d.client_id and m.preparation_id is not null) then
    if not exists(select 1 from public.missions m where m.devis_source_id=d.id and m.client_id=d.client_id and m.statut='terminee')
       or exists(select 1 from public.preparations_missions p where p.devis_id=d.id and p.client_id=d.client_id and not exists(
          select 1 from public.missions m where m.id=p.mission_id and m.preparation_id=p.id
             and m.devis_source_id=d.id and m.client_id=d.client_id and m.statut='terminee'))
       then return jsonb_build_object('ok',false,'code','PREPARATION_NON_TERMINEE'); end if;
  end if;

  select count(*),
         count(*) filter (where m.statut is distinct from 'terminee')
    into v_missions, v_restantes
    from public.missions m
   where d.client_id is not null
     and m.client_id = d.client_id
     and (m.devis_source_id=d.id or (m.devis_source_id is null
         and private.hc_mode_paiement_devis(d.id)<>'reel'
         and not exists(select 1 from public.missions x where x.client_id=d.client_id and x.devis_source_id=d.id and x.preparation_id is not null)))
     and m.statut is distinct from 'annulee';
  if v_missions = 0 or v_restantes > 0 then
    return jsonb_build_object('ok', false, 'code', 'NON_TERMINEE',
                              'missions', v_missions, 'restantes', v_restantes);
  end if;

  -- Un compte à créditer. Une demande déposée sans compte ne cumule
  -- rien : on ne rattache pas à l'aveugle (même règle que la migration 06).
  select c.auth_user_id into v_compte
    from public.clients c where c.id = d.client_id;
  if v_compte is null then
    return jsonb_build_object('ok', false, 'code', 'COMPTE_INCONNU');
  end if;

  -- Le montant. floor() : règle des centimes PROVISOIRE, documentée.
  if d.prix is null or d.prix < 1 then
    return jsonb_build_object('ok', false, 'code', 'PRIX_ABSENT');
  end if;
  v_points := floor(d.prix)::integer;

  v_cle := 'devis:' || d.id::text || ':prestation_payee';
  insert into public.fidelite_mouvements
    (auth_user_id, client_id, points, motif, reference_type, reference_id,
     cle_dedoublonnage, detail, cree_par)
  values
    (v_compte, d.client_id, v_points, 'prestation_payee', 'devis', d.id, v_cle,
     'Prestation terminée et payée — devis ' || coalesce(d.reference, d.id::text)
       || ', version ' || coalesce(d.version, 1),
     auth.uid())
  on conflict (cle_dedoublonnage) do nothing
  returning id into v_id;

  if v_id is null then
    return jsonb_build_object('ok', true, 'code', 'DEJA_CREDITE', 'points', 0);
  end if;
  return jsonb_build_object('ok', true, 'code', 'CREDITE', 'points', v_points,
                            'mouvement_id', v_id);
end $function$;

CREATE OR REPLACE FUNCTION private.parrainage_bonus_apres_credit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare l public.parrainage_liens_verifies%rowtype; d public.devis%rowtype;
begin
 if new.motif<>'prestation_payee' or new.reference_type is distinct from 'devis' or new.points<=0 then return null;end if;
 select * into l from public.parrainage_liens_verifies where filleul_compte=new.auth_user_id and etat='attente_prestation' for update;
 if not found then return null;end if;
 select * into d from public.devis where id=new.reference_id;
 if not found or d.statut is distinct from 'accepte' or d.paiement_statut is distinct from 'paye' or d.annule_le is not null or d.version_acceptee is distinct from d.version then return null;end if;
 if not exists(select 1 from public.clients c where c.id=d.client_id and c.auth_user_id=l.filleul_compte) then return null;end if;
 -- A referral bonus requires explicit mission-to-quote attribution.
 -- Legacy missions with no source quote never establish eligibility.
 if not exists(select 1 from public.missions m where m.client_id=d.client_id and m.devis_source_id=d.id and m.statut='terminee')
 or exists(select 1 from public.missions m where m.client_id=d.client_id and m.devis_source_id=d.id and m.statut is distinct from 'terminee')
 or exists(select 1 from public.missions m where m.client_id=d.client_id and m.devis_source_id is null)
 or exists(select 1 from public.preparations_missions p where p.devis_id=d.id and p.client_id=d.client_id and not exists(
     select 1 from public.missions m where m.id=p.mission_id and m.preparation_id=p.id and m.devis_source_id=d.id
       and m.client_id=d.client_id and m.statut='terminee'))
 then return null; end if;

 if not exists(select 1 from auth.users where id=l.parrain_compte and email_confirmed_at is not null and deleted_at is null) then return null;end if;
 -- La transaction du crédit normal couvre également le bonus. Aucun état
 -- acquis si le mouvement de 200 points ne peut pas être écrit.
 insert into public.fidelite_mouvements(auth_user_id,points,motif,reference_type,reference_id,cle_dedoublonnage,detail)
 values(l.parrain_compte,200,'parrainage_bonus','devis',d.id,'parrainage:'||l.id::text||':bonus','Bonus de parrainage : première prestation du filleul validée')
 on conflict(cle_dedoublonnage) do nothing;
 update public.parrainage_liens_verifies set etat='acquis',devis_qualifiant_id=d.id,acquis_le=now() where id=l.id;
 update public.parrainage_avantages set etat='disponible',disponible_le=now() where lien_id=l.id and nature='parrain' and etat='en_attente';
 update public.parrainage_avantages set etat='annule' where lien_id=l.id and nature='filleul' and etat='disponible';
 update public.parrainage_avantages set etat='a_controler' where lien_id=l.id and nature='filleul' and etat='reserve' and consomme_devis_id is distinct from d.id;
 update public.parrainages set points_credites=true where id=l.parrainage_id;
 return null;
end $function$;



-- CANDIDAT DE MIGRATION, RECETTE ISOLEE. Installer avec le coeur source
-- mission. Une classification serveur minimale ; aucun nom, adresse, prix
-- ou détail du paiement n'est retourné. Aucun mail ni changement de dossier.

-- Keep the existing private QA journal completely out of live operations.
-- Preserve its current definition/allowlist without copying private data.
do $$
declare def text;
begin
 select pg_get_functiondef('public.journaliser_etape_mission_test()'::regprocedure) into def;
 if position(' if new.devis_source_id is null then return null; end if;' in def)=0 then
    raise exception 'Contrat du journal QA inattendu';
 end if;
 def:=replace(def,' if new.devis_source_id is null then return null; end if;',
 ' if new.devis_source_id is null or private.hc_mode_mission(new.id) is distinct from ''recette'' then return null; end if;');
 execute def;
end $$;

create function private.hc_document_paiement_test_possible(p_devis uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.devis d join public.paiement_evenements e on e.devis_id=d.id
    where d.id=p_devis and d.paiement_statut='paye' and private.hc_mode_paiement_devis(d.id)='recette'
      and e.fournisseur='stripe' and e.type='paiement_confirme' and e.resultat in ('PAYE','DEJA_PAYE')
      and e.detail->>'livemode'='false' and e.detail->>'version'=d.version::text
      and e.montant=d.prix and upper(e.devise)='EUR')
$$;
revoke all on function private.hc_document_paiement_test_possible(uuid) from public,anon,authenticated;

create function private.hc_modes_missions_admin(p_ids uuid[])
returns table(mission_id uuid,mode text,document_test boolean,relance_test boolean)
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not public.est_admin() then
   raise exception 'Accès réservé à HelixCar' using errcode='42501';
 end if;
 if cardinality(coalesce(p_ids,'{}'::uuid[]))>200 then raise exception 'Trop de missions demandées'; end if;
 return query select m.id,s.mode,
   s.mode='recette' and m.devis_source_id is not null and private.hc_document_paiement_test_possible(m.devis_source_id),
   s.mode='recette' and m.devis_source_id is not null
 from public.missions m cross join lateral(select private.hc_mode_mission(m.id) mode) s
 where m.id=any(p_ids);
end $$;
revoke all on function private.hc_modes_missions_admin(uuid[]) from public,anon;
grant execute on function private.hc_modes_missions_admin(uuid[]) to authenticated;
create function public.hc_modes_missions_admin(p_ids uuid[])
returns table(mission_id uuid,mode text,document_test boolean,relance_test boolean)
language sql stable security invoker set search_path='' as $$
 select * from private.hc_modes_missions_admin(p_ids)
$$;
revoke all on function public.hc_modes_missions_admin(uuid[]) from public,anon;
grant execute on function public.hc_modes_missions_admin(uuid[]) to authenticated;

-- For the client's own request history, only an authorized document ID, never
-- the payment mode of another account or the email/identity of a QA client.
create function private.hc_documents_paiement_test_accessibles(p_ids uuid[])
returns table(devis_id uuid)
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Connexion requise' using errcode='42501';end if;
 if cardinality(coalesce(p_ids,'{}'::uuid[]))>200 then raise exception 'Trop de devis demandés';end if;
 return query select d.id from public.devis d join public.clients c on c.id=d.client_id
 where d.id=any(p_ids) and (c.auth_user_id=auth.uid() or public.est_admin())
 and private.hc_document_paiement_test_possible(d.id);
end $$;
revoke all on function private.hc_documents_paiement_test_accessibles(uuid[]) from public,anon;
grant execute on function private.hc_documents_paiement_test_accessibles(uuid[]) to authenticated;
create function public.hc_documents_paiement_test_accessibles(p_ids uuid[])
returns table(devis_id uuid)
language sql stable security invoker set search_path='' as $$
 select * from private.hc_documents_paiement_test_accessibles(p_ids)
$$;
revoke all on function public.hc_documents_paiement_test_accessibles(uuid[]) from public,anon;
grant execute on function public.hc_documents_paiement_test_accessibles(uuid[]) to authenticated;

-- Service-role guard used by the existing isolated test-notification Edge
-- worker, even if an old browser attempts to call the endpoint directly.
create function public.hc_mission_notifications_test_autorisee(p_mission_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is null and exists(select 1 from public.missions m where m.id=p_mission_id
  and m.devis_source_id is not null and private.hc_mode_mission(m.id)='recette')
$$;
revoke all on function public.hc_mission_notifications_test_autorisee(uuid) from public,anon,authenticated;
grant execute on function public.hc_mission_notifications_test_autorisee(uuid) to service_role;

COMMIT;
