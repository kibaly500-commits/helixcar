-- CANDIDAT DE MIGRATION PR6, RECETTE ISOLEE. NE PAS EXECUTER EN PRODUCTION.
-- Dépend des deux migrations parrainage du 25/12 et de la normalisation V42.
-- Aucun backfill / aucun crédit / aucune modification du prix à l'installation.
begin;
create function private.hc_normaliser_code_utilise(p_code text) returns text
language sql stable security invoker set search_path='' as $$
 select case when btrim(p_code) ~ '^[0-9]{4}$' then 'HC'||btrim(p_code)
             else nullif(upper(btrim(p_code)),'') end
$$;
revoke all on function private.hc_normaliser_code_utilise(text) from public,anon,authenticated;
create table private.hc_parrainage_source_personnelle (
 parrainage_id uuid primary key references public.parrainages(id),
 demande_parrain_id uuid not null references public.clients(id),
 demande_filleul_id uuid not null unique references public.clients(id),
 parrain_compte uuid not null references auth.users(id),
 filleul_compte uuid not null unique references auth.users(id),
 code text not null check(code ~ '^HC[0-9]{4}$'),
 valide_par uuid not null references auth.users(id),
 cree_le timestamptz not null default now(),
 check(parrain_compte<>filleul_compte)
);
alter table private.hc_parrainage_source_personnelle enable row level security;
revoke all on private.hc_parrainage_source_personnelle from public,anon,authenticated;

create or replace function private.valider_lien_parrainage(p_parrainage uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r public.parrainages%rowtype; a uuid; b uuid; na integer; nb integer; l uuid; existe public.parrainage_liens_verifies%rowtype; p private.hc_parrainage_source_personnelle%rowtype;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Action réservée à HelixCar.' using errcode='42501';end if;
 -- Une validation des liens à la fois, pour exclure même les cycles indirects.
 perform pg_advisory_xact_lock(834171930::bigint);
 select * into r from public.parrainages where id=p_parrainage for update;
 if not found then return jsonb_build_object('ok',false,'code','INTROUVABLE');end if;
 select * into existe from public.parrainage_liens_verifies where parrainage_id=r.id;
 if found then return jsonb_build_object('ok',true,'code','DEJA_VERIFIE','lien_id',existe.id);end if;
 -- An optional personal-code source is bound to the exact persisted request,
 -- code-bearing owner row and verified accounts. A browser-generated legacy
 -- invitation has neither proof; keep it in manual review.
 select * into p from private.hc_parrainage_source_personnelle where parrainage_id=r.id;
 if found then
   if not exists(
      select 1 from public.clients cp join auth.users up on up.id=cp.auth_user_id
      join public.comptes_clients ap on ap.auth_user_id=up.id
      join public.clients cf on cf.id=p.demande_filleul_id
      join auth.users uf on uf.id=cf.auth_user_id
      join public.comptes_clients af on af.auth_user_id=uf.id
      where cp.id=p.demande_parrain_id and cp.auth_user_id=p.parrain_compte
      and cf.auth_user_id=p.filleul_compte and cp.code_parrainage=p.code
      and private.hc_normaliser_code_utilise(cf.parraine_par)=p.code
      and up.email_confirmed_at is not null and up.deleted_at is null
      and uf.email_confirmed_at is not null and uf.deleted_at is null
      and r.parrain_id=cp.id and private.hc_normaliser_code_utilise(r.code_utilise)=p.code
      and lower(btrim(up.email))=lower(btrim(r.parrain_email))
      and lower(btrim(uf.email))=lower(btrim(r.filleul_email))
   ) then return jsonb_build_object('ok',false,'code','CODE_PARRAINAGE_A_CONTROLER');end if;
 elsif not exists(select 1 from private.parrainage_codes_serveur k
    where k.parrainage_id=r.id and k.code=upper(btrim(r.code_utilise))
      and k.paire=jsonb_build_array(lower(btrim(r.parrain_email)),lower(btrim(r.filleul_email)))::text) then
   return jsonb_build_object('ok',false,'code','CODE_PARRAINAGE_A_CONTROLER');
 end if;

 select count(*) into na from auth.users u join public.comptes_clients c on c.auth_user_id=u.id where lower(btrim(u.email))=lower(btrim(r.parrain_email)) and u.email_confirmed_at is not null and u.deleted_at is null;
 select count(*) into nb from auth.users u join public.comptes_clients c on c.auth_user_id=u.id where lower(btrim(u.email))=lower(btrim(r.filleul_email)) and u.email_confirmed_at is not null and u.deleted_at is null;
 if na<>1 or nb<>1 then return jsonb_build_object('ok',false,'code','COMPTES_NON_VERIFIES');end if;
 select u.id into a from auth.users u join public.comptes_clients c on c.auth_user_id=u.id where lower(btrim(u.email))=lower(btrim(r.parrain_email)) and u.email_confirmed_at is not null and u.deleted_at is null;
 select u.id into b from auth.users u join public.comptes_clients c on c.auth_user_id=u.id where lower(btrim(u.email))=lower(btrim(r.filleul_email)) and u.email_confirmed_at is not null and u.deleted_at is null;
 if p.parrainage_id is not null and (a is distinct from p.parrain_compte or b is distinct from p.filleul_compte) then return jsonb_build_object('ok',false,'code','COMPTES_NON_VERIFIES');end if;
 if a=b then return jsonb_build_object('ok',false,'code','AUTO_PARRAINAGE');end if;
 if exists(select 1 from public.parrainage_liens_verifies where filleul_compte=b) then return jsonb_build_object('ok',false,'code','FILLEUL_DEJA_LIE');end if;
 if exists(with recursive chaine(uid) as (select a union select v.parrain_compte from public.parrainage_liens_verifies v join chaine c on v.filleul_compte=c.uid) select 1 from chaine where uid=b) then return jsonb_build_object('ok',false,'code','CYCLE_INTERDIT');end if;
 if nullif(btrim(r.code_utilise),'') is null or not exists(select 1 from public.clients c where c.auth_user_id=b and private.hc_normaliser_code_utilise(c.parraine_par)=private.hc_normaliser_code_utilise(r.code_utilise)) then return jsonb_build_object('ok',false,'code','CODE_NON_CONFIRME_PAR_FILLEUL');end if;
 -- La remise du filleul n'est valable que sur sa toute première prestation.
 -- Ne pas créer un droit rétroactif après un encaissement, même remboursé.
 if exists(select 1 from public.devis d join public.clients c on c.id=d.client_id where c.auth_user_id=b and (d.paiement_statut in ('paye','rembourse','rembourse_partiel') or d.paiement_confirme_le is not null)) then return jsonb_build_object('ok',false,'code','FILLEUL_DEJA_CLIENT_PAYANT');end if;
 insert into public.parrainage_liens_verifies(parrainage_id,parrain_compte,filleul_compte,valide_par) values(r.id,a,b,auth.uid()) returning id into l;
 insert into public.parrainage_avantages(lien_id,beneficiaire,nature,etat,disponible_le) values(l,b,'filleul','disponible',now()),(l,a,'parrain','en_attente',null);
 return jsonb_build_object('ok',true,'code','VERIFIE','lien_id',l);
end $$;
create function private.hc_resoudre_parrainage_personnel(p_demande uuid,p_filleul uuid,p_code text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d public.clients%rowtype; owner_row public.clients%rowtype; owner_email text; filleul_email text; account_no text; n integer; rid uuid; r jsonb;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Action réservée à HelixCar.' using errcode='42501';end if;
 if p_code is null or p_code !~ '^HC[0-9]{4}$' then return jsonb_build_object('ok',false,'code','CODE_PARRAINAGE_A_CONTROLER');end if;
 -- Same lock as legacy invitation validation: cycles and double sponsorship
 -- are serialized across both existing invitation and personal-code paths.
 perform pg_advisory_xact_lock(834171930::bigint);
 select * into d from public.clients where id=p_demande and auth_user_id=p_filleul for update;
 if not found or private.hc_normaliser_code_utilise(d.parraine_par) is distinct from p_code then
  return jsonb_build_object('ok',false,'code','CODE_NON_CONFIRME_PAR_FILLEUL');end if;
 if exists(select 1 from public.parrainage_liens_verifies where filleul_compte=p_filleul) then
  return jsonb_build_object('ok',true,'code','DEJA_VERIFIE');end if;
 select lower(btrim(u.email)) into filleul_email from auth.users u join public.comptes_clients a on a.auth_user_id=u.id
 where u.id=p_filleul and u.email_confirmed_at is not null and u.deleted_at is null;
 if not found or filleul_email is null then return jsonb_build_object('ok',false,'code','COMPTE_FILLEUL_NON_VERIFIE');end if;
 -- One exact unique code owner, never a guess based on email or the label
 -- submitted by the browser. Confirmed Auth account is indispensable.
 select count(*) into n from public.clients c where c.code_parrainage=p_code;
 if n<>1 then return jsonb_build_object('ok',false,'code','CODE_PARRAINAGE_A_CONTROLER');end if;
 select * into owner_row from public.clients where code_parrainage=p_code for share;
 if owner_row.auth_user_id is null then return jsonb_build_object('ok',false,'code','COMPTES_NON_VERIFIES');end if;
 select lower(btrim(u.email)),a.numero into owner_email,account_no
 from auth.users u join public.comptes_clients a on a.auth_user_id=u.id
 where u.id=owner_row.auth_user_id and u.email_confirmed_at is not null and u.deleted_at is null;
 if not found or owner_email is null then return jsonb_build_object('ok',false,'code','COMPTES_NON_VERIFIES');end if;
 if owner_row.auth_user_id=p_filleul then return jsonb_build_object('ok',false,'code','AUTO_PARRAINAGE');end if;
 if exists(with recursive chaine(uid) as (select owner_row.auth_user_id union select v.parrain_compte
   from public.parrainage_liens_verifies v join chaine c on v.filleul_compte=c.uid) select 1 from chaine where uid=p_filleul)
   then return jsonb_build_object('ok',false,'code','CYCLE_INTERDIT');end if;
 if exists(select 1 from public.devis q join public.clients c on c.id=q.client_id where c.auth_user_id=p_filleul
    and (q.paiement_statut in ('paye','rembourse','rembourse_partiel') or q.paiement_confirme_le is not null)) then
   return jsonb_build_object('ok',false,'code','FILLEUL_DEJA_CLIENT_PAYANT');end if;
 -- Create only a new verified attribution. No old parrainage record is adopted,
 -- deleted, or altered; the existing engine will own both one-use benefits.
 insert into public.parrainages(parrain_id,parrain_prenom,parrain_nom,parrain_telephone,parrain_email,parrain_num_client,
    filleul_prenom,filleul_nom,filleul_email,filleul_telephone,code_utilise,statut)
 values(owner_row.id,owner_row.prenom,owner_row.nom,owner_row.telephone,owner_email,account_no,
    d.prenom,d.nom,filleul_email,d.telephone,p_code,'en_attente') returning id into rid;
 insert into private.hc_parrainage_source_personnelle(parrainage_id,demande_parrain_id,demande_filleul_id,parrain_compte,filleul_compte,code,valide_par)
 values(rid,owner_row.id,d.id,owner_row.auth_user_id,p_filleul,p_code,auth.uid());
 r:=private.valider_lien_parrainage(rid);
 if not coalesce((r->>'ok')::boolean,false) then
   -- Roll back this newly created pair only, never modify a legacy row.
   delete from private.hc_parrainage_source_personnelle where parrainage_id=rid;
   delete from public.parrainages where id=rid;
 end if;
 return r;
end $$;
revoke all on function private.hc_resoudre_parrainage_personnel(uuid,uuid,text) from public,anon,authenticated;

create or replace function private.resoudre_parrainage_devis(p_client uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare d public.clients%rowtype; a text; n int; rid uuid; r jsonb; code_court text; source_courte uuid; nb_codes int;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Action réservée à HelixCar.' using errcode='42501';end if;
 select * into d from public.clients where id=p_client;
 if not found then return jsonb_build_object('ok',false,'code','DEMANDE_INTROUVABLE');end if;
 if d.auth_user_id is null then
  if nullif(btrim(d.parraine_par),'') is not null then return jsonb_build_object('ok',false,'code','COMPTE_FILLEUL_NON_VERIFIE');end if;
  return jsonb_build_object('ok',true,'code','AUCUN_PARRAINAGE');
 end if;
 if exists(select 1 from public.parrainage_liens_verifies where filleul_compte=d.auth_user_id) then return jsonb_build_object('ok',true,'code','DEJA_VERIFIE');end if;
 select lower(btrim(email)) into a from auth.users where id=d.auth_user_id and email_confirmed_at is not null and deleted_at is null;
 if a is null and nullif(btrim(d.parraine_par),'') is not null then return jsonb_build_object('ok',false,'code','COMPTE_FILLEUL_NON_VERIFIE');end if;
 -- The dossier's explicit input takes precedence. If account creation carried a
 -- personal code, use that single confirmed-account request, only on the next
 -- actual quote generation; never scan and credit historical paid dossiers.
 code_court:=private.hc_normaliser_code_utilise(d.parraine_par);
 if code_court ~ '^HC[0-9]{4}$' then
   source_courte:=d.id;
 elsif code_court is null then
   select count(distinct private.hc_normaliser_code_utilise(c.parraine_par)) into nb_codes
     from public.clients c where c.auth_user_id=d.auth_user_id
      and private.hc_normaliser_code_utilise(c.parraine_par) is not null;
   if exists(select 1 from public.clients c where c.auth_user_id=d.auth_user_id
      and private.hc_normaliser_code_utilise(c.parraine_par) ~ '^HC[0-9]{4}$') then
     if nb_codes<>1 then return jsonb_build_object('ok',false,'code','PLUSIEURS_PARRAINAGES_A_CONTROLER');end if;
     select c.id,private.hc_normaliser_code_utilise(c.parraine_par) into source_courte,code_court
        from public.clients c where c.auth_user_id=d.auth_user_id
        and private.hc_normaliser_code_utilise(c.parraine_par) ~ '^HC[0-9]{4}$'
        order by c.created_at asc nulls last,c.id limit 1;
   end if;
 end if;
 if source_courte is not null then
   if exists(select 1 from public.clients c where c.auth_user_id=d.auth_user_id
      and private.hc_normaliser_code_utilise(c.parraine_par) is not null
      and private.hc_normaliser_code_utilise(c.parraine_par)<>code_court)
     then return jsonb_build_object('ok',false,'code','PLUSIEURS_PARRAINAGES_A_CONTROLER');end if;
   return private.hc_resoudre_parrainage_personnel(source_courte,d.auth_user_id,code_court);
 end if;

 select count(*) into n from private.parrainage_codes_serveur k join public.parrainages p on p.id=k.parrainage_id
 where lower(btrim(p.filleul_email))=a and exists(select 1 from public.clients c where c.auth_user_id=d.auth_user_id and upper(btrim(c.parraine_par))=k.code)
 and (nullif(btrim(d.parraine_par),'') is null or k.code=upper(btrim(d.parraine_par)));
 if n=0 then
  if nullif(btrim(d.parraine_par),'') is not null then return jsonb_build_object('ok',false,'code','CODE_PARRAINAGE_A_CONTROLER');end if;
  return jsonb_build_object('ok',true,'code','AUCUN_PARRAINAGE');
 end if;
 if n<>1 then return jsonb_build_object('ok',false,'code','PLUSIEURS_PARRAINAGES_A_CONTROLER');end if;
 select k.parrainage_id into rid from private.parrainage_codes_serveur k join public.parrainages p on p.id=k.parrainage_id
 where lower(btrim(p.filleul_email))=a and exists(select 1 from public.clients c where c.auth_user_id=d.auth_user_id and upper(btrim(c.parraine_par))=k.code)
 and (nullif(btrim(d.parraine_par),'') is null or k.code=upper(btrim(d.parraine_par)));
 r:=private.valider_lien_parrainage(rid);
 return r;
end $$;
create or replace function private.parrainage_bonus_apres_credit() returns trigger
language plpgsql security definer set search_path='' as $$
declare l public.parrainage_liens_verifies%rowtype; d public.devis%rowtype;
begin
 if new.motif<>'prestation_payee' or new.reference_type is distinct from 'devis' or new.points<=0 then return null;end if;
 select * into l from public.parrainage_liens_verifies where filleul_compte=new.auth_user_id and etat='attente_prestation' for update;
 if not found then return null;end if;
 select * into d from public.devis where id=new.reference_id;
 if not found or d.statut is distinct from 'accepte' or d.paiement_statut is distinct from 'paye' or d.annule_le is not null or d.version_acceptee is distinct from d.version then return null;end if;
 if not exists(select 1 from public.clients c where c.id=d.client_id and c.auth_user_id=l.filleul_compte) then return null;end if;
 -- A referral bonus requires explicit mission-to-quote attribution.
 -- Legacy missions with no source quote never establish eligibility.
 if not exists(select 1 from public.missions m where m.client_id=d.client_id and m.devis_source_id=d.id and m.statut='terminee')
 or exists(select 1 from public.missions m where m.client_id=d.client_id and m.devis_source_id=d.id and m.statut is distinct from 'terminee')
 or exists(select 1 from public.missions m where m.client_id=d.client_id and m.devis_source_id is null)
 then return null; end if;

 if not exists(select 1 from auth.users where id=l.parrain_compte and email_confirmed_at is not null and deleted_at is null) then return null;end if;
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
create function private.hc_annuler_bonus_parrainage(p_devis uuid) returns void
language plpgsql security definer set search_path='' as $$
declare l public.parrainage_liens_verifies%rowtype;
begin
 select * into l from public.parrainage_liens_verifies where devis_qualifiant_id=p_devis and etat='acquis' for update;
 if not found then return;end if;
 insert into public.fidelite_mouvements(auth_user_id,points,motif,reference_type,reference_id,cle_dedoublonnage,detail)
 values(l.parrain_compte,-200,'parrainage_annule','devis',p_devis,'parrainage:'||l.id::text||':retrait','Retrait du bonus de parrainage : prestation annulée ou remboursée')
 on conflict(cle_dedoublonnage) do nothing;
 update public.parrainage_liens_verifies set etat='annule',annule_le=now() where id=l.id;
 update public.parrainage_avantages set etat=case when etat in ('reserve','consomme') then 'a_controler' else 'annule' end where lien_id=l.id and etat in ('en_attente','disponible','reserve','consomme');
 update public.parrainages set points_credites=false where id=l.parrainage_id;
end $$;
revoke all on function private.hc_annuler_bonus_parrainage(uuid) from public,anon,authenticated;

create or replace function private.parrainage_contrepasser_bonus() returns trigger
language plpgsql security definer set search_path='' as $$

begin
 if not coalesce(new.annule_le is not null or new.statut in ('annule','annulee') or new.paiement_statut in ('rembourse','rembourse_partiel'),false) then return null;end if;
 perform private.hc_annuler_bonus_parrainage(new.id);
 return null;
end $$;
-- A cancellation may first be reflected on the exact mission rather than
-- the quote. Retract once without charging the customer or changing invoices.
create function private.hc_parrainage_mission_annulee() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.statut='annulee' and old.statut is distinct from 'annulee' and new.devis_source_id is not null
 and exists(select 1 from public.devis d where d.id=new.devis_source_id and d.client_id=new.client_id) then
   perform private.hc_annuler_bonus_parrainage(new.devis_source_id);
 end if;
 return null;
end $$;
revoke all on function private.hc_parrainage_mission_annulee() from public,anon,authenticated;
create trigger hc_parrainage_mission_annulee after update of statut on public.missions
for each row execute function private.hc_parrainage_mission_annulee();
commit;
