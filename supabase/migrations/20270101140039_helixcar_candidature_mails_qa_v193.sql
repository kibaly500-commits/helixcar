-- V193 pilot candidate reception. Only one exact fictitious address, no account activation.
create table private.hc_candidature_mail_scope_qa_v193(id uuid primary key default gen_random_uuid(),email text unique not null check(email='helixcarpro+qa-private-candidature-v193@gmail.com'),starts_at timestamptz not null default clock_timestamp(),ends_at timestamptz not null,enabled boolean not null default false,check(ends_at>starts_at and ends_at<=starts_at+interval '30 minutes'));
create table private.hc_candidature_mail_event_qa_v193(id uuid primary key default gen_random_uuid(),scope_id uuid not null references private.hc_candidature_mail_scope_qa_v193(id),candidate_id uuid not null,template_id text not null check(template_id in('application_partner','application_admin')),reference text not null,created_at timestamptz not null default clock_timestamp(),etat text not null default 'queued' check(etat in('queued','claimed','accepted','failed','ambiguous')),claim_token uuid,claim_le timestamptz,provider_id uuid unique,attempt_count int not null default 0 check(attempt_count between 0 and 1),dispatched_id bigint,dispatched_le timestamptz,inbox_message_id text unique,inbox_verified_le timestamptz,unique(candidate_id,template_id));
alter table private.hc_candidature_mail_scope_qa_v193 enable row level security;
alter table private.hc_candidature_mail_event_qa_v193 enable row level security;
revoke all on private.hc_candidature_mail_scope_qa_v193,private.hc_candidature_mail_event_qa_v193 from public,anon,authenticated;

create function private.hc_candidature_mail_current_qa_v193(cid uuid) returns text language sql stable security definer set search_path='' as $$
 select c.numero_partenaire from public.convoyeurs c join private.hc_candidature_privee_qa_v193 d on d.id=c.id and d.email=c.email and d.finalized_at is not null
 where c.id=cid and c.email='helixcarpro+qa-private-candidature-v193@gmail.com' and c.prenom='Camille' and c.nom='RECETTE V193' and c.statut='en_attente' and c.auth_user_id is null
 and c.activites=array['convoyage'] and c.metiers=array['convoyage'] and c.video_envoyee_le is not null and c.video_upload_jeton_consomme_le is not null and c.numero_partenaire~'^PART-[0-9]{4,8}$'
 and exists(select 1 from storage.objects o join storage.buckets b on b.id=o.bucket_id and not b.public where o.bucket_id='candidatures-videos' and o.name=c.video_chemin)
 and exists(select 1 from storage.objects o join storage.buckets b on b.id=o.bucket_id and not b.public where o.bucket_id='portraits-partenaires' and o.name=c.photo_profil_chemin)
 and (select count(*) from private.hc_candidature_privee_pieces_v193 p join storage.objects o on o.bucket_id='convoyeurs-documents' and o.name=p.chemin join storage.buckets b on b.id=o.bucket_id and not b.public where p.dossier_id=c.id and p.confirmed_at is not null and o.metadata->>'size'=p.taille::text and o.metadata->>'mimetype'=p.mime and p.chemin=case p.code when 'identite' then c.id_url when 'permis' then c.permis_url when 'kbis' then c.kbis_url when 'rcpro' then c.rc_pro_url end)=4;
$$;
create function private.hc_candidature_mail_dispatch_qa_v193(eid uuid) returns boolean language plpgsql security definer set search_path='' as $$
declare t text; v_net bigint; ev private.hc_candidature_mail_event_qa_v193%rowtype;
begin
 select e.* into ev from private.hc_candidature_mail_event_qa_v193 e join private.hc_candidature_mail_scope_qa_v193 s on s.id=e.scope_id and s.enabled and s.ends_at>clock_timestamp() where e.id=eid and e.etat='queued' and e.dispatched_id is null for update of e;
 if not found or private.hc_candidature_mail_current_qa_v193(ev.candidate_id) is distinct from ev.reference then return false;end if;
 select decrypted_secret into t from vault.decrypted_secrets where name='hc_email_recette_worker_token_v44';if t is null or t!~'^[a-f0-9]{64}$' then return false;end if;
 select net.http_post(url:='https://zsetmqnmmupqbkgqbjbo.supabase.co/functions/v1/helixcar-candidature-mails-qa-v193',body:=jsonb_build_object('event_id',ev.id),headers:=jsonb_build_object('Content-Type','application/json','x-hc-email-worker',t)) into v_net;
 update private.hc_candidature_mail_event_qa_v193 set dispatched_id=v_net,dispatched_le=clock_timestamp() where id=ev.id;return v_net is not null;
end $$;
create function private.hc_candidature_mail_trg_qa_v193() returns trigger language plpgsql security definer set search_path='' as $$
declare sid uuid; ref text; tpl text; eid uuid;
begin
 if new.email is distinct from 'helixcarpro+qa-private-candidature-v193@gmail.com' then return new;end if;
 select id into sid from private.hc_candidature_mail_scope_qa_v193 where email=new.email and enabled and starts_at<=clock_timestamp() and ends_at>clock_timestamp();if sid is null then return new;end if;
 ref:=private.hc_candidature_mail_current_qa_v193(new.id);if ref is null then return new;end if;
 foreach tpl in array array['application_partner','application_admin'] loop
  insert into private.hc_candidature_mail_event_qa_v193(scope_id,candidate_id,template_id,reference) values(sid,new.id,tpl,ref) on conflict(candidate_id,template_id) do nothing returning id into eid;
  if eid is not null then begin perform private.hc_candidature_mail_dispatch_qa_v193(eid);exception when others then null;end;end if;
 end loop;return new;
end $$;
create trigger hc_candidature_mail_qa_v193 after insert or update of statut,video_envoyee_le,photo_profil_chemin,numero_partenaire,video_upload_jeton_consomme_le on public.convoyeurs for each row when (new.email='helixcarpro+qa-private-candidature-v193@gmail.com') execute function private.hc_candidature_mail_trg_qa_v193();
revoke all on function private.hc_candidature_mail_current_qa_v193(uuid),private.hc_candidature_mail_dispatch_qa_v193(uuid),private.hc_candidature_mail_trg_qa_v193() from public,anon,authenticated,service_role;
create function public.hc_candidature_mail_claim_qa_v193(eid uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare ev private.hc_candidature_mail_event_qa_v193%rowtype;
begin
 select e.* into ev from private.hc_candidature_mail_event_qa_v193 e join private.hc_candidature_mail_scope_qa_v193 s on s.id=e.scope_id and s.enabled and s.ends_at>clock_timestamp() and e.created_at>=s.starts_at and e.created_at<s.ends_at where e.id=eid and e.etat='queued' and e.attempt_count=0 for update of e;
 if not found or private.hc_candidature_mail_current_qa_v193(ev.candidate_id) is distinct from ev.reference then return null;end if;
 update private.hc_candidature_mail_event_qa_v193 set etat='claimed',claim_token=gen_random_uuid(),claim_le=clock_timestamp(),attempt_count=1 where id=eid returning * into ev;
 return jsonb_build_object('id',ev.id,'template_id',ev.template_id,'reference',ev.reference,'claim_token',ev.claim_token,'prenom','Camille','activite','convoyage','recette',true);
end $$;
create function public.hc_candidature_mail_finish_qa_v193(eid uuid,claim uuid,etat text,provider uuid) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if etat not in('accepted','failed','ambiguous') or (etat='accepted') is distinct from (provider is not null) then return false;end if;
 update private.hc_candidature_mail_event_qa_v193 e set etat=hc_candidature_mail_finish_qa_v193.etat,provider_id=provider where e.id=eid and e.claim_token=claim and e.etat='claimed' and e.attempt_count=1;return found;
end $$;
revoke all on function public.hc_candidature_mail_claim_qa_v193(uuid),public.hc_candidature_mail_finish_qa_v193(uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.hc_candidature_mail_claim_qa_v193(uuid),public.hc_candidature_mail_finish_qa_v193(uuid,uuid,text,uuid) to service_role;
