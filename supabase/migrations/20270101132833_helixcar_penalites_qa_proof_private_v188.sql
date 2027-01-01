create function private.hc_penalite_calcul_interne_qa_v188(mid uuid,initiateur text,delai_minutes int) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare ctx jsonb; taux int; brut bigint; etat text;
begin
 ctx:=private.hc_penalite_current_qa_v188(mid); if ctx is null then raise exception 'QA_INELIGIBLE';end if;
 if initiateur not in('client','helixcar','partenaire') or delai_minutes not in(2881,2880,1440,1439,60) or initiateur is null or delai_minutes is null then raise exception 'SCENARIO_INVALIDE';end if;
 if ctx->>'role' not in ('admin',initiateur) then raise exception 'ROLE_INVALIDE';end if;
 brut:=(ctx->>'brut_centimes')::bigint;
 if initiateur='partenaire' and delai_minutes<1440 then taux:=0;etat:='a_examiner_preuve_obligatoire';
 elsif initiateur='partenaire' then taux:=0;etat:='sans_penalite';
 else taux:=case when delai_minutes<1440 then 80 when delai_minutes<=2880 then 40 else 0 end;etat:=case when taux=0 then 'sans_indemnite' else 'indemnite_a_preparer' end;end if;
 return jsonb_build_object('reference',ctx->>'reference','depart',ctx->>'depart','date_simulee',(ctx->>'depart')::timestamp-make_interval(mins=>delai_minutes),'initiateur',initiateur,'delai_minutes',delai_minutes,'brut_centimes',brut,'taux',taux,'montant_centimes',round(brut::numeric*taux/100),'etat',etat,'financier_reel',false,'autorisation_envoi',false);
end $$;
revoke all on function private.hc_penalite_calcul_interne_qa_v188(uuid,text,int) from public,anon,authenticated,service_role;
create or replace function public.hc_penalite_calcul_qa_v188(mid uuid,initiateur text,delai_minutes int) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare ctx jsonb; r jsonb;
begin
 ctx:=private.hc_penalite_current_qa_v188(mid); if ctx is null then raise exception 'QA_INELIGIBLE';end if;
 r:=private.hc_penalite_calcul_interne_qa_v188(mid,initiateur,delai_minutes);
 if ctx->>'role'='client' then return r-'brut_centimes'-'taux'-'montant_centimes';end if;
 return r;
end $$;

create or replace function public.hc_penalite_demarrer_qa_v188(mid uuid,operation uuid,demandeur text,delai int,motif text,preuve uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare ctx jsonb; calc jsonb; d private.hc_penalite_dossier_qa_v188%rowtype; p private.hc_penalite_preuve_qa_v188%rowtype;
begin
 ctx:=private.hc_penalite_current_qa_v188(mid); if ctx is null then raise exception 'QA_INELIGIBLE';end if;
 if operation is null or (ctx->>'role') is distinct from (case when demandeur='helixcar' then 'admin' else demandeur end) then raise exception 'ROLE_INVALIDE';end if;
 calc:=private.hc_penalite_calcul_interne_qa_v188(mid,demandeur,delai);
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(operation::text,0));
 select * into d from private.hc_penalite_dossier_qa_v188 where operation_id=operation;
 if found then
  if (d.mission_id,d.acteur,d.initiateur,d.delai_minutes,d.motif_demande,d.preuve_id) is distinct from (mid,auth.uid(),demandeur,delai,nullif(btrim(motif),''),preuve) then raise exception 'REJEU_DIFFERENT';end if;
  return case when ctx->>'role'='client' then jsonb_build_object('id',d.id,'etat',d.etat,'financier_reel',false,'rejeu',true) else jsonb_build_object('id',d.id,'etat',d.etat,'taux',d.taux,'montant_centimes',d.montant_centimes,'financier_reel',false,'rejeu',true) end;
 end if;
 if length(coalesce(motif,''))>2000 then raise exception 'MOTIF_TROP_LONG';end if;
 if demandeur='partenaire' and delai<1440 then
  if nullif(btrim(motif),'') is null or preuve is null then raise exception 'JUSTIFICATIF_OBLIGATOIRE';end if;
  select * into p from private.hc_penalite_preuve_qa_v188 where id=preuve and mission_id=mid and auteur=auth.uid() and verifie_le is not null;
  if not found or not exists(select 1 from storage.objects o join storage.buckets b on b.id=o.bucket_id and not b.public where o.bucket_id='penalites-recette-v188' and o.name=p.chemin and o.metadata->>'size'=p.taille::text and o.metadata->>'mimetype'='application/pdf') then raise exception 'JUSTIFICATIF_NON_VERIFIE';end if;
 elsif preuve is not null then raise exception 'PIECE_INATTENDUE';end if;
 insert into private.hc_penalite_dossier_qa_v188(operation_id,mission_id,acteur,initiateur,delai_minutes,reference,depart,brut_centimes,partenaire_id,client_id,taux,montant_centimes,etat,preuve_id,motif_demande)
 values(operation,mid,auth.uid(),demandeur,delai,ctx->>'reference',(ctx->>'depart')::timestamp,(ctx->>'brut_centimes')::bigint,(ctx->>'partenaire_id')::uuid,(ctx->>'client_id')::uuid,(calc->>'taux')::int,(calc->>'montant_centimes')::bigint,case when calc->>'etat'='a_examiner_preuve_obligatoire' then 'a_examiner' else calc->>'etat' end,preuve,nullif(btrim(motif),'')) returning * into d;
 return case when ctx->>'role'='client' then jsonb_build_object('id',d.id,'etat',d.etat,'financier_reel',false) else jsonb_build_object('id',d.id,'etat',d.etat,'taux',d.taux,'montant_centimes',d.montant_centimes,'financier_reel',false) end;
end $$;
-- Dedicated private QA bucket; no policy for anonymous or user-direct paths.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('penalites-recette-v188','penalites-recette-v188',false,10485760,array['application/pdf']);
create function public.hc_penalite_preuve_perimetre_qa_v188(p_uid uuid,p_role text) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from private.hc_penalite_scope_qa_v188 s join public.missions m on m.id=s.mission_id join public.convoyeurs p on p.id=m.convoyeur_id
 where s.enabled and s.expires_at>clock_timestamp() and m.id='f82da59b-bf39-4d38-81c4-df25ba31ad32' and m.reference='TEST-M-0cc67a16fbad46d8' and m.reference_courte='HC-2027-0006' and m.statut='acceptee' and m.type_mission='convoyage'
 and m.client_id='0492939d-1675-4c7b-95e2-4aa977157ffd' and m.convoyeur_id='6ef8109b-8cc1-4b06-914a-3b1983642303' and m.devis_source_id='288dac94-a670-4fef-89f2-8ed2beb4cd7f' and m.remuneration_prevue=70 and m.date_prise_en_charge=timestamp '2027-01-08 10:30:00'
 and private.hc_mode_mission(m.id)='recette' and private.hc_mode_paiement_devis(m.devis_source_id)='recette' and p.statut='actif'
 and not exists(select 1 from public.paiement_evenements e where e.devis_id=m.devis_source_id and e.fournisseur='stripe' and e.detail->>'livemode'='true')
 and ((p_role='partenaire' and p.auth_user_id=p_uid) or (p_role='admin' and exists(select 1 from public.admins a where a.auth_user_id=p_uid and a.actif))));
$$;
create function public.hc_penalite_preuve_inscrire_qa_v188(p_uid uuid,p_id uuid,p_sha text,p_size int) returns jsonb language plpgsql security definer set search_path='' as $$
declare path text; old private.hc_penalite_preuve_qa_v188%rowtype;
begin
 if p_id is null or coalesce(p_sha,'')!~'^[0-9a-f]{64}$' or p_size is null or p_size<1 or p_size>10485760 or not public.hc_penalite_preuve_perimetre_qa_v188(p_uid,'partenaire') then raise exception 'QA_INELIGIBLE';end if;
 path:='f82da59b-bf39-4d38-81c4-df25ba31ad32/'||p_id::text||'.pdf';
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_id::text,0));
 if not exists(select 1 from storage.objects o join storage.buckets b on b.id=o.bucket_id and not b.public where o.bucket_id='penalites-recette-v188' and o.name=path and o.metadata->>'size'=p_size::text and o.metadata->>'mimetype'='application/pdf') then raise exception 'JUSTIFICATIF_NON_VERIFIE';end if;
 select * into old from private.hc_penalite_preuve_qa_v188 where id=p_id;
 if found then if (old.auteur,old.sha256,old.taille,old.chemin) is distinct from (p_uid,p_sha,p_size,path) then raise exception 'REJEU_DIFFERENT';end if;return jsonb_build_object('ok',true,'id',p_id,'rejeu',true);end if;
 insert into private.hc_penalite_preuve_qa_v188(id,mission_id,auteur,chemin,sha256,taille,verifie_le) values(p_id,'f82da59b-bf39-4d38-81c4-df25ba31ad32',p_uid,path,p_sha,p_size,clock_timestamp());
 return jsonb_build_object('ok',true,'id',p_id,'rejeu',false);
end $$;
create function public.hc_penalite_preuve_chemin_qa_v188(p_uid uuid,p_dossier uuid) returns text language sql stable security definer set search_path='' as $$
 select p.chemin from private.hc_penalite_dossier_qa_v188 d join private.hc_penalite_preuve_qa_v188 p on p.id=d.preuve_id and p.mission_id=d.mission_id where d.id=p_dossier and public.hc_penalite_preuve_perimetre_qa_v188(p_uid,'admin');
$$;
revoke all on function public.hc_penalite_preuve_perimetre_qa_v188(uuid,text), public.hc_penalite_preuve_inscrire_qa_v188(uuid,uuid,text,int), public.hc_penalite_preuve_chemin_qa_v188(uuid,uuid) from public,anon,authenticated;
grant execute on function public.hc_penalite_preuve_perimetre_qa_v188(uuid,text), public.hc_penalite_preuve_inscrire_qa_v188(uuid,uuid,text,int), public.hc_penalite_preuve_chemin_qa_v188(uuid,uuid) to service_role;

create function public.hc_penalite_lire_qa_v188(mid uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare ctx jsonb; rl text; res jsonb;
begin
 ctx:=private.hc_penalite_current_qa_v188(mid); if ctx is null then raise exception 'QA_INELIGIBLE';end if;rl:=ctx->>'role';
 select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'initiateur',d.initiateur,'delai_minutes',d.delai_minutes,'etat',d.etat,'taux',d.taux,'montant_centimes',d.montant_centimes,'preuve_deposee',case when rl='admin' then d.preuve_id is not null else null end,'code_refus',case when rl='admin' or rl='partenaire' then d.code_refus else null end,'precision_refus',case when rl='admin' or rl='partenaire' then d.precision_refus else null end,'motif_demande',case when rl='admin' or rl='partenaire' and d.initiateur='partenaire' then d.motif_demande else null end,'commentaire_contestation',case when rl='admin' or rl='partenaire' then d.commentaire_contestation else null end,'financier_reel',false) order by d.created_at), '[]'::jsonb) into res from private.hc_penalite_dossier_qa_v188 d where d.mission_id=mid and (rl<>'client' or d.initiateur in('client','helixcar'));
 -- A client never sees indemnity payable to the professional or gross partner remuneration.
 if rl='client' then select coalesce(jsonb_agg(x-'taux'-'montant_centimes'-'preuve_deposee'-'code_refus'-'precision_refus'-'motif_demande'-'commentaire_contestation'),'[]'::jsonb) into res from jsonb_array_elements(res) x;end if;
 return jsonb_build_object('role',rl,'reference',ctx->>'reference','dossiers',res,'financier_reel',false);
end $$;
revoke all on function public.hc_penalite_lire_qa_v188(uuid) from public,anon,authenticated,service_role;
grant execute on function public.hc_penalite_lire_qa_v188(uuid) to authenticated;
