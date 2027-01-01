-- Protection limitée au périmètre de recette explicitement ouvert, jamais activation générale.
create table private.hc_publication_scope_v160(
 client_id uuid not null references public.clients(id),
 devis_id uuid primary key references public.devis(id),
 expire_at timestamptz not null,
 actif boolean not null default false
);
alter table private.hc_publication_scope_v160 enable row level security;
revoke all on private.hc_publication_scope_v160 from public,anon,authenticated;

create function private.hc_publication_scope_active_v160(cid uuid,did uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from private.hc_publication_scope_v160 s
 join public.clients c on c.id=s.client_id join public.devis d on d.id=s.devis_id and d.client_id=c.id
 where s.client_id=cid and s.devis_id=did and s.actif and s.expire_at>now()
 and lower(btrim(coalesce(c.email,''))) ~ '^helixcarpro[+]qa-[a-z0-9._-]+@gmail[.]com$'
 and d.paiement_statut='paye' and private.hc_mode_paiement_devis(d.id)='recette')
$$;
revoke all on function private.hc_publication_scope_active_v160(uuid,uuid) from public,anon,authenticated;

create function private.hc_publication_plafond_v160(prix numeric)
returns numeric language sql immutable set search_path='' as $$
 select round(prix*100)-ceil(round(prix*100)*0.30)
$$;
revoke all on function private.hc_publication_plafond_v160(numeric) from public,anon,authenticated;

create function private.hc_publication_budget_v160(cid uuid,did uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare prix numeric; spend numeric; cap numeric;
begin
 select d.prix into prix from public.devis d where d.id=did and d.client_id=cid;
 if not found or prix is null or prix<=0 then raise exception 'Prix du devis source à vérifier' using errcode='23514';end if;
 -- Ni montant incohérent ni multi-profils non ventilés dans le calcul.
 if exists(select 1 from public.preparations_missions p where p.client_id=cid and p.devis_id=did and
   (coalesce(p.plan->>'nb_professionnels','')<>'1' or
    (coalesce(p.plan->>'remuneration','')<>'' and p.plan->>'remuneration' !~ '^[0-9]+([.][0-9]+)?$'))) then
  raise exception 'Répartition des rémunérations à vérifier' using errcode='23514';
 end if;
 if exists(select 1 from public.missions m where m.client_id=cid and m.devis_source_id=did and
    (m.remuneration_prevue is null or m.remuneration_prevue<0 or (m.preparation_id is not null and not exists(
      select 1 from public.preparations_missions p where p.id=m.preparation_id and p.client_id=cid and p.devis_id=did))))
  or exists(select 1 from public.preparations_missions p where p.client_id=cid and p.devis_id=did and p.mission_id is not null and not exists(
      select 1 from public.missions m where m.id=p.mission_id and m.preparation_id=p.id and m.client_id=cid and m.devis_source_id=did))
  or exists(select 1 from public.missions m where m.client_id=cid and m.devis_source_id=did and m.preparation_id is not null group by m.preparation_id having count(*)>1)
  or exists(select 1 from public.opportunites o join public.missions m on m.id=o.mission_id where m.client_id=cid and m.devis_source_id=did and coalesce(o.nb_professionnels,0)<>1)
 then raise exception 'Sources de rémunérations à vérifier' using errcode='23514';end if;
 -- Mission persistée autoritative (y compris engagement historique), brouillon non encore lié compté une seule fois.
 select coalesce(sum(x.cents),0) into spend from (
  select round(m.remuneration_prevue*100) cents from public.missions m where m.client_id=cid and m.devis_source_id=did
  union all
  select round(coalesce(nullif(p.plan->>'remuneration','')::numeric,0)*100) cents from public.preparations_missions p
   where p.client_id=cid and p.devis_id=did and not exists(select 1 from public.missions m where m.client_id=cid and m.devis_source_id=did and m.preparation_id=p.id)
 ) x;
 cap:=private.hc_publication_plafond_v160(prix);
 return jsonb_build_object('plafond_centimes',cap,'engage_centimes',spend,'ok',spend<=cap);
end $$;
revoke all on function private.hc_publication_budget_v160(uuid,uuid) from public,anon,authenticated;
create function private.hc_publication_date_v160(depart timestamp,ref timestamptz)
returns void language plpgsql stable set search_path='' as $$
begin
 if depart is null then raise exception 'Horaire de départ à renseigner' using errcode='23514';end if;
 if depart<=ref at time zone 'Europe/Paris' then raise exception 'Départ déjà passé : modifiez la date ou l’heure avant de publier' using errcode='23514';end if;
end $$;
revoke all on function private.hc_publication_date_v160(timestamp,timestamptz) from public,anon,authenticated;

create function private.hc_publication_date_preparation_v160(pid uuid) returns void
language plpgsql security definer set search_path='' as $$
declare p public.preparations_missions%rowtype; depart timestamp;
begin
 select * into p from public.preparations_missions where id=pid;
 if not found or not private.hc_publication_scope_active_v160(p.client_id,p.devis_id) then return;end if;
 depart:=case when p.plan->>'category'='convoyage' then nullif(p.plan->'mission'->>'date_prise_en_charge','')::timestamp
   else nullif(p.plan->'mission'->>'date_intervention','')::date + nullif(p.plan->'mission'->>'heure_debut_intervention','')::time end;
 perform private.hc_publication_date_v160(depart,clock_timestamp());
end $$;
revoke all on function private.hc_publication_date_preparation_v160(uuid) from public,anon,authenticated;

create function private.hc_publication_garde_v160(mid uuid) returns void
language plpgsql security definer set search_path='' as $$
declare m public.missions%rowtype; depart timestamp; b jsonb;
begin
 select * into m from public.missions where id=mid;
 if not found or not private.hc_publication_scope_active_v160(m.client_id,m.devis_source_id) then return;end if;
 -- La route d'administration a déjà acquis ce verrou, le prendre aussi ici pour toute réutilisation.
 perform 1 from public.clients where id=m.client_id for update;
 select * into m from public.missions where id=mid;
 depart:=case when m.type_mission='convoyage' then m.date_prise_en_charge else m.date_intervention+m.heure_debut_intervention end;
 perform private.hc_publication_date_v160(depart,clock_timestamp());
 if m.remuneration_prevue is null or m.remuneration_prevue<=0 then raise exception 'Rémunération de mission à vérifier' using errcode='23514';end if;
 b:=private.hc_publication_budget_v160(m.client_id,m.devis_source_id);
 if b->>'ok' is distinct from 'true' then raise exception 'Plafond cumulé de rémunération dépassé : maximum 70 %% du devis' using errcode='23514';end if;
end $$;
revoke all on function private.hc_publication_garde_v160(uuid) from public,anon,authenticated;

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
 perform private.hc_publication_date_preparation_v160(p.id);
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
end $function$
;
CREATE OR REPLACE FUNCTION public.publier_opportunite(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare o public.opportunites%rowtype; m public.missions%rowtype;
begin
  if auth.uid() is null or not public.est_admin() then
    return jsonb_build_object('ok',false,'code','NON_AUTORISE');
  end if;
  select * into o from public.opportunites where id=p_id;
  if not found then return jsonb_build_object('ok',false,'code','INTROUVABLE'); end if;
  -- Idempotence pour les offres déjà publiées; aucune réécriture historique.
  if o.statut in ('a_pourvoir','pourvue') then
    return private.publier_opportunite_avant_validation(p_id);
  end if;
  select * into m from public.missions where id=o.mission_id;
  if m.client_id is not null and (m.devis_source_id is not null or m.preparation_id is not null
      or exists(select 1 from public.devis d where d.client_id=m.client_id)) then
    -- Même ordre de verrouillage que publier_preparation_mission.
    perform 1 from public.clients where id=m.client_id for update;
    select * into m from public.missions where id=o.mission_id;
    if m.preparation_id is null or not exists(select 1 from public.preparations_missions p
       where p.id=m.preparation_id and p.client_id=m.client_id) then
      return jsonb_build_object('ok',false,'code','PREPARATION_MANUELLE_REQUISE');
    end if;
    -- Vérifie paiement et validation administrateur du dossier courant.
    perform public.source_preparation_missions(m.client_id);
    perform private.hc_publication_garde_v160(m.id);
  end if;
  return private.publier_opportunite_avant_validation(p_id);
end $function$
;
