create table private.hc_documents_mission_scope_v169(
 mission_id uuid primary key references public.missions(id), partenaire_id uuid not null references public.convoyeurs(id), expire_le timestamptz not null
);
alter table private.hc_documents_mission_scope_v169 enable row level security;
revoke all on private.hc_documents_mission_scope_v169 from public,anon,authenticated;
create table private.hc_documents_client_partage_v169(
 piece_id uuid primary key references public.pieces_mission(id) on delete cascade, client_id uuid not null references public.clients(id),
 devis_id uuid not null references public.devis(id), version integer not null,
 destination text not null check(length(destination) between 1 and 150),
 empreinte text not null,auteur uuid not null, cree_le timestamptz not null default now()
);
alter table private.hc_documents_client_partage_v169 enable row level security;
revoke all on private.hc_documents_client_partage_v169 from public,anon,authenticated;
create function private.hc_documents_client_scope_contexte_v169(cid uuid)
returns table(devis_id uuid,version integer,compte uuid,service text)
language sql stable set search_path='' as $$
 select d.id,d.version,c.auth_user_id,d.snapshot_devis->>'type_service'
 from private.hc_documents_client_scope_v168 s join public.clients c on c.id=s.client_id join auth.users u on u.id=c.auth_user_id
 join public.devis d on d.id=s.devis_id and d.client_id=c.id and d.version=s.version and d.version_acceptee=s.version
 where s.client_id=cid and s.expire_le>now() and u.email~*'^helixcarpro\+qa[-a-z0-9]*@gmail\.com$'
 and d.statut='accepte' and d.date_acceptation is not null and d.annule_le is null
$$;
revoke all on function private.hc_documents_client_scope_contexte_v169(uuid) from public,anon,authenticated;
create function private.hc_documents_identite_match_v169(vin1 text,plaque1 text,vin2 text,plaque2 text)
returns boolean language sql immutable set search_path='' as $$
 with a as (select nullif(upper(regexp_replace(coalesce(vin1,''),'[^A-Za-z0-9]','','g')),'') v1,nullif(upper(regexp_replace(coalesce(plaque1,''),'[^A-Za-z0-9]','','g')),'') p1,
 nullif(upper(regexp_replace(coalesce(vin2,''),'[^A-Za-z0-9]','','g')),'') v2,nullif(upper(regexp_replace(coalesce(plaque2,''),'[^A-Za-z0-9]','','g')),'') p2)
 select coalesce((v1=v2 or p1=p2) and (v1 is null or v2 is null or v1=v2) and (p1 is null or p2 is null or p1=p2),false) from a
$$;
revoke all on function private.hc_documents_identite_match_v169(text,text,text,text) from public,anon,authenticated;
create function private.hc_documents_mission_contexte_v169(mid uuid)
returns table(client_id uuid,devis_id uuid,version integer,compte uuid,vehicule_id uuid,service text,lot_aller boolean,lot_retour boolean,cle_mission text,kind text,secondaire boolean,restitution boolean,meme_vehicule boolean)
language sql stable set search_path='' as $$
 select m.client_id,c.devis_id,c.version,c.compte,m.vehicule_source_id,c.service,
 case when m.type_mission='convoyage' and p.plan->>'restitution_secondaire' is distinct from 'true'
 then private.hc_documents_identite_match_v169(m.vin,m.immatriculation,v.vin,v.immatriculation) else false end,
 case when m.type_mission='convoyage' and (p.plan->>'restitution_secondaire'='true')
 then private.hc_documents_identite_match_v169(m.vin,m.immatriculation,v.restit_vin,v.restit_immatriculation)
 when m.type_mission='convoyage' and m.restitution
 then private.hc_documents_identite_match_v169(m.restit_vin,m.restit_immatriculation,v.restit_vin,v.restit_immatriculation) else false end,
 p.cle,p.plan->>'kind',coalesce(p.plan->>'restitution_secondaire'='true',false),coalesce(m.restitution,false),
 private.hc_documents_identite_match_v169(v.vin,v.immatriculation,v.restit_vin,v.restit_immatriculation)
 from private.hc_documents_mission_scope_v169 s join public.missions m on m.id=s.mission_id and m.convoyeur_id=s.partenaire_id
 join public.convoyeurs co on co.id=s.partenaire_id and co.auth_user_id=auth.uid()
 join public.preparations_missions p on p.id=m.preparation_id and p.mission_id=m.id and p.client_id=m.client_id and p.devis_id=m.devis_source_id
 cross join lateral private.hc_documents_client_scope_contexte_v169(m.client_id) c
 left join public.vehicules v on v.id=m.vehicule_source_id and v.dossier_id=m.client_id
 where m.id=mid and s.expire_le>now() and c.devis_id=m.devis_source_id and public.partenaire_actif()
 and m.statut in ('acceptee','en_cours','restitution_requise','restitution_en_cours','edl_termine','fini') and not coalesce(m.validee_paiement,false)
 and (
 (m.type_mission='convoyage' and c.service='convoyage' and p.plan->>'category'='convoyage' and v.id::text=p.plan->>'vehicule_id')
 or (m.type_mission in ('professionnel','nettoyage') and p.plan->>'kind'='intervention' and p.plan->'mission'->>'type_mission'=m.type_mission and c.service=m.type_mission)
 )
$$;
revoke all on function private.hc_documents_mission_contexte_v169(uuid) from public,anon,authenticated;
create function private.hc_documents_destination_match_v169(dest text,service text,cle text,kind text,secondaire boolean,vid uuid,aller_ok boolean,retour_ok boolean,restitution boolean,meme_vehicule boolean)
returns boolean language sql immutable set search_path='' as $$
 select coalesce(case when service in ('professionnel','nettoyage') then dest=cle
 when service='convoyage' and vid is not null then
 (dest=cle and kind='avant_stockage' and aller_ok and not secondaire)
 or (dest=vid::text||':livraison' and kind in ('direct','apres_stockage') and aller_ok and not secondaire)
 or (dest=vid::text||':restitution' and kind in ('direct','apres_stockage') and (retour_ok or (restitution and aller_ok and not secondaire)) and (secondaire or restitution))
 else false end,false)
$$;
revoke all on function private.hc_documents_destination_match_v169(text,text,text,text,boolean,uuid,boolean,boolean,boolean,boolean) from public,anon,authenticated;
create function private.hc_documents_mission_items_v169(mid uuid)
returns table(id uuid,client_id uuid,mission_id uuid,nom text,libelle text,chemin text,auteur_role text,etat text,created_at timestamptz,categorie text,auto_partage boolean,destination_libelle text)
language sql stable security definer set search_path='' as $$
 select distinct p.id,p.client_id,mid,p.nom,p.libelle,p.chemin,p.auteur_role,p.etat,p.created_at,p.categorie,true,
 case when ap.destination like '%:livraison' then 'Livraison' when ap.destination like '%:restitution' then 'Restitution' when ap.destination like '%:avant_stockage' then 'Prise en charge vers stockage' when ap.destination like 'professionnel:profil:%' then 'Intervention professionnelle '||split_part(ap.destination,':',3) when ap.destination='professionnel' then 'Intervention professionnelle' when ap.destination='nettoyage' then 'Intervention de nettoyage' else null end
 from private.hc_documents_mission_contexte_v169(mid) c
 join public.pieces_mission p on p.client_id=c.client_id and p.auteur=c.compte and p.auteur_role='Client'
 join storage.objects o on o.bucket_id='pieces-missions' and o.name=p.chemin
 left join private.hc_documents_client_partage_v169 ap on ap.piece_id=p.id
 where p.etat in ('recu','valide') and p.categorie='document'
 and not exists(select 1 from private.hc_stockage_assurance_declarations_v1 h where h.piece_id=p.id)
 and (
 exists(select 1 from private.hc_documents_client_partage_v169 a
 where a.piece_id=p.id and a.client_id=c.client_id and a.devis_id=c.devis_id and a.version=c.version and a.auteur=c.compte
 and private.hc_documents_destination_match_v169(a.destination,c.service,c.cle_mission,c.kind,c.secondaire,c.vehicule_id,c.lot_aller,c.lot_retour,c.restitution,c.meme_vehicule)
 and a.empreinte=md5(jsonb_build_array(o.id,o.version,o.updated_at,o.metadata)::text))
 or exists(select 1 from private.hc_documents_client_etat_v168(c.client_id) t
 where t.piece_id=p.id and t.vehicule_id=c.vehicule_id
 and t.etat in ('recu_a_verifier','valide') and ((t.lot='aller' and (c.lot_aller or (c.lot_retour and c.meme_vehicule))) or (t.lot='retour' and c.lot_retour)))
 )
$$;
revoke all on function private.hc_documents_mission_items_v169(uuid) from public,anon,authenticated;
create function public.hc_documents_mission_auto_v169(p_mission_id uuid)
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from private.hc_documents_mission_items_v169(p_mission_id) x
$$;
revoke all on function public.hc_documents_mission_auto_v169(uuid) from public,anon;
grant execute on function public.hc_documents_mission_auto_v169(uuid) to authenticated;
create function private.hc_documents_mission_path_v169(path text)
returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and exists(
 select 1 from private.hc_documents_mission_scope_v169 s
 join public.convoyeurs co on co.id=s.partenaire_id and co.auth_user_id=auth.uid()
 cross join lateral private.hc_documents_mission_items_v169(s.mission_id) a
 where s.expire_le>now() and a.chemin=path)
$$;
revoke all on function private.hc_documents_mission_path_v169(text) from public,anon;
grant execute on function private.hc_documents_mission_path_v169(text) to authenticated;
create policy hc_documents_mission_auto_read_v169 on storage.objects for select to authenticated
 using (bucket_id='pieces-missions' and private.hc_documents_mission_path_v169(name));
create function private.hc_documents_client_destinations_v169(cid uuid)
returns table(destination text,libelle text)
language sql stable set search_path='' as $$
 with c as (select x.*,d.snapshot_devis from private.hc_documents_client_scope_contexte_v169(cid) x join public.devis d on d.id=x.devis_id),
 veh as (select v.*,c.devis_id,c.version from c join public.vehicules v on v.dossier_id=cid where c.service='convoyage'
 and exists(select 1 from jsonb_array_elements(case when jsonb_typeof(c.snapshot_devis->'vehicules')='array' then c.snapshot_devis->'vehicules' else '[]'::jsonb end) sv where sv->>'position'=v.position::text)),
 prof as (select c.*,case when c.snapshot_devis->'professionnel_details'->>'nombre_professionnels'~'^[1-9][0-9]?$' then (c.snapshot_devis->'professionnel_details'->>'nombre_professionnels')::int else null end nb from c where c.service='professionnel')
 select v.id::text||':livraison','Livraison · véhicule '||v.position from veh v
 union all select v.id::text||':restitution','Restitution · véhicule '||v.position from veh v where v.restitution_concernee and not coalesce(v.restit_recuperation_client,false)
 union all select p.cle,'Prise en charge vers stockage · véhicule '||v.position from veh v join public.preparations_missions p on p.client_id=cid and p.devis_id=v.devis_id and p.plan->>'kind'='avant_stockage' and p.plan->>'vehicule_id'=v.id::text and p.cle=v.id::text||':avant_stockage'
 union all select 'nettoyage','Intervention de nettoyage' from c where c.service='nettoyage'
 union all select case when p.nb=1 then 'professionnel' else 'professionnel:profil:'||i::text end, case when p.nb=1 then 'Intervention professionnelle' else 'Intervention professionnelle '||i::text end from prof p cross join lateral generate_series(1,p.nb) i
$$;
revoke all on function private.hc_documents_client_destinations_v169(uuid) from public,anon,authenticated;
create function public.hc_documents_client_options_v169(p_client_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not exists(select 1 from public.clients x where x.id=p_client_id and x.auth_user_id=auth.uid()) then return '[]'::jsonb;end if;
 return coalesce((select jsonb_agg(to_jsonb(d) order by d.libelle) from private.hc_documents_client_destinations_v169(p_client_id) d),'[]'::jsonb);
end $$;
revoke all on function public.hc_documents_client_options_v169(uuid) from public,anon;
grant execute on function public.hc_documents_client_options_v169(uuid) to authenticated;
create function public.hc_documents_client_partager_v169(p_client_id uuid,p_destination text,p_nom text,p_libelle text,p_chemin text)
returns uuid language plpgsql security definer set search_path='' as $$
declare c record; pid uuid; emp text;
begin
 if auth.uid() is null then raise exception 'Session requise';end if;
 select * into c from private.hc_documents_client_scope_contexte_v169(p_client_id) x where x.compte=auth.uid();if not found then raise exception 'Dossier non autorisé';end if;
 if not exists(select 1 from private.hc_documents_client_destinations_v169(p_client_id) d where d.destination=p_destination) then raise exception 'Destination non autorisée';end if;
 if p_nom is null or length(btrim(p_nom)) not between 1 and 180 or p_libelle is null or length(btrim(p_libelle)) not between 1 and 100 then raise exception 'Nom et libellé requis';end if;
 insert into public.pieces_mission(client_id,mission_id,nom,chemin,auteur_role,categorie,partage_partenaire,partage_client,obligatoire,libelle)
 values(p_client_id,null,p_nom,p_chemin,'Client','document',false,true,false,btrim(p_libelle)) returning id into pid;
 select md5(jsonb_build_array(o.id,o.version,o.updated_at,o.metadata)::text) into emp from storage.objects o where o.bucket_id='pieces-missions' and o.name=p_chemin;
 if emp is null then raise exception 'Fichier privé absent';end if;
 insert into private.hc_documents_client_partage_v169(piece_id,client_id,devis_id,version,destination,empreinte,auteur)
 values(pid,p_client_id,c.devis_id,c.version,p_destination,emp,auth.uid());
 return pid;
end $$;
revoke all on function public.hc_documents_client_partager_v169(uuid,text,text,text,text) from public,anon;
grant execute on function public.hc_documents_client_partager_v169(uuid,text,text,text,text) to authenticated;

create function private.hc_documents_client_assurance_garde_v169()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.piece_id is not null and (exists(select 1 from private.hc_documents_client_partage_v169 p where p.piece_id=new.piece_id) or exists(select 1 from private.hc_documents_client_titres_v168 t where t.piece_id=new.piece_id)) then
 raise exception 'Le justificatif d’assurance doit être un document privé réservé à HelixCar.';
 end if;
 return new;
end $$;
revoke all on function private.hc_documents_client_assurance_garde_v169() from public,anon,authenticated;
create trigger hc_documents_client_assurance_garde_v169 before insert or update of piece_id on private.hc_stockage_assurance_declarations_v1 for each row execute function private.hc_documents_client_assurance_garde_v169();
