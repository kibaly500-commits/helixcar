-- HelixCar — règle parrainage validée le 25/12/2026.
-- À appliquer UNIQUEMENT avec le flux de parrainage vérifié. Pas de reprise
-- automatique des anciens formulaires anonymes ni de crédit historique.
-- La remise est préparée sur le devis par une RPC admin : l’interface doit
-- intégrer cette RPC avant activation commerciale. Aucun prix historique ni
-- moyen de paiement n’est modifié par l’application de cette migration.

begin;

-- Les comptes (pas les lignes de demande) sont les bénéficiaires durables.
create table public.parrainage_liens_verifies (
 id uuid primary key default gen_random_uuid(),
 parrainage_id uuid not null unique references public.parrainages(id),
 parrain_compte uuid not null references auth.users(id),
 filleul_compte uuid not null unique references auth.users(id),
 devis_qualifiant_id uuid unique references public.devis(id),
 etat text not null default 'attente_prestation' check(etat in ('attente_prestation','acquis','annule')),
 cree_le timestamptz not null default now(),
 valide_par uuid not null references auth.users(id),
 acquis_le timestamptz,
 annule_le timestamptz,
 check(parrain_compte<>filleul_compte),
 check((etat='attente_prestation' and devis_qualifiant_id is null and acquis_le is null and annule_le is null)
   or (etat='acquis' and devis_qualifiant_id is not null and acquis_le is not null and annule_le is null)
   or (etat='annule' and devis_qualifiant_id is not null and acquis_le is not null and annule_le is not null))
);
create index parrainage_liens_parrain_idx on public.parrainage_liens_verifies(parrain_compte);
alter table public.parrainage_liens_verifies enable row level security;
revoke all on public.parrainage_liens_verifies from public,anon,authenticated;
-- Le lien contient les UUID des deux personnes : lecture admin uniquement.
grant select on public.parrainage_liens_verifies to authenticated;
create policy parrainage_liens_admin on public.parrainage_liens_verifies for select to authenticated using((select public.est_admin()));

-- Deux droits distincts de 10 %, chacun utilisable une fois. Le prix final
-- et la consommation effective seront traités séparément dans le devis.
create table public.parrainage_avantages (
 id uuid primary key default gen_random_uuid(),
 lien_id uuid not null references public.parrainage_liens_verifies(id),
 beneficiaire uuid not null references auth.users(id),
 nature text not null check(nature in ('filleul','parrain')),
 remise_pct smallint not null default 10 check(remise_pct=10),
 etat text not null check(etat in ('en_attente','disponible','reserve','consomme','annule','a_controler')),
 cree_le timestamptz not null default now(),
 disponible_le timestamptz,
 consomme_devis_id uuid references public.devis(id),
 unique(lien_id,nature),
 check((etat in ('reserve','consomme','a_controler'))=(consomme_devis_id is not null) or etat='annule')
);
create index parrainage_avantages_compte_idx on public.parrainage_avantages(beneficiaire,etat);
alter table public.parrainage_avantages enable row level security;
revoke all on public.parrainage_avantages from public,anon,authenticated;
grant select on public.parrainage_avantages to authenticated;
create policy parrainage_avantages_proprietaire on public.parrainage_avantages for select to authenticated using(beneficiaire=(select auth.uid()) or (select public.est_admin()));

-- Un motif explicite dans le registre existant : ni faux ajustement admin
-- ni modification du crédit normal vers le filleul.
alter table public.fidelite_mouvements drop constraint fidelite_mouvements_motif_check;
alter table public.fidelite_mouvements add constraint fidelite_mouvements_motif_check check(motif in ('prestation_payee','remboursement','annulation','ajustement_admin','parrainage_bonus','parrainage_annule'));

-- Le formulaire public historique ne fait qu'enregistrer une demande. La
-- vérification admin exige deux comptes dont les e-mails Auth sont confirmés
-- et le code explicitement utilisé sur une demande du filleul. Pas de crédit
-- à partir d'une simple adresse ou d'un code tapé par le parrain.
create function private.valider_lien_parrainage(p_parrainage uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r public.parrainages%rowtype; a uuid; b uuid; na integer; nb integer; l uuid; existe public.parrainage_liens_verifies%rowtype;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Action réservée à HelixCar.' using errcode='42501';end if;
 -- Une validation des liens à la fois, pour exclure même les cycles indirects.
 perform pg_advisory_xact_lock(834171930::bigint);
 select * into r from public.parrainages where id=p_parrainage for update;
 if not found then return jsonb_build_object('ok',false,'code','INTROUVABLE');end if;
 select * into existe from public.parrainage_liens_verifies where parrainage_id=r.id;
 if found then return jsonb_build_object('ok',true,'code','DEJA_VERIFIE','lien_id',existe.id);end if;
 select count(*) into na from auth.users u join public.comptes_clients c on c.auth_user_id=u.id where lower(btrim(u.email))=lower(btrim(r.parrain_email)) and u.email_confirmed_at is not null and u.deleted_at is null;
 select count(*) into nb from auth.users u join public.comptes_clients c on c.auth_user_id=u.id where lower(btrim(u.email))=lower(btrim(r.filleul_email)) and u.email_confirmed_at is not null and u.deleted_at is null;
 if na<>1 or nb<>1 then return jsonb_build_object('ok',false,'code','COMPTES_NON_VERIFIES');end if;
 select u.id into a from auth.users u join public.comptes_clients c on c.auth_user_id=u.id where lower(btrim(u.email))=lower(btrim(r.parrain_email)) and u.email_confirmed_at is not null and u.deleted_at is null;
 select u.id into b from auth.users u join public.comptes_clients c on c.auth_user_id=u.id where lower(btrim(u.email))=lower(btrim(r.filleul_email)) and u.email_confirmed_at is not null and u.deleted_at is null;
 if a=b then return jsonb_build_object('ok',false,'code','AUTO_PARRAINAGE');end if;
 if exists(select 1 from public.parrainage_liens_verifies where filleul_compte=b) then return jsonb_build_object('ok',false,'code','FILLEUL_DEJA_LIE');end if;
 if exists(with recursive chaine(uid) as (select a union select v.parrain_compte from public.parrainage_liens_verifies v join chaine c on v.filleul_compte=c.uid) select 1 from chaine where uid=b) then return jsonb_build_object('ok',false,'code','CYCLE_INTERDIT');end if;
 if nullif(btrim(r.code_utilise),'') is null or not exists(select 1 from public.clients c where c.auth_user_id=b and upper(btrim(c.parraine_par))=upper(btrim(r.code_utilise))) then return jsonb_build_object('ok',false,'code','CODE_NON_CONFIRME_PAR_FILLEUL');end if;
 -- La remise du filleul n'est valable que sur sa toute première prestation.
 -- Ne pas créer un droit rétroactif après un encaissement, même remboursé.
 if exists(select 1 from public.devis d join public.clients c on c.id=d.client_id where c.auth_user_id=b and (d.paiement_statut in ('paye','rembourse','rembourse_partiel') or d.paiement_confirme_le is not null)) then return jsonb_build_object('ok',false,'code','FILLEUL_DEJA_CLIENT_PAYANT');end if;
 insert into public.parrainage_liens_verifies(parrainage_id,parrain_compte,filleul_compte,valide_par) values(r.id,a,b,auth.uid()) returning id into l;
 insert into public.parrainage_avantages(lien_id,beneficiaire,nature,etat,disponible_le) values(l,b,'filleul','disponible',now()),(l,a,'parrain','en_attente',null);
 return jsonb_build_object('ok',true,'code','VERIFIE','lien_id',l);
end $$;
revoke all on function private.valider_lien_parrainage(uuid) from public,anon;
grant execute on function private.valider_lien_parrainage(uuid) to authenticated;
create function public.valider_lien_parrainage(p_parrainage uuid) returns jsonb language sql security invoker set search_path='' as $$select private.valider_lien_parrainage(p_parrainage)$$;
revoke all on function public.valider_lien_parrainage(uuid) from public,anon;
grant execute on function public.valider_lien_parrainage(uuid) to authenticated;

-- Réutiliser la preuve de fin et paiement déjà produite par le serveur.
-- Garder la clé de dédoublonnage par lien, pas par mission ou véhicule.
create function private.parrainage_bonus_apres_credit() returns trigger
language plpgsql security definer set search_path='' as $$
declare l public.parrainage_liens_verifies%rowtype; d public.devis%rowtype;
begin
 if new.motif<>'prestation_payee' or new.reference_type is distinct from 'devis' then return null;end if;
 select * into l from public.parrainage_liens_verifies where filleul_compte=new.auth_user_id and etat='attente_prestation' for update;
 if not found then return null;end if;
 select * into d from public.devis where id=new.reference_id;
 if not found or d.statut is distinct from 'accepte' or d.paiement_statut is distinct from 'paye' or d.annule_le is not null then return null;end if;
 if not exists(select 1 from public.clients c where c.id=d.client_id and c.auth_user_id=l.filleul_compte) then return null;end if;
 if not exists(select 1 from auth.users where id=l.parrain_compte and deleted_at is null) then return null;end if;
 -- La transaction du crédit normal couvre également le bonus. Aucun état
 -- acquis si le mouvement de 200 points ne peut pas être écrit.
 insert into public.fidelite_mouvements(auth_user_id,points,motif,reference_type,reference_id,cle_dedoublonnage,detail)
 values(l.parrain_compte,200,'parrainage_bonus','devis',d.id,'parrainage:'||l.id::text||':bonus','Bonus de parrainage : première prestation du filleul validée')
 on conflict(cle_dedoublonnage) do nothing;
 update public.parrainage_liens_verifies set etat='acquis',devis_qualifiant_id=d.id,acquis_le=now() where id=l.id;
 update public.parrainage_avantages set etat='disponible',disponible_le=now() where lien_id=l.id and nature='parrain' and etat='en_attente';
 update public.parrainage_avantages set etat='annule' where lien_id=l.id and nature='filleul' and etat='disponible';
 update public.parrainage_avantages set etat='a_controler' where lien_id=l.id and nature='filleul' and etat='reserve' and consomme_devis_id is distinct from d.id;
 update public.parrainages set points_credites=true where id=l.parrainage_id;
 return null;
end $$;
revoke all on function private.parrainage_bonus_apres_credit() from public,anon,authenticated;
create trigger hc_parrainage_bonus_apres_credit after insert on public.fidelite_mouvements for each row execute function private.parrainage_bonus_apres_credit();

-- Annulation ou remboursement, y compris partiel : le bonus fixe de 200
-- points est retiré une seule fois. Ne jamais débiter un client à cause
-- d'une remise déjà consommée : la signaler pour traitement admin.
create function private.parrainage_contrepasser_bonus() returns trigger
language plpgsql security definer set search_path='' as $$
declare l public.parrainage_liens_verifies%rowtype;
begin
 if not coalesce(new.annule_le is not null or new.statut in ('annule','annulee') or new.paiement_statut in ('rembourse','rembourse_partiel'),false) then return null;end if;
 select * into l from public.parrainage_liens_verifies where devis_qualifiant_id=new.id and etat='acquis' for update;
 if not found then return null;end if;
 insert into public.fidelite_mouvements(auth_user_id,points,motif,reference_type,reference_id,cle_dedoublonnage,detail)
 values(l.parrain_compte,-200,'parrainage_annule','devis',new.id,'parrainage:'||l.id::text||':retrait','Retrait du bonus de parrainage : prestation annulée ou remboursée')
 on conflict(cle_dedoublonnage) do nothing;
 update public.parrainage_liens_verifies set etat='annule',annule_le=now() where id=l.id;
 update public.parrainage_avantages set etat=case when etat in ('reserve','consomme') then 'a_controler' else 'annule' end where lien_id=l.id and etat in ('en_attente','disponible','reserve','consomme');
 update public.parrainages set points_credites=false where id=l.parrainage_id;
 return null;
end $$;
revoke all on function private.parrainage_contrepasser_bonus() from public,anon,authenticated;
create trigger hc_parrainage_contrepasser_bonus after update of paiement_statut,statut,annule_le on public.devis for each row execute function private.parrainage_contrepasser_bonus();

-- Réservation de la remise et calcul TTC côté serveur. Les trois montants
-- restent disponibles pour le détail devis/PDF ; Stripe continue à lire prix.
alter table public.devis add column parrainage_avantage_id uuid references public.parrainage_avantages(id),
 add column prix_avant_remise_parrainage numeric(12,2), add column remise_parrainage_ttc numeric(12,2),
 add constraint devis_remise_parrainage_coherente check (
  (parrainage_avantage_id is null and prix_avant_remise_parrainage is null and remise_parrainage_ttc is null) or
  (parrainage_avantage_id is not null and prix_avant_remise_parrainage is not null and remise_parrainage_ttc is not null
    and prix is not null and prix_avant_remise_parrainage>0 and remise_parrainage_ttc=round(prix_avant_remise_parrainage*0.10,2)
    and prix=prix_avant_remise_parrainage-remise_parrainage_ttc and prix>0)
 );
create unique index parrainage_avantage_devis_actuel on public.parrainage_avantages(consomme_devis_id) where consomme_devis_id is not null and etat in ('reserve','consomme','a_controler');

create function private.appliquer_remise_parrainage(p_devis uuid,p_prix_base numeric) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d public.devis%rowtype; a public.parrainage_avantages%rowtype; compte uuid; base numeric(12,2); remise numeric(12,2);
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Action réservée à HelixCar.' using errcode='42501';end if;
 if p_prix_base is null or p_prix_base<=0 or p_prix_base>9999999999 or p_prix_base<>round(p_prix_base,2) then return jsonb_build_object('ok',false,'code','PRIX_INVALIDE');end if;
 base:=p_prix_base; remise:=round(base*0.10,2);
 if remise<=0 then return jsonb_build_object('ok',false,'code','REMISE_NULLE');end if;
 select * into d from public.devis where id=p_devis for update;
 if not found or d.statut is distinct from 'genere' or d.paiement_statut in ('paye','rembourse','rembourse_partiel') or d.annule_le is not null then return jsonb_build_object('ok',false,'code','DEVIS_NON_MODIFIABLE');end if;
 select auth_user_id into compte from public.clients where id=d.client_id;
 if compte is null then return jsonb_build_object('ok',false,'code','COMPTE_INCONNU');end if;
 if d.parrainage_avantage_id is not null then
  select * into a from public.parrainage_avantages where id=d.parrainage_avantage_id and beneficiaire=compte and etat='reserve' and consomme_devis_id=d.id for update;
  if not found then return jsonb_build_object('ok',false,'code','REMISE_A_CONTROLER');end if;
 else
  select av.* into a from public.parrainage_avantages av
   where av.beneficiaire=compte and av.etat='disponible'
    and (av.nature='parrain' or not exists(select 1 from public.devis dv join public.clients c on c.id=dv.client_id where c.auth_user_id=compte and dv.id<>d.id and (dv.paiement_statut in ('paye','rembourse','rembourse_partiel') or dv.paiement_confirme_le is not null)))
   order by case when av.nature='filleul' then 0 else 1 end,av.disponible_le,av.id limit 1 for update;
  if not found then return jsonb_build_object('ok',false,'code','AUCUNE_REMISE');end if;
  update public.parrainage_avantages set etat='reserve',consomme_devis_id=d.id where id=a.id;
 end if;
 update public.devis set prix=base-remise,prix_avant_remise_parrainage=base,remise_parrainage_ttc=remise,parrainage_avantage_id=a.id where id=d.id;
 return jsonb_build_object('ok',true,'code','RESERVEE','nature',a.nature,'prix_base',base,'remise',remise,'prix_ttc',base-remise);
end $$;
revoke all on function private.appliquer_remise_parrainage(uuid,numeric) from public,anon;
grant execute on function private.appliquer_remise_parrainage(uuid,numeric) to authenticated;
create function public.appliquer_remise_parrainage(p_devis uuid,p_prix_base numeric) returns jsonb language sql security invoker set search_path='' as $$select private.appliquer_remise_parrainage(p_devis,p_prix_base)$$;
revoke all on function public.appliquer_remise_parrainage(uuid,numeric) from public,anon;
grant execute on function public.appliquer_remise_parrainage(uuid,numeric) to authenticated;

-- Les clients et partenaires ne peuvent pas injecter une remise ou changer
-- sa référence. La règle du prix/version reste celle du devis existant.
create function private.garde_remise_parrainage() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or public.est_admin() then return new;end if;
 if tg_op='INSERT' then
  if new.parrainage_avantage_id is not null or new.prix_avant_remise_parrainage is not null or new.remise_parrainage_ttc is not null then raise exception 'Remise réservée à HelixCar.' using errcode='42501';end if;
 elsif new.parrainage_avantage_id is distinct from old.parrainage_avantage_id or new.prix_avant_remise_parrainage is distinct from old.prix_avant_remise_parrainage or new.remise_parrainage_ttc is distinct from old.remise_parrainage_ttc then
  raise exception 'Remise réservée à HelixCar.' using errcode='42501';
 end if;
 return new;
end $$;
revoke all on function private.garde_remise_parrainage() from public,anon,authenticated;
create trigger hc_garde_remise_parrainage before insert or update on public.devis for each row execute function private.garde_remise_parrainage();

create function private.suivre_remise_parrainage() returns trigger language plpgsql security definer set search_path='' as $$
declare a public.parrainage_avantages%rowtype; l public.parrainage_liens_verifies%rowtype;
begin
 if new.parrainage_avantage_id is null then return null;end if;
 select * into a from public.parrainage_avantages where id=new.parrainage_avantage_id and consomme_devis_id=new.id for update;
 if not found then return null;end if;
 if new.paiement_statut='paye' and old.paiement_statut is distinct from 'paye' and a.etat='reserve' and new.annule_le is null and new.statut='accepte' then
  update public.parrainage_avantages set etat='consomme' where id=a.id;
  if a.nature='filleul' then update public.parrainages set reduction_appliquee=true where id=(select parrainage_id from public.parrainage_liens_verifies where id=a.lien_id);end if;
 elsif coalesce(new.annule_le is not null or new.statut in ('annule','annulee') or new.paiement_statut in ('rembourse','rembourse_partiel'),false) then
  if a.etat='reserve' and old.paiement_statut is distinct from 'paye' and new.paiement_statut not in ('rembourse','rembourse_partiel') then
   -- Une simple annulation avant paiement libère l'avantage ; pas de reprise
   -- automatiquement d'une remise consommée ou devenue non admissible.
   select * into l from public.parrainage_liens_verifies where id=a.lien_id;
   if l.etat<>'annule' then update public.parrainage_avantages set etat='disponible',consomme_devis_id=null where id=a.id;
   else update public.parrainage_avantages set etat='a_controler' where id=a.id;end if;
  elsif a.etat in ('reserve','consomme') then update public.parrainage_avantages set etat='a_controler' where id=a.id;end if;
 end if;
 return null;
end $$;
revoke all on function private.suivre_remise_parrainage() from public,anon,authenticated;
create trigger hc_suivre_remise_parrainage after update of paiement_statut,statut,annule_le on public.devis for each row execute function private.suivre_remise_parrainage();

commit;
