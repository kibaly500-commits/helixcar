-- STAGING LOCAL UNIQUEMENT. Ne pas appliquer au projet Supabase partagé.
-- Fonctionnement métier isolé; aucune ligne de facturation réelle, aucun e-mail,
-- aucun contrat réputé accepté, aucun paiement, aucune activation en production.
begin;
create table private.hc_annulation_staging_config(
 id boolean primary key default true check(id),
 simulation boolean not null default false,
 owner_uid uuid,
 effets_financiers_reels boolean not null default false check(not effets_financiers_reels)
);
insert into private.hc_annulation_staging_config default values;
create table private.hc_annulation_staging_dossiers(
 id uuid primary key default gen_random_uuid(),
 mission_id uuid not null unique references public.missions(id) on delete restrict,
 demande_id uuid not null unique,
 partenaire_id uuid not null references public.convoyeurs(id) on delete restrict,
 compte_partenaire uuid not null,
 client_id uuid not null references public.clients(id) on delete restrict,
 mission_reference text not null,
 demandeur uuid not null,
 initiateur text not null check(initiateur in('convoyeur','client','helixcar')),
 date_depart timestamptz not null,
 date_annulation timestamptz not null,
 version_mission timestamptz,
 brut_centimes bigint not null check(brut_centimes>0),
 taux smallint not null check(taux in(0,40,80,100)),
 etat text not null check(etat in('a_examiner','justifie','penalite_decidee_fictive','sans_indemnite','indemnite_a_preparer','contestee')),
 motif text,
 preuve_ref text,
 motif_decision text check(motif_decision in('accepte','insuffisant','incomplet','date','autre')),
 precision_decision text,
 decide_par uuid,
 decide_le timestamptz,
 contestation text,
 finalisee_le timestamptz,
 cree_le timestamptz not null default now(),
 check(initiateur<>'convoyeur' or etat='sans_indemnite' or preuve_ref is not null)
);
-- Dossier et ligne de préparation, jamais une facture ni une créance réelle.
create table private.hc_annulation_staging_lignes(
 dossier_id uuid primary key references private.hc_annulation_staging_dossiers(id),
 sens text not null check(sens in('vers_convoyeur','vers_helixcar')),
 montant_centimes bigint not null check(montant_centimes>=0),
 libelle text not null,
 etat text not null default 'brouillon_recette' check(etat in ('brouillon_recette','bloque_contestation')),
 financier_reel boolean not null default false check(not financier_reel),
 created_at timestamptz not null default now()
);
create table private.hc_annulation_staging_events(
 id bigint generated always as identity primary key,
 dossier_id uuid not null references private.hc_annulation_staging_dossiers(id),
 acteur uuid not null,
 action text not null,
 created_at timestamptz not null default now()
);
-- Intention interne uniquement, contenu non adressé, non expédiable.
create table private.hc_annulation_staging_messages(
 dossier_id uuid not null references private.hc_annulation_staging_dossiers(id),
 evenement text not null,
 message text not null,
 expedie boolean not null default false check(not expedie),
 primary key(dossier_id,evenement)
);
alter table private.hc_annulation_staging_config enable row level security;
alter table private.hc_annulation_staging_dossiers enable row level security;
alter table private.hc_annulation_staging_lignes enable row level security;
alter table private.hc_annulation_staging_events enable row level security;
alter table private.hc_annulation_staging_messages enable row level security;
revoke all on private.hc_annulation_staging_config,private.hc_annulation_staging_dossiers,private.hc_annulation_staging_lignes,private.hc_annulation_staging_events,private.hc_annulation_staging_messages from public,anon,authenticated;

create function private.hc_annulation_staging_admin() returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and public.est_admin() and exists(select 1 from private.hc_annulation_staging_config c where c.id and c.owner_uid=auth.uid())
$$;
create function private.hc_annulation_staging_enabled() returns void language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or not exists(select 1 from private.hc_annulation_staging_config c where c.id and c.simulation) then raise exception 'recette désactivée'; end if;
end $$;

-- Snapshot calculé côté serveur; la mission reste intacte pour demande partenaire
-- jusqu'à décision. Horaires de la fixture existante : timestamp Europe/Paris.
-- Vérifier type et conventions horaires réelles avant raccordement!
create function private.hc_annulation_staging_demande(p_mission uuid,p_demande uuid,p_initiateur text,p_motif text,p_preuve text)
returns uuid language plpgsql security definer set search_path='' as $$
declare m public.missions%rowtype; d private.hc_annulation_staging_dossiers%rowtype;
 a uuid:=auth.uid(); partenaire uuid; client uuid; debut timestamptz; t timestamptz:=now(); delai interval;
 et text; taux smallint:=0; montant bigint; nouveau uuid; preuve_attendue text;
begin
 perform private.hc_annulation_staging_enabled();
 if p_demande is null then raise exception 'identifiant de demande requis'; end if;
 select * into strict m from public.missions where id=p_mission for update;
 select auth_user_id into strict partenaire from public.convoyeurs where id=m.convoyeur_id;
 select auth_user_id into strict client from public.clients where id=m.client_id;
 if partenaire is null or client is null then raise exception 'identité non vérifiable'; end if;
 if not ((p_initiateur='convoyeur' and partenaire=a) or (p_initiateur='helixcar' and private.hc_annulation_staging_admin()) or (p_initiateur='client' and client=a)) then raise exception 'accès refusé'; end if;
 select * into d from private.hc_annulation_staging_dossiers where mission_id=m.id;
 if found then
   if d.demande_id=p_demande and d.demandeur=a and d.initiateur=p_initiateur and d.motif is not distinct from nullif(btrim(p_motif),'') and d.preuve_ref is not distinct from p_preuve then return d.id; end if;
   raise exception 'annulation déjà enregistrée';
 end if;
 if m.type_mission is distinct from 'convoyage' or m.statut is distinct from 'acceptee' then raise exception 'mission hors périmètre ou déjà commencée'; end if;
 if m.date_prise_en_charge is null or m.remuneration_prevue is null or m.remuneration_prevue<=0 then raise exception 'horaire ou rémunération manquants'; end if;
 if exists(select 1 from public.factures_convoyeur f where f.mission_ids @> jsonb_build_array(m.id::text)) then raise exception 'mission déjà facturée – examen manuel'; end if;
 debut:=m.date_prise_en_charge at time zone 'Europe/Paris';delai:=debut-t;
 if delai<=interval '0' then raise exception 'départ atteint ou dépassé – examen manuel'; end if;
 montant:=round(m.remuneration_prevue*100);
 if p_initiateur='convoyeur' then
   if delai<interval '24 hours' then
     if nullif(btrim(p_motif),'') is null or p_preuve is null then raise exception 'motif et justificatif obligatoires'; end if;
     -- Recette : clé réservée à l'identité, à la mission et à la demande
     -- Aucun chemin fourni par d'autres comptes ; présence dans bucket privé vérifiée.
     preuve_attendue:=a::text||'/'||m.id::text||'/'||p_demande::text||'/justificatif.pdf';
     if p_preuve<>preuve_attendue or not exists(select 1 from storage.buckets b join storage.objects o on o.bucket_id=b.id where b.id='hc-annulation-recette' and b.public=false and o.name=p_preuve) then raise exception 'justificatif privé absent ou non autorisé'; end if;
     et:='a_examiner';
   else
     if p_preuve is not null then raise exception 'justificatif non requis'; end if;
     et:='sans_indemnite';
   end if;
 else
   if p_preuve is not null then raise exception 'pièce non attendue'; end if;
   taux:=case when delai<interval '24 hours' then 80 when delai<=interval '48 hours' then 40 else 0 end;
   et:=case when taux=0 then 'sans_indemnite' else 'indemnite_a_preparer' end;
 end if;
 insert into private.hc_annulation_staging_dossiers(mission_id,demande_id,partenaire_id,compte_partenaire,client_id,mission_reference,demandeur,initiateur,date_depart,date_annulation,version_mission,brut_centimes,taux,etat,motif,preuve_ref)
 values(m.id,p_demande,m.convoyeur_id,partenaire,m.client_id,coalesce(m.reference_courte,m.reference,m.id::text),a,p_initiateur,debut,t,m.updated_at,montant,taux,et,nullif(btrim(p_motif),''),p_preuve) returning id into nouveau;
 insert into private.hc_annulation_staging_events(dossier_id,acteur,action) values(nouveau,a,'demande_'||et);
 if taux>0 then
    insert into private.hc_annulation_staging_lignes(dossier_id,sens,montant_centimes,libelle) values(nouveau,'vers_convoyeur',round(montant::numeric*taux/100),'Indemnité d’annulation – mission non exécutée (recette)');
 end if;
 -- volontairement aucun UPDATE de mission : prévoir l'intégration transactionnelle
 -- avec les workflows de libération, planning et notification de production.
 return nouveau;
end $$;

create function private.hc_annulation_staging_decide(p_dossier uuid,p_accepte boolean,p_motif text,p_precision text)
returns text language plpgsql security definer set search_path='' as $$
declare d private.hc_annulation_staging_dossiers%rowtype;m public.missions%rowtype;
 et text; lib text; v_motif text; p text;
begin
 perform private.hc_annulation_staging_enabled();
 if not private.hc_annulation_staging_admin() then raise exception 'administrateur propriétaire requis'; end if;
 select * into strict d from private.hc_annulation_staging_dossiers where id=p_dossier for update;
 if d.etat<>'a_examiner' then raise exception 'décision déjà prise ou hors périmètre'; end if;
 select * into strict m from public.missions where id=d.mission_id for update;
 if m.statut is distinct from 'acceptee' or m.convoyeur_id is distinct from d.partenaire_id or m.updated_at is distinct from d.version_mission or (m.date_prise_en_charge at time zone 'Europe/Paris') is distinct from d.date_depart or round(m.remuneration_prevue*100) is distinct from d.brut_centimes then raise exception 'mission modifiée – examen manuel'; end if;
 if p_accepte is null then raise exception 'décision requise';end if;
 if p_accepte then et:='justifie';v_motif:='accepte';lib:='Votre justificatif est accepté. Aucune pénalité.';
 else
   if p_motif is null or p_motif not in('insuffisant','incomplet','date','autre') then raise exception 'motif prédéfini requis';end if;
   if p_motif='autre' and nullif(btrim(p_precision),'') is null then raise exception 'précision obligatoire';end if;
   et:='penalite_decidee_fictive';v_motif:=p_motif;
   lib:='Votre justificatif n’a pas été retenu : '||case p_motif when 'insuffisant' then 'justificatif insuffisant' when 'incomplet' then 'document incomplet' when 'date' then 'date ne correspondant pas à la mission' else 'autre motif communiqué dans votre espace' end||'. Vous pouvez contester la décision depuis votre dossier. Aucune déduction automatique ne sera effectuée.';
   insert into private.hc_annulation_staging_lignes(dossier_id,sens,montant_centimes,libelle) values(d.id,'vers_helixcar',d.brut_centimes,'Pénalité décidée fictivement – aucune dette réelle');
 end if;
 update private.hc_annulation_staging_dossiers set etat=et,taux=case when p_accepte then 0 else 100 end,motif_decision=v_motif,precision_decision=nullif(btrim(p_precision),''),decide_par=auth.uid(),decide_le=now() where id=d.id;
 insert into private.hc_annulation_staging_events(dossier_id,acteur,action) values(d.id,auth.uid(),et);
 insert into private.hc_annulation_staging_messages(dossier_id,evenement,message) values(d.id,'decision',lib);
 return et;
end $$;

-- Transaction end-to-end en PGlite seulement : le changement d'état réel
-- passe par les garde-fous existants de public.missions. La fonction est
-- volontairement non raccordée au site ni installée ailleurs.
create function private.hc_annulation_staging_finalise(p_dossier uuid) returns text language plpgsql security definer set search_path='' as $$
declare d private.hc_annulation_staging_dossiers%rowtype; m public.missions%rowtype;
begin
 perform private.hc_annulation_staging_enabled();
 if not private.hc_annulation_staging_admin() then raise exception 'administrateur propriétaire requis';end if;
 select * into strict d from private.hc_annulation_staging_dossiers where id=p_dossier for update;
 if d.finalisee_le is not null then return 'deja_finalisee';end if;
 if d.etat='a_examiner' then raise exception 'justificatif à examiner';end if;
 select * into strict m from public.missions where id=d.mission_id for update;
 if m.statut is distinct from 'acceptee' or m.convoyeur_id is distinct from d.partenaire_id or m.updated_at is distinct from d.version_mission or (m.date_prise_en_charge at time zone 'Europe/Paris') is distinct from d.date_depart or round(m.remuneration_prevue*100) is distinct from d.brut_centimes then raise exception 'mission modifiée – examen manuel';end if;
 if exists(select 1 from public.factures_convoyeur f where f.mission_ids @> jsonb_build_array(m.id::text)) then raise exception 'mission déjà facturée – examen manuel';end if;
 update public.missions set statut='annulee' where id=m.id;
 update private.hc_annulation_staging_dossiers set finalisee_le=now() where id=d.id;
 insert into private.hc_annulation_staging_events(dossier_id,acteur,action) values(d.id,auth.uid(),'annulation_finalisee_recette');
 return 'annulee';
end $$;

create function private.hc_annulation_staging_conteste(p_dossier uuid,p_motif text) returns void language plpgsql security definer set search_path='' as $$
begin
 perform private.hc_annulation_staging_enabled();
 if nullif(btrim(p_motif),'') is null then raise exception 'motif obligatoire';end if;
 update private.hc_annulation_staging_dossiers d set etat='contestee',contestation=p_motif where d.id=p_dossier and d.etat='penalite_decidee_fictive' and d.compte_partenaire=auth.uid() and exists(select 1 from public.convoyeurs c where c.id=d.partenaire_id and c.auth_user_id=auth.uid());
 if not found then raise exception 'dossier non contestable ou non accessible'; end if;
 update private.hc_annulation_staging_lignes set etat='bloque_contestation' where dossier_id=p_dossier;
 insert into private.hc_annulation_staging_events(dossier_id,acteur,action) values(p_dossier,auth.uid(),'contestee');
end $$;

-- Retour filtré : pas de clé de stockage, ni contenu de justificatif,
-- ni exposition au client des décisions sur rémunération partenaire.
create function private.hc_annulation_staging_lire(p_dossier uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare d private.hc_annulation_staging_dossiers%rowtype; l private.hc_annulation_staging_lignes%rowtype;
begin
 perform private.hc_annulation_staging_enabled();
 select * into strict d from private.hc_annulation_staging_dossiers where id=p_dossier;
 if not (private.hc_annulation_staging_admin() or (d.compte_partenaire=auth.uid() and exists(select 1 from public.convoyeurs c where c.id=d.partenaire_id and c.auth_user_id=auth.uid()))) then raise exception 'accès refusé';end if;
 select * into l from private.hc_annulation_staging_lignes where dossier_id=d.id;
 return jsonb_build_object('id',d.id,'mission',d.mission_reference,'etat',d.etat,'taux',d.taux,'montant_centimes',l.montant_centimes,'ligne_etat',l.etat,'motif_decision',d.motif_decision,'precision_decision',d.precision_decision,'preuve_deposee',d.preuve_ref is not null,'financier_reel',false);
end $$;

-- Invoker façade for local PostgREST-shaped calls, delegates to gated private functions.
create function public.hc_annulation_recette_demande(p_mission uuid,p_demande uuid,p_initiateur text,p_motif text,p_preuve text) returns uuid language sql security invoker set search_path='' as $$select private.hc_annulation_staging_demande($1,$2,$3,$4,$5)$$;
create function public.hc_annulation_recette_decide(p_dossier uuid,p_accepte boolean,p_motif text,p_precision text) returns text language sql security invoker set search_path='' as $$select private.hc_annulation_staging_decide($1,$2,$3,$4)$$;
create function public.hc_annulation_recette_finalise(p_dossier uuid) returns text language sql security invoker set search_path='' as $$select private.hc_annulation_staging_finalise($1)$$;
create function public.hc_annulation_recette_conteste(p_dossier uuid,p_motif text) returns void language sql security invoker set search_path='' as $$select private.hc_annulation_staging_conteste($1,$2)$$;
create function public.hc_annulation_recette_lire(p_dossier uuid) returns jsonb language sql security invoker set search_path='' as $$select private.hc_annulation_staging_lire($1)$$;
revoke all on function private.hc_annulation_staging_admin(),private.hc_annulation_staging_enabled(),private.hc_annulation_staging_demande(uuid,uuid,text,text,text),private.hc_annulation_staging_decide(uuid,boolean,text,text),private.hc_annulation_staging_finalise(uuid),private.hc_annulation_staging_conteste(uuid,text),private.hc_annulation_staging_lire(uuid) from public,anon,authenticated;
revoke all on function public.hc_annulation_recette_demande(uuid,uuid,text,text,text),public.hc_annulation_recette_decide(uuid,boolean,text,text),public.hc_annulation_recette_finalise(uuid),public.hc_annulation_recette_conteste(uuid,text),public.hc_annulation_recette_lire(uuid) from public,anon,authenticated;
grant usage on schema private to authenticated; -- fixture only; audit actual schema exposure before integration
grant execute on function private.hc_annulation_staging_demande(uuid,uuid,text,text,text),private.hc_annulation_staging_decide(uuid,boolean,text,text),private.hc_annulation_staging_finalise(uuid),private.hc_annulation_staging_conteste(uuid,text),private.hc_annulation_staging_lire(uuid),public.hc_annulation_recette_demande(uuid,uuid,text,text,text),public.hc_annulation_recette_decide(uuid,boolean,text,text),public.hc_annulation_recette_finalise(uuid),public.hc_annulation_recette_conteste(uuid,text),public.hc_annulation_recette_lire(uuid) to authenticated;
commit;
