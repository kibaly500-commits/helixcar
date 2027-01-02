-- Les documents obligatoires correspondent à une mission entière, pas à un trajet intermédiaire.
-- Les documents et les missions déjà clôturés ne sont ni modifiés ni rejoués.
-- La base est partagée avec l'ancienne production : activation recette seule.
-- Le jour de la mise en production, une décision explicite fera basculer le flag.
create table private.hc_documents_fin_configuration (id boolean primary key default true check(id),recette_seule boolean not null default true);
insert into private.hc_documents_fin_configuration(id,recette_seule) values(true,true);
alter table private.hc_documents_fin_configuration enable row level security;
revoke all on private.hc_documents_fin_configuration from public,anon,authenticated;
create function private.hc_documents_fin_actifs(mid uuid) returns boolean language sql stable security definer set search_path='' as $$
 select not coalesce((select recette_seule from private.hc_documents_fin_configuration where id),true) or private.hc_notification_recette(mid,null)
$$;
revoke all on function private.hc_documents_fin_actifs(uuid) from public,anon,authenticated;
-- Le partenaire et le sélecteur de documents reçoivent uniquement un booléen
-- pour les missions auxquelles ils avaient déjà accès.
do $$ declare def text; begin
 select pg_get_functiondef('private.contextes_documents()'::regprocedure) into def;
 if position('reference,m.type_mission' in def)=0 or position('''demande'' from public.clients' in def)=0 then raise exception 'Contrat contextes_documents inattendu';end if;
 def:=replace(def,'reference,m.type_mission','reference,m.type_mission,private.hc_documents_fin_actifs(m.id) documents_fin_actifs');
 def:=replace(def,'''demande'' from public.clients','''demande'',false from public.clients');execute def;
 select pg_get_functiondef('private.missions_du_partenaire()'::regprocedure) into def;
 if position('jsonb_build_object(''partenaire_retenu'',true)' in def)=0 then raise exception 'Contrat missions_du_partenaire inattendu';end if;
 execute replace(def,'jsonb_build_object(''partenaire_retenu'',true)','jsonb_build_object(''partenaire_retenu'',true,''documents_fin_actifs'',private.hc_documents_fin_actifs(m.id))');
end $$;

alter table public.pieces_mission drop constraint pieces_mission_categorie_check;
alter table public.pieces_mission add constraint pieces_mission_categorie_check check(categorie in ('document','lettre_signee','lettre_restitution','attestation_prestation'));

create function private.hc_garder_document_fin() returns trigger language plpgsql security definer set search_path='' as $$
declare m public.missions%rowtype; fin timestamp; phases text[];
begin
 if new.categorie not in ('lettre_signee','lettre_restitution','attestation_prestation') then return new; end if;
 if not private.hc_documents_fin_actifs(new.mission_id) then
  if new.categorie='lettre_signee' then return new;end if;
  raise exception 'Ce nouveau document est disponible uniquement dans une mission de recette';
 end if;
 if tg_op='UPDATE' then
  if new.mission_id is distinct from old.mission_id then raise exception 'Le document de fin reste attaché à sa mission';end if;
  return new;
 end if;
 select * into m from public.missions where id=new.mission_id for update;
 if not found or m.validee_paiement or m.convoyeur_id is null or auth.uid() is null or not (public.est_admin() or (m.convoyeur_id=public.convoyeur_de_session() and public.partenaire_actif())) then raise exception 'Document de fin réservé à la mission attribuée avant validation finale';end if;
 if new.categorie in ('lettre_signee','lettre_restitution') then
  if coalesce(m.type_mission,'convoyage')<>'convoyage' or m.statut not in ('edl_termine','fini') or (new.categorie='lettre_restitution' and not coalesce(m.restitution,false)) then raise exception 'Les lettres signées se déposent seulement à la fin de la mission complète, après les états des lieux';end if;
  phases:=case when m.restitution then array['depart','arrivee','restitution_depart','restitution_arrivee'] else array['depart','arrivee'] end;
  if exists(select 1 from unnest(phases) p where not exists(select 1 from public.etats_des_lieux e where e.mission_id=m.id and e.phase=p and nullif(e.signature_url,'') is not null and e.vehicule_source_id is not distinct from m.vehicule_source_id)) then raise exception 'États des lieux signés incomplets';end if;
 else
  if m.type_mission not in ('nettoyage','professionnel') or m.statut not in ('acceptee','en_cours','fini') then raise exception 'Attestation réservée à une intervention attribuée';end if;
  if m.statut<>'fini' then
   select max(upper(c)) into fin from private.creneaux_mission(to_jsonb(m)) c;
   if fin is null or (statement_timestamp() at time zone 'Europe/Paris')<fin then raise exception 'Attestation disponible à la fin du créneau de prestation';end if;
  end if;
 end if;
 if new.remplace_piece_id is null and exists(select 1 from public.pieces_mission p where p.mission_id=m.id and p.categorie=new.categorie and p.etat<>'remplace' and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Document déjà transmis. Utilisez la demande de correction pour renvoyer une version';end if;
 new.obligatoire:=true;
 return new;
end $$;
revoke all on function private.hc_garder_document_fin() from public,anon,authenticated;
create trigger hc_z_document_fin before insert or update on public.pieces_mission for each row execute function private.hc_garder_document_fin();

create or replace function private.garder_suivi_intervention() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.type_mission not in ('nettoyage','professionnel') or auth.uid() is null then return new; end if;
 if new.statut in ('restitution_requise','restitution_en_cours','edl_termine') and new.statut is distinct from old.statut then
   raise exception 'Une intervention ne suit pas les étapes de transport.' using errcode='23514';
 end if;
 if not public.est_admin() then
   if new.lettre_voiture_signee_url is distinct from old.lettre_voiture_signee_url
      or new.lettre_voiture_signee_date is distinct from old.lettre_voiture_signee_date then
     raise exception 'La lettre de voiture concerne uniquement le convoyage.' using errcode='42501';
   end if;
   if new.statut is distinct from old.statut and not (
     (old.statut='acceptee' and new.statut='en_cours')
     or (not private.hc_documents_fin_actifs(new.id) and old.statut='en_cours' and new.statut='fini')
     or (private.hc_documents_fin_actifs(new.id) and old.statut in ('acceptee','en_cours') and new.statut='fini' and exists(select 1 from public.pieces_mission p where p.mission_id=new.id and p.categorie='attestation_prestation' and p.auteur=auth.uid() and p.etat in ('recu','valide') and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)))
   ) then
     raise exception 'Transition d’intervention non autorisée ; la confirmation finale appartient à HelixCar.' using errcode='42501';
   end if;
 end if;
 return new;
end $$;
revoke all on function private.garder_suivi_intervention() from public,anon,authenticated;

-- La lettre aller conserve son pointeur historique ; la restitution est une
-- pièce distincte dans le même dossier. Le statut fini n'arrive qu'après les deux.
create or replace function private.rattacher_lettre_privee() returns trigger language plpgsql security definer set search_path='' as $$
declare m public.missions%rowtype; complet boolean;
begin
 if new.categorie not in ('lettre_signee','lettre_restitution','attestation_prestation') then return new;end if;
 select * into m from public.missions where id=new.mission_id for update;
 if not private.hc_documents_fin_actifs(m.id) then
  if new.categorie<>'lettre_signee' then raise exception 'Document de recette uniquement';end if;
  if not found or coalesce(m.type_mission,'convoyage')<>'convoyage' or m.statut not in ('edl_termine','fini') or m.validee_paiement then raise exception 'La lettre signée se dépose après les états des lieux et avant validation finale';end if;
  if not public.est_admin() and not (m.convoyeur_id=public.convoyeur_de_session() and public.partenaire_actif()) then raise exception 'Lettre réservée au partenaire affecté ou à HelixCar';end if;
  update public.missions set lettre_voiture_signee_url='pieces-missions/'||new.chemin,lettre_voiture_signee_date=now(),statut='fini' where id=m.id;return new;
 end if;
 if new.categorie='attestation_prestation' then
  -- Le dépôt signé confirme la réalisation sans inventer un démarrage rétroactif.
  if m.statut in ('acceptee','en_cours') then update public.missions set statut='fini' where id=m.id;end if;
  return new;
 end if;
 complet:=(new.categorie='lettre_signee' or nullif(trim(m.lettre_voiture_signee_url),'') is not null) and (not coalesce(m.restitution,false) or exists(select 1 from public.pieces_mission p where p.mission_id=m.id and p.categorie='lettre_restitution' and p.etat<>'remplace' and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)));
 if new.categorie='lettre_signee' then
  update public.missions set lettre_voiture_signee_url='pieces-missions/'||new.chemin,lettre_voiture_signee_date=now(),statut=case when complet then 'fini' else m.statut end where id=m.id;
 elsif complet and m.statut='edl_termine' then update public.missions set statut='fini' where id=m.id;
 end if;
 return new;
end $$;

-- Même règle si quelqu’un tente une transition directe depuis un autre écran.
-- Une mission déjà clôturée avant cette migration conserve ses droits historiques.
create function private.hc_garder_cloture_documents() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or not private.hc_documents_fin_actifs(new.id) then return new;end if;
 if new.lettre_voiture_signee_url is distinct from old.lettre_voiture_signee_url and nullif(trim(new.lettre_voiture_signee_url),'') is not null and not exists(select 1 from public.pieces_mission p where p.mission_id=new.id and p.categorie='lettre_signee' and 'pieces-missions/'||p.chemin=new.lettre_voiture_signee_url and p.etat in ('recu','valide') and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Transmettez la lettre signée depuis les documents privés de la mission';end if;
 if new.statut is not distinct from old.statut or new.statut not in ('fini','terminee') then return new;end if;
 if coalesce(new.type_mission,'convoyage')='convoyage' then
  if nullif(trim(new.lettre_voiture_signee_url),'') is null then raise exception 'Lettre de voiture signée (livraison) manquante';end if;
  if new.restitution and not exists(select 1 from public.pieces_mission p where p.mission_id=new.id and p.categorie='lettre_restitution' and p.etat<>'remplace' and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Lettre de voiture signée (restitution) manquante';end if;
 elsif new.type_mission in ('professionnel','nettoyage') and not exists(select 1 from public.pieces_mission p where p.mission_id=new.id and p.categorie='attestation_prestation' and p.etat<>'remplace' and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Attestation de prestation signée manquante';end if;
 if new.statut='terminee' and exists(select 1 from public.pieces_mission p where p.mission_id=new.id and (p.obligatoire or p.categorie in ('lettre_signee','lettre_restitution','attestation_prestation')) and p.etat='a_corriger' and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Un document obligatoire reste à corriger';end if;
 return new;
end $$;
revoke all on function private.hc_garder_cloture_documents() from public,anon,authenticated;
create trigger hc_garde_cloture_documents before update of statut,lettre_voiture_signee_url on public.missions for each row execute function private.hc_garder_cloture_documents();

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
   if nullif(trim(m.lettre_voiture_signee_url),'') is null then raise exception 'Lettre de voiture signée (aller) manquante';end if;
   if private.hc_documents_fin_actifs(mid) and m.restitution and m.statut<>'terminee' and not exists(select 1 from public.pieces_mission p where p.mission_id=mid and p.categorie='lettre_restitution' and p.etat<>'remplace' and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Lettre de voiture signée (restitution) manquante';end if;
   phases:=case when m.restitution then array['depart','arrivee','restitution_depart','restitution_arrivee'] else array['depart','arrivee'] end;
   if exists(select 1 from unnest(phases) p where not exists(select 1 from public.etats_des_lieux e where e.mission_id=mid and e.phase=p and nullif(e.signature_url,'') is not null and e.vehicule_source_id is not distinct from m.vehicule_source_id)) then raise exception 'États des lieux signés incomplets';end if;
  elsif private.hc_documents_fin_actifs(mid) and m.type_mission in ('nettoyage','professionnel') and m.statut<>'terminee' and not exists(select 1 from public.pieces_mission p where p.mission_id=mid and p.categorie='attestation_prestation' and p.etat<>'remplace' and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Attestation de prestation signée manquante';
  end if;
  if exists(select 1 from public.pieces_mission p where p.mission_id=mid and (p.obligatoire or p.categorie in ('lettre_signee','lettre_restitution','attestation_prestation')) and p.etat='a_corriger' and (p.categorie<>'lettre_signee' or 'pieces-missions/'||p.chemin=m.lettre_voiture_signee_url) and not exists(select 1 from public.pieces_mission v where v.remplace_piece_id=p.id)) then raise exception 'Un document obligatoire reste à corriger';end if;
  if m.remuneration_prevue is null or m.remuneration_prevue<=0 then raise exception 'Rémunération à vérifier';end if;
 end if;
 select array_agg(id) into ids from public.etats_des_lieux where mission_id=mid;
 insert into public.controles_fin_mission(mission_id,decision,commentaire,lettre_url,edl_ids) values(mid,decision,nullif(trim(commentaire),''),m.lettre_voiture_signee_url,coalesce(ids,'{}'));
 if decision='validee' then
  if m.statut='edl_termine' then update public.missions set statut='fini' where id=mid;end if;
  update public.missions set statut='terminee',validee_paiement=true,date_validation_paiement=now(),prestation_validee_le=now() where id=mid;
  update public.pieces_mission set etat='valide' where mission_id=mid and (obligatoire or categorie in ('lettre_signee','lettre_restitution','attestation_prestation')) and etat='recu' and (categorie<>'lettre_signee' or 'pieces-missions/'||chemin=m.lettre_voiture_signee_url);
 end if;
end $$;

