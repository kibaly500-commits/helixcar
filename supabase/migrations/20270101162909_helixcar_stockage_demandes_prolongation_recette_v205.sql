-- Candidat isolé : demandes client de prolongation, sans changement de planning ni paiement.
-- Les opérations restent réservées au périmètre QA V1, vérifié côté serveur.
create table private.hc_stockage_prolongation_demandes_v2(
 id uuid primary key default gen_random_uuid(),
 client_id uuid not null references public.clients(id),
 devis_id uuid not null references public.devis(id),
 vehicule uuid not null references public.vehicules(id),
 empreinte text not null,
 date_initiale date not null, heure_initiale text not null,
 date_souhaitee date not null, heure_souhaitee text not null,
 auteur uuid not null, cree_le timestamptz not null default now(),
 proposition_id uuid unique references private.hc_stockage_prolongations_v1(id),
 refuse_le timestamptz, refuse_par uuid, motif_refus text,
 check(date_souhaitee>date_initiale),
 check(heure_souhaitee ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
 check((refuse_le is null and refuse_par is null and motif_refus is null) or
       (refuse_le is not null and refuse_par is not null and motif_refus is not null and char_length(motif_refus) between 3 and 300 and proposition_id is null))
);
create unique index hc_stockage_prolongation_demande_pending_v2 on private.hc_stockage_prolongation_demandes_v2(client_id,devis_id) where proposition_id is null and refuse_le is null;
alter table private.hc_stockage_prolongation_demandes_v2 enable row level security;
revoke all on private.hc_stockage_prolongation_demandes_v2 from public,anon,authenticated;

create function private.hc_stockage_prolongation_demande_etat_v2(r private.hc_stockage_prolongation_demandes_v2)
returns text language sql stable set search_path='' as $$
 select case when r.refuse_le is not null then 'refusee_admin' when r.proposition_id is not null then private.hc_stockage_prolongation_etat_v1(r.proposition_id) else 'en_attente' end;
$$;
revoke all on function private.hc_stockage_prolongation_demande_etat_v2(private.hc_stockage_prolongation_demandes_v2) from public,anon,authenticated;

create function public.hc_stockage_prolongation_demander_v2(p_client_id uuid,p_empreinte text,p_date date,p_heure text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare ctx jsonb; r private.hc_stockage_prolongation_demandes_v2%rowtype; i uuid; civil timestamp; hor timestamptz;
begin
 if auth.uid() is null or not exists(select 1 from public.clients c where c.id=p_client_id and c.auth_user_id=auth.uid()) then raise exception 'Compte client requis' using errcode='42501';end if;
 perform 1 from public.clients where id=p_client_id for update;
 ctx:=private.hc_stockage_prolongation_contexte_v1(p_client_id);
 if ctx->>'code' is distinct from 'OK' or ctx->>'scope_ouvert' is distinct from 'true' or p_empreinte is distinct from ctx->>'empreinte' then return jsonb_build_object('code','DOSSIER_A_RECONTROLER');end if;
 if p_date is null or p_date<=(ctx->>'date_fin')::date or p_date>(ctx->>'date_fin')::date+90 or p_heure is null or p_heure !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then return jsonb_build_object('code','DEMANDE_INVALIDE');end if;
 civil:=(p_date::text||' '||p_heure)::timestamp;hor:=civil at time zone 'Europe/Paris';
 if hor<=now() or hor at time zone 'Europe/Paris'<>civil or (hor-interval '1 hour') at time zone 'Europe/Paris'=civil or (hor+interval '1 hour') at time zone 'Europe/Paris'=civil then return jsonb_build_object('code','HEURE_A_REVOIR');end if;
 select * into r from private.hc_stockage_prolongation_demandes_v2 q where q.client_id=p_client_id and q.devis_id::text=ctx->>'devis_id' and q.proposition_id is null and q.refuse_le is null;
 if found then return jsonb_build_object('code',case when r.empreinte=p_empreinte and r.date_souhaitee=p_date and r.heure_souhaitee=p_heure then 'DEJA_DEMANDEE' else 'DEMANDE_EN_COURS' end,'id',r.id);end if;
 if exists(select 1 from private.hc_stockage_prolongations_v1 p where p.client_id=p_client_id and p.devis_id::text=ctx->>'devis_id' and private.hc_stockage_prolongation_etat_v1(p.id) in ('proposee','acceptee')) then return jsonb_build_object('code','PROPOSITION_EN_COURS');end if;
 insert into private.hc_stockage_prolongation_demandes_v2(client_id,devis_id,vehicule,empreinte,date_initiale,heure_initiale,date_souhaitee,heure_souhaitee,auteur)
 values(p_client_id,(ctx->>'devis_id')::uuid,(ctx->>'vehicule')::uuid,p_empreinte,(ctx->>'date_fin')::date,ctx->>'heure_fin',p_date,p_heure,auth.uid()) returning id into i;
 return jsonb_build_object('code','DEMANDE_ENREGISTREE','id',i);
end $$;

create function public.hc_stockage_prolongation_demandes_lire_v2(p_client_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare ctx jsonb; hist jsonb;
begin
 if auth.uid() is null or (public.est_admin() is distinct from true and not exists(select 1 from public.clients c where c.id=p_client_id and c.auth_user_id=auth.uid())) then raise exception 'Accès refusé' using errcode='42501';end if;
 ctx:=private.hc_stockage_prolongation_contexte_v1(p_client_id);
 if ctx->>'code'='HORS_SCOPE' then return jsonb_build_object('code','HORS_SCOPE','demandes','[]'::jsonb);end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'devis_id',r.devis_id,'date_initiale',r.date_initiale,'heure_initiale',r.heure_initiale,'date_souhaitee',r.date_souhaitee,'heure_souhaitee',r.heure_souhaitee,'cree_le',r.cree_le,'etat',private.hc_stockage_prolongation_demande_etat_v2(r),'proposition_id',r.proposition_id,'motif_refus',r.motif_refus,'refuse_le',r.refuse_le,'refusable',r.proposition_id is null and r.refuse_le is null and exists(select 1 from private.hc_stockage_prolongation_scope_v1 s where s.client_id=r.client_id and s.devis_id=r.devis_id and s.expire_at>now()),'traitable',ctx->>'code'='OK' and ctx->>'scope_ouvert'='true' and r.empreinte=ctx->>'empreinte' and r.devis_id::text=ctx->>'devis_id' and r.date_initiale=(ctx->>'date_fin')::date and r.heure_initiale=ctx->>'heure_fin' and r.proposition_id is null and r.refuse_le is null) order by r.cree_le desc,r.id desc),'[]'::jsonb) into hist from private.hc_stockage_prolongation_demandes_v2 r where r.client_id=p_client_id;
 return jsonb_build_object('code',ctx->>'code','scope_ouvert',coalesce(ctx->>'scope_ouvert','false')='true','demandes',hist);
end $$;

create function public.hc_stockage_prolongation_proposer_demande_v2(p_id uuid,p_date date,p_heure text,p_montant_centimes bigint)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r private.hc_stockage_prolongation_demandes_v2%rowtype; ctx jsonb; z jsonb;
begin
 if auth.uid() is null or public.est_admin() is distinct from true then raise exception 'Administration requise' using errcode='42501';end if;
 select * into r from private.hc_stockage_prolongation_demandes_v2 where id=p_id;
 if not found then return jsonb_build_object('code','INTROUVABLE');end if;
 perform 1 from public.clients where id=r.client_id for update;
 select * into r from private.hc_stockage_prolongation_demandes_v2 where id=p_id for update;
 if r.proposition_id is not null then return jsonb_build_object('code','DEJA_PROPOSEE','id',r.proposition_id);end if;
 if r.refuse_le is not null then return jsonb_build_object('code','DEMANDE_CLOSE');end if;
 ctx:=private.hc_stockage_prolongation_contexte_v1(r.client_id);
 if ctx->>'code' is distinct from 'OK' or ctx->>'scope_ouvert' is distinct from 'true' or ctx->>'empreinte' is distinct from r.empreinte or ctx->>'devis_id' is distinct from r.devis_id::text or r.date_initiale is distinct from (ctx->>'date_fin')::date or r.heure_initiale is distinct from ctx->>'heure_fin' then return jsonb_build_object('code','DOSSIER_A_RECONTROLER');end if;
 z:=public.hc_stockage_prolongation_proposer_v1(r.client_id,r.empreinte,p_date,p_heure,p_montant_centimes);
 if z->>'code'='PROPOSEE' then update private.hc_stockage_prolongation_demandes_v2 set proposition_id=(z->>'id')::uuid where id=r.id;end if;
 return z;
end $$;

create function public.hc_stockage_prolongation_refuser_demande_v2(p_id uuid,p_motif text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r private.hc_stockage_prolongation_demandes_v2%rowtype;
begin
 if auth.uid() is null or public.est_admin() is distinct from true then raise exception 'Administration requise' using errcode='42501';end if;
 select * into r from private.hc_stockage_prolongation_demandes_v2 where id=p_id;
 if not found then return jsonb_build_object('code','INTROUVABLE');end if;
 perform 1 from public.clients where id=r.client_id for update;
 select * into r from private.hc_stockage_prolongation_demandes_v2 where id=p_id for update;
 if r.proposition_id is not null then return jsonb_build_object('code','DEMANDE_CLOSE');end if;
 if r.refuse_le is not null then return jsonb_build_object('code','DEJA_REFUSEE');end if;
 -- Fermer une demande désormais caduque est sans effet sur la réservation.
 if not exists(select 1 from private.hc_stockage_prolongation_scope_v1 s where s.client_id=r.client_id and s.devis_id=r.devis_id and s.expire_at>now()) then return jsonb_build_object('code','RECETTE_FERMEE');end if;
 if char_length(btrim(coalesce(p_motif,''))) not between 3 and 300 then return jsonb_build_object('code','MOTIF_REQUIS');end if;
 update private.hc_stockage_prolongation_demandes_v2 set refuse_le=now(),refuse_par=auth.uid(),motif_refus=btrim(p_motif) where id=r.id;
 return jsonb_build_object('code','DEMANDE_REFUSEE');
end $$;

create function public.hc_stockage_prolongation_boite_admin_v2()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r record; ctx jsonb; out_rows jsonb:='[]';
begin
 if auth.uid() is null or public.est_admin() is distinct from true then raise exception 'Administration requise' using errcode='42501';end if;
 for r in select q.*,c.numero_client,d.reference from private.hc_stockage_prolongation_demandes_v2 q join public.clients c on c.id=q.client_id join public.devis d on d.id=q.devis_id join private.hc_stockage_prolongation_scope_v1 s on s.client_id=q.client_id and s.devis_id=q.devis_id where q.proposition_id is null and q.refuse_le is null and s.expire_at>now() order by q.cree_le,q.id limit 100 loop
 ctx:=private.hc_stockage_prolongation_contexte_v1(r.client_id);
 out_rows:=out_rows||jsonb_build_array(jsonb_build_object('id',r.id,'client_id',r.client_id,'reference',r.numero_client,'devis_reference',r.reference,'date_initiale',r.date_initiale,'heure_initiale',r.heure_initiale,'date_souhaitee',r.date_souhaitee,'heure_souhaitee',r.heure_souhaitee,'cree_le',r.cree_le,'traitable',ctx->>'code'='OK' and ctx->>'scope_ouvert'='true' and ctx->>'empreinte'=r.empreinte and ctx->>'devis_id'=r.devis_id::text and r.date_initiale=(ctx->>'date_fin')::date and r.heure_initiale=ctx->>'heure_fin'));
 end loop;
 return out_rows;
end $$;

revoke all on function public.hc_stockage_prolongation_demander_v2(uuid,text,date,text),public.hc_stockage_prolongation_demandes_lire_v2(uuid),public.hc_stockage_prolongation_proposer_demande_v2(uuid,date,text,bigint),public.hc_stockage_prolongation_refuser_demande_v2(uuid,text),public.hc_stockage_prolongation_boite_admin_v2() from public,anon,authenticated;
grant execute on function public.hc_stockage_prolongation_demander_v2(uuid,text,date,text),public.hc_stockage_prolongation_demandes_lire_v2(uuid),public.hc_stockage_prolongation_proposer_demande_v2(uuid,date,text,bigint),public.hc_stockage_prolongation_refuser_demande_v2(uuid,text),public.hc_stockage_prolongation_boite_admin_v2() to authenticated;
