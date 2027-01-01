-- CANDIDAT DE RECETTE UNIQUEMENT — aucune application sur base partagée.
-- Les métiers/badges historiques restent intacts. Pas de compte partenaire ni d'activation.
begin;
create table private.hc_stockage_candidatures_v1 (
 id uuid primary key default gen_random_uuid(),
 cree_le timestamptz not null default now(),
 modifie_le timestamptz not null default now(),
 entreprise text not null,
 siren text not null check (siren ~ '^[0-9]{9}$' and siren <> '000000000'),
 type_site text not null check (type_site in ('garage','exploitant_site_securise')),
 contact text not null,
 email text not null check (email=lower(email)),
 telephone text not null,
 adresse text not null,
 code_postal text not null check(code_postal ~ '^[0-9]{5}$'),
 ville text not null,
 capacite integer not null check(capacite between 1 and 5000),
 statut text not null default 'nouvelle' check(statut in ('nouvelle','contactee','a_verifier','refuse')),
 unique(email,siren,adresse,code_postal)
);
alter table private.hc_stockage_candidatures_v1 enable row level security;
revoke all on private.hc_stockage_candidatures_v1 from public,anon,authenticated;
create table private.hc_stockage_candidatures_scope_v1 (
 email text primary key check(email=lower(email)),
 expire_le timestamptz not null
);
alter table private.hc_stockage_candidatures_scope_v1 enable row level security;
revoke all on private.hc_stockage_candidatures_scope_v1 from public,anon,authenticated;
create table private.hc_stockage_candidatures_historique_v1 (
 id bigint generated always as identity primary key,
 candidature_id uuid not null references private.hc_stockage_candidatures_v1(id),
 ancien text not null,nouveau text not null,motif text not null,
 administrateur uuid not null,date timestamptz not null default now()
);
alter table private.hc_stockage_candidatures_historique_v1 enable row level security;
revoke all on private.hc_stockage_candidatures_historique_v1 from public,anon,authenticated;
create function public.hc_stockage_candidature_deposer_v1(p_payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 e text:=lower(btrim(coalesce(p_payload->>'email','')));
 ent text:=btrim(coalesce(p_payload->>'entreprise',''));
 sir text:=regexp_replace(coalesce(p_payload->>'siren',''),'[[:space:]]','','g');
 typ text:=coalesce(p_payload->>'type_site','');
 c text:=btrim(coalesce(p_payload->>'contact',''));
 tel text:=btrim(coalesce(p_payload->>'telephone',''));
 adr text:=btrim(coalesce(p_payload->>'adresse',''));
 cp text:=btrim(coalesce(p_payload->>'code_postal',''));
 ville text:=btrim(coalesce(p_payload->>'ville',''));
 cap text:=coalesce(p_payload->>'capacite','');
begin
 if jsonb_typeof(p_payload) is distinct from 'object' or octet_length(p_payload::text)>6000
 or p_payload->'confirme_pro' is distinct from 'true'::jsonb
 or char_length(e) not between 5 and 200 or e !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
 or char_length(ent) not between 2 and 150 or sir !~ '^[0-9]{9}$' or sir='000000000'
 or typ not in ('garage','exploitant_site_securise')
 or char_length(c) not between 2 and 120 or char_length(tel) not between 7 and 25 or tel !~ '^[+0-9 ().-]+$'
 or char_length(adr) not between 3 and 180 or cp !~ '^[0-9]{5}$'
 or char_length(ville) not between 2 and 100 or cap !~ '^[1-9][0-9]{0,3}$'
 then return jsonb_build_object('ok',false,'code','PARAMETRES_INVALIDES'); end if;
 if cap::integer>5000 then return jsonb_build_object('ok',false,'code','PARAMETRES_INVALIDES'); end if;
 -- Fermeture par défaut, exact périmètre et durée de recette. Aucun candidat réel.
 if not exists(select 1 from private.hc_stockage_candidatures_scope_v1 where email=e and expire_le>now()) then
  return jsonb_build_object('ok',false,'code','RECRUTEMENT_NON_OUVERT');
 end if;
 perform pg_advisory_xact_lock(hashtextextended(e,0));
 -- Plafond strict à un dossier de recette par adresse email, pas d'énumération.
 if exists(select 1 from private.hc_stockage_candidatures_v1 where email=e) then
  return jsonb_build_object('ok',true);
 end if;
 insert into private.hc_stockage_candidatures_v1(entreprise,siren,type_site,contact,email,telephone,adresse,code_postal,ville,capacite)
 values(ent,sir,typ,c,e,tel,adr,cp,ville,cap::integer) on conflict do nothing;
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.hc_stockage_candidature_deposer_v1(jsonb) from public,anon,authenticated;
grant execute on function public.hc_stockage_candidature_deposer_v1(jsonb) to anon,authenticated;
create function public.hc_stockage_candidatures_admin_v1()
returns table(id uuid,cree_le timestamptz,entreprise text,siren text,type_site text,contact text,email text,telephone text,adresse text,code_postal text,ville text,capacite integer,statut text)
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or public.est_admin() is distinct from true then raise exception 'Accès administrateur requis' using errcode='42501';end if;
 return query select c.id,c.cree_le,c.entreprise,c.siren,c.type_site,c.contact,c.email,c.telephone,c.adresse,c.code_postal,c.ville,c.capacite,c.statut
 from private.hc_stockage_candidatures_v1 c order by c.cree_le desc limit 100;
end $$;
revoke all on function public.hc_stockage_candidatures_admin_v1() from public,anon,authenticated;
grant execute on function public.hc_stockage_candidatures_admin_v1() to authenticated;
create function public.hc_stockage_candidature_transition_v1(p_id uuid,p_statut_attendu text,p_nouveau text,p_motif text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare etat text; motif text:=btrim(coalesce(p_motif,''));
begin
 if auth.uid() is null or public.est_admin() is distinct from true then raise exception 'Accès administrateur requis' using errcode='42501';end if;
 -- AUCUN chemin vers actif / validé en phase candidature.
 if p_id is null or char_length(motif) not between 3 and 500 or not coalesce((p_statut_attendu,p_nouveau) in
 (('nouvelle','contactee'),('contactee','a_verifier'),('nouvelle','refuse'),('contactee','refuse'),('a_verifier','refuse')),false)
 then return jsonb_build_object('ok',false,'code','TRANSITION_INTERDITE');end if;
 select c.statut into etat from private.hc_stockage_candidatures_v1 c where c.id=p_id for update;
 if etat is distinct from p_statut_attendu then return jsonb_build_object('ok',false,'code','ETAT_MODIFIE');end if;
 update private.hc_stockage_candidatures_v1 set statut=p_nouveau,modifie_le=now() where id=p_id;
 insert into private.hc_stockage_candidatures_historique_v1(candidature_id,ancien,nouveau,motif,administrateur)
 values(p_id,etat,p_nouveau,motif,auth.uid());
 return jsonb_build_object('ok',true,'statut',p_nouveau);
end $$;
revoke all on function public.hc_stockage_candidature_transition_v1(uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.hc_stockage_candidature_transition_v1(uuid,text,text,text) to authenticated;
commit;
