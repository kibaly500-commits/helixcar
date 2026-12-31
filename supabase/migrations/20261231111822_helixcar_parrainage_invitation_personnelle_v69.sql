-- V69, généralisation du code personnel. Remplace UNIQUEMENT la création
-- de nouvelles invitations anonymes à code long. Les invitations historiques
-- et leurs preuves restent inchangées et résolubles par le moteur existant.
-- Nécessite hc_mon_code_parrainage et le résolveur HC0000 déjà installés.
begin;
create table private.hc_partages_parrainage_personnel (
 id uuid primary key default gen_random_uuid(),
 parrain_compte uuid not null references auth.users(id),
 code text not null check(code ~ '^HC[0-9]{4}$'),
 filleul_email text not null,
 filleul_prenom text not null,
 cree_le timestamptz not null default now(),
 unique(parrain_compte,filleul_email)
);
alter table private.hc_partages_parrainage_personnel enable row level security;
revoke all on private.hc_partages_parrainage_personnel from public,anon,authenticated;

create or replace function public.enregistrer_demande_parrainage(
 p_prenom text,p_nom text,p_telephone text,p_email text,p_numero text,
 p_filleul_prenom text,p_filleul_nom text,p_filleul_email text,p_filleul_tel text
) returns jsonb language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); a text; b text:=lower(btrim(p_filleul_email));
 c text; nom_prenom text; rid uuid;
begin
 -- A signup response without a confirmed Auth account is not proof.
 if uid is null then return jsonb_build_object('ok',false,'code','COMPTE_REQUIS');end if;
 select lower(btrim(u.email)) into a from auth.users u join public.comptes_clients cc on cc.auth_user_id=u.id
  where u.id=uid and u.email_confirmed_at is not null and u.deleted_at is null;
 if not found or a is null then return jsonb_build_object('ok',false,'code','COMPTE_NON_ACTIVE');end if;
 -- The sponsor email/name/number typed in the form are never authority.
 if a is distinct from lower(btrim(p_email)) then return jsonb_build_object('ok',false,'code','COMPTE_EMAIL_INCOHERENT');end if;
 if coalesce(b,'') !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or a=b or length(b)>254
   or length(coalesce(btrim(p_filleul_prenom),'')) not between 1 and 100
   or length(coalesce(btrim(p_filleul_nom),'')) not between 1 and 100
   or length(coalesce(p_filleul_tel,''))>40
   then return jsonb_build_object('ok',false,'code','INFORMATIONS_INVALIDES');end if;
 c:=private.hc_mon_code_parrainage();
 if c is null or c !~ '^HC[0-9]{4}$' then return jsonb_build_object('ok',false,'code','CODE_PERSONNEL_INDISPONIBLE');end if;
 select p.prenom into nom_prenom from public.clients p where p.auth_user_id=uid and p.code_parrainage=c;
 if not found or nullif(btrim(nom_prenom),'') is null then return jsonb_build_object('ok',false,'code','CODE_PERSONNEL_INDISPONIBLE');end if;
 -- A share records an invitation intention, not a financial attribution.
 -- Only the eventual confirmed filleul usage creates the verified link.
 insert into private.hc_partages_parrainage_personnel(parrain_compte,code,filleul_email,filleul_prenom)
 values(uid,c,b,btrim(p_filleul_prenom)) on conflict(parrain_compte,filleul_email) do nothing returning id into rid;
 if rid is null then return jsonb_build_object('ok',false,'code','DEMANDE_EXISTANTE');end if;
 return jsonb_build_object('ok',true,'code','ENREGISTREE','code_parrainage',c,
   'parrain_prenom',nom_prenom,'parrain_email',a,'filleul_email',b);
end $$;
revoke all on function public.enregistrer_demande_parrainage(text,text,text,text,text,text,text,text,text) from public,anon;
grant execute on function public.enregistrer_demande_parrainage(text,text,text,text,text,text,text,text,text) to authenticated;
commit;
