-- Boîte personnelle, indépendante de l'ancien journal d'envoi.
-- Aucune reprise historique, aucun transport e-mail/push. Par défaut,
-- la préversion n'émet que pour les dossiers de recette identifiés.
create table private.hc_notifications_configuration (
  id boolean primary key default true check(id),
  recette_seule boolean not null default true
);
insert into private.hc_notifications_configuration(id) values(true);
alter table private.hc_notifications_configuration enable row level security;
revoke all on private.hc_notifications_configuration from public,anon,authenticated;

create table public.notifications_espaces (
  id uuid primary key default gen_random_uuid(),
  destinataire uuid not null,
  espace text not null check(espace in ('admin','client','convoyeur')),
  evenement text not null check(evenement in ('candidature_recue','mission_attribuee','mission_planifiee','mission_demarrage','mission_a_valider','mission_terminee','devis_envoye','paiement_confirme','bienvenue')),
  mission_id uuid references public.missions(id) on delete cascade,
  devis_id uuid references public.devis(id) on delete cascade,
  cle text not null,
  cree_le timestamptz not null default now(),
  lu_le timestamptz,
  check(case when evenement='bienvenue' then espace in ('client','convoyeur') and mission_id is null and devis_id is null else (mission_id is not null)::int+(devis_id is not null)::int=1 end),
  unique(destinataire,espace,cle)
);
create index notifications_espaces_liste on public.notifications_espaces(destinataire,espace,cree_le desc,id);
create index notifications_espaces_non_lues on public.notifications_espaces(destinataire,espace) where lu_le is null;
create index notifications_espaces_mission on public.notifications_espaces(mission_id) where mission_id is not null;
create index notifications_espaces_devis on public.notifications_espaces(devis_id) where devis_id is not null;
alter table public.notifications_espaces enable row level security;
revoke all on public.notifications_espaces from public,anon,authenticated;
grant select on public.notifications_espaces to authenticated;
grant update(lu_le) on public.notifications_espaces to authenticated;

-- Ne jamais se fier à un rôle demandé par le navigateur. Le lien doit
-- conserver un droit effectif sur le dossier, même après réattribution.
create function private.hc_notification_accessible(n public.notifications_espaces) returns boolean
language sql stable security definer set search_path='' as $$
 select n.destinataire=auth.uid() and case n.espace
 when 'admin' then public.est_admin()
 when 'client' then (n.evenement='bienvenue' and exists(select 1 from public.comptes_clients cc where cc.auth_user_id=auth.uid())) or exists(
   select 1 from public.clients c where c.auth_user_id=auth.uid() and
   (exists(select 1 from public.missions m where m.id=n.mission_id and m.client_id=c.id)
   or exists(select 1 from public.devis d where d.id=n.devis_id and d.client_id=c.id)))
 when 'convoyeur' then (n.evenement='bienvenue' and exists(select 1 from public.convoyeurs cp where cp.auth_user_id=auth.uid() and cp.statut='actif' and cp.bloque is false)) or exists(
   select 1 from public.convoyeurs c join public.missions m on m.id=n.mission_id
   where c.auth_user_id=auth.uid() and c.statut='actif' and c.bloque is false
     and private.mission_partenaire_recette_autorisee(m.id,c.id)
     and (m.convoyeur_id=c.id or exists(select 1 from public.opportunites o
          join public.opportunite_candidatures oc on oc.opportunite_id=o.id
          where o.mission_id=m.id and oc.convoyeur_id=c.id and oc.etat='retenu')))
 else false end
$$;
revoke all on function private.hc_notification_accessible(public.notifications_espaces) from public,anon,authenticated;
grant execute on function private.hc_notification_accessible(public.notifications_espaces) to authenticated;
create policy notifications_lecture on public.notifications_espaces for select to authenticated
using(destinataire=(select auth.uid()) and private.hc_notification_accessible(notifications_espaces));
create policy notifications_lues on public.notifications_espaces for update to authenticated
using(destinataire=(select auth.uid()) and private.hc_notification_accessible(notifications_espaces) and lu_le is null)
with check(destinataire=(select auth.uid()) and private.hc_notification_accessible(notifications_espaces) and lu_le is not null);

-- Générateurs internes seulement, pas d'insertion possible par le client.
create function private.hc_notification_recette(p_mission uuid,p_devis uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select coalesce(private.devis_est_recette(p_devis),false)
 or exists(select 1 from public.missions m left join public.preparations_missions p on p.id=m.preparation_id
   where m.id=p_mission and (coalesce(m.reference,'') like 'TEST-%'
      or private.devis_est_recette(m.devis_source_id) or private.devis_est_recette(p.devis_id)))
 or exists(select 1 from public.devis d join public.clients c on c.id=d.client_id
   where d.id=p_devis and lower(btrim(c.email)) in ('kibaly500+hcqa25@gmail.com','kibaly500+qa-final01@gmail.com')
     and (coalesce(c.prenom,'')||' '||coalesce(c.nom,'')) ilike '%TEST-QA%')
$$;
create function private.hc_notification_creer(p_espace text,p_evenement text,p_mission uuid,p_devis uuid,p_cle text,p_partenaire uuid default null)
returns void language plpgsql security definer set search_path='' as $$
declare test boolean; mode_recette boolean;
begin
 test:=private.hc_notification_recette(p_mission,p_devis);
 select recette_seule into mode_recette from private.hc_notifications_configuration where id;
 if coalesce(mode_recette,true) and not test then return; end if;
 if p_espace='admin' then
   insert into public.notifications_espaces(destinataire,espace,evenement,mission_id,devis_id,cle)
     select distinct a.auth_user_id,p_espace,p_evenement,p_mission,p_devis,p_cle from public.admins a
     where a.actif is true and a.auth_user_id is not null and (not test or lower(btrim(a.email))='helixcarpro@gmail.com')
     on conflict(destinataire,espace,cle) do nothing;
 elsif p_espace='client' then
   insert into public.notifications_espaces(destinataire,espace,evenement,mission_id,devis_id,cle)
     select distinct c.auth_user_id,p_espace,p_evenement,p_mission,p_devis,p_cle from public.clients c
     where c.auth_user_id is not null and (not test or lower(btrim(c.email)) in ('kibaly500+hcqa25@gmail.com','kibaly500+qa-final01@gmail.com'))
     and (exists(select 1 from public.missions m where m.id=p_mission and m.client_id=c.id)
          or exists(select 1 from public.devis d where d.id=p_devis and d.client_id=c.id))
     on conflict(destinataire,espace,cle) do nothing;
 elsif p_espace='convoyeur' then
   insert into public.notifications_espaces(destinataire,espace,evenement,mission_id,devis_id,cle)
     select c.auth_user_id,p_espace,p_evenement,p_mission,p_devis,p_cle from public.convoyeurs c
     where c.id=p_partenaire and c.auth_user_id is not null and c.statut='actif' and c.bloque is false
       and private.mission_partenaire_recette_autorisee(p_mission,c.id)
       and (not test or private.partenaire_recette_autorise(c.id))
     on conflict(destinataire,espace,cle) do nothing;
 end if;
end $$;

create function private.hc_notification_mission() returns trigger
language plpgsql security definer set search_path='' as $$
declare avant_statut text; avant_partenaire uuid; k text;
begin
 if tg_op='UPDATE' then avant_statut:=old.statut;avant_partenaire:=old.convoyeur_id; end if;
 k:=new.id::text;
 if new.convoyeur_id is not null and new.statut in ('acceptee','en_cours','restitution_requise','restitution_en_cours')
   and (new.convoyeur_id is distinct from avant_partenaire or coalesce(avant_statut,'') in ('brouillon','en_attente')) then
   perform private.hc_notification_creer('convoyeur','mission_attribuee',new.id,null,'attribution:'||k,new.convoyeur_id);
   perform private.hc_notification_creer('client','mission_planifiee',new.id,null,'planification:'||k);
 end if;
 if new.statut is distinct from avant_statut then
   if new.statut='en_cours' then
     perform private.hc_notification_creer('client','mission_demarrage',new.id,null,'demarrage:'||k);
   elsif new.statut='fini' then
     perform private.hc_notification_creer('admin','mission_a_valider',new.id,null,'validation:'||k);
   elsif new.statut='terminee' then
     perform private.hc_notification_creer('client','mission_terminee',new.id,null,'terminee:'||k);
     if new.convoyeur_id is not null then
       perform private.hc_notification_creer('convoyeur','mission_terminee',new.id,null,'terminee:'||k,new.convoyeur_id);
     end if;
   end if;
 end if;
 return new;
end $$;
create function private.hc_notification_candidature() returns trigger
language plpgsql security definer set search_path='' as $$
declare m uuid;
begin
 select mission_id into m from public.opportunites where id=new.opportunite_id;
 if m is null then return new; end if;
 if tg_op='INSERT' and new.etat='a_etudier' then
   perform private.hc_notification_creer('admin','candidature_recue',m,null,'candidature:'||new.id::text);
 end if;
 if new.etat='retenu' then
   if tg_op='INSERT' or old.etat is distinct from 'retenu' then
     perform private.hc_notification_creer('convoyeur','mission_attribuee',m,null,'attribution:'||m::text,new.convoyeur_id);
   end if;
 end if;
 return new;
end $$;
create function private.hc_notification_opportunite() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.statut='pourvue' and old.statut is distinct from 'pourvue' then
   perform private.hc_notification_creer('client','mission_planifiee',new.mission_id,null,'planification:'||new.mission_id::text);
 end if;
 return new;
end $$;
create function private.hc_notification_devis() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.version_envoyee is not null and new.version_envoyee is distinct from old.version_envoyee then
   perform private.hc_notification_creer('client','devis_envoye',null,new.id,'devis:'||new.id::text||':'||new.version_envoyee::text);
 end if;
 if new.paiement_statut='paye' and old.paiement_statut is distinct from 'paye' then
   perform private.hc_notification_creer('admin','paiement_confirme',null,new.id,'paiement:'||new.id::text);
 end if;
 return new;
end $$;
revoke all on function private.hc_notification_recette(uuid,uuid),
 private.hc_notification_creer(text,text,uuid,uuid,text,uuid),
 private.hc_notification_mission(),private.hc_notification_candidature(),
 private.hc_notification_opportunite(),private.hc_notification_devis() from public,anon,authenticated;
create trigger hc_notifications_missions after insert or update of statut,convoyeur_id on public.missions
for each row execute function private.hc_notification_mission();
create trigger hc_notifications_candidatures after insert or update of etat on public.opportunite_candidatures
for each row execute function private.hc_notification_candidature();
create trigger hc_notifications_opportunites after update of statut on public.opportunites
for each row execute function private.hc_notification_opportunite();
create trigger hc_notifications_devis after update of version_envoyee,paiement_statut on public.devis
for each row execute function private.hc_notification_devis();

-- Saluer un NOUVEL espace réellement créé/activé, une seule fois.
-- Le numéro client permanent est attribué au compte, pas à une demande.
-- Aucun backfill des comptes historiques ni accueil fictif à chaque connexion.
create function private.hc_notification_bienvenue() returns trigger
language plpgsql security definer set search_path='' as $$
declare mode_recette boolean; adresse_test boolean; espace_cible text;
begin
 select recette_seule into mode_recette from private.hc_notifications_configuration where id;
 if tg_table_name='comptes_clients' then
   espace_cible:='client';
   select exists(select 1 from public.clients c where c.auth_user_id=new.auth_user_id
      and lower(btrim(c.email)) in ('kibaly500+hcqa25@gmail.com','kibaly500+qa-final01@gmail.com')
      and (coalesce(c.prenom,'')||' '||coalesce(c.nom,'')) ilike '%TEST-QA%') into adresse_test;
 else
   espace_cible:='convoyeur';
   if new.auth_user_id is null or new.statut is distinct from 'actif' or new.bloque is distinct from false then return new; end if;
   if tg_op='UPDATE' and old.auth_user_id is not distinct from new.auth_user_id and old.statut='actif' then return new; end if;
   adresse_test:=private.partenaire_recette_autorise(new.id);
 end if;
 if coalesce(mode_recette,true) and not coalesce(adresse_test,false) then return new; end if;
 insert into public.notifications_espaces(destinataire,espace,evenement,cle)
 values(new.auth_user_id,espace_cible,'bienvenue','bienvenue')
 on conflict(destinataire,espace,cle) do nothing;
 return new;
end $$;
revoke all on function private.hc_notification_bienvenue() from public,anon,authenticated;
create trigger hc_notifications_bienvenue_client after insert on public.comptes_clients
for each row execute function private.hc_notification_bienvenue();
create trigger hc_notifications_bienvenue_partenaire after insert or update of statut,auth_user_id on public.convoyeurs
for each row execute function private.hc_notification_bienvenue();
