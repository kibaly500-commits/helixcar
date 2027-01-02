create table private.hc_stockage_assurance_preuves_v166(
 declaration_id bigint primary key references private.hc_stockage_assurance_declarations_v1(id),
 client_id uuid not null references public.clients(id),
 devis_id uuid not null references public.devis(id),
 capture_le timestamptz not null default now(),
 snapshot jsonb not null check(jsonb_typeof(snapshot)='object')
);
alter table private.hc_stockage_assurance_preuves_v166 enable row level security;
revoke all on private.hc_stockage_assurance_preuves_v166 from public,anon,authenticated;

create function private.hc_stockage_assurance_capture_v166() returns trigger
language plpgsql security definer set search_path='' as $$
declare ctx jsonb; x jsonb; v public.vehicules%rowtype; c public.clients%rowtype; d public.devis%rowtype; piece public.pieces_mission%rowtype;
 vid text; retour boolean; vin text; ident jsonb; doc jsonb;
begin
 -- Capture the original conditions from the server-validated context at the moment of declaration, not at consultation time.
 ctx:=private.hc_stockage_assurance_contexte_v1(new.client_id);
 if ctx->>'code' is distinct from 'OK' or ctx->>'scope_ouverte' is distinct from 'true'
 or ctx->>'devis_id' is distinct from new.devis_id::text or new.texte is distinct from private.hc_stockage_assurance_texte_v1() then
  raise exception 'DECLARATION_A_RECONTROLER' using errcode='23514';end if;
 select value into x from jsonb_array_elements(ctx->'vehicules') where value->>'vehicule'=new.vehicule;
 if not found or x->>'empreinte' is distinct from new.empreinte then raise exception 'DECLARATION_A_RECONTROLER' using errcode='23514';end if;
 select * into c from public.clients where id=new.client_id;
 select * into d from public.devis where id=new.devis_id and client_id=new.client_id;
 if c.auth_user_id is distinct from new.auteur or d.id is null or private.hc_mode_paiement_devis(d.id) is distinct from 'recette' then raise exception 'DECLARATION_A_RECONTROLER' using errcode='23514';end if;
 retour:=coalesce(x->>'lot','principal')='retour';
 vid:=split_part(new.vehicule,':',1);
 select * into v from public.vehicules where dossier_id=new.client_id and id::text=vid;
 if not found then raise exception 'VEHICULE_A_RECONTROLER' using errcode='23514';end if;
 vin:=case when retour then v.restit_vin else case when ctx->>'origine'='convoyage_stockage_auto_v161' and c.trajet_commun is true then coalesce(nullif(v.vin,''),c.vin) else v.vin end end;
 ident:=jsonb_build_object('vehicule',new.vehicule,'lot',case when retour then 'retour' else 'principal' end,'modele',x->>'modele','immatriculation',x->>'immatriculation','vin',vin,'debut',x->>'debut','fin',x->>'fin');
 if new.piece_id is not null then
  select * into piece from public.pieces_mission where id=new.piece_id and client_id=new.client_id;
  if not found or new.piece_empreinte is distinct from private.hc_stockage_assurance_piece_empreinte_v1(new.client_id,new.piece_id) then raise exception 'JUSTIFICATIF_A_RECONTROLER' using errcode='23514';end if;
  doc:=jsonb_build_object('id',piece.id,'nom',piece.nom,'libelle',piece.libelle,'depose_le',piece.created_at,'empreinte',new.piece_empreinte);
 end if;
 insert into private.hc_stockage_assurance_preuves_v166(declaration_id,client_id,devis_id,snapshot)
 values(new.id,new.client_id,new.devis_id,jsonb_build_object('recette',true,'reference_dossier',c.numero_client,'reference_devis',d.reference,'version_devis',d.version,
 'compte_id',new.auteur,'nom_compte',concat_ws(' ',c.prenom,c.nom),'vehicule',ident,'conditions',new.texte,'version_texte',new.version_texte,'decision',new.decision,'declare_le',new.cree_le,'empreinte_declaration',new.empreinte,'justificatif',doc));
 return new;
end $$;
revoke all on function private.hc_stockage_assurance_capture_v166() from public,anon,authenticated;
create trigger hc_stockage_assurance_capture_v166 after insert on private.hc_stockage_assurance_declarations_v1 for each row execute function private.hc_stockage_assurance_capture_v166();

-- Preserve a referenced insurance document as private evidence. Replacements still use a new file.
create function private.hc_stockage_assurance_piece_privee_v166() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from private.hc_stockage_assurance_declarations_v1 a where a.piece_id=old.id) then
  if tg_op='DELETE' then raise exception 'Justificatif d’assurance conservé dans l’historique.' using errcode='23514';end if;
  if new.client_id is distinct from old.client_id or new.auteur is distinct from old.auteur or new.auteur_role is distinct from old.auteur_role or new.chemin is distinct from old.chemin
   or new.mission_id is not null or coalesce(new.partage_partenaire,false) then
   raise exception 'Justificatif d’assurance privé : conservez-le dans le dossier, sans partage au partenaire.' using errcode='23514';end if;
 end if;
 if tg_op='DELETE' then return old;end if;
 return new;
end $$;
revoke all on function private.hc_stockage_assurance_piece_privee_v166() from public,anon,authenticated;
create trigger hc_stockage_assurance_piece_privee_v166 before update or delete on public.pieces_mission for each row execute function private.hc_stockage_assurance_piece_privee_v166();

-- Historical file verification checks the exact stored object hash, independently of whether it was superseded.
create function private.hc_stockage_assurance_piece_historique_v166(cid uuid,pid uuid,fp text) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.pieces_mission p join storage.buckets b on b.id='pieces-missions' and not b.public
 join storage.objects o on o.bucket_id=b.id and o.name=p.chemin
 where p.id=pid and p.client_id=cid and not coalesce(p.partage_partenaire,false)
 and fp is not null and fp=md5(jsonb_build_object('id',o.id,'version',o.version,'updated_at',o.updated_at,'metadata',o.metadata)::text))
$$;
revoke all on function private.hc_stockage_assurance_piece_historique_v166(uuid,uuid,text) from public,anon,authenticated;

create function public.hc_stockage_assurance_historique_v166(p_client_id uuid,p_detail boolean default false,p_offset integer default 0,p_limit integer default 30) returns jsonb
language plpgsql security definer set search_path='' as $$
declare nd int; np int; rows jsonb:='[]'; prolongations jsonb:='[]';
begin
 if auth.uid() is null or public.est_admin() is distinct from true then raise exception 'Administration requise' using errcode='42501';end if;
 if p_offset is null or p_offset<0 or p_offset>1000000 or p_limit is null or p_limit not between 1 and 100 then raise exception 'Pagination invalide' using errcode='22023';end if;
 select count(*) into nd from private.hc_stockage_assurance_declarations_v1 a left join private.hc_stockage_assurance_preuves_v166 s on s.declaration_id=a.id
 where a.client_id=p_client_id and (s.snapshot->>'recette'='true' or private.hc_mode_paiement_devis(a.devis_id)='recette');
 select count(*) into np from private.hc_stockage_prolongations_v1 p where p.client_id=p_client_id and private.hc_mode_paiement_devis(p.devis_id)='recette';
 if p_detail is true then
  select coalesce(jsonb_agg(x.row order by x.id desc),'[]'::jsonb) into rows from
  (select a.id,jsonb_build_object('id',a.id,'devis_id',a.devis_id,'vehicule',a.vehicule,'version_texte',a.version_texte,'texte',a.texte,'decision',a.decision,'date',a.cree_le,'auteur',a.auteur,'empreinte',a.empreinte,
    'snapshot',s.snapshot,'piece_id',a.piece_id,'piece_empreinte',a.piece_empreinte,
    'piece_disponible',private.hc_stockage_assurance_piece_historique_v166(a.client_id,a.piece_id,a.piece_empreinte),
    'controle',case when co.declaration_id is not null then jsonb_build_object('decision',co.decision,'debut',co.debut,'fin',co.fin,'motif',co.motif,'auteur',co.auteur,'date',co.controle_le) end) as row
   from private.hc_stockage_assurance_declarations_v1 a left join private.hc_stockage_assurance_preuves_v166 s on s.declaration_id=a.id
   left join private.hc_stockage_assurance_controles_v1 co on co.declaration_id=a.id
   where a.client_id=p_client_id and (s.snapshot->>'recette'='true' or private.hc_mode_paiement_devis(a.devis_id)='recette')
   order by a.id desc offset p_offset limit p_limit) x;
  select coalesce(jsonb_agg(x.row order by x.cree_le desc,x.id desc),'[]'::jsonb) into prolongations from
   (select p.id,p.cree_le,jsonb_build_object('id',p.id,'vehicule',p.vehicule,'devis_id',p.devis_id,'texte',p.texte,'version_texte',p.version_texte,'date',p.cree_le,'auteur',p.auteur,
    'date_avant',p.date_avant,'heure_avant',p.heure_avant,'date_apres',p.date_apres,'heure_apres',p.heure_apres,'montant_centimes',p.montant_centimes,'empreinte',p.empreinte,
    'decisions',(select coalesce(jsonb_agg(jsonb_build_object('decision',z.decision,'auteur',z.auteur,'date',z.date,'motif',z.motif) order by z.id),'[]'::jsonb) from private.hc_stockage_prolongation_decisions_v1 z where z.prolongation_id=p.id)) row
    from private.hc_stockage_prolongations_v1 p where p.client_id=p_client_id and private.hc_mode_paiement_devis(p.devis_id)='recette'
    order by p.cree_le desc,p.id desc offset p_offset limit p_limit) x;
 end if;
 return jsonb_build_object('active',(nd+np)>0,'declarations_total',nd,'prolongations_total',np,'declarations',rows,'prolongations',prolongations,'offset',p_offset,'limit',p_limit,'has_more',greatest(nd,np)>p_offset+p_limit);
end $$;
revoke all on function public.hc_stockage_assurance_historique_v166(uuid,boolean,integer,integer) from public,anon,authenticated;
grant execute on function public.hc_stockage_assurance_historique_v166(uuid,boolean,integer,integer) to authenticated;

create function public.hc_stockage_assurance_justificatif_historique_v166(p_client_id uuid,p_declaration bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a private.hc_stockage_assurance_declarations_v1%rowtype; path text;
begin
 if auth.uid() is null or public.est_admin() is distinct from true then raise exception 'Administration requise' using errcode='42501';end if;
 select x.* into a from private.hc_stockage_assurance_declarations_v1 x left join private.hc_stockage_assurance_preuves_v166 s on s.declaration_id=x.id
 where x.id=p_declaration and x.client_id=p_client_id and (s.snapshot->>'recette'='true' or private.hc_mode_paiement_devis(x.devis_id)='recette');
 if not found or not private.hc_stockage_assurance_piece_historique_v166(a.client_id,a.piece_id,a.piece_empreinte) then return jsonb_build_object('code','JUSTIFICATIF_ORIGINAL_INDISPONIBLE');end if;
 select p.chemin into path from public.pieces_mission p where p.id=a.piece_id and p.client_id=a.client_id;
 return jsonb_build_object('code','OK','chemin',path);
end $$;
revoke all on function public.hc_stockage_assurance_justificatif_historique_v166(uuid,bigint) from public,anon,authenticated;
grant execute on function public.hc_stockage_assurance_justificatif_historique_v166(uuid,bigint) to authenticated;