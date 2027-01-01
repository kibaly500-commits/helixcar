-- CANDIDAT NON APPLIQUÉ — EDL stockage privé, périmètre explicite de recette uniquement
-- Dépendances existantes : private.contexte_validation_preparation, validations_preparation_dossiers,
-- public.est_admin(), planning_passages_clients, planning_helixcar, planning_restitutions.
create table private.hc_edl_stockage_scope_v153(
  client_id uuid primary key references public.clients(id),
  devis_id uuid not null references public.devis(id), empreinte text not null,
  expire_at timestamptz not null, actif boolean not null default false
);
create table private.hc_edl_stockage_v153(
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references public.clients(id), devis_id uuid not null references public.devis(id),
  empreinte text not null, evenement text not null, vehicule text not null, lot text not null,
  phase text not null check(phase in ('reception','restitution')),
  horaire timestamptz not null, identite_vehicule jsonb not null,
  ouvert_par uuid not null, ouvert_le timestamptz not null default clock_timestamp(),
  scelle_par uuid, scelle_le timestamptz, donnees jsonb, photos jsonb,
  unique(devis_id,empreinte,evenement), check((scelle_le is null and scelle_par is null and donnees is null and photos is null)
      or(scelle_le is not null and scelle_par is not null and donnees is not null and photos is not null))
);
create index hc_edl_stockage_evt_v153 on private.hc_edl_stockage_v153(client_id,evenement,scelle_le);
create index hc_edl_stockage_phase_v153 on private.hc_edl_stockage_v153(devis_id,empreinte,vehicule,lot,phase);
alter table private.hc_edl_stockage_scope_v153 enable row level security;
alter table private.hc_edl_stockage_v153 enable row level security;
revoke all on private.hc_edl_stockage_scope_v153,private.hc_edl_stockage_v153 from public,anon,authenticated;
-- Les pièces ne sont dans ni edl, ni edl-test, ni pieces-missions.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values('edl-stockage-admin-v153','edl-stockage-admin-v153',false,7500000,array['image/jpeg','image/png'])
 on conflict(id) do nothing;
do $guard$ begin
 if not exists(select 1 from storage.buckets where id='edl-stockage-admin-v153' and public=false and file_size_limit=7500000 and allowed_mime_types=array['image/jpeg','image/png']) then raise exception 'BUCKET_EDL_STOCKAGE_NON_CONFORME';end if;
end $guard$;
create or replace function private.hc_edl_stockage_slots_v153() returns text[]
 language sql immutable set search_path='' as $$select array['avant','arriere','gauche_avant','gauche_arriere','droite_avant','droite_arriere','habitacle','coffre','compteur','vin','cles']::text[]$$;
-- Résolution autorisée : toujours recalculer la preuve métier, pas de date/vehicule fournis par navigateur.
create or replace function private.hc_edl_stockage_context_v153(p_client uuid,p_event text) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare s private.hc_edl_stockage_scope_v153%rowtype; ctx jsonb; c jsonb; vs jsonb; v jsonb; p public.preparations_missions%rowtype;
 phase text; lot text:='principal'; vid text; civil text; at_time timestamptz; car jsonb; incoming boolean; m jsonb;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'ACCES_REFUSE' using errcode='42501';end if;
 select * into s from private.hc_edl_stockage_scope_v153 where client_id=p_client and actif and expire_at>clock_timestamp();
 if not found then return jsonb_build_object('code','NON_CIBLE');end if;
 ctx:=private.contexte_validation_preparation(p_client);
 if ctx->>'code' is distinct from 'A_VALIDER' or ctx->>'devis_id' is distinct from s.devis_id::text or ctx->>'empreinte' is distinct from s.empreinte or not exists(
 select 1 from private.validations_preparation_dossiers d where d.client_id=p_client and d.devis_id=s.devis_id and d.empreinte=s.empreinte) then
 return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 c:=ctx->'source'->'client';vs:=ctx->'source'->'vehicules';
 if coalesce(lower(c->>'email'),'') !~ '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 or private.hc_mode_paiement_devis(s.devis_id) is distinct from 'recette' then return jsonb_build_object('code','RECETTE_NON_AUTORISEE');end if;
 if coalesce(c->>'statut','') in ('annule','annulee') then return jsonb_build_object('code','DOSSIER_ANNULE');end if;
 if jsonb_typeof(vs) is distinct from 'array' or jsonb_array_length(vs)=0 then
  if coalesce((c->>'nb_vehicules')::int,(c->>'stockage_nb_vehicules')::int,1)<>1 then return jsonb_build_object('code','VEHICULES_A_PRECISER');end if;vs:=jsonb_build_array(c||jsonb_build_object('id','principal'));end if;
 if jsonb_array_length(vs)<>coalesce((c->>'nb_vehicules')::int,(c->>'stockage_nb_vehicules')::int,jsonb_array_length(vs)) then return jsonb_build_object('code','VEHICULES_A_PRECISER');end if;
 if p_event ~ '^client:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}:(principal|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}):(avant_stockage|apres_stockage)$' then
 if split_part(p_event,':',2)<>p_client::text or c->>'type_service' is distinct from 'stockage' then return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 vid:=split_part(p_event,':',3);select value into v from jsonb_array_elements(vs) where value->>'id'=vid;
 if not found then return jsonb_build_object('code','VEHICULE_INCONNU');end if;
 incoming:=split_part(p_event,':',4)='avant_stockage';
 if incoming then
 if coalesce(c->>'stockage_acheminement','') not in ('depot_client','client') then return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 civil:=(c->>'stockage_date_debut')||'T'||left(c->>'stockage_heure_entree',5);
 else
 if (coalesce(v->>'livraison_apres_stockage','false')='false' and (coalesce(v->>'livraison_apres_stockage','')='false' or coalesce(c->>'stockage_sortie','') in ('recuperation_client','client'))) is not true then
 return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 civil:=(c->>'stockage_date_fin')||'T'||left(case when jsonb_array_length(vs)>1 then v->>'heure_recuperation_client' else c->>'stockage_heure_sortie' end,5);
 end if;
 car:=jsonb_build_object('modele',v->>'marque_modele','plaque',v->>'immatriculation','vin',v->>'vin');
 elsif p_event ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}(:retour_reception|:retour_remise)?$' then
 -- Pas de rapprochement à partir seulement d'une plaque ou d'une mission.
 select * into p from public.preparations_missions where id=split_part(p_event,':',1)::uuid and client_id=p_client and devis_id=s.devis_id;
 if not found or p.empreinte is distinct from ctx->'source'->>'empreinte' or exists(select 1 from public.missions where id=p.mission_id and statut in ('annule','annulee')) then return jsonb_build_object('code','PREPARATION_A_REVALIDER');end if;
 vid:=coalesce(p.plan->>'vehicule_id','principal');
 select value into v from jsonb_array_elements(vs) where value->>'id'=vid;
 if not found then return jsonb_build_object('code','VEHICULE_INCONNU');end if;
 m:=p.plan->'mission';
 if split_part(p_event,':',2) in ('retour_reception','retour_remise') then
 if jsonb_typeof(p.plan->'retour_helixcar') is distinct from 'object' or coalesce(m->>'restitution','false')<>'true' or (split_part(p_event,':',2)='retour_remise' and coalesce(p.plan->'retour_helixcar'->>'transfert','false')='true') then return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 incoming:=split_part(p_event,':',2)='retour_reception';lot:='retour';
 civil:=p.plan->>split_part(p_event,':',2);
 car:=jsonb_build_object('modele',m->>'restit_marque_modele','plaque',m->>'restit_immatriculation','vin',m->>'restit_vin');
 elsif p.plan->>'kind' in ('avant_stockage','apres_stockage') then
 incoming:=p.plan->>'kind'='avant_stockage';civil:=m->>case when incoming then 'date_livraison' else 'date_prise_en_charge' end;
 if coalesce(p.plan->>'restitution_secondaire','false')='true' then lot:='retour';end if;
 car:=jsonb_build_object('modele',m->>'marque_modele','plaque',m->>'immatriculation','vin',m->>'vin');
 else return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 else return jsonb_build_object('code','PASSAGE_INCONNU');end if;
 if civil is null or civil !~ '^\d{4}-\d{2}-\d{2}[T ]([01]\d|2[0-3]):[0-5]\d(:[0-5]\d(\.\d+)?)?$' then return jsonb_build_object('code','HORAIRE_A_PRECISER');end if;
 begin at_time:=civil::timestamp at time zone 'Europe/Paris';exception when others then return jsonb_build_object('code','HORAIRE_A_PRECISER');end;
 if nullif(trim(car->>'modele'),'') is null or nullif(trim(car->>'plaque'),'') is null or nullif(trim(car->>'vin'),'') is null then return jsonb_build_object('code','VEHICULE_A_PRECISER');end if;
 phase:=case when incoming then 'reception' else 'restitution' end;
 return jsonb_build_object('code','OK','client_id',p_client,'devis_id',s.devis_id,'empreinte',s.empreinte,'evenement',p_event,
 'vehicule',vid,'lot',lot,'phase',phase,'horaire',at_time,'identite_vehicule',car,'reference',c->>'numero_client','recette',true);
end $$;
create or replace function private.hc_edl_stockage_path_v153(p_path text,p_upload boolean) returns boolean
 language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and public.est_admin() and exists(select 1 from private.hc_edl_stockage_v153 r
 where r.id::text=split_part(p_path,'/',1) and p_path ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[a-z_]+-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\.(jpg|png)$'
 and (split_part(split_part(p_path,'/',2),'-',1)=any(private.hc_edl_stockage_slots_v153()||array['carte_grise','dommage','signature']))
 and (not p_upload or (r.scelle_le is null and r.ouvert_par=auth.uid()
 and exists(select 1 from private.hc_edl_stockage_scope_v153 s where s.client_id=r.client_id and s.devis_id=r.devis_id and s.empreinte=r.empreinte and s.actif and s.expire_at>now()))))
$$;
-- La table storage.objects comporte une policy permissive globale ; protections RESTRICTIVES indispensables.
create policy hc_edl_stockage_anon_v153 on storage.objects as restrictive for all to anon using(bucket_id<>'edl-stockage-admin-v153') with check(bucket_id<>'edl-stockage-admin-v153');
create policy hc_edl_stockage_lecture_v153 on storage.objects for select to authenticated using(bucket_id='edl-stockage-admin-v153' and private.hc_edl_stockage_path_v153(name,false));
create policy hc_edl_stockage_lecture_guard_v153 on storage.objects as restrictive for select to authenticated using(bucket_id<>'edl-stockage-admin-v153' or private.hc_edl_stockage_path_v153(name,false));
create policy hc_edl_stockage_upload_v153 on storage.objects for insert to authenticated with check(bucket_id='edl-stockage-admin-v153' and private.hc_edl_stockage_path_v153(name,true));
create policy hc_edl_stockage_upload_guard_v153 on storage.objects as restrictive for insert to authenticated with check(bucket_id<>'edl-stockage-admin-v153' or private.hc_edl_stockage_path_v153(name,true));
create policy hc_edl_stockage_update_guard_v153 on storage.objects as restrictive for update to authenticated using(bucket_id<>'edl-stockage-admin-v153') with check(bucket_id<>'edl-stockage-admin-v153');
create policy hc_edl_stockage_delete_guard_v153 on storage.objects as restrictive for delete to authenticated using(bucket_id<>'edl-stockage-admin-v153');
-- Consultation privée : renvoie historique scellé d'abord, y compris si le dossier a changé.
create or replace function public.hc_edl_stockage_lire_v153(p_client uuid,p_event text) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare ctx jsonb; proofs jsonb; r private.hc_edl_stockage_v153%rowtype;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'ACCES_REFUSE' using errcode='42501';end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.scelle_le desc),'[]'::jsonb) into proofs from private.hc_edl_stockage_v153 x where client_id=p_client and evenement=p_event and scelle_le is not null;
 ctx:=private.hc_edl_stockage_context_v153(p_client,p_event);
 if ctx->>'code'='OK' then select * into r from private.hc_edl_stockage_v153 where devis_id=(ctx->>'devis_id')::uuid and empreinte=ctx->>'empreinte' and evenement=p_event;
 return jsonb_build_object('code','OK','contexte',ctx,'rapport',case when r.id is null then null else to_jsonb(r) end,'historique',proofs);end if;
 return jsonb_build_object('code',ctx->>'code','historique',proofs);
end $$;
create or replace function public.hc_edl_stockage_ouvrir_v153(p_client uuid,p_event text) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare ctx jsonb; r private.hc_edl_stockage_v153%rowtype;
begin
 ctx:=private.hc_edl_stockage_context_v153(p_client,p_event);
 if ctx->>'code' is distinct from 'OK' then return ctx;end if;
 if clock_timestamp()<(ctx->>'horaire')::timestamptz then return jsonb_build_object('code','PASSAGE_FUTUR');end if;
 -- Les nouvelles preuves ne réhabilitent pas des remises anciennes.
 if exists(select 1 from public.planning_passages_clients where evenement=p_event and cles_effectuees_le is not null)
 or exists(select 1 from public.planning_helixcar where preparation_id::text=p_event and cles_effectuees_le is not null)
 or exists(select 1 from public.planning_restitutions where preparation_id::text=split_part(p_event,':',1) and ((split_part(p_event,':',2)='retour_reception' and reception_effectuee_le is not null) or (split_part(p_event,':',2)='retour_remise' and remise_effectuee_le is not null))) then
 return jsonb_build_object('code','PASSAGE_HISTORIQUE');end if;
 if ctx->>'phase'='restitution' and not exists(select 1 from private.hc_edl_stockage_v153 where devis_id=(ctx->>'devis_id')::uuid and empreinte=ctx->>'empreinte' and vehicule=ctx->>'vehicule' and lot=ctx->>'lot' and phase='reception' and scelle_le is not null) then return jsonb_build_object('code','RECEPTION_A_CONTROLER');end if;
 insert into private.hc_edl_stockage_v153(client_id,devis_id,empreinte,evenement,vehicule,lot,phase,horaire,identite_vehicule,ouvert_par)
 values(p_client,(ctx->>'devis_id')::uuid,ctx->>'empreinte',p_event,ctx->>'vehicule',ctx->>'lot',ctx->>'phase',(ctx->>'horaire')::timestamptz,ctx->'identite_vehicule',auth.uid()) on conflict (devis_id,empreinte,evenement) do nothing;
 select * into r from private.hc_edl_stockage_v153 where devis_id=(ctx->>'devis_id')::uuid and empreinte=ctx->>'empreinte' and evenement=p_event;
 if r.scelle_le is not null then return jsonb_build_object('code','DEJA_SCELLE','rapport',to_jsonb(r));end if;
 if r.ouvert_par<>auth.uid() then return jsonb_build_object('code','BROUILLON_AUTRE_ADMIN');end if;
 return jsonb_build_object('code','OK','contexte',ctx,'rapport',to_jsonb(r),'slots',private.hc_edl_stockage_slots_v153());
end $$;
create or replace function public.hc_edl_stockage_sceller_v153(p_id uuid,p_donnees jsonb,p_photos jsonb) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare r private.hc_edl_stockage_v153%rowtype; ctx jsonb; slot text; chemin text; requis text[]; piece storage.objects%rowtype;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'ACCES_REFUSE' using errcode='42501';end if;
 select * into r from private.hc_edl_stockage_v153 where id=p_id;
 if not found or r.ouvert_par<>auth.uid() then return jsonb_build_object('code','INTROUVABLE');end if;
 ctx:=private.hc_edl_stockage_context_v153(r.client_id,r.evenement);
 if ctx->>'code' is distinct from 'OK' or ctx->>'empreinte'<>r.empreinte or ctx->>'devis_id'<>r.devis_id::text or ctx->'identite_vehicule'<>r.identite_vehicule or (ctx->>'horaire')::timestamptz<>r.horaire then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 select * into r from private.hc_edl_stockage_v153 where id=p_id for update;
 if r.scelle_le is not null then return jsonb_build_object('code','DEJA_SCELLE','rapport',to_jsonb(r));end if;
 if clock_timestamp()<r.horaire then return jsonb_build_object('code','PASSAGE_FUTUR');end if;
 if jsonb_typeof(p_donnees) is distinct from 'object' or length(p_donnees::text)>10000
 or exists(select 1 from jsonb_object_keys(p_donnees) k where k not in ('km','cles','etat','observations','carte_grise','personne','autorisation_verifiee','constat_physique','signature_mode','signature_motif'))
 or p_donnees->>'km' is null or p_donnees->>'km' !~ '^\d{1,7}$'
 or p_donnees->>'cles' is null or p_donnees->>'cles' !~ '^\d{1,2}$'
 or coalesce(p_donnees->>'etat','') not in ('sans_anomalie','anomalies')
 or (p_donnees->>'etat'='anomalies' and nullif(trim(p_donnees->>'observations'),'') is null)
 or coalesce(p_donnees->>'carte_grise','') not in ('original','copie','non_remise')
 or nullif(trim(p_donnees->>'personne'),'') is null or length(p_donnees->>'personne')>150
 or p_donnees->>'autorisation_verifiee' is distinct from 'true'
 or p_donnees->>'constat_physique' is distinct from 'true'
 or coalesce(p_donnees->>'signature_mode','') not in ('specimen','refus','absence')
 or (p_donnees->>'signature_mode'<>'specimen' and nullif(trim(p_donnees->>'signature_motif'),'') is null)
 or jsonb_typeof(p_photos) is distinct from 'object' then return jsonb_build_object('code','DONNEES_INCOMPLETES');end if;
 requis:=private.hc_edl_stockage_slots_v153();
 if p_donnees->>'carte_grise'<>'non_remise' then requis:=requis||array['carte_grise'];end if;
 if p_donnees->>'etat'='anomalies' then requis:=requis||array['dommage'];end if;
 if p_donnees->>'signature_mode'='specimen' then requis:=requis||array['signature'];end if;
 if (select count(*) from jsonb_object_keys(p_photos))<>cardinality(requis) then return jsonb_build_object('code','PHOTOS_INCOMPLETES');end if;
 foreach slot in array requis loop
 chemin:=p_photos->>slot;
 if chemin is null or chemin !~ ('^'||r.id::text||'/'||slot||'-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\.(jpg|png)$') or not private.hc_edl_stockage_path_v153(chemin,true) then return jsonb_build_object('code','PHOTO_INVALIDE','slot',slot);end if;
 select * into piece from storage.objects where bucket_id='edl-stockage-admin-v153' and name=chemin;
 if not found or piece.created_at<r.ouvert_le or coalesce(piece.metadata->>'mimetype','') not in ('image/jpeg','image/png') or coalesce(piece.metadata->>'size','') !~ '^\d+$' or (piece.metadata->>'size')::bigint not between 50 and 7500000 then return jsonb_build_object('code','PHOTO_ABSENTE','slot',slot);end if;
 end loop;
 if r.phase='restitution' and not exists(select 1 from private.hc_edl_stockage_v153 pre where pre.devis_id=r.devis_id and pre.empreinte=r.empreinte and pre.vehicule=r.vehicule and pre.lot=r.lot and pre.phase='reception' and pre.scelle_le is not null and pre.identite_vehicule=r.identite_vehicule and (pre.donnees->>'km')::int <= (p_donnees->>'km')::int) then return jsonb_build_object('code','RECEPTION_A_CONTROLER');end if;
 update private.hc_edl_stockage_v153 set scelle_le=clock_timestamp(),scelle_par=auth.uid(),donnees=p_donnees,photos=p_photos where id=p_id returning * into r;
 return jsonb_build_object('code','SCELLE','rapport',to_jsonb(r));
end $$;
-- Le scope fermé ne supprime pas l'obligation déjà déclarée : garde permanente pour ce devis.
create or replace function private.hc_edl_stockage_exiger_v153(p_client uuid,p_event text) returns void
 language plpgsql security definer set search_path='' as $$
declare s private.hc_edl_stockage_scope_v153%rowtype; r private.hc_edl_stockage_v153%rowtype; ctx jsonb;
begin
 select * into s from private.hc_edl_stockage_scope_v153 where client_id=p_client;
 if not found then return;end if;
 if auth.uid() is null or not public.est_admin() then raise exception 'ACCES_REFUSE' using errcode='42501';end if;
 ctx:=private.hc_edl_stockage_context_v153(p_client,p_event);
 if ctx->>'code' is distinct from 'OK' then raise exception 'EDL_STOCKAGE_NON_AUTORISE';end if;
 select * into r from private.hc_edl_stockage_v153 where client_id=p_client and evenement=p_event and devis_id=s.devis_id and empreinte=s.empreinte and scelle_le is not null;
 if not found or clock_timestamp()<r.horaire or r.horaire is distinct from (ctx->>'horaire')::timestamptz then raise exception 'EDL_STOCKAGE_OBLIGATOIRE';end if;
end $$;
create or replace function private.hc_edl_stockage_guard_cles_v153() returns trigger
 language plpgsql security definer set search_path='' as $$
declare p public.preparations_missions%rowtype;
begin
 -- Aucune nouvelle exigence pour les autres dossiers, aucune mutation des archives.
 if tg_table_name='planning_passages_clients' then
 if new.cles_effectuees_le is not null and coalesce(new.cles_reponse,true)
 and (tg_op='INSERT' or new.cles_effectuees_le is distinct from old.cles_effectuees_le or coalesce(old.cles_reponse,true) is false) then
 perform private.hc_edl_stockage_exiger_v153(new.client_id,new.evenement);end if;
 elsif tg_table_name='planning_helixcar' then
 if new.cles_effectuees_le is not null and coalesce(new.cles_reponse,true)
 and (tg_op='INSERT' or new.cles_effectuees_le is distinct from old.cles_effectuees_le or coalesce(old.cles_reponse,true) is false) then
 select * into p from public.preparations_missions where id=new.preparation_id;
 if found then perform private.hc_edl_stockage_exiger_v153(p.client_id,p.id::text);end if;end if;
 else
 select * into p from public.preparations_missions where id=new.preparation_id;
 if found then
 if new.reception_effectuee_le is not null and coalesce(new.reception_reponse,true) and (tg_op='INSERT' or new.reception_effectuee_le is distinct from old.reception_effectuee_le or coalesce(old.reception_reponse,true) is false) then perform private.hc_edl_stockage_exiger_v153(p.client_id,p.id::text||':retour_reception');end if;
 if new.remise_effectuee_le is not null and coalesce(new.remise_reponse,true) and (tg_op='INSERT' or new.remise_effectuee_le is distinct from old.remise_effectuee_le or coalesce(old.remise_reponse,true) is false) then perform private.hc_edl_stockage_exiger_v153(p.client_id,p.id::text||':retour_remise');end if;
 end if;end if;
 return new;
end $$;
create trigger hc_edl_stockage_passages_v153 before insert or update on public.planning_passages_clients for each row execute function private.hc_edl_stockage_guard_cles_v153();
create trigger hc_edl_stockage_planning_v153 before insert or update on public.planning_helixcar for each row execute function private.hc_edl_stockage_guard_cles_v153();
create trigger hc_edl_stockage_retours_v153 before insert or update on public.planning_restitutions for each row execute function private.hc_edl_stockage_guard_cles_v153();
revoke all on function private.hc_edl_stockage_slots_v153(),private.hc_edl_stockage_context_v153(uuid,text),private.hc_edl_stockage_path_v153(text,boolean),private.hc_edl_stockage_exiger_v153(uuid,text),private.hc_edl_stockage_guard_cles_v153() from public,anon,authenticated;
grant execute on function private.hc_edl_stockage_path_v153(text,boolean) to authenticated;
revoke all on function public.hc_edl_stockage_lire_v153(uuid,text),public.hc_edl_stockage_ouvrir_v153(uuid,text),public.hc_edl_stockage_sceller_v153(uuid,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.hc_edl_stockage_lire_v153(uuid,text),public.hc_edl_stockage_ouvrir_v153(uuid,text),public.hc_edl_stockage_sceller_v153(uuid,jsonb,jsonb) to authenticated;

create or replace function public.hc_edl_stockage_pilotes_v153() returns uuid[]
 language sql stable security definer set search_path='' as $$
 select case when auth.uid() is not null and public.est_admin() then
 coalesce((select array_agg(client_id) from private.hc_edl_stockage_scope_v153 where actif and expire_at>now() or exists(select 1 from private.hc_edl_stockage_v153 r where r.client_id=hc_edl_stockage_scope_v153.client_id and r.scelle_le is not null)),array[]::uuid[])
 else array[]::uuid[] end $$;
revoke all on function public.hc_edl_stockage_pilotes_v153() from public,anon,authenticated;
grant execute on function public.hc_edl_stockage_pilotes_v153() to authenticated;
