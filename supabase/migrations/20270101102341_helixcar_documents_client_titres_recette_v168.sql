create table private.hc_documents_client_scope_v168 (
 client_id uuid primary key references public.clients(id),
 devis_id uuid not null references public.devis(id), version integer not null,
 expire_le timestamptz not null
);
alter table private.hc_documents_client_scope_v168 enable row level security;
revoke all on private.hc_documents_client_scope_v168 from public,anon,authenticated;
create table private.hc_documents_client_titres_v168 (
 id uuid primary key default gen_random_uuid(), client_id uuid not null references public.clients(id),
 devis_id uuid not null references public.devis(id), version integer not null,
 vehicule_id uuid not null references public.vehicules(id), lot text not null check(lot in ('aller','retour')),
 identite text not null, piece_id uuid references public.pieces_mission(id) on delete set null,
 empreinte text not null, auteur uuid not null, cree_le timestamptz not null default clock_timestamp(),
 unique(devis_id,version,vehicule_id,lot,identite,piece_id,empreinte)
);
alter table private.hc_documents_client_titres_v168 enable row level security;
revoke all on private.hc_documents_client_titres_v168 from public,anon,authenticated;
create function private.hc_documents_client_contexte_v168(cid uuid)
returns table(devis_id uuid, version integer, compte uuid, vehicule_id uuid, lot text, rang integer, libelle text, identite text)
language sql stable set search_path='' as $$
 select d.id,d.version,c.auth_user_id,v.id,x.lot,v.position,
  'Carte grise / titre de circulation · véhicule '||v.position||case when x.lot='retour' then ' · retour' else '' end,
  md5(jsonb_build_array(d.id,d.version,v.id,x.lot,x.vin,x.plaque)::text)
 from private.hc_documents_client_scope_v168 s join public.clients c on c.id=s.client_id
 join auth.users u on u.id=c.auth_user_id
 join public.devis d on d.id=s.devis_id and d.client_id=c.id and d.version=s.version and d.version_acceptee=s.version
 join public.vehicules v on v.dossier_id=c.id
 cross join lateral (select 'aller'::text lot,v.vin vin,v.immatriculation plaque union all
 select 'retour',v.restit_vin,v.restit_immatriculation where v.restitution_concernee and not coalesce(v.restit_recuperation_client,false)
 and (nullif(btrim(v.restit_vin),'') is not null or nullif(btrim(v.restit_immatriculation),'') is not null)
 and (upper(coalesce(nullif(btrim(v.restit_vin),''),'?'))<>upper(coalesce(nullif(btrim(v.vin),''),'?')) or upper(coalesce(nullif(btrim(v.restit_immatriculation),''),'?'))<>upper(coalesce(nullif(btrim(v.immatriculation),''),'?')))) x
 where s.client_id=cid and s.expire_le>now() and u.email~*'^helixcarpro\+qa[-a-z0-9]*@gmail\.com$'
 and d.statut='accepte' and d.date_acceptation is not null and d.annule_le is null
 and exists(select 1 from jsonb_array_elements(case when jsonb_typeof(d.snapshot_devis->'vehicules')='array' then d.snapshot_devis->'vehicules' else '[]'::jsonb end) sv where sv->>'position'=v.position::text and sv->'trajet'->>'mode_transport'='standard')
 and d.snapshot_devis->>'type_service'='convoyage'
$$;
revoke all on function private.hc_documents_client_contexte_v168(uuid) from public,anon,authenticated;
create function private.hc_documents_client_etat_v168(cid uuid)
returns table(vehicule_id uuid, lot text, rang integer, libelle text, etat text, piece_id uuid)
language sql stable set search_path='' as $$
 select c.vehicule_id,c.lot,c.rang,c.libelle,
 case when a.piece_id is null then 'a_transmettre' when a.etat='valide' then 'valide' when a.etat='recu' then 'recu_a_verifier' else 'a_corriger' end,
 a.piece_id
 from private.hc_documents_client_contexte_v168(cid) c
 left join lateral (
  select p.id piece_id,case when o.id is not null and t.empreinte=md5(jsonb_build_array(o.id,o.version,o.updated_at,o.metadata)::text) then p.etat else 'a_corriger' end etat
  from (select t0.* from private.hc_documents_client_titres_v168 t0
   where t0.devis_id=c.devis_id and t0.version=c.version and t0.vehicule_id=c.vehicule_id and t0.lot=c.lot and t0.identite=c.identite
   order by t0.cree_le desc,t0.id desc limit 1) t
  left join public.pieces_mission p on p.id=t.piece_id and p.client_id=t.client_id and p.auteur=c.compte and p.auteur_role='Client'
  left join storage.objects o on o.bucket_id='pieces-missions' and o.name=p.chemin
 ) a on true
 order by c.rang,c.lot
$$;
revoke all on function private.hc_documents_client_etat_v168(uuid) from public,anon,authenticated;
create function private.hc_documents_client_associer_v168(cid uuid,vid uuid,lot_demande text,pid uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c record; p record;
begin
 if auth.uid() is null or not exists(select 1 from public.clients x where x.id=cid and x.auth_user_id=auth.uid()) then raise exception 'Dossier non autorisé';end if;
 select * into c from private.hc_documents_client_contexte_v168(cid) x where x.vehicule_id=vid and x.lot=lot_demande and x.compte=auth.uid();
 if not found then raise exception 'Véhicule ou devis non éligible';end if;
 select p0.id,md5(jsonb_build_array(o.id,o.version,o.updated_at,o.metadata)::text) empreinte into p from public.pieces_mission p0
 join storage.objects o on o.bucket_id='pieces-missions' and o.name=p0.chemin
 where p0.id=pid and p0.client_id=cid and p0.auteur=auth.uid() and p0.auteur_role='Client'
 and p0.categorie='document' and p0.etat in ('recu','valide')
 and not exists(select 1 from private.hc_stockage_assurance_declarations_v1 h where h.piece_id=p0.id);
 if not found then raise exception 'Fichier reçu non disponible ou non autorisé';end if;
 insert into private.hc_documents_client_titres_v168(client_id,devis_id,version,vehicule_id,lot,identite,piece_id,empreinte,auteur)
 values(cid,c.devis_id,c.version,vid,lot_demande,c.identite,pid,p.empreinte,auth.uid())
 on conflict do nothing;
 return jsonb_build_object('code','RECU_A_VERIFIER');
end $$;
revoke all on function private.hc_documents_client_associer_v168(uuid,uuid,text,uuid) from public,anon,authenticated;
create function public.hc_documents_client_titres_v168(p_client_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or not (public.est_admin() or exists(select 1 from public.clients c where c.id=p_client_id and c.auth_user_id=auth.uid())) then raise exception 'Dossier non autorisé';end if;
 return coalesce((select jsonb_agg(to_jsonb(x)) from private.hc_documents_client_etat_v168(p_client_id) x),'[]'::jsonb);
end $$;
revoke all on function public.hc_documents_client_titres_v168(uuid) from public,anon;
grant execute on function public.hc_documents_client_titres_v168(uuid) to authenticated;
create function public.hc_documents_client_associer_v168(p_client_id uuid,p_vehicule_id uuid,p_lot text,p_piece_id uuid)
returns jsonb language sql security definer set search_path='' as $$ select private.hc_documents_client_associer_v168(p_client_id,p_vehicule_id,p_lot,p_piece_id) $$;
revoke all on function public.hc_documents_client_associer_v168(uuid,uuid,text,uuid) from public,anon;
grant execute on function public.hc_documents_client_associer_v168(uuid,uuid,text,uuid) to authenticated;
create function public.hc_documents_client_deposer_v168(p_client_id uuid,p_vehicule_id uuid,p_lot text,p_nom text,p_chemin text)
returns uuid language plpgsql security definer set search_path='' as $$
declare c record; pid uuid;
begin
 if auth.uid() is null or not exists(select 1 from public.clients x where x.id=p_client_id and x.auth_user_id=auth.uid()) then raise exception 'Dossier non autorisé';end if;
 select * into c from private.hc_documents_client_contexte_v168(p_client_id) x where x.vehicule_id=p_vehicule_id and x.lot=p_lot and x.compte=auth.uid();
 if not found then raise exception 'Véhicule ou devis non éligible';end if;
 if p_nom is null or length(btrim(p_nom)) not between 1 and 180 then raise exception 'Nom de fichier invalide';end if;
 insert into public.pieces_mission(client_id,mission_id,nom,chemin,auteur_role,categorie,partage_partenaire,partage_client,obligatoire,libelle)
 values(p_client_id,null,p_nom,p_chemin,'Client','document',false,true,false,c.libelle) returning id into pid;
 perform private.hc_documents_client_associer_v168(p_client_id,p_vehicule_id,p_lot,pid);
 return pid;
end $$;
revoke all on function public.hc_documents_client_deposer_v168(uuid,uuid,text,text,text) from public,anon;
grant execute on function public.hc_documents_client_deposer_v168(uuid,uuid,text,text,text) to authenticated;