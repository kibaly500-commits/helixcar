-- V188 prototype: immutable source mission, isolated fictitious outcomes only.
create table private.hc_penalite_scope_qa_v188(
 mission_id uuid primary key check(mission_id='f82da59b-bf39-4d38-81c4-df25ba31ad32'),
 enabled boolean not null default false,
 expires_at timestamptz not null,
 check(expires_at is not null)
);
create table private.hc_penalite_preuve_qa_v188(
 id uuid primary key, mission_id uuid not null references private.hc_penalite_scope_qa_v188(mission_id), auteur uuid not null,
 chemin text unique not null, sha256 text not null check(sha256~'^[0-9a-f]{64}$'), taille int not null check(taille>0 and taille<=10485760), verifie_le timestamptz not null
);
create table private.hc_penalite_dossier_qa_v188(
 id uuid primary key default gen_random_uuid(), operation_id uuid unique not null,
 mission_id uuid not null references private.hc_penalite_scope_qa_v188(mission_id), acteur uuid not null,
 initiateur text not null check(initiateur in('client','helixcar','partenaire')), delai_minutes int not null check(delai_minutes in(2881,2880,1440,1439,60)),
 reference text not null, depart timestamp not null, brut_centimes bigint not null check(brut_centimes>0), partenaire_id uuid not null, client_id uuid not null,
 taux int not null check(taux in(0,40,80,100)), montant_centimes bigint not null check(montant_centimes>=0), etat text not null check(etat in('a_examiner','sans_penalite','sans_indemnite','indemnite_a_preparer','justifie','penalite_decidee_fictive','conteste')),
 preuve_id uuid unique references private.hc_penalite_preuve_qa_v188(id), motif_demande text, code_refus text, precision_refus text, conteste_le timestamptz, commentaire_contestation text,
 created_at timestamptz not null default clock_timestamp(), financier_reel boolean not null default false check(not financier_reel), autorisation_envoi boolean not null default false check(not autorisation_envoi)
);
alter table private.hc_penalite_scope_qa_v188 enable row level security;
alter table private.hc_penalite_preuve_qa_v188 enable row level security;
alter table private.hc_penalite_dossier_qa_v188 enable row level security;
revoke all on private.hc_penalite_scope_qa_v188,private.hc_penalite_preuve_qa_v188,private.hc_penalite_dossier_qa_v188 from public,anon,authenticated;

create function private.hc_penalite_current_qa_v188(mid uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('role',case when public.est_admin() then 'admin' when c.auth_user_id=auth.uid() then 'client' when p.auth_user_id=auth.uid() then 'partenaire' end,'reference',m.reference_courte,'depart',m.date_prise_en_charge,'brut_centimes',round(m.remuneration_prevue*100)::bigint,'partenaire_id',m.convoyeur_id,'client_id',m.client_id)
 from private.hc_penalite_scope_qa_v188 s join public.missions m on m.id=s.mission_id join public.clients c on c.id=m.client_id join public.convoyeurs p on p.id=m.convoyeur_id
 where s.mission_id=mid and s.enabled and s.expires_at>clock_timestamp() and auth.uid() is not null
 and mid='f82da59b-bf39-4d38-81c4-df25ba31ad32' and m.reference_courte='HC-2027-0006' and m.reference='TEST-M-0cc67a16fbad46d8' and m.statut='acceptee' and m.type_mission='convoyage'
 and m.client_id='0492939d-1675-4c7b-95e2-4aa977157ffd' and m.convoyeur_id='6ef8109b-8cc1-4b06-914a-3b1983642303' and m.devis_source_id='288dac94-a670-4fef-89f2-8ed2beb4cd7f'
 and m.remuneration_prevue=70 and m.date_prise_en_charge=timestamp '2027-01-08 10:30:00' and private.hc_mode_mission(m.id)='recette' and private.hc_mode_paiement_devis(m.devis_source_id)='recette'
 and p.statut='actif' and not exists(select 1 from public.paiement_evenements e where e.devis_id=m.devis_source_id and e.fournisseur='stripe' and e.detail->>'livemode'='true')
 and (public.est_admin() or c.auth_user_id=auth.uid() or p.auth_user_id=auth.uid());
$$;
revoke all on function private.hc_penalite_current_qa_v188(uuid) from public,anon,authenticated,service_role;

create function public.hc_penalite_calcul_qa_v188(mid uuid,initiateur text,delai_minutes int) returns jsonb language plpgsql stable security definer set search_path='' as $$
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
revoke all on function public.hc_penalite_calcul_qa_v188(uuid,text,int) from public,anon,authenticated,service_role;
grant execute on function public.hc_penalite_calcul_qa_v188(uuid,text,int) to authenticated;

create function public.hc_penalite_demarrer_qa_v188(mid uuid,operation uuid,demandeur text,delai int,motif text,preuve uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare ctx jsonb; calc jsonb; d private.hc_penalite_dossier_qa_v188%rowtype; p private.hc_penalite_preuve_qa_v188%rowtype;
begin
 ctx:=private.hc_penalite_current_qa_v188(mid); if ctx is null then raise exception 'QA_INELIGIBLE';end if;
 if operation is null or (ctx->>'role') is distinct from (case when demandeur='helixcar' then 'admin' else demandeur end) then raise exception 'ROLE_INVALIDE';end if;
 calc:=public.hc_penalite_calcul_qa_v188(mid,demandeur,delai);
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(operation::text,0));
 select * into d from private.hc_penalite_dossier_qa_v188 where operation_id=operation;
 if found then
  if (d.mission_id,d.acteur,d.initiateur,d.delai_minutes,d.motif_demande,d.preuve_id) is distinct from (mid,auth.uid(),demandeur,delai,nullif(btrim(motif),''),preuve) then raise exception 'REJEU_DIFFERENT';end if;
  return jsonb_build_object('id',d.id,'etat',d.etat,'taux',d.taux,'montant_centimes',d.montant_centimes,'financier_reel',false,'rejeu',true);
 end if;
 if length(coalesce(motif,''))>2000 then raise exception 'MOTIF_TROP_LONG';end if;
 if demandeur='partenaire' and delai<1440 then
  if nullif(btrim(motif),'') is null or preuve is null then raise exception 'JUSTIFICATIF_OBLIGATOIRE';end if;
  select * into p from private.hc_penalite_preuve_qa_v188 where id=preuve and mission_id=mid and auteur=auth.uid() and verifie_le is not null;
  if not found or not exists(select 1 from storage.objects o join storage.buckets b on b.id=o.bucket_id and not b.public where o.bucket_id='penalites-recette-v188' and o.name=p.chemin and o.metadata->>'size'=p.taille::text and o.metadata->>'mimetype'='application/pdf') then raise exception 'JUSTIFICATIF_NON_VERIFIE';end if;
 elsif preuve is not null then raise exception 'PIECE_INATTENDUE';end if;
 insert into private.hc_penalite_dossier_qa_v188(operation_id,mission_id,acteur,initiateur,delai_minutes,reference,depart,brut_centimes,partenaire_id,client_id,taux,montant_centimes,etat,preuve_id,motif_demande)
 values(operation,mid,auth.uid(),demandeur,delai,ctx->>'reference',(ctx->>'depart')::timestamp,(ctx->>'brut_centimes')::bigint,(ctx->>'partenaire_id')::uuid,(ctx->>'client_id')::uuid,(calc->>'taux')::int,(calc->>'montant_centimes')::bigint,case when calc->>'etat'='a_examiner_preuve_obligatoire' then 'a_examiner' else calc->>'etat' end,preuve,nullif(btrim(motif),'')) returning * into d;
 return jsonb_build_object('id',d.id,'etat',d.etat,'taux',d.taux,'montant_centimes',d.montant_centimes,'financier_reel',false);
end $$;

create function public.hc_penalite_decider_qa_v188(did uuid,accepter boolean,code text,p_precision text) returns jsonb language plpgsql security definer set search_path='' as $$
declare d private.hc_penalite_dossier_qa_v188%rowtype; ctx jsonb; message text;
begin
 select * into d from private.hc_penalite_dossier_qa_v188 where id=did for update;
 if not found then raise exception 'QA_INELIGIBLE';end if;
 ctx:=private.hc_penalite_current_qa_v188(d.mission_id);if ctx is null or ctx->>'role'<>'admin' or d.etat<>'a_examiner' or accepter is null then raise exception 'DECISION_INTERDITE';end if;
 if accepter then
  update private.hc_penalite_dossier_qa_v188 set etat='justifie',taux=0,montant_centimes=0,code_refus=null,precision_refus=null where id=did;
  message:='Votre justificatif est accepté. Aucune pénalité.';
 else
  if code is null or code not in('insuffisant','incomplet','date','autre') or length(coalesce(p_precision,''))>2000 or (code='autre' and nullif(btrim(p_precision),'') is null) then raise exception 'MOTIF_INVALIDE';end if;
  message:=case code when 'insuffisant' then 'Les éléments transmis ne permettent pas de justifier votre annulation tardive au regard de votre contrat.' when 'incomplet' then 'Le document transmis est incomplet ou illisible et ne permet pas de vérifier le motif de votre annulation.' when 'date' then 'Le justificatif transmis ne permet pas d’établir un empêchement à la date ou à l’heure de la mission.' else 'Le motif précis de la décision est consultable dans votre espace partenaire.' end;
  update private.hc_penalite_dossier_qa_v188 set etat='penalite_decidee_fictive',taux=100,montant_centimes=brut_centimes,code_refus=code,precision_refus=nullif(btrim(p_precision),'') where id=did;
 end if;
 select * into d from private.hc_penalite_dossier_qa_v188 where id=did;
 return jsonb_build_object('id',d.id,'etat',d.etat,'taux',d.taux,'montant_centimes',d.montant_centimes,'message',message,'financier_reel',false,'autorisation_envoi',false);
end $$;

create function public.hc_penalite_contester_qa_v188(did uuid,commentaire text) returns jsonb language plpgsql security definer set search_path='' as $$
declare d private.hc_penalite_dossier_qa_v188%rowtype; ctx jsonb;
begin
 select * into d from private.hc_penalite_dossier_qa_v188 where id=did for update;
 if not found then raise exception 'QA_INELIGIBLE';end if;
 ctx:=private.hc_penalite_current_qa_v188(d.mission_id);if ctx is null or ctx->>'role'<>'partenaire' or d.etat<>'penalite_decidee_fictive' or nullif(btrim(commentaire),'') is null or length(commentaire)>2000 then raise exception 'CONTESTATION_INTERDITE';end if;
 update private.hc_penalite_dossier_qa_v188 set etat='conteste',conteste_le=clock_timestamp(),commentaire_contestation=btrim(commentaire) where id=did;
 return jsonb_build_object('id',did,'etat','conteste','compensation_bloquee',true,'financier_reel',false,'autorisation_envoi',false);
end $$;
revoke all on function public.hc_penalite_demarrer_qa_v188(uuid,uuid,text,int,text,uuid),public.hc_penalite_decider_qa_v188(uuid,boolean,text,text),public.hc_penalite_contester_qa_v188(uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.hc_penalite_demarrer_qa_v188(uuid,uuid,text,int,text,uuid),public.hc_penalite_decider_qa_v188(uuid,boolean,text,text),public.hc_penalite_contester_qa_v188(uuid,text) to authenticated;
