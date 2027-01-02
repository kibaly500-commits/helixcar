-- CANDIDAT DE RECETTE, non installé. Scope fermé par défaut.
begin;
create table private.hc_stockage_assurance_scope_v1(
 client_id uuid primary key references public.clients(id),
 devis_id uuid not null references public.devis(id),
 revision bigint not null default 0,
 email text not null,
 site_reference text not null default 'parking-recette' check(char_length(site_reference) between 3 and 120),
 expire_at timestamptz not null
);
alter table private.hc_stockage_assurance_scope_v1 enable row level security;
revoke all on private.hc_stockage_assurance_scope_v1 from public,anon,authenticated;
create table private.hc_stockage_assurance_declarations_v1(
 id bigint generated always as identity primary key,
 client_id uuid not null references public.clients(id),
 devis_id uuid not null references public.devis(id),
 vehicule text not null,
 empreinte text not null,
 version_texte text not null check(version_texte='stockage-assurance-v1'),
 texte text not null,
 decision text not null check(decision in ('oui','non','incertain')),
 piece_id uuid references public.pieces_mission(id),
 piece_empreinte text,
 auteur uuid not null,
 cree_le timestamptz not null default now(),
 check(decision='oui' or piece_id is null),
 check((piece_id is null)=(piece_empreinte is null))
);
create index hc_stockage_assurance_declaration_client_v1 on private.hc_stockage_assurance_declarations_v1(client_id,vehicule,id desc);
alter table private.hc_stockage_assurance_declarations_v1 enable row level security;
revoke all on private.hc_stockage_assurance_declarations_v1 from public,anon,authenticated;
create table private.hc_stockage_assurance_controles_v1(
 declaration_id bigint primary key references private.hc_stockage_assurance_declarations_v1(id),
 decision text not null check(decision in ('valide','a_corriger')),
 debut date,
 fin date,
 motif text not null check(char_length(motif) between 3 and 500),
 auteur uuid not null,
 controle_le timestamptz not null default now(),
 check(decision<>'valide' or (debut is not null and fin is not null and fin>=debut))
);
alter table private.hc_stockage_assurance_controles_v1 enable row level security;
revoke all on private.hc_stockage_assurance_controles_v1 from public,anon,authenticated;
create function private.hc_stockage_assurance_texte_v1() returns text
 language sql immutable set search_path='' as $$
 select 'Je certifie avoir vérifié auprès de mon assureur que les véhicules confiés à HelixCar restent couverts pendant toute la durée du stockage, notamment contre le vol, l’incendie, le vandalisme et les dommages. Je m''engage à transmettre les justificatifs demandés et à signaler toute modification ou interruption de cette couverture avant la prise en charge.'::text;
$$;
revoke all on function private.hc_stockage_assurance_texte_v1() from public,anon,authenticated;
-- Projection exacte ; aucune ancienne demande ou convoyage simple auto-enrôlé.
-- Le quote doit exister, le dossier et ses véhicules doivent correspondre à la version actuelle.
create function private.hc_stockage_assurance_contexte_v1(cid uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare c public.clients%rowtype; d public.devis%rowtype; v record; rows jsonb:='[]'; nb integer; debut date; fin date; key text; identity jsonb; emp text; site_ref text; scope_devis uuid; scope_ouverte boolean;
begin
 select * into c from public.clients where id=cid;
 if not found or c.type_service not in ('stockage','convoyage_stockage') or c.type_service is null then return jsonb_build_object('active',false);end if;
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
end $$;
revoke all on function private.hc_stockage_assurance_contexte_v1(uuid) from public,anon,authenticated;
create function private.hc_stockage_assurance_piece_v1(cid uuid,pid uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.pieces_mission p join public.clients c on c.id=p.client_id
 join storage.buckets b on b.id='pieces-missions' and not b.public
 join storage.objects o on o.bucket_id=b.id and o.name=p.chemin
 where p.id=pid and p.client_id=cid and p.mission_id is null and p.auteur_role='Client'
 and p.auteur=c.auth_user_id and p.chemin like cid::text||'/'||c.auth_user_id::text||'/%'
 and p.etat in ('recu','valide') and not coalesce(p.partage_partenaire,false)
 and not exists(select 1 from public.pieces_mission n where n.remplace_piece_id=p.id));
$$;
revoke all on function private.hc_stockage_assurance_piece_v1(uuid,uuid) from public,anon,authenticated;
-- Liaison immuable au véritable objet. Un remplacement au même chemin invalide toute ancienne preuve.
create function private.hc_stockage_assurance_piece_empreinte_v1(cid uuid,pid uuid)
returns text language sql stable security definer set search_path='' as $$
 select md5(jsonb_build_object('id',o.id,'version',o.version,'updated_at',o.updated_at,'metadata',o.metadata)::text)
 from public.pieces_mission p join storage.objects o on o.bucket_id='pieces-missions' and o.name=p.chemin
 where p.id=pid and private.hc_stockage_assurance_piece_v1(cid,pid);
$$;
revoke all on function private.hc_stockage_assurance_piece_empreinte_v1(uuid,uuid) from public,anon,authenticated;

create function private.hc_stockage_assurance_ok_v1(cid uuid)
returns boolean language plpgsql volatile security definer set search_path='' as $$
declare ctx jsonb; v jsonb; a private.hc_stockage_assurance_declarations_v1%rowtype; r private.hc_stockage_assurance_controles_v1%rowtype;
begin
 ctx:=private.hc_stockage_assurance_contexte_v1(cid);
 if ctx->>'active'='false' then return true;end if;
 if ctx->>'code' is distinct from 'OK' or ctx->>'scope_ouverte' is distinct from 'true' or jsonb_array_length(ctx->'vehicules')=0 then return false;end if;
 for v in select value from jsonb_array_elements(ctx->'vehicules') loop
  select * into a from private.hc_stockage_assurance_declarations_v1 where client_id=cid and vehicule=v->>'vehicule' order by id desc limit 1;
  if not found or a.empreinte is distinct from v->>'empreinte' or a.devis_id::text is distinct from ctx->>'devis_id' or a.decision<>'oui'
  or a.texte is distinct from private.hc_stockage_assurance_texte_v1() or a.piece_empreinte is distinct from private.hc_stockage_assurance_piece_empreinte_v1(cid,a.piece_id) or a.piece_empreinte is null then return false;end if;
  select * into r from private.hc_stockage_assurance_controles_v1 where declaration_id=a.id;
  if not found or r.decision<>'valide' or r.debut>(v->>'debut')::date or r.fin<(v->>'fin')::date or r.fin<(clock_timestamp() at time zone 'Europe/Paris')::date then return false;end if;
 end loop;return true;
end $$;
revoke all on function private.hc_stockage_assurance_ok_v1(uuid) from public,anon,authenticated;
create function public.hc_stockage_assurance_lire_v1(p_client_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare ctx jsonb; v jsonb; a record; rows jsonb:='[]'; docs jsonb; state text;
begin
 if auth.uid() is null or (not public.est_admin() and not private.client_piece(p_client_id)) then raise exception 'Accès refusé' using errcode='42501';end if;
 ctx:=private.hc_stockage_assurance_contexte_v1(p_client_id);
 if ctx->>'code' is distinct from 'OK' then return ctx;end if;
 for v in select value from jsonb_array_elements(ctx->'vehicules') loop
  select d.id,d.decision,d.piece_id,d.piece_empreinte,d.cree_le,d.empreinte,r.decision controle,r.debut,r.fin,r.motif into a
  from private.hc_stockage_assurance_declarations_v1 d left join private.hc_stockage_assurance_controles_v1 r on r.declaration_id=d.id
  where d.client_id=p_client_id and d.vehicule=v->>'vehicule' order by d.id desc limit 1;
  state:=case when not found or a.empreinte is distinct from v->>'empreinte' then 'a_declarer'
   when a.decision<>'oui' then 'non_confirme'
   when a.piece_id is null then 'justificatif_manquant'
   when a.controle='a_corriger' or a.piece_empreinte is distinct from private.hc_stockage_assurance_piece_empreinte_v1(p_client_id,a.piece_id) then 'a_corriger'
   when a.controle='valide' and a.debut<=(v->>'debut')::date and a.fin>=(v->>'fin')::date and a.fin>=(clock_timestamp() at time zone 'Europe/Paris')::date then 'valide'
   else 'a_controler' end;
  rows:=rows||jsonb_build_array(v||jsonb_build_object('etat',state,'declaration_id',case when a.empreinte=v->>'empreinte' then a.id end,
    'decision',case when a.empreinte=v->>'empreinte' then a.decision end,'piece_id',case when a.empreinte=v->>'empreinte' then a.piece_id end,
    'cree_le',case when a.empreinte=v->>'empreinte' then a.cree_le end,'motif',case when a.empreinte=v->>'empreinte' then a.motif end));
 end loop;
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'libelle',coalesce(p.libelle,p.nom)) order by p.created_at desc),'[]') into docs
 from public.pieces_mission p where p.client_id=p_client_id and private.hc_stockage_assurance_piece_v1(p_client_id,p.id);
 return ctx||jsonb_build_object('vehicules',rows,'documents',docs,'texte',private.hc_stockage_assurance_texte_v1(),'version_texte','stockage-assurance-v1','ok',private.hc_stockage_assurance_ok_v1(p_client_id));
end $$;
revoke all on function public.hc_stockage_assurance_lire_v1(uuid) from public,anon,authenticated;
grant execute on function public.hc_stockage_assurance_lire_v1(uuid) to authenticated;
create function public.hc_stockage_assurance_declarer_v1(p_client_id uuid,p_vehicule text,p_devis_id uuid,p_empreinte text,p_version_texte text,p_decision text,p_piece_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare ctx jsonb; v jsonb; a private.hc_stockage_assurance_declarations_v1%rowtype; eid bigint; piece_fp text;
begin
 if auth.uid() is null or not private.client_piece(p_client_id) then raise exception 'Compte client requis' using errcode='42501';end if;
 perform 1 from public.clients where id=p_client_id for update;
 perform 1 from private.hc_stockage_assurance_scope_v1 where client_id=p_client_id and expire_at>clock_timestamp() for update;
 if not found then return jsonb_build_object('code','RECETTE_NON_AUTORISEE');end if;
 ctx:=private.hc_stockage_assurance_contexte_v1(p_client_id);
 if ctx->>'code' is distinct from 'OK' or ctx->>'devis_id' is distinct from p_devis_id::text or p_version_texte is distinct from 'stockage-assurance-v1'
 or p_decision is null or p_decision not in ('oui','non','incertain') then return jsonb_build_object('code','DOSSIER_A_RECONTROLER');end if;
 select value into v from jsonb_array_elements(ctx->'vehicules') where value->>'vehicule'=p_vehicule;
 if not found or p_empreinte is distinct from v->>'empreinte' then return jsonb_build_object('code','VEHICULE_MODIFIE');end if;
 piece_fp:=private.hc_stockage_assurance_piece_empreinte_v1(p_client_id,p_piece_id);
 if p_piece_id is not null and (p_decision<>'oui' or piece_fp is null) then return jsonb_build_object('code','JUSTIFICATIF_INVALIDE');end if;
 if exists(select 1 from private.hc_stockage_assurance_declarations_v1 d join private.hc_stockage_assurance_controles_v1 r on r.declaration_id=d.id
 where d.client_id=p_client_id and d.vehicule=p_vehicule and d.empreinte=p_empreinte and d.piece_empreinte=piece_fp and r.decision='a_corriger')
 then return jsonb_build_object('code','CORRECTION_NOUVEAU_JUSTIFICATIF');end if;
 select * into a from private.hc_stockage_assurance_declarations_v1 where client_id=p_client_id and vehicule=p_vehicule order by id desc limit 1;
 if found and a.empreinte=p_empreinte and a.piece_id is not distinct from p_piece_id and a.piece_empreinte is not distinct from piece_fp and a.decision=p_decision
 and not exists(select 1 from private.hc_stockage_assurance_controles_v1 where declaration_id=a.id and decision='a_corriger')
 then return jsonb_build_object('code','DEJA_ENREGISTREE','id',a.id);end if;
 insert into private.hc_stockage_assurance_declarations_v1(client_id,devis_id,vehicule,empreinte,version_texte,texte,decision,piece_id,piece_empreinte,auteur)
 values(p_client_id,p_devis_id,p_vehicule,p_empreinte,p_version_texte,private.hc_stockage_assurance_texte_v1(),p_decision,p_piece_id,piece_fp,auth.uid()) returning id into eid;
 update private.hc_stockage_assurance_scope_v1 set revision=revision+1 where client_id=p_client_id;
 return jsonb_build_object('code','ENREGISTREE','id',eid);
end $$;
revoke all on function public.hc_stockage_assurance_declarer_v1(uuid,text,uuid,text,text,text,uuid) from public,anon,authenticated;
grant execute on function public.hc_stockage_assurance_declarer_v1(uuid,text,uuid,text,text,text,uuid) to authenticated;
create function public.hc_stockage_assurance_controler_v1(p_declaration bigint,p_decision text,p_debut date,p_fin date,p_motif text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a private.hc_stockage_assurance_declarations_v1%rowtype; ctx jsonb; v jsonb; motif text:=btrim(coalesce(p_motif,''));
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Administration requise' using errcode='42501';end if;
 select * into a from private.hc_stockage_assurance_declarations_v1 where id=p_declaration;
 if not found then return jsonb_build_object('code','DECLARATION_INCONNUE');end if;
 perform 1 from public.clients where id=a.client_id for update;
 perform 1 from private.hc_stockage_assurance_scope_v1 where client_id=a.client_id and expire_at>clock_timestamp() for update;
 if not found then return jsonb_build_object('code','RECETTE_NON_AUTORISEE');end if;
 ctx:=private.hc_stockage_assurance_contexte_v1(a.client_id);
 if ctx->>'code' is distinct from 'OK' or a.decision<>'oui' or a.id is distinct from (select max(d.id) from private.hc_stockage_assurance_declarations_v1 d where d.client_id=a.client_id and d.vehicule=a.vehicule)
 or p_decision is null or p_decision not in ('valide','a_corriger') or char_length(motif) not between 3 and 500 then return jsonb_build_object('code','DECLARATION_MODIFIEE');end if;
 select value into v from jsonb_array_elements(ctx->'vehicules') where value->>'vehicule'=a.vehicule;
 if not found or a.empreinte is distinct from v->>'empreinte' then return jsonb_build_object('code','VEHICULE_MODIFIE');end if;
 if p_decision='valide' and (a.piece_empreinte is null or a.piece_empreinte is distinct from private.hc_stockage_assurance_piece_empreinte_v1(a.client_id,a.piece_id) or p_debut is null or p_fin is null or p_debut>(v->>'debut')::date or p_fin<(v->>'fin')::date or p_fin<(clock_timestamp() at time zone 'Europe/Paris')::date)
 then return jsonb_build_object('code','JUSTIFICATIF_OU_COUVERTURE_INSUFFISANTE');end if;
 insert into private.hc_stockage_assurance_controles_v1(declaration_id,decision,debut,fin,motif,auteur) values(a.id,p_decision,p_debut,p_fin,motif,auth.uid()) on conflict do nothing;
 if not found then return jsonb_build_object('code','DEJA_CONTROLE');end if;
 update private.hc_stockage_assurance_scope_v1 set revision=revision+1 where client_id=a.client_id;
 return jsonb_build_object('code','ENREGISTRE');
end $$;
revoke all on function public.hc_stockage_assurance_controler_v1(bigint,text,date,date,text) from public,anon,authenticated;
grant execute on function public.hc_stockage_assurance_controler_v1(bigint,text,date,date,text) to authenticated;
-- Garde indépendante de l'UI ou RPC utilisée. L'ancien périmètre est inchangé.
create function private.hc_stockage_assurance_garde_v1()
returns trigger language plpgsql security definer set search_path='' as $$
declare cid uuid; doit_verifier boolean:=false;
begin
 if tg_table_name in ('validations_preparation_dossiers','planning_passages_clients','missions') then
   cid:=new.client_id;
 end if;
 if tg_table_name='validations_preparation_dossiers' then doit_verifier:=true;
 elsif tg_table_name='planning_passages_clients' then
   doit_verifier:=new.evenement like 'client:'||cid::text||':%:avant_stockage' and new.cles_effectuees_le is not null and coalesce(new.cles_reponse,true)
       and (case when tg_op='INSERT' then true else new.cles_effectuees_le is distinct from old.cles_effectuees_le or coalesce(old.cles_reponse,true) is false or new.evenement is distinct from old.evenement or new.client_id is distinct from old.client_id end);
 elsif tg_table_name='missions' then
   -- Garde seulement démarrage du trajet entrant; permettre une restitution/sortie après révocation.
   doit_verifier:=coalesce(new.type_mission,'convoyage')='convoyage' and new.statut='en_cours'
     and (case when tg_op='INSERT' then true else new.statut is distinct from old.statut end)
     and exists(select 1 from public.preparations_missions p where p.id=new.preparation_id and p.client_id=cid and p.plan->>'kind'='avant_stockage');
 elsif tg_table_name='planning_helixcar' then
   select p.client_id,(p.plan->>'kind'='avant_stockage') into cid,doit_verifier from public.preparations_missions p where p.id=new.preparation_id;
   doit_verifier:=coalesce(doit_verifier,false) and new.cles_effectuees_le is not null and coalesce(new.cles_reponse,true)
       and (case when tg_op='INSERT' then true else new.cles_effectuees_le is distinct from old.cles_effectuees_le or coalesce(old.cles_reponse,true) is false or new.preparation_id is distinct from old.preparation_id end);
 elsif tg_table_name='planning_restitutions' then
   select p.client_id into cid from public.preparations_missions p where p.id=new.preparation_id;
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
  if not private.hc_stockage_assurance_ok_v1(cid) then raise exception 'Stockage non confirmé : déclaration et justificatif de couverture à contrôler pour chaque véhicule.' using errcode='23514';end if;
 end if;
 return new;
end $$;
revoke all on function private.hc_stockage_assurance_garde_v1() from public,anon,authenticated;
create trigger hc_stockage_assurance_validation_v1 before insert or update on private.validations_preparation_dossiers for each row execute function private.hc_stockage_assurance_garde_v1();
create trigger hc_stockage_assurance_depot_v1 before insert or update on public.planning_passages_clients for each row execute function private.hc_stockage_assurance_garde_v1();
create trigger hc_stockage_assurance_depart_v1 before insert or update on public.missions for each row execute function private.hc_stockage_assurance_garde_v1();
create trigger hc_stockage_assurance_reception_v1 before insert or update on public.planning_helixcar for each row execute function private.hc_stockage_assurance_garde_v1();
create trigger hc_stockage_assurance_retour_v1 before insert or update on public.planning_restitutions for each row execute function private.hc_stockage_assurance_garde_v1();
commit;
