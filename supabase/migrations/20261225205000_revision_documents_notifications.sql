-- Révision d'une pièce refusée : nouvelle version privée liée à l'original.
-- Aucun effacement de document, aucun envoi e-mail/push.
alter table public.pieces_mission add column remplace_piece_id uuid references public.pieces_mission(id);
create unique index pieces_mission_revision_unique on public.pieces_mission(remplace_piece_id) where remplace_piece_id is not null;
alter table public.pieces_mission add constraint pieces_mission_revision_distincte check(remplace_piece_id is null or remplace_piece_id<>id);

-- Ce contrôle s'exécute après garder_piece, qui a fixé l'auteur réel et
-- vérifié le fichier privé. Il n'autorise jamais à réviser la pièce d'un tiers.
create function private.hc_garder_revision_piece() returns trigger
language plpgsql security definer set search_path='' as $$
declare ancienne public.pieces_mission%rowtype;
begin
 if tg_op='UPDATE' then
  if new.remplace_piece_id is distinct from old.remplace_piece_id then raise exception 'Lien de révision immuable' using errcode='42501';end if;
  return new;
 end if;
 if new.remplace_piece_id is null then return new;end if;
 select * into ancienne from public.pieces_mission where id=new.remplace_piece_id for update;
 if not found or ancienne.etat<>'a_corriger' or ancienne.auteur is distinct from auth.uid()
   or new.auteur is distinct from auth.uid() then
  raise exception 'Ce document ne peut pas être corrigé depuis votre compte' using errcode='42501';
 end if;
 if ancienne.client_id is distinct from new.client_id or ancienne.mission_id is distinct from new.mission_id
   or ancienne.categorie is distinct from new.categorie then
  raise exception 'La version corrigée doit rester dans le même dossier et le même type' using errcode='42501';
 end if;
 if exists(select 1 from public.pieces_mission p where p.remplace_piece_id=ancienne.id) then
  raise exception 'Une version corrigée a déjà été reçue';
 end if;
 -- Une obligation décidée par HelixCar survit à la correction.
 new.obligatoire:=ancienne.obligatoire;
 return new;
end $$;
revoke all on function private.hc_garder_revision_piece() from public,anon,authenticated;
create trigger hc_garder_revision_piece before insert or update on public.pieces_mission for each row execute function private.hc_garder_revision_piece();

-- Le contrôle de mission continue de bloquer la version courante refusée.
-- L'historique refusé reste intact mais n'empêche plus de valider la version corrigée.
create or replace function private.controler_fin_mission(mid uuid,decision text,commentaire text default null) returns void language plpgsql security definer set search_path='' as $$
declare m public.missions%rowtype; phases text[]; ids uuid[];
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Administration requise';end if;
 select * into m from public.missions where id=mid for update;
 if not found or m.convoyeur_id is null or m.statut not in ('edl_termine','fini','terminee') then raise exception 'Réalisation non terminée ou partenaire absent';end if;
 if m.validee_paiement then raise exception 'Mission déjà validée pour facturation';end if;
 if decision not in ('validee','a_corriger') or decision is null then raise exception 'Décision invalide';end if;
 if decision='a_corriger' and length(trim(coalesce(commentaire,'')))<3 then raise exception 'Précisez la correction attendue';end if;
 if decision='validee' then
  if coalesce(m.type_mission,'convoyage')='convoyage' then
   if nullif(trim(m.lettre_voiture_signee_url),'') is null then raise exception 'Lettre de voiture signée manquante';end if;
   phases:=case when m.restitution then array['depart','arrivee','restitution_depart','restitution_arrivee'] else array['depart','arrivee'] end;
   if exists(select 1 from unnest(phases) p where not exists(select 1 from public.etats_des_lieux e where e.mission_id=mid and e.phase=p and nullif(e.signature_url,'') is not null and e.vehicule_source_id is not distinct from m.vehicule_source_id)) then raise exception 'États des lieux signés incomplets';end if;
  end if;
  if exists(select 1 from public.pieces_mission p where p.mission_id=mid and (p.obligatoire or p.categorie='lettre_signee') and p.etat='a_corriger' and (p.categorie<>'lettre_signee' or 'pieces-missions/'||p.chemin=m.lettre_voiture_signee_url) and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Un document obligatoire reste à corriger';end if;
  if m.remuneration_prevue is null or m.remuneration_prevue<=0 then raise exception 'Rémunération à vérifier';end if;
 end if;
 select array_agg(id) into ids from public.etats_des_lieux where mission_id=mid;
 insert into public.controles_fin_mission(mission_id,decision,commentaire,lettre_url,edl_ids) values(mid,decision,nullif(trim(commentaire),''),m.lettre_voiture_signee_url,coalesce(ids,'{}'));
 if decision='validee' then
  if m.statut='edl_termine' then update public.missions set statut='fini' where id=mid;end if;
  update public.missions set statut='terminee',validee_paiement=true,date_validation_paiement=now(),prestation_validee_le=now() where id=mid;
  update public.pieces_mission set etat='valide' where mission_id=mid and (obligatoire or categorie='lettre_signee') and etat='recu' and (categorie<>'lettre_signee' or 'pieces-missions/'||chemin=m.lettre_voiture_signee_url);
 end if;
end $$;

-- Notification privée et directement liée à la pièce. Aucun contenu de
-- document ni commentaire n'est copié dans la boîte de notifications.
alter table public.notifications_espaces add column piece_id uuid references public.pieces_mission(id) on delete cascade;
alter table public.notifications_espaces drop constraint notifications_espaces_evenement_check;
alter table public.notifications_espaces add constraint notifications_espaces_evenement_check check(evenement in ('candidature_recue','mission_attribuee','mission_planifiee','mission_demarrage','mission_a_valider','mission_terminee','devis_envoye','paiement_confirme','bienvenue','document_a_corriger'));
alter table public.notifications_espaces add constraint notifications_espaces_piece_check check(case when evenement='document_a_corriger' then piece_id is not null and mission_id is not null and espace='convoyeur' else piece_id is null end);
create index notifications_espaces_piece on public.notifications_espaces(piece_id) where piece_id is not null;
create function private.hc_notification_correction_piece() returns trigger language plpgsql security definer set search_path='' as $$
declare test boolean; mode_recette boolean;
begin
 if new.etat<>'a_corriger' or old.etat='a_corriger' or new.mission_id is null or new.auteur_role<>'Partenaire' then return new;end if;
 if nullif(trim(new.commentaire),'') is null then return new;end if;
 test:=private.hc_notification_recette(new.mission_id,null);
 select recette_seule into mode_recette from private.hc_notifications_configuration where id;
 if coalesce(mode_recette,true) and not test then return new;end if;
 insert into public.notifications_espaces(destinataire,espace,evenement,mission_id,piece_id,cle)
 select c.auth_user_id,'convoyeur','document_a_corriger',m.id,new.id,'correction:'||new.id::text
 from public.missions m join public.convoyeurs c on c.id=m.convoyeur_id
 where m.id=new.mission_id and c.auth_user_id=new.auteur and c.statut='actif' and c.bloque is false
 and private.mission_partenaire_recette_autorisee(m.id,c.id)
 and (not test or private.partenaire_recette_autorise(c.id))
 on conflict(destinataire,espace,cle) do nothing;
 return new;
end $$;
revoke all on function private.hc_notification_correction_piece() from public,anon,authenticated;
create trigger hc_notification_correction_piece after update of etat on public.pieces_mission for each row execute function private.hc_notification_correction_piece();
