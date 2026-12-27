-- Recette uniquement. Ajout isolé, aucun document existant n'est modifié.
create table private.hc_doc_signes_config(id boolean primary key default true check(id),recette_seule boolean not null default true);
insert into private.hc_doc_signes_config(id) values(true);
alter table private.hc_doc_signes_config enable row level security;
revoke all on private.hc_doc_signes_config from public,anon,authenticated;

create table public.demandes_documents_mission(
 id uuid primary key default gen_random_uuid(),
 preparation_id uuid references public.preparations_missions(id) on delete set null,
 mission_id uuid references public.missions(id) on delete restrict,
 titre text not null check(length(btrim(titre)) between 1 and 120),
 consigne text check(length(consigne)<=1000),
 echeance date,
 obligatoire boolean not null default true,
 source_chemin text not null unique,
 auteur uuid not null,
 cree_le timestamptz not null default now(),
 annule_le timestamptz,
 motif_annulation text,
 check(mission_id is not null or preparation_id is not null or annule_le is not null)
);
create index demandes_doc_mission_idx on public.demandes_documents_mission(mission_id);
create index demandes_doc_prep_idx on public.demandes_documents_mission(preparation_id);
create table public.retours_documents_mission(
 id uuid primary key default gen_random_uuid(),
 demande_id uuid not null references public.demandes_documents_mission(id) on delete restrict,
 partenaire_id uuid not null references public.convoyeurs(id),
 auteur uuid not null,
 chemin text not null unique,
 envoye_le timestamptz not null default now(),
 remplace_id uuid unique references public.retours_documents_mission(id),
 etat text not null default 'recu' check(etat in ('recu','a_corriger','valide')),
 commentaire text check(length(commentaire)<=1000),
 controle_le timestamptz,
 controle_par uuid,
 check(remplace_id is null or remplace_id<>id)
);
create index retours_doc_demande_idx on public.retours_documents_mission(demande_id,partenaire_id,envoye_le desc);
alter table public.demandes_documents_mission enable row level security;
alter table public.retours_documents_mission enable row level security;
revoke all on public.demandes_documents_mission,public.retours_documents_mission from public,anon,authenticated;
grant select on public.demandes_documents_mission,public.retours_documents_mission to authenticated;

create function private.hc_doc_signes_actif(mid uuid,pid uuid) returns boolean language sql stable security definer set search_path='' as $$
 select not coalesce((select recette_seule from private.hc_doc_signes_config where id),true)
 or private.hc_notification_recette(mid,(select devis_id from public.preparations_missions where id=pid))
$$;
create function private.hc_demande_doc_lisible(did uuid) returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and exists(select 1 from public.demandes_documents_mission d left join public.missions m on m.id=d.mission_id
 where d.id=did and (public.est_admin() or (d.annule_le is null and m.statut not in ('annulee','annule') and m.convoyeur_id=public.convoyeur_de_session() and public.partenaire_actif() and private.mission_partenaire_recette_autorisee(m.id,m.convoyeur_id))))
$$;
create policy demandes_doc_lecture on public.demandes_documents_mission for select to authenticated using(private.hc_demande_doc_lisible(id));
create policy retours_doc_lecture on public.retours_documents_mission for select to authenticated using(private.hc_demande_doc_lisible(demande_id) and (public.est_admin() or auteur=auth.uid()));

-- Tous les objets de ce nouveau bucket sont privés ; la politique restrictive
-- empêche qu'une politique générale héritée ouvre l'accès par erreur.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('demandes-documents-mission','demandes-documents-mission',false,10485760,array['application/pdf','image/jpeg','image/png','image/webp']);
create function private.hc_doc_chemin_valide(f text,kind text,did uuid,uid uuid) returns boolean language sql immutable set search_path='' as $$
 select f ~ ('^'||kind||'/'||did::text||'/'||uid::text||'/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](pdf|jpg|jpeg|png|webp)$')
$$;
create function private.hc_doc_stockage(p text,action text) returns boolean language plpgsql stable security definer set search_path='' as $$
declare did uuid; u uuid:=auth.uid(); k text; d public.demandes_documents_mission%rowtype; m public.missions%rowtype;
begin
 if u is null or p !~ '^(source|retour)/[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}[.](pdf|jpg|jpeg|png|webp)$' then return false;end if;
 begin did:=split_part(p,'/',2)::uuid;exception when others then return false;end;
 k:=split_part(p,'/',1);
 select * into d from public.demandes_documents_mission where id=did;
 if action='select' then
  if k='source' then return (d.source_chemin=p and private.hc_demande_doc_lisible(did)) or (public.est_admin() and split_part(p,'/',3)=u::text and d.id is null);end if;
  return exists(select 1 from public.retours_documents_mission r where r.chemin=p and private.hc_demande_doc_lisible(r.demande_id) and (public.est_admin() or r.auteur=u)) or (private.hc_demande_doc_lisible(did) and split_part(p,'/',3)=u::text and not exists(select 1 from public.retours_documents_mission r where r.chemin=p));
 elsif action='delete' then
  return split_part(p,'/',3)=u::text and ((k='source' and public.est_admin() and d.id is null) or (k='retour' and private.hc_demande_doc_lisible(did) and not exists(select 1 from public.retours_documents_mission r where r.chemin=p)));
 elsif action='insert' then
  if not private.hc_doc_chemin_valide(p,k,did,u) then return false;end if;
  if k='source' then return public.est_admin() and d.id is null;end if;
  if d.id is null or d.annule_le is not null or not private.hc_demande_doc_lisible(did) then return false;end if;
  select * into m from public.missions where id=d.mission_id;
  return m.id is not null and not coalesce(m.validee_paiement,false) and m.statut not in ('annule','annulee','terminee') and m.convoyeur_id=public.convoyeur_de_session() and private.hc_doc_signes_actif(m.id,d.preparation_id) and not exists(select 1 from public.retours_documents_mission r where r.demande_id=d.id and r.partenaire_id=m.convoyeur_id and r.etat<>'a_corriger' and not exists(select 1 from public.retours_documents_mission n where n.remplace_id=r.id));
 end if;
 return false;
end $$;
create policy hc_custom_docs_anon on storage.objects as restrictive for all to anon using(bucket_id<>'demandes-documents-mission') with check(bucket_id<>'demandes-documents-mission');
create policy hc_custom_docs_read on storage.objects for select to authenticated using(bucket_id='demandes-documents-mission' and private.hc_doc_stockage(name,'select'));
create policy hc_custom_docs_read_guard on storage.objects as restrictive for select to authenticated using(bucket_id<>'demandes-documents-mission' or private.hc_doc_stockage(name,'select'));
create policy hc_custom_docs_insert on storage.objects for insert to authenticated with check(bucket_id='demandes-documents-mission' and private.hc_doc_stockage(name,'insert'));
create policy hc_custom_docs_insert_guard on storage.objects as restrictive for insert to authenticated with check(bucket_id<>'demandes-documents-mission' or private.hc_doc_stockage(name,'insert'));
create policy hc_custom_docs_update_guard on storage.objects as restrictive for update to authenticated using(bucket_id<>'demandes-documents-mission') with check(bucket_id<>'demandes-documents-mission');
create policy hc_custom_docs_delete on storage.objects for delete to authenticated using(bucket_id='demandes-documents-mission' and private.hc_doc_stockage(name,'delete'));
create policy hc_custom_docs_delete_guard on storage.objects as restrictive for delete to authenticated using(bucket_id<>'demandes-documents-mission' or private.hc_doc_stockage(name,'delete'));

alter table public.notifications_espaces drop constraint notifications_espaces_evenement_check;
alter table public.notifications_espaces add constraint notifications_espaces_evenement_check check(evenement in ('candidature_recue','mission_attribuee','mission_planifiee','mission_demarrage','mission_a_valider','mission_terminee','devis_envoye','paiement_confirme','bienvenue','document_a_corriger','document_a_signer','document_signe_recu','document_signe_a_corriger'));

-- Demande source : rattachée au brouillon enregistré ou à la mission créée,
-- jamais à une annonce publique. L'administrateur contrôle le document.
create function private.hc_creer_demande_document(did uuid,mid uuid,pid uuid,titre text,consigne text,echeance date,obligatoire boolean,chemin text)
returns uuid language plpgsql security definer set search_path='' as $$
declare p public.preparations_missions%rowtype; m public.missions%rowtype;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Administration requise';end if;
 if did is null or (mid is null and pid is null) then raise exception 'Sélectionnez une mission ou son brouillon';end if;
 if pid is not null then
  select * into p from public.preparations_missions where id=pid for update;
  if not found or (mid is not null and mid is distinct from p.mission_id) then raise exception 'Brouillon introuvable';end if;
  mid:=p.mission_id;
 end if;
 if mid is not null then
  select * into m from public.missions where id=mid for update;
  if not found or m.statut in ('annule','annulee','terminee') or coalesce(m.validee_paiement,false) then raise exception 'Mission clôturée ou inaccessible';end if;
 end if;
 if not private.hc_doc_signes_actif(mid,pid) then raise exception 'Disponible uniquement en recette';end if;
 if not private.hc_doc_chemin_valide(chemin,'source',did,auth.uid()) or not exists(select 1 from storage.objects where bucket_id='demandes-documents-mission' and name=chemin) then raise exception 'Document source non enregistré';end if;
 insert into public.demandes_documents_mission(id,preparation_id,mission_id,titre,consigne,echeance,obligatoire,source_chemin,auteur)
 values(did,pid,mid,btrim(titre),nullif(btrim(consigne),''),echeance,coalesce(obligatoire,true),chemin,auth.uid());
 if m.convoyeur_id is not null then perform private.hc_notification_creer('convoyeur','document_a_signer',mid,null,'doc-signature:'||did::text||':'||m.convoyeur_id::text,m.convoyeur_id);end if;
 return did;
end $$;
create function private.hc_retour_document(did uuid, rid uuid, chemin text) returns uuid language plpgsql security definer set search_path='' as $$
declare d public.demandes_documents_mission%rowtype; m public.missions%rowtype; ancien public.retours_documents_mission%rowtype; partenaire uuid;
begin
 if auth.uid() is null or not public.partenaire_actif() then raise exception 'Partenaire non autorisé';end if;
 select * into d from public.demandes_documents_mission where id=did;
 if d.mission_id is null then raise exception 'Mission non attribuée';end if;
 select * into m from public.missions where id=d.mission_id for update;
 select * into d from public.demandes_documents_mission where id=did for update;
 partenaire:=public.convoyeur_de_session();
 if m.convoyeur_id is distinct from partenaire or partenaire is null or not private.mission_partenaire_recette_autorisee(m.id,partenaire) or d.annule_le is not null or m.statut in ('annule','annulee','terminee') or coalesce(m.validee_paiement,false) or not private.hc_doc_signes_actif(m.id,d.preparation_id) then raise exception 'Mission non attribuée ou clôturée';end if;
 select * into ancien from public.retours_documents_mission r where r.demande_id=did and r.partenaire_id=partenaire and not exists(select 1 from public.retours_documents_mission n where n.remplace_id=r.id) order by r.envoye_le desc limit 1 for update;
 if ancien.id is not null and ancien.etat<>'a_corriger' then raise exception 'Document déjà renvoyé ; attendez le contrôle HelixCar';end if;
 if rid is null or not private.hc_doc_chemin_valide(chemin,'retour',did,auth.uid()) or not exists(select 1 from storage.objects where bucket_id='demandes-documents-mission' and name=chemin) then raise exception 'Document signé non enregistré';end if;
 insert into public.retours_documents_mission(id,demande_id,partenaire_id,auteur,chemin,remplace_id) values(rid,did,partenaire,auth.uid(),chemin,ancien.id);
 perform private.hc_notification_creer('admin','document_signe_recu',m.id,null,'doc-retour:'||rid::text);
 return rid;
end $$;
create function private.hc_controler_retour_document(rid uuid,decision text,commentaire text default null) returns void language plpgsql security definer set search_path='' as $$
declare r public.retours_documents_mission%rowtype; d public.demandes_documents_mission%rowtype; m public.missions%rowtype;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Administration requise';end if;
 if decision not in ('valide','a_corriger') or decision is null or (decision='a_corriger' and length(btrim(coalesce(commentaire,'')))<3) then raise exception 'Précisez la correction demandée';end if;
 select * into r from public.retours_documents_mission where id=rid;
 select * into d from public.demandes_documents_mission where id=r.demande_id;
 select * into m from public.missions where id=d.mission_id for update;
 select * into d from public.demandes_documents_mission where id=r.demande_id for update;
 select * into r from public.retours_documents_mission where id=rid for update;
 if m.id is null or m.convoyeur_id is distinct from r.partenaire_id or m.statut in ('annule','annulee','terminee') or coalesce(m.validee_paiement,false) or d.annule_le is not null or r.etat<>'recu' or exists(select 1 from public.retours_documents_mission n where n.remplace_id=rid) then raise exception 'Ce retour ne peut plus être contrôlé';end if;
 update public.retours_documents_mission set etat=decision,commentaire=case when decision='a_corriger' then btrim($3) else null end,controle_le=now(),controle_par=auth.uid() where id=rid;
 if decision='a_corriger' then perform private.hc_notification_creer('convoyeur','document_signe_a_corriger',m.id,null,'doc-correction:'||rid::text,r.partenaire_id);end if;
end $$;
create function private.hc_annuler_demande_document(did uuid,motif text) returns void language plpgsql security definer set search_path='' as $$
declare d public.demandes_documents_mission%rowtype; m public.missions%rowtype;
begin
 if auth.uid() is null or not public.est_admin() or length(btrim(coalesce(motif,'')))<3 then raise exception 'Précisez le motif';end if;
 select * into d from public.demandes_documents_mission where id=did;
 if d.mission_id is not null then select * into m from public.missions where id=d.mission_id for update;if m.statut in ('terminee','annulee','annule') or coalesce(m.validee_paiement,false) then raise exception 'Mission clôturée';end if;end if;
 update public.demandes_documents_mission set annule_le=now(),motif_annulation=btrim(motif) where id=did and annule_le is null;
 if not found then raise exception 'Demande introuvable ou annulée';end if;
end $$;
-- Le brouillon peut être modifié, mais la suppression de sa préparation archive
-- les demandes non publiées, sans supprimer les fichiers déjà déposés.
create function private.hc_lier_demande_doc_prep() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='DELETE' then
  update public.demandes_documents_mission set annule_le=coalesce(annule_le,now()),motif_annulation=coalesce(motif_annulation,'Préparation retirée') where preparation_id=old.id and mission_id is null;
  return old;
 end if;
 if new.mission_id is not null and new.mission_id is distinct from old.mission_id then
  update public.demandes_documents_mission set mission_id=new.mission_id where preparation_id=new.id and mission_id is null and annule_le is null;
 end if;
 return new;
end $$;
create trigger hc_doc_prep_lier after update of mission_id on public.preparations_missions for each row execute function private.hc_lier_demande_doc_prep();
create trigger hc_doc_prep_archiver before delete on public.preparations_missions for each row execute function private.hc_lier_demande_doc_prep();
create function private.hc_doc_notifier_attribution() returns trigger language plpgsql security definer set search_path='' as $$
declare d record;
begin
 if new.convoyeur_id is not null and (tg_op='INSERT' or new.convoyeur_id is distinct from old.convoyeur_id) then
  for d in select id from public.demandes_documents_mission where mission_id=new.id and annule_le is null loop
   perform private.hc_notification_creer('convoyeur','document_a_signer',new.id,null,'doc-signature:'||d.id::text||':'||new.convoyeur_id::text,new.convoyeur_id);
  end loop;
 end if;
 return new;
end $$;
create trigger hc_doc_attribution after insert or update of convoyeur_id on public.missions for each row execute function private.hc_doc_notifier_attribution();
create function private.hc_garder_docs_personnalises() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if (coalesce(new.validee_paiement,false) and not coalesce(old.validee_paiement,false)) or (new.statut='terminee' and old.statut<>'terminee') then
  if exists(select 1 from public.demandes_documents_mission d where d.mission_id=new.id and d.annule_le is null and d.obligatoire and not exists(select 1 from public.retours_documents_mission r where r.demande_id=d.id and r.partenaire_id=new.convoyeur_id and r.etat='valide' and not exists(select 1 from public.retours_documents_mission n where n.remplace_id=r.id))) then
   raise exception 'Un document personnalisé obligatoire attend votre validation';
  end if;
 end if;
 return new;
end $$;
create trigger hc_doc_garde_finale before update of statut,validee_paiement on public.missions for each row execute function private.hc_garder_docs_personnalises();

-- RPC invocables uniquement par les rôles authentifiés. Les fonctions privées
-- vérifient toujours le rôle, l'attribution et l'état de mission.
create function private.hc_doc_signes_disponible(mid uuid,pid uuid) returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and (public.est_admin() or (mid is not null and public.partenaire_actif() and exists(select 1 from public.missions m where m.id=mid and m.convoyeur_id=public.convoyeur_de_session()))) and private.hc_doc_signes_actif(mid,pid)
$$;
create function public.hc_doc_signes_disponible(mid uuid,pid uuid) returns boolean language sql stable set search_path='' as $$select private.hc_doc_signes_disponible(mid,pid)$$;
create function public.hc_creer_demande_document(did uuid,mid uuid,pid uuid,titre text,consigne text,echeance date,obligatoire boolean,chemin text) returns uuid language sql set search_path='' as $$select private.hc_creer_demande_document(did,mid,pid,titre,consigne,echeance,obligatoire,chemin)$$;
create function public.hc_retour_document(did uuid,rid uuid,chemin text) returns uuid language sql set search_path='' as $$select private.hc_retour_document(did,rid,chemin)$$;
create function public.hc_controler_retour_document(rid uuid,decision text,commentaire text default null) returns void language sql set search_path='' as $$select private.hc_controler_retour_document(rid,decision,commentaire)$$;
create function public.hc_annuler_demande_document(did uuid,motif text) returns void language sql set search_path='' as $$select private.hc_annuler_demande_document(did,motif)$$;
do $$ declare f record;begin
 for f in select p.oid::regprocedure sig,n.nspname,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('private','public') and p.proname in ('hc_doc_signes_actif','hc_doc_signes_disponible','hc_demande_doc_lisible','hc_doc_chemin_valide','hc_doc_stockage','hc_creer_demande_document','hc_retour_document','hc_controler_retour_document','hc_annuler_demande_document','hc_lier_demande_doc_prep','hc_doc_notifier_attribution','hc_garder_docs_personnalises') loop
  execute 'revoke all on function '||f.sig||' from public,anon,authenticated';
  if f.proname in ('hc_doc_signes_disponible','hc_demande_doc_lisible','hc_doc_stockage','hc_creer_demande_document','hc_retour_document','hc_controler_retour_document','hc_annuler_demande_document') then execute 'grant execute on function '||f.sig||' to authenticated';end if;
 end loop;
end $$;
