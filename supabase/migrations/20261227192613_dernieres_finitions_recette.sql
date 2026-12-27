-- Notification administrative à chaque nouvelle pièce de fin de mission reçue.
-- Additif ; préserve les événements précédents et futurs, même dans une migration combinée.
do $$
declare condition_evenement text;
begin
 select pg_get_expr(conbin,conrelid) into condition_evenement
 from pg_constraint where conrelid='public.notifications_espaces'::regclass
 and conname='notifications_espaces_evenement_check' and contype='c';
 if condition_evenement is null then raise exception 'Contrainte des événements introuvable'; end if;
 if position('piece_obligatoire_recue' in condition_evenement)=0 then
   alter table public.notifications_espaces drop constraint notifications_espaces_evenement_check;
   execute format('alter table public.notifications_espaces add constraint notifications_espaces_evenement_check check ((%s) or evenement = %L)',condition_evenement,'piece_obligatoire_recue');
 end if;
end $$;

create function private.hc_notification_piece_obligatoire_recue() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.mission_id is null or new.auteur_role is distinct from 'Partenaire'
 or new.etat is distinct from 'recu' or new.obligatoire is distinct from true
 or new.categorie not in ('lettre_signee','lettre_restitution','attestation_prestation')
 or not private.hc_documents_fin_actifs(new.mission_id) or not private.hc_notification_recette(new.mission_id,null) then return new; end if;
 -- Une pièce = un UUID : un retour corrigé est une nouvelle pièce, tandis
 -- qu'une répétition du même événement conserve la clé de dédoublonnage.
 perform private.hc_notification_creer('admin','piece_obligatoire_recue',new.mission_id,null,'piece-recue:'||new.id::text);
 return new;
end $$;
revoke all on function private.hc_notification_piece_obligatoire_recue() from public,anon,authenticated;
create trigger hc_notification_piece_obligatoire_recue after insert on public.pieces_mission
for each row execute function private.hc_notification_piece_obligatoire_recue();

-- Conserver la liste existante des événements, en y ajoutant deux événements privés.
do $$ declare c text; begin
 select pg_get_expr(conbin,conrelid) into c from pg_constraint where conrelid='public.notifications_espaces'::regclass and conname='notifications_espaces_evenement_check' and contype='c';
 if c is null then raise exception 'Contrainte des événements introuvable'; end if;
 alter table public.notifications_espaces drop constraint notifications_espaces_evenement_check;
 execute format('alter table public.notifications_espaces add constraint notifications_espaces_evenement_check check ((%s) or evenement in (%L,%L))',c,'signalement_mission','signalement_reponse');
end $$;

-- Recette uniquement. Aucune modification du statut, de l'EDL ou de la facturation.
create table private.hc_signalements_config(id boolean primary key default true check(id),recette_seule boolean not null default true);
insert into private.hc_signalements_config(id) values(true);
alter table private.hc_signalements_config enable row level security;
revoke all on private.hc_signalements_config from public,anon,authenticated;
create table public.signalements_mission(
 id uuid primary key, mission_id uuid not null references public.missions(id) on delete restrict,
 partenaire_id uuid not null references public.convoyeurs(id), auteur uuid not null,
 type text not null check(type in ('retard','panne','accident','sur_place','document','autre')),
 priorite text not null check(priorite in ('normale','urgente')),
 etat text not null default 'ouvert' check(etat in ('ouvert','en_cours','resolu')),
 cree_le timestamptz not null default now(), maj_le timestamptz not null default now()
);
create table public.signalements_messages(
 id uuid primary key, signalement_id uuid not null references public.signalements_mission(id) on delete restrict,
 auteur uuid not null, auteur_role text not null check(auteur_role in ('admin','convoyeur')),
 message text not null check(length(btrim(message)) between 3 and 2000),
 cree_le timestamptz not null default now()
);
create index signalements_mission_idx on public.signalements_mission(mission_id);
create index signalements_etat_idx on public.signalements_mission(etat,maj_le desc);
create index signalements_messages_idx on public.signalements_messages(signalement_id,cree_le,id);
alter table public.signalements_mission enable row level security;
alter table public.signalements_messages enable row level security;
revoke all on public.signalements_mission,public.signalements_messages from public,anon,authenticated;
grant select on public.signalements_mission,public.signalements_messages to authenticated;
create function private.hc_signalement_recette(mid uuid) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce((select not recette_seule from private.hc_signalements_config where id),false) or coalesce(private.hc_notification_recette(mid,null),false)
$$;
create function private.hc_signalement_lisible(sid uuid) returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and exists(select 1 from public.signalements_mission s join public.missions m on m.id=s.mission_id
 where s.id=sid and (public.est_admin() or (s.auteur=auth.uid() and s.partenaire_id=public.convoyeur_de_session() and m.convoyeur_id=s.partenaire_id and public.partenaire_actif() and private.mission_partenaire_recette_autorisee(m.id,s.partenaire_id))))
$$;
revoke all on function private.hc_signalement_recette(uuid),private.hc_signalement_lisible(uuid) from public,anon,authenticated;
grant execute on function private.hc_signalement_lisible(uuid) to authenticated;
create policy signalement_lecture on public.signalements_mission for select to authenticated using(private.hc_signalement_lisible(id));
create policy signalement_message_lecture on public.signalements_messages for select to authenticated using(private.hc_signalement_lisible(signalement_id));
create function public.hc_signalement_disponible(mid uuid) returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and exists(select 1 from public.missions m where m.id=mid and
 (public.est_admin() or (m.convoyeur_id=public.convoyeur_de_session() and public.partenaire_actif() and private.mission_partenaire_recette_autorisee(m.id,m.convoyeur_id)))
 and private.hc_signalement_recette(mid) and m.statut not in ('annule','annulee'))
$$;
create function public.hc_creer_signalement(mid uuid,sid uuid,msgid uuid,kind text,urg boolean,body text) returns uuid language plpgsql security definer set search_path='' as $$
declare m public.missions%rowtype; s public.signalements_mission%rowtype; pid uuid:=public.convoyeur_de_session();
begin
 select * into m from public.missions where id=mid for update;
 if auth.uid() is null or pid is null or public.est_admin() or not public.hc_signalement_disponible(mid) or m.convoyeur_id is distinct from pid or m.statut in ('terminee','annule','annulee') then raise exception 'Signalement indisponible pour cette mission';end if;
 select * into s from public.signalements_mission where id=sid;
 if found then
  if s.mission_id=mid and s.auteur=auth.uid() and exists(select 1 from public.signalements_messages x where x.id=msgid and x.signalement_id=sid and x.message=btrim(body)) then return sid;end if;
  raise exception 'Identifiant déjà utilisé';
 end if;
 insert into public.signalements_mission(id,mission_id,partenaire_id,auteur,type,priorite) values(sid,mid,pid,auth.uid(),kind,case when urg or kind='accident' then 'urgente' else 'normale' end);
 insert into public.signalements_messages values(msgid,sid,auth.uid(),'convoyeur',btrim(body),now());
 perform private.hc_notification_creer('admin','signalement_mission',mid,null,'signalement:'||sid::text);
 return sid;
end$$;
create function public.hc_repondre_signalement(sid uuid,msgid uuid,body text,action text default null) returns uuid language plpgsql security definer set search_path='' as $$
declare s public.signalements_mission%rowtype; m public.missions%rowtype; adm boolean:=public.est_admin(); new_state text; x public.signalements_messages%rowtype;
begin
 select * into s from public.signalements_mission where id=sid for update;
 if s.id is null or not private.hc_signalement_lisible(sid) or not private.hc_signalement_recette(s.mission_id) then raise exception 'Signalement indisponible';end if;
 select * into m from public.missions where id=s.mission_id for update;
 if not adm and (m.convoyeur_id is distinct from s.partenaire_id or not public.partenaire_actif() or action is not null) then raise exception 'Action non autorisée';end if;
 select * into x from public.signalements_messages where id=msgid;
 if found then
  if x.signalement_id=sid and x.auteur=auth.uid() and x.message=btrim(body) then return sid;end if;
  raise exception 'Identifiant déjà utilisé';
 end if;
 if s.etat='resolu' then raise exception 'Signalement résolu';end if;
 if action is not null and action not in ('en_cours','resolu') then raise exception 'État invalide';end if;
 new_state:=case when adm and action is not null then action when adm and s.etat='ouvert' then 'en_cours' else s.etat end;
 insert into public.signalements_messages values(msgid,sid,auth.uid(),case when adm then 'admin' else 'convoyeur' end,btrim(body),now());
 update public.signalements_mission set etat=new_state,maj_le=now() where id=sid;
 if adm then
  if m.convoyeur_id=s.partenaire_id then perform private.hc_notification_creer('convoyeur','signalement_reponse',m.id,null,'signalement-message:'||msgid::text,s.partenaire_id);end if;
 else perform private.hc_notification_creer('admin','signalement_mission',m.id,null,'signalement-message:'||msgid::text);end if;
 return sid;
end$$;
revoke all on function public.hc_signalement_disponible(uuid),public.hc_creer_signalement(uuid,uuid,uuid,text,boolean,text),public.hc_repondre_signalement(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.hc_signalement_disponible(uuid),public.hc_creer_signalement(uuid,uuid,uuid,text,boolean,text),public.hc_repondre_signalement(uuid,uuid,text,text) to authenticated;

-- PROPOSITION DE MIGRATION, à appliquer uniquement après validation en recette.
-- Reprend les 32 colonnes existantes, même propriétaire, privilèges et clause
-- d'identité ; CREATE OR REPLACE append-only. Pas d'accès EDL ni rémunération.
-- La vue historique est une projection filtrée par auth.uid() ; ne pas
-- modifier security_invoker sans vérifier les droits SELECT des tables.
-- Activation indépendante des notifications / fin mission. Toujours recette seule
-- par défaut ; absence de ligne ou valeur NULL = fermé hors QA. Pas de changement
-- à la bascule globale tant qu'une autorisation explicite n'est pas donnée.
CREATE TABLE IF NOT EXISTS private.hc_suivi_client_configuration (
 id boolean PRIMARY KEY DEFAULT true CHECK (id),
 recette_seule boolean NOT NULL DEFAULT true
);
ALTER TABLE private.hc_suivi_client_configuration ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_suivi_client_configuration FROM PUBLIC, anon, authenticated;
INSERT INTO private.hc_suivi_client_configuration(id,recette_seule)
VALUES (true,true) ON CONFLICT (id) DO NOTHING;
CREATE FUNCTION private.hc_suivi_client_restitution_autorisee(mid uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT auth.uid() IS NOT NULL AND EXISTS (SELECT 1 FROM public.missions m JOIN public.clients c ON c.id=m.client_id WHERE m.id=mid AND c.auth_user_id=auth.uid())
 AND (coalesce((SELECT NOT cfg.recette_seule FROM private.hc_suivi_client_configuration cfg WHERE cfg.id),false) OR coalesce(private.hc_notification_recette(mid,NULL::uuid),false))
$$;
REVOKE ALL ON FUNCTION private.hc_suivi_client_restitution_autorisee(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.hc_suivi_client_restitution_autorisee(uuid) TO authenticated;
CREATE OR REPLACE VIEW public.v_mes_missions AS
SELECT m.id, m.reference, m.type_mission, m.statut, m.client_id,
 NULL::uuid AS convoyeur_id, NULL::text AS convoyeur_prenom,
 m.ville_depart, m.ville_arrivee, m.ville_intervention,
 CASE WHEN EXISTS (SELECT 1 FROM public.preparations_missions p
       WHERE p.id=m.preparation_id AND (p.plan->>'kind')='apres_stockage'
         AND (p.plan->>'retrait_veille')='true')
   THEN m.date_livraison ELSE m.date_prise_en_charge END AS date_prise_en_charge,
 m.date_livraison, m.date_intervention,m.date_fin_intervention,
 m.prestation,m.nb_vehicules,NULL::numeric AS prix_ttc,m.created_at,
 e.id IS NOT NULL AS evaluee,e.id AS evaluation_id,e.note_totale AS evaluation_note,
 e.created_at AS evaluee_le,m.reference_courte,m.marque_modele,m.immatriculation,
 m.adresse_depart,m.adresse_arrivee,m.adresse_intervention,m.heure_intervention,
 m.heure_debut_intervention,m.heure_fin_intervention,m.consignes,
 -- Seules les données planifiées nécessaires à la restitution sont ajoutées.
 CASE WHEN gate.autorise THEN m.restitution END AS restitution,
 CASE WHEN gate.autorise AND m.restitution IS TRUE THEN m.date_restitution_depart END AS date_restitution_depart,
 CASE WHEN gate.autorise AND m.restitution IS TRUE THEN m.date_restitution_arrivee END AS date_restitution_arrivee,
 CASE WHEN gate.autorise AND m.restitution IS TRUE THEN m.adresse_restitution END AS adresse_restitution,
 CASE WHEN gate.autorise AND m.restitution IS TRUE THEN m.restit_marque_modele END AS restit_marque_modele,
 CASE WHEN gate.autorise AND m.restitution IS TRUE THEN m.restit_immatriculation END AS restit_immatriculation
 FROM public.missions m
 JOIN public.clients c ON c.id=m.client_id
 LEFT JOIN public.convoyeurs cv ON cv.id=m.convoyeur_id
 LEFT JOIN public.evaluations e ON e.mission_id=m.id
 CROSS JOIN LATERAL (
   SELECT private.hc_suivi_client_restitution_autorisee(m.id) AS autorise
 ) gate
 WHERE c.auth_user_id=auth.uid();
-- Les GRANT existants sont conservés par CREATE OR REPLACE.
-- Aucune modification des politiques RLS existantes, du statut ou des données mission.
-- Bascule globale plus tard, explicitement autorisée : UPDATE private.hc_suivi_client_configuration SET recette_seule=false WHERE id;

