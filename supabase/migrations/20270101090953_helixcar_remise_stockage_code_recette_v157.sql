-- CANDIDAT V154 : code de remise client de stockage, uniquement sur scope QA privé et après EDL V153.
-- N'applique aucun tarif, ne crédite aucune fidélité, ne clôture pas de devis ; aucun mail/SMS.
create table private.hc_remise_stockage_scope_v154(
 client_id uuid not null references public.clients(id), devis_id uuid not null references public.devis(id),
 empreinte text not null, evenement text not null, expire_at timestamptz not null, actif boolean not null default false,
 primary key(client_id,evenement), check(evenement <> '')
);
create table private.hc_remise_stockage_pepper_v154(
 singleton boolean primary key default true check(singleton), secret text not null
);
insert into private.hc_remise_stockage_pepper_v154(singleton,secret)
 values(true,gen_random_uuid()::text||gen_random_uuid()::text);
create table private.hc_remise_stockage_mandats_v154(
 id uuid primary key default gen_random_uuid(), client_id uuid not null references public.clients(id),
 devis_id uuid not null references public.devis(id), empreinte text not null, evenement text not null, vehicule text not null,
 titulaire uuid not null, nom_tiers text not null, declaration text not null check(declaration='SPECIMEN-V1'),
 autorise_le timestamptz not null default clock_timestamp(), revoque_le timestamptz,
 check(length(nom_tiers) between 2 and 150)
);
create unique index hc_remise_stockage_mandat_actif_v154 on private.hc_remise_stockage_mandats_v154(client_id,evenement,devis_id,empreinte) where revoque_le is null;
create table private.hc_remise_stockage_codes_v154(
 id uuid primary key, client_id uuid not null references public.clients(id), devis_id uuid not null references public.devis(id),
 empreinte text not null, evenement text not null, vehicule text not null, horaire timestamptz not null,
 edl_id uuid not null references private.hc_edl_stockage_v153(id),
 titulaire uuid not null, genere_par uuid not null, genere_le timestamptz not null, expire_le timestamptz not null,
 beneficiaire text not null check(beneficiaire in ('titulaire','tiers')), nom_present text not null,
 piece_identite_type text not null check(piece_identite_type in ('cni','passeport','permis','autre')),
 mandat_id uuid references private.hc_remise_stockage_mandats_v154(id), empreinte_code bytea not null,
 tentatives integer not null default 0 check(tentatives between 0 and 5), dernier_essai_le timestamptz,
 revoque_le timestamptz, consomme_le timestamptz, consomme_par uuid,
 check(expire_le>genere_le), check((beneficiaire='tiers')=(mandat_id is not null)),
 check((consomme_le is null)=(consomme_par is null)),
 check(consomme_le is null or (consomme_le>=genere_le and consomme_le<=expire_le and consomme_par=titulaire and revoque_le is null))
);
create index hc_remise_stockage_codes_event_v154 on private.hc_remise_stockage_codes_v154(client_id,evenement,devis_id,empreinte,genere_le desc);
-- une preuve de consommation max par version, et une seule génération ouverte à la fois
create unique index hc_remise_stockage_code_ouvert_v154 on private.hc_remise_stockage_codes_v154(client_id,evenement,devis_id,empreinte) where consomme_le is null and revoque_le is null;
create unique index hc_remise_stockage_code_consomme_v154 on private.hc_remise_stockage_codes_v154(client_id,evenement,devis_id,empreinte) where consomme_le is not null;
alter table private.hc_remise_stockage_scope_v154 enable row level security;
alter table private.hc_remise_stockage_pepper_v154 enable row level security;
alter table private.hc_remise_stockage_mandats_v154 enable row level security;
alter table private.hc_remise_stockage_codes_v154 enable row level security;
revoke all on private.hc_remise_stockage_scope_v154,private.hc_remise_stockage_pepper_v154,
 private.hc_remise_stockage_mandats_v154,private.hc_remise_stockage_codes_v154 from public,anon,authenticated;
create or replace function private.hc_remise_stockage_nom_v154(p_nom text) returns text
 language sql immutable set search_path='' as $$select lower(regexp_replace(trim(coalesce(p_nom,'')),'[[:space:]]+',' ','g'))$$;
create or replace function private.hc_remise_stockage_hash_v154(p_id uuid,p_code text) returns bytea
 language sql stable security definer set search_path='' as $$
 select sha256(convert_to(secret||':'||p_id::text||':'||p_code,'UTF8')) from private.hc_remise_stockage_pepper_v154 where singleton
$$;
create or replace function private.hc_remise_stockage_lock_v154(p_client uuid,p_event text) returns void
 language sql set search_path='' as $$select pg_advisory_xact_lock(hashtextextended('stockage-remise-v154:'||p_client::text||':'||p_event,0))$$;
-- Résolution propriétaire/admin sans changement d'identité ni contournement de auth.uid.
-- Recalcule exactement l'empreinte actuelle de préparation; privé, aucune donnée du contexte exposée au client.
create or replace function private.hc_remise_stockage_context_v154(p_client uuid,p_event text,p_admin boolean) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare s private.hc_remise_stockage_scope_v154%rowtype; edscope private.hc_edl_stockage_scope_v153%rowtype;
 c public.clients%rowtype; d public.devis%rowtype; infos jsonb; vs jsonb; source jsonb; empreinte_source text; signature text;
 p public.preparations_missions%rowtype; v jsonb; vid text; civil text; at_time timestamptz; car jsonb; m jsonb;
begin
 if auth.uid() is null or (p_admin and not public.est_admin()) then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 select * into c from public.clients where id=p_client for update;
 if not found or (not p_admin and c.auth_user_id is distinct from auth.uid()) then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 select * into s from private.hc_remise_stockage_scope_v154 where client_id=p_client and evenement=p_event and actif and expire_at>clock_timestamp();
 if not found or c.auth_user_id is null or coalesce(lower(c.email),'') !~ '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$' or coalesce(c.statut,'') in ('annule','annulee') then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 select * into edscope from private.hc_edl_stockage_scope_v153 where client_id=p_client and devis_id=s.devis_id and empreinte=s.empreinte and actif and expire_at>clock_timestamp();
 if not found then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 select * into d from public.devis where client_id=p_client order by date_generation desc nulls last,id desc limit 1 for share;
 if not found or d.id<>s.devis_id or d.statut is distinct from 'accepte' or d.paiement_statut is distinct from 'paye' or d.annule_le is not null or d.expire_le is not null
 or (d.version is not null and d.version_acceptee is not null and d.version<>d.version_acceptee)
 or private.hc_mode_paiement_devis(d.id) is distinct from 'recette' then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 select coalesce(jsonb_agg(to_jsonb(i) order by i.cle),'[]') into infos from public.informations_demande(c.id) i;
 if jsonb_array_length(infos)=0 or exists(select 1 from jsonb_array_elements(infos) i where coalesce(i->>'statut','') not in ('fournie','validee')) then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 select coalesce(jsonb_agg(case when vv.restit_recuperation_client then to_jsonb(vv) else to_jsonb(vv)-'restit_recuperation_client' end order by position,id),'[]') into vs from public.vehicules vv where dossier_id=c.id;
 source:=jsonb_build_object('client',to_jsonb(c)-'vue_admin_at'-'informations_confirmees_le'-'activite_demande_le','vehicules',vs,'devis_id',to_jsonb(d.id),'point_remise','12 rue de l’Université, 93160 Noisy-le-Grand');
 empreinte_source:=md5(source::text);
 signature:=md5(jsonb_build_object('dossier',empreinte_source,'devis',d.id,'version',d.version,'version_acceptee',d.version_acceptee,'prix',d.prix,'paiement',d.paiement_confirme_le,'informations',infos)::text);
 if signature<>s.empreinte or not exists(select 1 from private.validations_preparation_dossiers a where a.client_id=c.id and a.devis_id=d.id and a.empreinte=signature) then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 if jsonb_array_length(vs)=0 then
 if coalesce(c.nb_vehicules,c.stockage_nb_vehicules,1)<>1 then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 vs:=jsonb_build_array(to_jsonb(c)||jsonb_build_object('id','principal'));end if;
 if jsonb_array_length(vs)<>coalesce(c.nb_vehicules,c.stockage_nb_vehicules,jsonb_array_length(vs)) then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 if p_event ~ '^client:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}:(principal|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}):apres_stockage$' then
 if c.type_service is distinct from 'stockage' or split_part(p_event,':',2)<>c.id::text then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 vid:=split_part(p_event,':',3);select value into v from jsonb_array_elements(vs) where value->>'id'=vid;
 if not found or ((coalesce(v->>'livraison_apres_stockage','false')='false') and (coalesce(v->>'livraison_apres_stockage','')='false' or coalesce(c.stockage_sortie,'') in ('recuperation_client','client'))) is not true then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 civil:=c.stockage_date_fin::text||'T'||left(case when jsonb_array_length(vs)>1 then v->>'heure_recuperation_client' else c.stockage_heure_sortie::text end,5);
 car:=jsonb_build_object('modele',v->>'marque_modele','plaque',v->>'immatriculation','vin',v->>'vin');
 -- L'action historique de clés ne doit pas être rejouée ou réinterprétée.
 elsif p_event ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}:retour_remise$' then
 select * into p from public.preparations_missions where id=split_part(p_event,':',1)::uuid and client_id=c.id and devis_id=d.id;
 if not found or p.empreinte is distinct from empreinte_source or jsonb_typeof(p.plan->'retour_helixcar') is distinct from 'object' or coalesce(p.plan->'retour_helixcar'->>'transfert','false')='true' or coalesce(p.plan->'mission'->>'restitution','false')<>'true'
 or exists(select 1 from public.missions where id=p.mission_id and statut in ('annule','annulee')) then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 vid:=coalesce(p.plan->>'vehicule_id','principal');
 if not exists(select 1 from jsonb_array_elements(vs) where value->>'id'=vid) then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 civil:=p.plan->>'retour_remise';m:=p.plan->'mission';
 car:=jsonb_build_object('modele',m->>'restit_marque_modele','plaque',m->>'restit_immatriculation','vin',m->>'restit_vin');
 else return jsonb_build_object('code','NON_DISPONIBLE');end if;
 if civil is null or civil !~ '^\d{4}-\d{2}-\d{2}[T ]([01]\d|2[0-3]):[0-5]\d(:[0-5]\d(\.\d+)?)?$'
 or nullif(trim(car->>'modele'),'') is null or nullif(trim(car->>'plaque'),'') is null or nullif(trim(car->>'vin'),'') is null then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 begin at_time:=civil::timestamp at time zone 'Europe/Paris';exception when others then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end;
 return jsonb_build_object('code','OK','client_id',c.id,'devis_id',d.id,'empreinte',signature,'evenement',p_event,
 'vehicule',vid,'horaire',at_time,'identite_vehicule',car,'reference',c.numero_client,'titulaire',c.auth_user_id,'nom_titulaire',concat_ws(' ',c.prenom,c.nom),
 'passage_historique',case when p_event like 'client:%' then exists(select 1 from public.planning_passages_clients k where k.evenement=p_event and k.client_id=c.id and k.cles_effectuees_le is not null)
 else exists(select 1 from public.planning_restitutions k where k.preparation_id=p.id and k.remise_effectuee_le is not null) end);
end $$;
create or replace function private.hc_remise_stockage_edl_v154(ctx jsonb,p_nom text) returns uuid
 language sql stable security definer set search_path='' as $$
 select r.id from private.hc_edl_stockage_v153 r where r.client_id=(ctx->>'client_id')::uuid and r.devis_id=(ctx->>'devis_id')::uuid and r.empreinte=ctx->>'empreinte' and r.evenement=ctx->>'evenement'
 and r.vehicule=ctx->>'vehicule' and r.phase='restitution' and r.horaire=(ctx->>'horaire')::timestamptz and r.identite_vehicule=ctx->'identite_vehicule'
 and r.scelle_le is not null and r.donnees->>'autorisation_verifiee'='true' and r.donnees->>'constat_physique'='true'
 and private.hc_remise_stockage_nom_v154(r.donnees->>'personne')=private.hc_remise_stockage_nom_v154(p_nom)
$$;

create or replace function private.hc_remise_stockage_historique_v154(p_client uuid,p_event text,p_admin boolean) returns jsonb
 language plpgsql stable security definer set search_path='' as $$
declare c public.clients%rowtype; g private.hc_remise_stockage_codes_v154%rowtype;
begin
 if auth.uid() is null or (p_admin and not public.est_admin()) then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 select * into c from public.clients where id=p_client;
 if not found or (not p_admin and c.auth_user_id is distinct from auth.uid()) then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 select * into g from private.hc_remise_stockage_codes_v154 where client_id=p_client and evenement=p_event and consomme_le is not null and (p_admin or consomme_par=auth.uid()) order by consomme_le desc limit 1;
 if not found then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 return jsonb_build_object('code','OK','etat','CONFIRME','archive',true,'client_id',p_client,'evenement',p_event,'vehicule',g.vehicule,'reference',c.numero_client,'horaire',g.horaire,'confirme_le',g.consomme_le,'preuve',jsonb_build_object('id',g.id,'beneficiaire',g.beneficiaire,'confirme_le',g.consomme_le,'role','client_authentifie'))
 ||case when p_admin then jsonb_build_object('nom_present',g.nom_present,'piece_identite_type',g.piece_identite_type,'edl_id',g.edl_id,'mandat_id',g.mandat_id,'genere_par',g.genere_par,'genere_le',g.genere_le,'consomme_par',g.consomme_par) else '{}'::jsonb end;
end $$;

-- Projection contrôlée (le hash, le pepper et le code ne sont jamais renvoyés).
create or replace function private.hc_remise_stockage_resume_v154(p_client uuid,p_event text,p_admin boolean) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare ctx jsonb; g private.hc_remise_stockage_codes_v154%rowtype; m private.hc_remise_stockage_mandats_v154%rowtype; etat text;
begin
 ctx:=private.hc_remise_stockage_context_v154(p_client,p_event,p_admin);if ctx->>'code' is distinct from 'OK' then return private.hc_remise_stockage_historique_v154(p_client,p_event,p_admin);end if;
 select * into g from private.hc_remise_stockage_codes_v154 where client_id=p_client and evenement=p_event and devis_id=(ctx->>'devis_id')::uuid and empreinte=ctx->>'empreinte' order by genere_le desc limit 1;
 select * into m from private.hc_remise_stockage_mandats_v154 where client_id=p_client and evenement=p_event and devis_id=(ctx->>'devis_id')::uuid and empreinte=ctx->>'empreinte' and revoque_le is null;
 etat:=case when g.consomme_le is not null then 'CONFIRME' when ctx->>'passage_historique'='true' then 'HISTORIQUE' when g.id is null or g.revoque_le is not null then 'A_GENERER' when g.tentatives>=5 then 'BLOQUE' when g.expire_le<=clock_timestamp() then 'EXPIRE' else 'A_SAISIR' end;
 return jsonb_build_object('code','OK','etat',etat,'client_id',p_client,'evenement',p_event,'vehicule',ctx->>'vehicule','reference',ctx->>'reference','horaire',ctx->>'horaire','modele',ctx->'identite_vehicule'->>'modele','plaque',ctx->'identite_vehicule'->>'plaque',
 'expire_le',g.expire_le,'confirme_le',g.consomme_le,'mandat',case when m.id is null then null else jsonb_build_object('id',m.id,'nom',m.nom_tiers,'autorise_le',m.autorise_le) end,
 'preuve',case when g.consomme_le is null then null else jsonb_build_object('id',g.id,'beneficiaire',g.beneficiaire,'confirme_le',g.consomme_le,'role','client_authentifie') end)
 ||case when p_admin then jsonb_build_object('titulaire_nom',ctx->>'nom_titulaire','nom_present',g.nom_present,'piece_identite_type',g.piece_identite_type,'edl_id',g.edl_id,'mandat_id',g.mandat_id,'genere_par',g.genere_par,'genere_le',g.genere_le,'consomme_par',g.consomme_par) else '{}'::jsonb end;
end $$;
-- L'autorisation préalable est déclarée par le titulaire authentifié; recette, sans signature contractuelle.
create or replace function public.hc_remise_stockage_mandater_v154(p_client uuid,p_event text,p_nom text,p_atteste boolean) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare ctx jsonb; m private.hc_remise_stockage_mandats_v154%rowtype; n timestamptz:=clock_timestamp();
begin
 if auth.uid() is null or p_atteste is not true or length(trim(coalesce(p_nom,''))) not between 2 and 150 then return jsonb_build_object('code','MANDAT_INCOMPLET');end if;
 perform private.hc_remise_stockage_lock_v154(p_client,p_event);
 ctx:=private.hc_remise_stockage_context_v154(p_client,p_event,false);
 if ctx->>'code' is distinct from 'OK' then return ctx;end if;
 if ctx->>'passage_historique'='true' or exists(select 1 from private.hc_remise_stockage_codes_v154 where client_id=p_client and evenement=p_event and devis_id=(ctx->>'devis_id')::uuid and empreinte=ctx->>'empreinte' and consomme_le is not null) then return jsonb_build_object('code','DEJA_CONFIRME');end if;
 if private.hc_remise_stockage_nom_v154(p_nom)=private.hc_remise_stockage_nom_v154(ctx->>'nom_titulaire') then return jsonb_build_object('code','TITULAIRE_SANS_MANDAT');end if;
 select * into m from private.hc_remise_stockage_mandats_v154 where client_id=p_client and evenement=p_event and devis_id=(ctx->>'devis_id')::uuid and empreinte=ctx->>'empreinte' and revoque_le is null;
 if found and private.hc_remise_stockage_nom_v154(m.nom_tiers)=private.hc_remise_stockage_nom_v154(p_nom) then return jsonb_build_object('code','DEJA_MANDATE','mandat_id',m.id);end if;
 update private.hc_remise_stockage_codes_v154 set revoque_le=n where client_id=p_client and evenement=p_event and consomme_le is null and revoque_le is null;
 update private.hc_remise_stockage_mandats_v154 set revoque_le=n where client_id=p_client and evenement=p_event and revoque_le is null;
 insert into private.hc_remise_stockage_mandats_v154(client_id,devis_id,empreinte,evenement,vehicule,titulaire,nom_tiers,declaration,autorise_le)
 values(p_client,(ctx->>'devis_id')::uuid,ctx->>'empreinte',p_event,ctx->>'vehicule',auth.uid(),trim(p_nom),'SPECIMEN-V1',n) returning * into m;
 return jsonb_build_object('code','MANDAT_ENREGISTRE','mandat_id',m.id);
end $$;
create or replace function public.hc_remise_stockage_revoquer_v154(p_client uuid,p_event text) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare ctx jsonb; n timestamptz:=clock_timestamp();
begin
 perform private.hc_remise_stockage_lock_v154(p_client,p_event);ctx:=private.hc_remise_stockage_context_v154(p_client,p_event,false);
 if ctx->>'code' is distinct from 'OK' then return ctx;end if;
 if ctx->>'passage_historique'='true' or exists(select 1 from private.hc_remise_stockage_codes_v154 where client_id=p_client and evenement=p_event and consomme_le is not null) then return jsonb_build_object('code','DEJA_CONFIRME');end if;
 update private.hc_remise_stockage_codes_v154 set revoque_le=n where client_id=p_client and evenement=p_event and consomme_le is null and revoque_le is null;
 update private.hc_remise_stockage_mandats_v154 set revoque_le=n where client_id=p_client and evenement=p_event and revoque_le is null;
 return jsonb_build_object('code','REVOQUE');
end $$;
-- Admin : à la présence physique, après le constat scellé, identité vérifiée et mandat préalable s'il y a un tiers.
create or replace function public.hc_remise_stockage_generer_v154(p_client uuid,p_event text,p_beneficiaire text,p_nom_present text,p_piece_type text,p_identite_verifiee boolean,p_presence boolean,p_mandat uuid default null) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare ctx jsonb; g private.hc_remise_stockage_codes_v154%rowtype; m private.hc_remise_stockage_mandats_v154%rowtype; ed uuid; n timestamptz; u uuid:=gen_random_uuid(); code text; expiration timestamptz;
begin
 if auth.uid() is null or not public.est_admin() then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 perform private.hc_remise_stockage_lock_v154(p_client,p_event);ctx:=private.hc_remise_stockage_context_v154(p_client,p_event,true);n:=clock_timestamp();
 if ctx->>'code' is distinct from 'OK' then return ctx;end if;
 if ctx->>'passage_historique'='true' or exists(select 1 from private.hc_remise_stockage_codes_v154 where client_id=p_client and evenement=p_event and consomme_le is not null) then return jsonb_build_object('code','DEJA_CONFIRME');end if;
 if n<(ctx->>'horaire')::timestamptz then return jsonb_build_object('code','PASSAGE_FUTUR');end if;
 if p_identite_verifiee is not true or p_presence is not true or coalesce(p_beneficiaire,'') not in ('titulaire','tiers') or coalesce(p_piece_type,'') not in ('cni','passeport','permis','autre') or length(trim(coalesce(p_nom_present,''))) not between 2 and 150 then return jsonb_build_object('code','IDENTITE_A_VERIFIER');end if;
 if p_beneficiaire='titulaire' then
 if p_mandat is not null or private.hc_remise_stockage_nom_v154(ctx->>'nom_titulaire')<>private.hc_remise_stockage_nom_v154(p_nom_present) then return jsonb_build_object('code','IDENTITE_A_VERIFIER');end if;
 else
 select * into m from private.hc_remise_stockage_mandats_v154 where id=p_mandat and titulaire=(ctx->>'titulaire')::uuid and client_id=p_client and devis_id=(ctx->>'devis_id')::uuid and empreinte=ctx->>'empreinte' and vehicule=ctx->>'vehicule' and evenement=p_event and revoque_le is null and autorise_le<n;
 if not found or private.hc_remise_stockage_nom_v154(m.nom_tiers)<>private.hc_remise_stockage_nom_v154(p_nom_present) then return jsonb_build_object('code','MANDAT_ABSENT');end if;
 end if;
 ed:=private.hc_remise_stockage_edl_v154(ctx,p_nom_present);if ed is null then return jsonb_build_object('code','EDL_A_SCELLER');end if;
 if exists(select 1 from private.hc_remise_stockage_codes_v154 where client_id=p_client and evenement=p_event and genere_le>n-interval '30 seconds') then return jsonb_build_object('code','ATTENDRE');end if;
 if (select count(*) from private.hc_remise_stockage_codes_v154 where client_id=p_client and evenement=p_event and genere_le>n-interval '1 hour')>=3 then return jsonb_build_object('code','LIMITE_GENERATION');end if;
 expiration:=least(n+interval '10 minutes',(select expire_at from private.hc_remise_stockage_scope_v154 where client_id=p_client and evenement=p_event),(select expire_at from private.hc_edl_stockage_scope_v153 where client_id=p_client));
 if expiration<=n then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 -- gen_random_uuid fournit des octets aléatoires; 8 chiffres, zéro initial conservé.
 code:=lpad(mod(('x'||left(replace(gen_random_uuid()::text,'-',''),8))::bit(32)::bigint,100000000)::text,8,'0');
 update private.hc_remise_stockage_codes_v154 set revoque_le=n where client_id=p_client and evenement=p_event and consomme_le is null and revoque_le is null;
 insert into private.hc_remise_stockage_codes_v154(id,client_id,devis_id,empreinte,evenement,vehicule,horaire,edl_id,titulaire,genere_par,genere_le,expire_le,beneficiaire,nom_present,piece_identite_type,mandat_id,empreinte_code)
 values(u,p_client,(ctx->>'devis_id')::uuid,ctx->>'empreinte',p_event,ctx->>'vehicule',(ctx->>'horaire')::timestamptz,ed,(ctx->>'titulaire')::uuid,auth.uid(),n,expiration,p_beneficiaire,trim(p_nom_present),p_piece_type,p_mandat,private.hc_remise_stockage_hash_v154(u,code)) returning * into g;
 -- La valeur en clair n'est disponible qu'ici, une fois, à l'admin authentifié. Aucun stockage clair.
 return jsonb_build_object('code','GENERE','code_unique',code,'expire_le',g.expire_le);
end $$;
create or replace function public.hc_remise_stockage_saisir_v154(p_client uuid,p_event text,p_code text) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare ctx jsonb; g private.hc_remise_stockage_codes_v154%rowtype; n timestamptz;
begin
 if auth.uid() is null then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 perform private.hc_remise_stockage_lock_v154(p_client,p_event);ctx:=private.hc_remise_stockage_context_v154(p_client,p_event,false);
 if ctx->>'code' is distinct from 'OK' then return ctx;end if;
 select * into g from private.hc_remise_stockage_codes_v154 where client_id=p_client and evenement=p_event and devis_id=(ctx->>'devis_id')::uuid and empreinte=ctx->>'empreinte' and titulaire=auth.uid() order by genere_le desc limit 1 for update;
 n:=clock_timestamp();
 if not found then return jsonb_build_object('code','NON_DISPONIBLE');end if;
 if g.consomme_le is not null then return jsonb_build_object('code','DEJA_CONFIRME','confirme_le',g.consomme_le,'preuve_id',g.id);end if;
 if g.revoque_le is not null or n>=g.expire_le then return jsonb_build_object('code','EXPIRE');end if;
 if g.tentatives>=5 then return jsonb_build_object('code','BLOQUE');end if;
 if n<g.horaire or g.horaire is distinct from (ctx->>'horaire')::timestamptz or ctx->>'passage_historique'='true' or private.hc_remise_stockage_edl_v154(ctx,g.nom_present) is distinct from g.edl_id then return jsonb_build_object('code','DOSSIER_A_REVALIDER');end if;
 if g.beneficiaire='tiers' and not exists(select 1 from private.hc_remise_stockage_mandats_v154 m where m.id=g.mandat_id and m.client_id=g.client_id and m.devis_id=g.devis_id and m.empreinte=g.empreinte and m.vehicule=g.vehicule and m.evenement=g.evenement and m.titulaire=g.titulaire and m.revoque_le is null and m.autorise_le<g.genere_le and private.hc_remise_stockage_nom_v154(m.nom_tiers)=private.hc_remise_stockage_nom_v154(g.nom_present)) then return jsonb_build_object('code','MANDAT_ABSENT');end if;
 if coalesce(p_code,'') !~ '^\d{8}$' then return jsonb_build_object('code','FORMAT_INVALIDE');end if;
 if g.empreinte_code is distinct from private.hc_remise_stockage_hash_v154(g.id,p_code) then
 update private.hc_remise_stockage_codes_v154 set tentatives=tentatives+1,dernier_essai_le=n where id=g.id returning * into g;
 return jsonb_build_object('code',case when g.tentatives>=5 then 'BLOQUE' else 'INCORRECT' end,'essais_restants',5-g.tentatives);end if;
 -- Confirmation réelle des clés PAR LE CLIENT : preuve immuable horodatée. Ne touche aucune autre table.
 update private.hc_remise_stockage_codes_v154 set consomme_le=n,consomme_par=auth.uid(),dernier_essai_le=n where id=g.id returning * into g;
 return jsonb_build_object('code','CONFIRME','confirme_le',g.consomme_le,'preuve_id',g.id);
end $$;
-- Deux projections autorisées, pas de lecture d'EDL pour le client.
create or replace function public.hc_remise_stockage_client_v154() returns jsonb
 language plpgsql security definer set search_path='' as $$
declare s record; r jsonb; res jsonb:='[]';
begin
 if auth.uid() is null then return res;end if;
 for s in select x.* from private.hc_remise_stockage_scope_v154 x join public.clients c on c.id=x.client_id where c.auth_user_id=auth.uid() and ((x.actif and x.expire_at>now()) or exists(select 1 from private.hc_remise_stockage_codes_v154 g where g.client_id=x.client_id and g.evenement=x.evenement and g.consomme_par=auth.uid() and g.consomme_le is not null)) order by x.client_id,x.evenement loop
 r:=private.hc_remise_stockage_resume_v154(s.client_id,s.evenement,false);if r->>'code'='OK' then res:=res||jsonb_build_array(r);end if;end loop;
 return res;
end $$;
create or replace function public.hc_remise_stockage_admin_v154() returns jsonb
 language plpgsql security definer set search_path='' as $$
declare s record; r jsonb; res jsonb:='[]';
begin
 if auth.uid() is null or not public.est_admin() then return res;end if;
 for s in select * from private.hc_remise_stockage_scope_v154 x where (x.actif and x.expire_at>now()) or exists(select 1 from private.hc_remise_stockage_codes_v154 g where g.client_id=x.client_id and g.evenement=x.evenement and g.consomme_le is not null) order by client_id,evenement loop
 r:=private.hc_remise_stockage_resume_v154(s.client_id,s.evenement,true);if r->>'code'='OK' then res:=res||jsonb_build_array(r);end if;end loop;
 return res;
end $$;
-- Garde du flux de finalisation existant, sans retoucher V97/fidélité. Le reçu code doit déjà exister.
create or replace function private.hc_remise_stockage_exiger_v154(p_client uuid,p_event text) returns void
 language plpgsql security definer set search_path='' as $$
declare ctx jsonb; g private.hc_remise_stockage_codes_v154%rowtype;
begin
 if not exists(select 1 from private.hc_remise_stockage_scope_v154 where client_id=p_client and evenement=p_event) then return;end if;
 ctx:=private.hc_remise_stockage_context_v154(p_client,p_event,true);
 if ctx->>'code' is distinct from 'OK' then raise exception 'REMISE_CODE_NON_AUTORISEE';end if;
 select * into g from private.hc_remise_stockage_codes_v154 where client_id=p_client and evenement=p_event and devis_id=(ctx->>'devis_id')::uuid and empreinte=ctx->>'empreinte' and consomme_le is not null and consomme_par=(ctx->>'titulaire')::uuid;
 if not found or g.edl_id is distinct from private.hc_remise_stockage_edl_v154(ctx,g.nom_present) then raise exception 'REMISE_CODE_OBLIGATOIRE';end if;
end $$;
create or replace function private.hc_remise_stockage_guard_cles_v154() returns trigger
 language plpgsql security definer set search_path='' as $$
declare p public.preparations_missions%rowtype;
begin
 if tg_table_name='planning_passages_clients' then
 if new.cles_effectuees_le is not null and coalesce(new.cles_reponse,true) and (tg_op='INSERT' or new.cles_effectuees_le is distinct from old.cles_effectuees_le or coalesce(old.cles_reponse,true) is false) then perform private.hc_remise_stockage_exiger_v154(new.client_id,new.evenement);end if;
 else
 if new.remise_effectuee_le is not null and coalesce(new.remise_reponse,true) and (tg_op='INSERT' or new.remise_effectuee_le is distinct from old.remise_effectuee_le or coalesce(old.remise_reponse,true) is false) then
 select * into p from public.preparations_missions where id=new.preparation_id;
 if found then perform private.hc_remise_stockage_exiger_v154(p.client_id,p.id::text||':retour_remise');end if;
 end if;end if;
 return new;
end $$;
create trigger hc_remise_stockage_passages_v154 before insert or update on public.planning_passages_clients for each row execute function private.hc_remise_stockage_guard_cles_v154();
create trigger hc_remise_stockage_retours_v154 before insert or update on public.planning_restitutions for each row execute function private.hc_remise_stockage_guard_cles_v154();
revoke all on function private.hc_remise_stockage_nom_v154(text),private.hc_remise_stockage_hash_v154(uuid,text),private.hc_remise_stockage_lock_v154(uuid,text),private.hc_remise_stockage_context_v154(uuid,text,boolean),private.hc_remise_stockage_edl_v154(jsonb,text),private.hc_remise_stockage_resume_v154(uuid,text,boolean),private.hc_remise_stockage_historique_v154(uuid,text,boolean),private.hc_remise_stockage_exiger_v154(uuid,text),private.hc_remise_stockage_guard_cles_v154() from public,anon,authenticated;
revoke all on function public.hc_remise_stockage_mandater_v154(uuid,text,text,boolean),public.hc_remise_stockage_revoquer_v154(uuid,text),public.hc_remise_stockage_generer_v154(uuid,text,text,text,text,boolean,boolean,uuid),public.hc_remise_stockage_saisir_v154(uuid,text,text),public.hc_remise_stockage_client_v154(),public.hc_remise_stockage_admin_v154() from public,anon,authenticated;
grant execute on function public.hc_remise_stockage_mandater_v154(uuid,text,text,boolean),public.hc_remise_stockage_revoquer_v154(uuid,text),public.hc_remise_stockage_generer_v154(uuid,text,text,text,text,boolean,boolean,uuid),public.hc_remise_stockage_saisir_v154(uuid,text,text),public.hc_remise_stockage_client_v154(),public.hc_remise_stockage_admin_v154() to authenticated;
