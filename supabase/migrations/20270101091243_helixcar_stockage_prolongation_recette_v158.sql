-- CANDIDAT DE RECETTE UNIQUEMENT. Ne pas ouvrir projection_autorisee avant intégration complète.
-- Nouvelle table privée; aucune mutation des devis, clients, véhicules ou paiements historiques.
create table private.hc_stockage_prolongation_scope_v1(
 client_id uuid primary key references public.clients(id), devis_id uuid not null references public.devis(id),
 expire_at timestamptz not null, projection_autorisee boolean not null default false
);
create table private.hc_stockage_prolongations_v1(
 id uuid primary key default gen_random_uuid(), client_id uuid not null references public.clients(id),
 devis_id uuid not null references public.devis(id), vehicule uuid not null references public.vehicules(id),
 empreinte text not null, date_avant date not null, heure_avant text not null, date_apres date not null,
 heure_apres text not null check(heure_apres ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
 montant_centimes bigint not null check(montant_centimes between 0 and 10000000),
 texte text not null, version_texte text not null, auteur uuid not null, cree_le timestamptz not null default now(),
 check(date_apres>date_avant)
);
create table private.hc_stockage_prolongation_decisions_v1(
 id bigint generated always as identity primary key,
 prolongation_id uuid not null references private.hc_stockage_prolongations_v1(id),
 decision text not null check(decision in ('acceptee','refusee','retiree','planifiee')),
 auteur uuid not null, date timestamptz not null default now(), motif text,
 unique(prolongation_id,decision)
);
create index hc_stockage_prolongation_dossier_v1 on private.hc_stockage_prolongations_v1(client_id,devis_id,cree_le,id);
alter table private.hc_stockage_prolongation_scope_v1 enable row level security;
alter table private.hc_stockage_prolongations_v1 enable row level security;
alter table private.hc_stockage_prolongation_decisions_v1 enable row level security;
revoke all on private.hc_stockage_prolongation_scope_v1,private.hc_stockage_prolongations_v1,private.hc_stockage_prolongation_decisions_v1 from public,anon,authenticated;

create function private.hc_stockage_prolongation_contexte_v1(cid uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c public.clients%rowtype; d public.devis%rowtype; v public.vehicules%rowtype; s private.hc_stockage_prolongation_scope_v1%rowtype;
 a record; nb integer; fp text; jour date; heure text; base_heure text; retrait text; depot text;
begin
 select * into s from private.hc_stockage_prolongation_scope_v1 where client_id=cid;
 if not found then return jsonb_build_object('code','HORS_SCOPE');end if;
 select * into c from public.clients where id=cid;
 if not found or coalesce(c.email,'') !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$' or c.auth_user_id is null
 or c.type_service is distinct from 'stockage' or coalesce(c.statut,'') in ('annule','annulee')
 or c.stockage_acheminement not in ('depot_client','client') or c.stockage_acheminement is null
 or c.stockage_sortie not in ('recuperation_client','client') or c.stockage_sortie is null
 or trim(coalesce(c.stockage_code_postal,'')) !~ '^(75|77|78|91|92|93|94|95)[0-9]{3}$'
 or exists(select 1 from public.missions m where m.client_id=cid)
 or exists(select 1 from public.preparations_missions p where p.client_id=cid)
 then return jsonb_build_object('code','STOCKAGE_DIRECT_NON_ELIGIBLE');end if;
 select * into d from public.devis where client_id=cid order by date_generation desc nulls last,id desc limit 1;
 if not found or d.id<>s.devis_id or d.statut is distinct from 'accepte' or d.paiement_statut is distinct from 'paye'
 or d.annule_le is not null or d.expire_le is not null or d.version is null or d.version_acceptee is distinct from d.version
 or private.hc_mode_paiement_devis(d.id) is distinct from 'recette'
 then return jsonb_build_object('code','DEVIS_A_VERIFIER');end if;
 select count(*) into nb from public.vehicules where dossier_id=cid;
 -- V1 volontairement mono véhicule, pas de fausse prolongation des autres voitures.
 if nb<>1 or coalesce(c.nb_vehicules,c.stockage_nb_vehicules,1)<>1 then return jsonb_build_object('code','LOT_A_TRAITER_SEPAREMENT');end if;
 select * into v from public.vehicules where dossier_id=cid;
 if coalesce(v.livraison_apres_stockage,false) or coalesce(v.restitution_concernee,false)
 or nullif(btrim(coalesce(v.vin,'')),'') is null or nullif(btrim(coalesce(v.immatriculation,'')),'') is null
 then return jsonb_build_object('code','VEHICULE_A_VERIFIER');end if;
 jour:=c.stockage_date_fin; base_heure:=left(c.stockage_heure_sortie::text,5);heure:=base_heure;
 if jour is null or c.stockage_date_debut is null or base_heure is null or c.stockage_date_debut>jour or base_heure !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
 return jsonb_build_object('code','DATE_A_VERIFIER');end if;
 fp:=md5(jsonb_build_object('client',c.id,'compte',c.auth_user_id,'devis',d.id,'version',d.version,'prix',d.prix,
 'paiement',d.paiement_confirme_le,'vehicule',v.id,'vin',v.vin,'plaque',v.immatriculation,'debut',c.stockage_date_debut,
 'fin',jour,'heure',base_heure,'cp',c.stockage_code_postal,'ville',c.stockage_ville)::text);
 retrait:='client:'||cid||':'||v.id||':apres_stockage'; depot:='client:'||cid||':'||v.id||':avant_stockage';
 if exists(select 1 from public.planning_passages_clients k where k.client_id=cid and k.evenement=retrait and k.cles_effectuees_le is not null and coalesce(k.cles_reponse,true)) then
 return jsonb_build_object('code','VEHICULE_RESTITUE');end if;
 select p.id,p.empreinte,p.date_apres,p.heure_apres into a from private.hc_stockage_prolongations_v1 p
 join private.hc_stockage_prolongation_decisions_v1 e on e.prolongation_id=p.id and e.decision='planifiee'
 where p.client_id=cid and p.devis_id=d.id order by e.date desc,e.id desc limit 1;
 if found then
  if a.empreinte is distinct from fp then return jsonb_build_object('code','AVENANT_A_RECONTROLER');end if;
  jour:=a.date_apres;heure:=a.heure_apres;
 end if;
 return jsonb_build_object('code','OK','client_id',cid,'devis_id',d.id,'vehicule',v.id,'empreinte',fp,'date_fin',jour,'heure_fin',heure,
 'date_initiale',c.stockage_date_fin,'heure_initiale',base_heure,'etape_retrait',retrait,'etape_depot',depot,
 'projection_autorisee',s.projection_autorisee,'scope_ouvert',s.expire_at>now(),
 'rappel',case when exists(select 1 from public.planning_passages_clients k where k.client_id=cid and k.evenement=depot and k.cles_effectuees_le is not null and coalesce(k.cles_reponse,true))
 and (jour::text||' '||heure)::timestamp at time zone 'Europe/Paris' between now() and now()+interval '24 hours' then true else false end);
end $$;
revoke all on function private.hc_stockage_prolongation_contexte_v1(uuid) from public,anon,authenticated;

create function private.hc_stockage_prolongation_etat_v1(pid uuid) returns text language sql stable set search_path='' as $$
 select coalesce((select decision from private.hc_stockage_prolongation_decisions_v1 e where e.prolongation_id=pid order by id desc limit 1),'proposee');
$$;
revoke all on function private.hc_stockage_prolongation_etat_v1(uuid) from public,anon,authenticated;
-- Le dossier est inchangé, la projection est distincte : ne jamais faire UPDATE clients.stockage_date_fin.
create function private.hc_stockage_prolongation_effective_v1(cid uuid,vid uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare ctx jsonb; a record;
begin
 ctx:=private.hc_stockage_prolongation_contexte_v1(cid);
 if ctx->>'code' is distinct from 'OK' then return ctx;end if;
 if ctx->>'vehicule' is distinct from vid::text then return jsonb_build_object('code','VEHICULE_DIFFERENT');end if;
 if ctx->>'projection_autorisee' is distinct from 'true' then return jsonb_build_object('code','PROJECTION_INACTIVE');end if;
 select p.id,p.date_apres,p.heure_apres into a from private.hc_stockage_prolongations_v1 p
 join private.hc_stockage_prolongation_decisions_v1 e on e.prolongation_id=p.id and e.decision='planifiee'
 where p.client_id=cid and p.devis_id::text=ctx->>'devis_id' and p.vehicule=vid and p.empreinte=ctx->>'empreinte'
 order by e.date desc,e.id desc limit 1;
 if not found then return jsonb_build_object('code','PAS_AVENANT');end if;
 return jsonb_build_object('code','OK','id',a.id,'date_fin',a.date_apres,'heure_fin',a.heure_apres);
end $$;
revoke all on function private.hc_stockage_prolongation_effective_v1(uuid,uuid) from public,anon,authenticated;

create function public.hc_stockage_prolongation_lire_v1(p_client_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare ctx jsonb; hist jsonb;
begin
 if auth.uid() is null or (public.est_admin() is distinct from true and not exists(select 1 from public.clients c where c.id=p_client_id and c.auth_user_id=auth.uid())) then
 raise exception 'Accès refusé' using errcode='42501';end if;
 ctx:=private.hc_stockage_prolongation_contexte_v1(p_client_id);
 if ctx->>'code'='HORS_SCOPE' then return ctx;end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'devis_id',p.devis_id,'vehicule',p.vehicule,'empreinte',p.empreinte,
 'date_avant',p.date_avant,'heure_avant',p.heure_avant,'date_apres',p.date_apres,'heure_apres',p.heure_apres,'montant_centimes',p.montant_centimes,
 'texte',p.texte,'version_texte',p.version_texte,'cree_le',p.cree_le,'etat',private.hc_stockage_prolongation_etat_v1(p.id),
 'decision_le',(select max(e.date) from private.hc_stockage_prolongation_decisions_v1 e where e.prolongation_id=p.id)) order by p.cree_le desc,p.id desc),'[]'::jsonb) into hist
 from private.hc_stockage_prolongations_v1 p where p.client_id=p_client_id;
 return ctx||jsonb_build_object('historique',hist);
end $$;
revoke all on function public.hc_stockage_prolongation_lire_v1(uuid) from public,anon,authenticated;
grant execute on function public.hc_stockage_prolongation_lire_v1(uuid) to authenticated;

create function public.hc_stockage_prolongation_proposer_v1(p_client_id uuid,p_empreinte text,p_date date,p_heure text,p_montant_centimes bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
declare ctx jsonb;i uuid; hor timestamptz; civil timestamp; texte text;
begin
 if auth.uid() is null or public.est_admin() is distinct from true then raise exception 'Administration requise' using errcode='42501';end if;
 perform 1 from public.clients where id=p_client_id for update;
 ctx:=private.hc_stockage_prolongation_contexte_v1(p_client_id);
 if ctx->>'code' is distinct from 'OK' or ctx->>'scope_ouvert' is distinct from 'true' or p_empreinte is distinct from ctx->>'empreinte' then
 return jsonb_build_object('code','DOSSIER_A_RECONTROLER');end if;
 if p_date is null or p_date<=(ctx->>'date_fin')::date or p_date>(ctx->>'date_fin')::date+90
 or p_heure is null or p_heure !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or p_montant_centimes is null or p_montant_centimes not between 0 and 10000000
 then return jsonb_build_object('code','PROPOSITION_INVALIDE');end if;
 civil:=(p_date::text||' '||p_heure)::timestamp;hor:=civil at time zone 'Europe/Paris';
 if hor<=now() or hor at time zone 'Europe/Paris'<>civil or (hor-interval '1 hour') at time zone 'Europe/Paris'=civil or (hor+interval '1 hour') at time zone 'Europe/Paris'=civil then
 return jsonb_build_object('code','HEURE_A_REVOIR');end if;
 select p.id into i from private.hc_stockage_prolongations_v1 p where p.client_id=p_client_id and p.devis_id::text=ctx->>'devis_id'
 and private.hc_stockage_prolongation_etat_v1(p.id) in ('proposee','acceptee') limit 1;
 if found then return jsonb_build_object('code','PROPOSITION_EN_COURS','id',i);end if;
 texte:='Je confirme la demande de prolongation de garde du véhicule jusqu’au '||to_char(p_date,'DD/MM/YYYY')||' à '||p_heure||
 ' (heure de Paris), pour un supplément total de '||replace(to_char(p_montant_centimes::numeric/100,'FM999999990.00'),'.',',')||
 ' EUR. Aucun débit automatique. La nouvelle date reste à confirmer par HelixCar après contrôle de la couverture d’assurance sur la période prolongée. Je peux demander une restitution anticipée.';
 insert into private.hc_stockage_prolongations_v1(client_id,devis_id,vehicule,empreinte,date_avant,heure_avant,date_apres,heure_apres,montant_centimes,texte,version_texte,auteur)
 values(p_client_id,(ctx->>'devis_id')::uuid,(ctx->>'vehicule')::uuid,p_empreinte,(ctx->>'date_fin')::date,ctx->>'heure_fin',p_date,p_heure,p_montant_centimes,texte,'stockage-prolongation-v1',auth.uid()) returning id into i;
 return jsonb_build_object('code','PROPOSEE','id',i);
end $$;
revoke all on function public.hc_stockage_prolongation_proposer_v1(uuid,text,date,text,bigint) from public,anon,authenticated;
grant execute on function public.hc_stockage_prolongation_proposer_v1(uuid,text,date,text,bigint) to authenticated;

create function public.hc_stockage_prolongation_decider_v1(p_id uuid,p_decision text,p_version_texte text,p_empreinte text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare p private.hc_stockage_prolongations_v1%rowtype; ctx jsonb; etat text;
begin
 select * into p from private.hc_stockage_prolongations_v1 where id=p_id;
 if auth.uid() is null or not found or not exists(select 1 from public.clients c where c.id=p.client_id and c.auth_user_id=auth.uid()) then
 raise exception 'Compte client requis' using errcode='42501';end if;
 perform 1 from public.clients where id=p.client_id for update;
 ctx:=private.hc_stockage_prolongation_contexte_v1(p.client_id);
 if ctx->>'code' is distinct from 'OK' or ctx->>'scope_ouvert' is distinct from 'true' or ctx->>'devis_id' is distinct from p.devis_id::text or
 ctx->>'empreinte' is distinct from p.empreinte or p_empreinte is distinct from p.empreinte or p_version_texte is distinct from p.version_texte
 or p_decision is null or p_decision not in ('acceptee','refusee') then return jsonb_build_object('code','PROPOSITION_A_RECONTROLER');end if;
 etat:=private.hc_stockage_prolongation_etat_v1(p.id);
 if etat=p_decision then return jsonb_build_object('code','DEJA_ENREGISTREE');end if;
 if etat<>'proposee' or p.date_avant is distinct from (ctx->>'date_fin')::date or p.heure_avant is distinct from ctx->>'heure_fin'
 or (p.date_apres::text||' '||p.heure_apres)::timestamp at time zone 'Europe/Paris'<=now() then return jsonb_build_object('code','PROPOSITION_CADUQUE');end if;
 insert into private.hc_stockage_prolongation_decisions_v1(prolongation_id,decision,auteur) values(p.id,p_decision,auth.uid());
 return jsonb_build_object('code','DECISION_ENREGISTREE','etat',p_decision);
end $$;
revoke all on function public.hc_stockage_prolongation_decider_v1(uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.hc_stockage_prolongation_decider_v1(uuid,text,text,text) to authenticated;

-- V1 : retrait d'une offre pas encore acceptée uniquement; aucun "refus de restituer" ou facture.
create function public.hc_stockage_prolongation_retirer_v1(p_id uuid,p_motif text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare p private.hc_stockage_prolongations_v1%rowtype;
begin
 if auth.uid() is null or public.est_admin() is distinct from true then raise exception 'Administration requise' using errcode='42501';end if;
 select * into p from private.hc_stockage_prolongations_v1 where id=p_id;
 if not found then return jsonb_build_object('code','INTROUVABLE');end if;
 perform 1 from public.clients where id=p.client_id for update;
 if not exists(select 1 from private.hc_stockage_prolongation_scope_v1 s where s.client_id=p.client_id and s.devis_id=p.devis_id and s.expire_at>now()) then return jsonb_build_object('code','RECETTE_FERMEE');end if;
 if private.hc_stockage_prolongation_etat_v1(p.id) is distinct from 'proposee' or char_length(btrim(coalesce(p_motif,''))) not between 3 and 300 then return jsonb_build_object('code','RETRAIT_INTERDIT');end if;
 insert into private.hc_stockage_prolongation_decisions_v1(prolongation_id,decision,auteur,motif) values(p.id,'retiree',auth.uid(),btrim(p_motif));
 return jsonb_build_object('code','RETIREE');
end $$;
revoke all on function public.hc_stockage_prolongation_retirer_v1(uuid,text) from public,anon,authenticated;
grant execute on function public.hc_stockage_prolongation_retirer_v1(uuid,text) to authenticated;

create function public.hc_stockage_prolongation_rappels_v1() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare s record; ctx jsonb; out_rows jsonb:='[]'::jsonb;
begin
 if auth.uid() is null or public.est_admin() is distinct from true then raise exception 'Administration requise' using errcode='42501';end if;
 for s in select client_id from private.hc_stockage_prolongation_scope_v1 order by client_id limit 1000 loop
 ctx:=private.hc_stockage_prolongation_contexte_v1(s.client_id);
 if ctx->>'code'='OK' and ctx->>'rappel'='true' then
 out_rows:=out_rows||jsonb_build_array(jsonb_build_object('client_id',s.client_id,'evenement',ctx->>'etape_retrait','date_fin',ctx->>'date_fin','heure_fin',ctx->>'heure_fin'));
 end if;
 end loop;
 return out_rows;
end $$;
revoke all on function public.hc_stockage_prolongation_rappels_v1() from public,anon,authenticated;
grant execute on function public.hc_stockage_prolongation_rappels_v1() to authenticated;

-- Projection et validation EFFECTIVE non ouvertes dans cette première étape.
-- Ajouter un RPC planifier indépendant seulement après preuve d'assurance sur la nouvelle période
-- ET tests intégration v97/EDL/accès restitution anticipée. Ne jamais fabriquer une décision planifiee
-- directement en SQL pour démontrer le parcours. La projection helper est prête pour cet additif.
