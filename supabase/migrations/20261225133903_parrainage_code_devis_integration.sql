-- Intégration parrainage PR6 : code d'invitation serveur, bénéfice dans le devis.
-- À livrer ensemble avec 20261225132912_parrainage_avantages_serveur.sql.
-- Aucune reprise des anciens codes non vérifiés, aucun débit externe.
begin;
alter table public.parrainages add column parrain_nom text, add column parrain_telephone text;
create table private.parrainage_codes_serveur (
 parrainage_id uuid primary key references public.parrainages(id),
 code text not null unique check(code ~ '^HC[0-9A-F]{12}$'),
 paire text not null unique,
 cree_le timestamptz not null default now()
);
revoke all on private.parrainage_codes_serveur from public,anon,authenticated;

-- Le formulaire public reçoit uniquement un compte-rendu et le nouveau code
-- qu'il vient de créer. Un doublon ne révèle ni le code précédent ni un compte.
create function public.enregistrer_demande_parrainage(p_prenom text,p_nom text,p_telephone text,p_email text,p_numero text,p_filleul_prenom text,p_filleul_nom text,p_filleul_email text,p_filleul_tel text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a text:=lower(btrim(p_email)); b text:=lower(btrim(p_filleul_email)); k text; c text; r uuid;
begin
 if coalesce(a,'') !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or coalesce(b,'') !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or a=b or length(a)>254 or length(b)>254 or length(coalesce(btrim(p_prenom),'')) not between 1 and 100 or length(coalesce(btrim(p_nom),'')) not between 1 and 100 or length(coalesce(btrim(p_telephone),'')) not between 1 and 40 or length(coalesce(btrim(p_filleul_prenom),'')) not between 1 and 100 or length(coalesce(btrim(p_filleul_nom),'')) not between 1 and 100 or length(coalesce(p_numero,''))>60 or length(coalesce(p_filleul_tel,''))>40 then
  return jsonb_build_object('ok',false,'code','INFORMATIONS_INVALIDES');end if;
 -- Clé interne non exposée, sans ambiguïté de séparateur.
 k:=jsonb_build_array(a,b)::text;
 perform pg_advisory_xact_lock(hashtextextended(k,5381));
 if exists(select 1 from private.parrainage_codes_serveur where paire=k) then return jsonb_build_object('ok',false,'code','DEMANDE_EXISTANTE');end if;
 for tentative in 1..16 loop
  c:='HC'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,12));
  begin
   if exists(select 1 from public.parrainages where upper(btrim(code_utilise))=c) then continue;end if;
   insert into public.parrainages(parrain_prenom,parrain_nom,parrain_telephone,parrain_email,parrain_num_client,filleul_prenom,filleul_nom,filleul_email,filleul_telephone,code_utilise,statut)
   values(btrim(p_prenom),btrim(p_nom),btrim(p_telephone),a,nullif(btrim(p_numero),''),btrim(p_filleul_prenom),btrim(p_filleul_nom),b,nullif(btrim(p_filleul_tel),''),c,'en_attente') returning id into r;
   insert into private.parrainage_codes_serveur(parrainage_id,code,paire) values(r,c,k);
   return jsonb_build_object('ok',true,'code','ENREGISTREE','code_parrainage',c);
  exception when unique_violation then null;
  end;
 end loop;
 return jsonb_build_object('ok',false,'code','REESSAYER');
end $$;
revoke all on function public.enregistrer_demande_parrainage(text,text,text,text,text,text,text,text,text) from public;
grant execute on function public.enregistrer_demande_parrainage(text,text,text,text,text,text,text,text,text) to anon,authenticated;

-- Admin génère le devis : le code n'est considéré que s'il appartient à une
-- invitation serveur correspondant à l'e-mail Auth du filleul et explicitement
-- saisi sur son dossier ou un de ses dossiers précédents. Aucun crédit à un
-- ancien code généré dans le navigateur sans contrôle humain.
create function private.resoudre_parrainage_devis(p_client uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare d public.clients%rowtype; a text; n int; rid uuid; r jsonb;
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
revoke all on function private.resoudre_parrainage_devis(uuid) from public,anon,authenticated;

-- Ne renvoyer que les champs requis par l'administration, pas les secrets du devis.
create function private.ligne_devis_parrainage(p_devis uuid) returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('id',id,'reference',reference,'client_id',client_id,'prix',prix,'statut',statut,'date_generation',date_generation,'version',version,'version_acceptee',version_acceptee,'paiement_statut',paiement_statut,'prix_avant_remise_parrainage',prix_avant_remise_parrainage,'remise_parrainage_ttc',remise_parrainage_ttc,'parrainage_avantage_id',parrainage_avantage_id) from public.devis where id=p_devis;
$$;
revoke all on function private.ligne_devis_parrainage(uuid) from public,anon,authenticated;

-- Déléguer la validation au moteur précédent, puis réserver une remise et
-- créer le devis dans la même transaction. Une erreur laisse zéro devis partiel.
create function private.generer_devis_parrainage(p_client uuid,p_reference text,p_prix_base numeric) returns jsonb language plpgsql security definer set search_path='' as $$
declare d uuid; r jsonb;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Action réservée à HelixCar.' using errcode='42501';end if;
 if p_prix_base is null or p_prix_base<=0 or p_prix_base>9999999999 or p_prix_base<>round(p_prix_base,2) or coalesce(p_reference,'') !~ '^DEV-[0-9]{4}-[0-9]+$' then return jsonb_build_object('ok',false,'code','DEVIS_INVALIDE');end if;
 perform pg_advisory_xact_lock(hashtextextended(p_client::text,5391));
 select id into d from public.devis where client_id=p_client and reference=p_reference;
 if found then return jsonb_build_object('ok',true,'code','DEJA_GENERE','devis',private.ligne_devis_parrainage(d));end if;
 r:=private.resoudre_parrainage_devis(p_client);
 if not coalesce((r->>'ok')::boolean,false) then return r;end if;
 insert into public.devis(id,reference,client_id,prix,statut,date_generation) values(gen_random_uuid(),p_reference,p_client,p_prix_base,'genere',now()) returning id into d;
 r:=private.appliquer_remise_parrainage(d,p_prix_base);
 if r->>'code'='AUCUNE_REMISE' and exists(
  select 1 from public.parrainage_avantages a join public.clients c on c.auth_user_id=a.beneficiaire
  where c.id=p_client and a.nature='filleul' and a.etat='reserve' and a.consomme_devis_id<>d
 ) then raise exception 'REMISE_DEJA_RESERVEE';end if;
 if not coalesce((r->>'ok')::boolean,false) and r->>'code' not in ('AUCUNE_REMISE','COMPTE_INCONNU','REMISE_NULLE') then raise exception 'Remise non traitée : %',r->>'code';end if;
 return jsonb_build_object('ok',true,'code','GENERE','remise',r,'devis',private.ligne_devis_parrainage(d));
end $$;
revoke all on function private.generer_devis_parrainage(uuid,text,numeric) from public,anon;
grant execute on function private.generer_devis_parrainage(uuid,text,numeric) to authenticated;
create function public.generer_devis_parrainage(p_client uuid,p_reference text,p_prix_base numeric) returns jsonb language sql security invoker set search_path='' as $$select private.generer_devis_parrainage(p_client,p_reference,p_prix_base)$$;
revoke all on function public.generer_devis_parrainage(uuid,text,numeric) from public,anon;
grant execute on function public.generer_devis_parrainage(uuid,text,numeric) to authenticated;

-- Modifier le prix de base et recalculer la remise, jamais 10 % du net déjà réduit.
create function private.modifier_devis_parrainage(p_devis uuid,p_prix_base numeric) returns jsonb language plpgsql security definer set search_path='' as $$
declare d public.devis%rowtype; a public.parrainage_avantages%rowtype; r numeric;
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'Action réservée à HelixCar.' using errcode='42501';end if;
 if p_prix_base is null or p_prix_base<=0 or p_prix_base>9999999999 or p_prix_base<>round(p_prix_base,2) then return jsonb_build_object('ok',false,'code','PRIX_INVALIDE');end if;
 select * into d from public.devis where id=p_devis for update;
 if not found or d.annule_le is not null or d.statut in ('annule','annulee') or d.paiement_statut in ('paye','rembourse','rembourse_partiel') then return jsonb_build_object('ok',false,'code','DEVIS_NON_MODIFIABLE');end if;
 if d.parrainage_avantage_id is null then
  update public.devis set prix=p_prix_base,statut='genere' where id=d.id;
 else
  select * into a from public.parrainage_avantages where id=d.parrainage_avantage_id and consomme_devis_id=d.id and etat='reserve' for update;
  if not found then return jsonb_build_object('ok',false,'code','REMISE_A_CONTROLER');end if;
  r:=round(p_prix_base*0.10,2);
  if r<=0 then return jsonb_build_object('ok',false,'code','PRIX_INVALIDE');end if;
  update public.devis set prix=p_prix_base-r,prix_avant_remise_parrainage=p_prix_base,remise_parrainage_ttc=r,statut='genere' where id=d.id;
 end if;
 return jsonb_build_object('ok',true,'code','MODIFIE','devis',private.ligne_devis_parrainage(d.id));
end $$;
revoke all on function private.modifier_devis_parrainage(uuid,numeric) from public,anon;
grant execute on function private.modifier_devis_parrainage(uuid,numeric) to authenticated;
create function public.modifier_devis_parrainage(p_devis uuid,p_prix_base numeric) returns jsonb language sql security invoker set search_path='' as $$select private.modifier_devis_parrainage(p_devis,p_prix_base)$$;
revoke all on function public.modifier_devis_parrainage(uuid,numeric) from public,anon;
grant execute on function public.modifier_devis_parrainage(uuid,numeric) to authenticated;
commit;
