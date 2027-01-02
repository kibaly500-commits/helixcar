-- Test-only mail events on isolated V188/V190 tables. No production event or recipient.
create table private.hc_penalite_mail_scope_qa_v192(
 id uuid primary key default gen_random_uuid(),mission_id uuid not null check(mission_id='f82da59b-bf39-4d38-81c4-df25ba31ad32'),
 starts_at timestamptz not null default clock_timestamp(),ends_at timestamptz not null,enabled boolean not null default false,
 check(ends_at>starts_at and ends_at<=starts_at+interval '30 minutes')
);
create unique index hc_penalite_mail_scope_qa_v192_one_active on private.hc_penalite_mail_scope_qa_v192(mission_id) where enabled;
create table private.hc_penalite_mail_event_qa_v192(
 id uuid primary key default gen_random_uuid(),scope_id uuid not null references private.hc_penalite_mail_scope_qa_v192(id),mission_id uuid not null,
 source_id uuid not null,template_id text not null check(template_id in('convoyage_withdrawal_admin','convoyage_proof_accepted','convoyage_proof_rejected','convoyage_cancelled_compensation','convoyage_offset_recorded','penalty_plan_proposed','penalty_plan_confirmed')),
 context jsonb not null, created_at timestamptz not null default clock_timestamp(),
 etat text not null default 'queued' check(etat in('queued','claimed','accepted','failed','ambiguous','obsolete')), claim_token uuid, claim_le timestamptz,
 provider_id uuid unique, attempt_count int not null default 0 check(attempt_count between 0 and 1), dispatched_id bigint, dispatched_le timestamptz,
 inbox_message_id text unique, inbox_verified_le timestamptz, financier_reel boolean not null default false check(not financier_reel),
 unique(template_id,source_id)
);
alter table private.hc_penalite_mail_scope_qa_v192 enable row level security;
alter table private.hc_penalite_mail_event_qa_v192 enable row level security;
revoke all on private.hc_penalite_mail_scope_qa_v192,private.hc_penalite_mail_event_qa_v192 from public,anon,authenticated;

create function private.hc_penalite_mail_dispatch_qa_v192(eid uuid) returns boolean language plpgsql security definer set search_path='' as $$
declare t text; v_net bigint; ev private.hc_penalite_mail_event_qa_v192%rowtype;
begin
 select e.* into ev from private.hc_penalite_mail_event_qa_v192 e join private.hc_penalite_mail_scope_qa_v192 s on s.id=e.scope_id and s.enabled and s.ends_at>clock_timestamp() where e.id=eid and e.etat='queued' and e.dispatched_id is null for update of e;
 if not found then return false;end if;
 select decrypted_secret into t from vault.decrypted_secrets where name='hc_email_recette_worker_token_v44';
 if t is null or t!~'^[a-f0-9]{64}$' then return false;end if;
 select net.http_post(url:='https://zsetmqnmmupqbkgqbjbo.supabase.co/functions/v1/helixcar-penalite-mails-qa-v192',body:=jsonb_build_object('event_id',ev.id),headers:=jsonb_build_object('Content-Type','application/json','x-hc-email-worker',t)) into v_net;
 update private.hc_penalite_mail_event_qa_v192 set dispatched_id=v_net,dispatched_le=clock_timestamp() where id=ev.id;
 return v_net is not null;
end $$;

create function private.hc_penalite_mail_enqueue_qa_v192(mid uuid,src uuid,tpl text,ctx jsonb) returns void language plpgsql security definer set search_path='' as $$
declare sid uuid; eid uuid;
begin
 if mid<>'f82da59b-bf39-4d38-81c4-df25ba31ad32' or src is null or ctx is null then return;end if;
 select s.id into sid from private.hc_penalite_mail_scope_qa_v192 s join private.hc_penalite_scope_qa_v188 p on p.mission_id=s.mission_id and p.enabled and p.expires_at>clock_timestamp() where s.mission_id=mid and s.enabled and s.starts_at<=clock_timestamp() and s.ends_at>clock_timestamp();
 if sid is null or private.hc_mode_mission(mid)<>'recette' or not exists(select 1 from public.missions m where m.id=mid and m.reference='TEST-M-0cc67a16fbad46d8' and m.reference_courte='HC-2027-0006' and m.statut='acceptee' and m.type_mission='convoyage' and m.convoyeur_id='6ef8109b-8cc1-4b06-914a-3b1983642303' and m.client_id='0492939d-1675-4c7b-95e2-4aa977157ffd' and m.devis_source_id='288dac94-a670-4fef-89f2-8ed2beb4cd7f' and private.hc_mode_paiement_devis(m.devis_source_id)='recette' and not exists(select 1 from public.paiement_evenements e where e.devis_id=m.devis_source_id and e.fournisseur='stripe' and e.detail->>'livemode'='true')) then return;end if;
 insert into private.hc_penalite_mail_event_qa_v192(scope_id,mission_id,source_id,template_id,context) values(sid,mid,src,tpl,ctx) on conflict(template_id,source_id) do nothing returning id into eid;
 if eid is not null then begin perform private.hc_penalite_mail_dispatch_qa_v192(eid); exception when others then null;end;end if;
end $$;
create function private.hc_penalite_mail_dossier_trg_qa_v192() returns trigger language plpgsql security definer set search_path='' as $$
declare tpl text;
begin
 if new.financier_reel or new.autorisation_envoi then return new;end if;
 if tg_op='INSERT' then
  if new.etat='a_examiner' and new.preuve_id is not null then tpl:='convoyage_withdrawal_admin';
  elsif new.etat='indemnite_a_preparer' and new.initiateur in('helixcar','client') and new.taux in(40,80) then tpl:='convoyage_cancelled_compensation';end if;
 elsif old.etat='a_examiner' and new.etat='penalite_decidee_fictive' and new.taux=100 and new.code_refus is not null and new.decide_par is not null then tpl:='convoyage_proof_rejected';
 elsif old.etat='a_examiner' and new.etat='justifie' and new.decide_par is not null then tpl:='convoyage_proof_accepted';end if;
 if tpl is not null then perform private.hc_penalite_mail_enqueue_qa_v192(new.mission_id,new.id,tpl,jsonb_build_object('reference',new.reference,'brut',new.brut_centimes,'taux',new.taux,'montant',new.montant_centimes,'code_refus',new.code_refus,'etat',new.etat));end if;
 return new;
end $$;
create trigger hc_penalite_mail_dossier_qa_v192 after insert or update of etat on private.hc_penalite_dossier_qa_v188 for each row execute function private.hc_penalite_mail_dossier_trg_qa_v192();
create function private.hc_penalite_mail_releve_trg_qa_v192() returns trigger language plpgsql security definer set search_path='' as $$
declare d private.hc_penalite_dossier_qa_v188%rowtype;
begin
 if old.etat='prepare' and new.etat='confirme' and not new.financier_reel then
  select * into d from private.hc_penalite_dossier_qa_v188 where id=new.dossier_id and etat='penalite_decidee_fictive' and conteste_le is null and not financier_reel;
  if found then perform private.hc_penalite_mail_enqueue_qa_v192(d.mission_id,new.id,'convoyage_offset_recorded',jsonb_build_object('reference',d.reference,'facture',new.facture_specimen,'brut',new.brut_centimes,'imputation',new.imputation_centimes,'net',new.net_centimes,'solde',private.hc_recouvrement_solde_qa_v190(d.id)));end if;
 end if;return new;
end $$;
create trigger hc_penalite_mail_releve_qa_v192 after update of etat on private.hc_releve_qa_v190 for each row execute function private.hc_penalite_mail_releve_trg_qa_v192();
create function private.hc_penalite_mail_plan_trg_qa_v192() returns trigger language plpgsql security definer set search_path='' as $$
declare d private.hc_penalite_dossier_qa_v188%rowtype;tpl text;
begin
 if new.financier_reel then return new;end if;
 if tg_op='INSERT' and new.etat='propose' then tpl:='penalty_plan_proposed';elsif tg_op='UPDATE' and old.etat='propose' and new.etat='accepte' then tpl:='penalty_plan_confirmed';end if;
 if tpl is not null then select * into d from private.hc_penalite_dossier_qa_v188 where id=new.dossier_id and etat='penalite_decidee_fictive' and conteste_le is null and not financier_reel;
  if found then perform private.hc_penalite_mail_enqueue_qa_v192(d.mission_id,new.id,tpl,jsonb_build_object('reference',d.reference,'solde',new.total_centimes,'lignes',new.lignes,'etat',new.etat));end if;
 end if;return new;
end $$;
create trigger hc_penalite_mail_plan_qa_v192 after insert or update of etat on private.hc_plan_qa_v190 for each row execute function private.hc_penalite_mail_plan_trg_qa_v192();
revoke all on function private.hc_penalite_mail_dispatch_qa_v192(uuid),private.hc_penalite_mail_enqueue_qa_v192(uuid,uuid,text,jsonb),private.hc_penalite_mail_dossier_trg_qa_v192(),private.hc_penalite_mail_releve_trg_qa_v192(),private.hc_penalite_mail_plan_trg_qa_v192() from public,anon,authenticated,service_role;

create function public.hc_penalite_mail_claim_qa_v192(eid uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare ev private.hc_penalite_mail_event_qa_v192%rowtype;
begin
 select e.* into ev from private.hc_penalite_mail_event_qa_v192 e join private.hc_penalite_mail_scope_qa_v192 s on s.id=e.scope_id and s.enabled and s.ends_at>clock_timestamp() and e.created_at>=s.starts_at and e.created_at<s.ends_at join private.hc_penalite_scope_qa_v188 p on p.mission_id=e.mission_id and p.enabled and p.expires_at>clock_timestamp() where e.id=eid and e.etat='queued' and e.attempt_count=0 and not e.financier_reel and e.mission_id='f82da59b-bf39-4d38-81c4-df25ba31ad32' for update of e;
 if not found then return null;end if;
 update private.hc_penalite_mail_event_qa_v192 set etat='claimed',claim_token=gen_random_uuid(),claim_le=clock_timestamp(),attempt_count=1 where id=eid returning * into ev;
 return jsonb_build_object('id',ev.id,'template_id',ev.template_id,'context',ev.context,'claim_token',ev.claim_token,'financier_reel',false);
end $$;
create function public.hc_penalite_mail_finish_qa_v192(eid uuid,claim uuid,etat text,provider uuid) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if etat not in('accepted','failed','ambiguous') or (etat='accepted') is distinct from (provider is not null) then return false;end if;
 update private.hc_penalite_mail_event_qa_v192 e set etat=hc_penalite_mail_finish_qa_v192.etat,provider_id=provider where e.id=eid and e.claim_token=claim and e.etat='claimed' and e.attempt_count=1;
 return found;
end $$;
revoke all on function public.hc_penalite_mail_claim_qa_v192(uuid),public.hc_penalite_mail_finish_qa_v192(uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.hc_penalite_mail_claim_qa_v192(uuid),public.hc_penalite_mail_finish_qa_v192(uuid,uuid,text,uuid) to service_role;
