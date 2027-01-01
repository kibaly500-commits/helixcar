create table private.hc_documents_client_mail_scope_v171(
 devis_id uuid primary key references public.devis(id), client_id uuid not null references public.clients(id), version integer not null,
 initial_id uuid not null unique, rappel_id uuid not null unique, ouvert_le timestamptz not null default clock_timestamp(), expire_le timestamptz not null,
 check(initial_id<>rappel_id),check(expire_le>ouvert_le)
);
alter table private.hc_documents_client_mail_scope_v171 enable row level security;
revoke all on private.hc_documents_client_mail_scope_v171 from public,anon,authenticated;
create table private.hc_documents_client_mails_v171(
 id uuid primary key, devis_id uuid not null references public.devis(id), client_id uuid not null references public.clients(id), version integer not null,
 phase text not null check(phase in ('initial','reminder')), accepte_le timestamptz not null, cree_le timestamptz not null default clock_timestamp(),
 unique(devis_id,version,phase)
);
alter table private.hc_documents_client_mails_v171 enable row level security;
revoke all on private.hc_documents_client_mails_v171 from public,anon,authenticated;
create function private.hc_documents_client_mail_context_v171(did uuid,p_now timestamptz) returns jsonb
language plpgsql stable set search_path='' as $$
declare s record; d record; dep jsonb; timing jsonb; manquants integer; total integer;
begin
 select sc.*,ctx.compte,ctx.service into s from private.hc_documents_client_mail_scope_v171 sc
 cross join lateral private.hc_documents_client_scope_contexte_v169(sc.client_id) ctx
 join auth.users u on u.id=ctx.compte and u.email_confirmed_at is not null and u.deleted_at is null
 where sc.devis_id=did and sc.expire_le>p_now and ctx.devis_id=sc.devis_id and ctx.version=sc.version;
 if not found or p_now is null then return null;end if;
 select * into d from public.devis q where q.id=did and q.client_id=s.client_id and q.statut='accepte' and q.version=q.version_acceptee and q.version=s.version
 and q.date_acceptation>=s.ouvert_le and q.accepte_par=s.compte and q.date_acceptation<=p_now and q.annule_le is null and q.expire_le is null
 and not exists(select 1 from public.devis n where n.client_id=q.client_id and (n.date_generation,n.id)>(q.date_generation,q.id))
 and private.hc_mode_paiement_devis(q.id) is distinct from 'reel' and not exists(select 1 from public.paiement_evenements pe where pe.devis_id=q.id and pe.fournisseur='stripe' and pe.detail->>'livemode'='true');
 if not found then return null;end if;
 dep:=private.hc_documents_client_depart_v167(d.snapshot_devis);
 if dep->>'code'<>'OK' then return null;end if;
 select count(*),count(*) filter(where t.etat='a_transmettre') into total,manquants from private.hc_documents_client_etat_v168(s.client_id) t;
 if total<>jsonb_array_length(dep->'positions') then return null;end if;
 timing:=private.hc_documents_client_timing_v165((dep->>'premier_depart')::timestamptz,d.date_acceptation,p_now);
 if timing->>'code'<>'OK' then return null;end if;
 return jsonb_build_object('client_id',s.client_id,'devis_id',did,'version',s.version,'compte',s.compte,'reference',d.reference,'accepte_le',d.date_acceptation,'missing',manquants,'total',total,
 'restitution',exists(select 1 from public.vehicules v where v.dossier_id=s.client_id and v.restitution_concernee and not coalesce(v.restit_recuperation_client,false)),'initial_id',s.initial_id,'rappel_id',s.rappel_id,'timing',timing);
end $$;
revoke all on function private.hc_documents_client_mail_context_v171(uuid,timestamptz) from public,anon,authenticated;
create function private.hc_documents_client_mail_phase_v171(ctx jsonb,p_phase text) returns boolean
language sql stable set search_path='' as $$
 select coalesce((ctx->>'missing')::int>0 and case when p_phase='initial' then true
 when p_phase='reminder' then (ctx->'timing'->>'rappel_du')::boolean and exists(select 1 from private.hc_mail_source_events_v71 e join private.hc_mail_qa_queue_v77 q on q.event_id=e.id where e.source_table='hc_documents_client_mails_v171' and e.source_id=(ctx->>'initial_id')::uuid and e.template_id='document_request' and q.delivery_at is not null) else false end,false)
$$;
revoke all on function private.hc_documents_client_mail_phase_v171(jsonb,text) from public,anon,authenticated;
create function private.hc_documents_client_mail_observer_v171(did uuid,p_phase text) returns boolean
language plpgsql security definer set search_path='' as $$
declare ctx jsonb; sid uuid; cid uuid; ver int; compte uuid;
begin
 if p_phase not in ('initial','reminder') then return false;end if;
 ctx:=private.hc_documents_client_mail_context_v171(did,clock_timestamp());if ctx is null or not private.hc_documents_client_mail_phase_v171(ctx,p_phase) then return false;end if;
 sid:=(ctx->>case when p_phase='initial' then 'initial_id' else 'rappel_id' end)::uuid;
 cid:=(ctx->>'client_id')::uuid;ver:=(ctx->>'version')::int;compte:=(ctx->>'compte')::uuid;
 if p_phase='initial' and (ctx->>'accepte_le')::timestamptz<clock_timestamp()-interval '10 minutes' then return false;end if;
 if private.hc_mail_source_mode_v71('hc_documents_client_mails_v171',sid,cid,null,did,null,compte) is distinct from 'recette' or not exists(
 select 1 from private.hc_mail_qa_cohort_v77 h join private.hc_mail_qa_run_v72 r on r.id=h.run_id
 where h.source_table='hc_documents_client_mails_v171' and h.source_id=sid and h.template_id='document_request' and h.recipient_role='client'
 and not r.closed and r.started_at<=clock_timestamp() and r.ends_at>clock_timestamp() and h.declared_at>=r.started_at and h.declared_at<clock_timestamp()) then return false;end if;
 insert into private.hc_documents_client_mails_v171(id,devis_id,client_id,version,phase,accepte_le) values(sid,did,cid,ver,p_phase,(ctx->>'accepte_le')::timestamptz) on conflict do nothing;
 if not found then return false;end if;
 perform private.hc_mail_source_append_v71('document_request','hc_documents_client_mails_v171',sid,p_phase,'client',cid,null,did,null,compte,ver);
 if not exists(select 1 from private.hc_mail_source_events_v71 e where e.source_table='hc_documents_client_mails_v171' and e.source_id=sid and e.mode='recette') then
 delete from private.hc_documents_client_mails_v171 where id=sid;return false;end if;
 return true;
end $$;
revoke all on function private.hc_documents_client_mail_observer_v171(uuid,text) from public,anon,authenticated;
create function private.hc_documents_client_mail_trigger_v171() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.statut='accepte' and new.date_acceptation is not null and (old.statut is distinct from new.statut or old.date_acceptation is distinct from new.date_acceptation or old.version_acceptee is distinct from new.version_acceptee) and exists(select 1 from private.hc_documents_client_mail_scope_v171 s where s.devis_id=new.id and s.expire_le>clock_timestamp()) then
 begin perform private.hc_documents_client_mail_observer_v171(new.id,'initial');exception when others then raise warning 'Documents client : événement de recette non enregistré (%).',sqlstate;end;
 end if;
 return new;
end $$;
revoke all on function private.hc_documents_client_mail_trigger_v171() from public,anon,authenticated;
create trigger hc_documents_client_mail_accept_v171 after update of statut,date_acceptation,version_acceptee on public.devis for each row execute function private.hc_documents_client_mail_trigger_v171();
create function private.hc_documents_client_mail_rappels_v171() returns int
language plpgsql security definer set search_path='' as $$
declare s record; n int:=0;
begin
 for s in select devis_id from private.hc_documents_client_mail_scope_v171 where expire_le>clock_timestamp() loop
 if private.hc_documents_client_mail_observer_v171(s.devis_id,'reminder') then n:=n+1;end if;
 end loop;return n;
end $$;
revoke all on function private.hc_documents_client_mail_rappels_v171() from public,anon,authenticated;
create function private.hc_documents_client_mail_proof_v171(rid uuid,eid uuid) returns text
language plpgsql stable security definer set search_path='' as $$
declare e record; a record; ctx jsonb;
begin
 select * into e from private.hc_mail_source_events_v71 where id=eid and source_table='hc_documents_client_mails_v171' and template_id='document_request' and recipient_role='client' and mode='recette' and state='a_verifier' and not autorisation_envoi;
 if not found or not exists(select 1 from private.hc_mail_qa_run_v72 q where q.id=rid and not q.closed and q.started_at<=e.observed_at and q.ends_at>clock_timestamp()) then return null;end if;
 if not exists(select 1 from private.hc_mail_source_config_v71 where singleton and mode='recette') or private.hc_mail_source_mode_v71(e.source_table,e.source_id,e.client_id,null,e.devis_id,null,e.compte_id) is distinct from 'recette' then return null;end if;
 select * into a from private.hc_documents_client_mails_v171 where id=e.source_id and devis_id=e.devis_id and client_id=e.client_id and version=e.source_version;if not found then return null;end if;
 ctx:=private.hc_documents_client_mail_context_v171(a.devis_id,clock_timestamp());if ctx is null or (ctx->>'compte')::uuid is distinct from e.compte_id or (ctx->>'accepte_le')::timestamptz is distinct from a.accepte_le or not private.hc_documents_client_mail_phase_v171(ctx,a.phase) then return null;end if;
 return md5(jsonb_build_array(e.event_key,a.id,a.client_id,a.devis_id,a.version,a.phase,ctx->>'compte',a.accepte_le)::text);
end $$;
revoke all on function private.hc_documents_client_mail_proof_v171(uuid,uuid) from public,anon,authenticated;
create function private.hc_documents_client_mail_render_v171(rid uuid,eid uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a record;ctx jsonb;
begin
 if private.hc_documents_client_mail_proof_v171(rid,eid) is null then return null;end if;
 select m.* into a from private.hc_documents_client_mails_v171 m join private.hc_mail_source_events_v71 e on e.source_id=m.id where e.id=eid and e.source_table='hc_documents_client_mails_v171';
 if not found then return null;end if;
 ctx:=private.hc_documents_client_mail_context_v171(a.devis_id,clock_timestamp());if ctx is null then return null;end if;
 return jsonb_build_object('phase',a.phase,'urgent',(ctx->'timing'->>'urgent')::boolean or (ctx->'timing'->>'date_limite_passee')::boolean,'deadline',to_char((ctx->'timing'->>'date_limite')::timestamptz at time zone 'Europe/Paris','DD/MM/YYYY "à" HH24:MI'),'convoyage',true,'storage',false,'restitution',(ctx->>'restitution')::boolean,'missing',(ctx->>'missing')::int,'reference',ctx->>'reference','client_id',ctx->>'client_id');
end $$;
revoke all on function private.hc_documents_client_mail_render_v171(uuid,uuid) from public,anon,authenticated;
do $$ declare def text; begin
 select pg_get_constraintdef(oid) into def from pg_constraint where conrelid='private.hc_mail_source_events_v71'::regclass and conname='hc_mail_source_events_v71_source_table_check';
 if def is null or def !~ '^CHECK \(' then raise exception 'Contrainte source non reconnue';end if;
 execute 'alter table private.hc_mail_source_events_v71 drop constraint hc_mail_source_events_v71_source_table_check';
 execute 'alter table private.hc_mail_source_events_v71 add constraint hc_mail_source_events_v71_source_table_check CHECK ('||substr(def,7)||' OR (source_table=''hc_documents_client_mails_v171'' AND template_id=''document_request'' AND mode=''recette'' AND recipient_role=''client'' AND NOT autorisation_envoi))';
end $$;
CREATE OR REPLACE FUNCTION private.hc_mail_qa_proof_v77(p_run uuid, p_event uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT CASE WHEN e.template_id='refund_client' THEN private.hc_mail_refund_proof_v80(p_run,p_event) WHEN e.template_id='partner_waitlisted' THEN private.hc_mail_waitlist_proof_v85(p_run,p_event) WHEN e.template_id='document_request' AND e.source_table='hc_documents_client_mails_v171' THEN private.hc_documents_client_mail_proof_v171(p_run,p_event) ELSE private.hc_mail_qa_proof_v72(p_run,p_event) END
 FROM private.hc_mail_source_events_v71 e JOIN private.hc_mail_qa_cohort_v77 s ON s.run_id=p_run AND s.source_table=e.source_table AND s.source_id=e.source_id AND s.template_id=e.template_id AND s.recipient_role=e.recipient_role
 JOIN private.hc_mail_source_manifest_v71 mf ON mf.template_id=e.template_id AND e.recipient_role=ANY(mf.roles)
 JOIN private.hc_mail_qa_run_v72 r ON r.id=s.run_id
 WHERE e.id=p_event AND mf.classe IN ('observe','planifie') AND e.mode='recette' AND e.state='a_verifier' AND NOT e.autorisation_envoi
 AND s.declared_at>=r.started_at AND s.declared_at<e.observed_at AND e.observed_at>=clock_timestamp()-interval '10 minutes'
$function$;
CREATE OR REPLACE FUNCTION public.hc_mail_qa_claim_v77(p_run uuid, p_queue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q private.hc_mail_qa_queue_v77%ROWTYPE; e private.hc_mail_source_events_v71%ROWTYPE; token uuid; metier text;
BEGIN
 IF auth.uid() IS NOT NULL THEN RETURN NULL;END IF;
 SELECT * INTO q FROM private.hc_mail_qa_queue_v77 WHERE id=p_queue AND run_id=p_run FOR UPDATE;
 IF NOT FOUND OR q.state<>'queued' THEN RETURN NULL;END IF;
 IF NOT EXISTS(SELECT 1 FROM private.hc_mail_qa_run_v72 WHERE id=p_run AND NOT closed AND clock_timestamp()<ends_at) THEN UPDATE private.hc_mail_qa_queue_v77 SET state='expired' WHERE id=q.id;RETURN NULL;END IF;
 IF private.hc_mail_qa_proof_v77(p_run,q.event_id) IS DISTINCT FROM q.identity_fingerprint THEN UPDATE private.hc_mail_qa_queue_v77 SET state='obsolete' WHERE id=q.id;RETURN NULL;END IF;
 SELECT * INTO e FROM private.hc_mail_source_events_v71 WHERE id=q.event_id;
 SELECT coalesce((SELECT m.type_mission FROM public.missions m WHERE m.id=e.mission_id),(SELECT c.type_service FROM public.clients c WHERE c.id=e.client_id)) INTO metier;
 -- Only category enum, opaque event ID and template. No addresses, real business data or body.
 IF metier IS NULL OR metier NOT IN ('convoyage','nettoyage','professionnel','stockage','convoyage_stockage') THEN metier:='recette';END IF;
 token:=gen_random_uuid();UPDATE private.hc_mail_qa_queue_v77 SET state='claimed',claim_token=token,claimed_at=clock_timestamp() WHERE id=q.id;
 RETURN jsonb_build_object('queue_id',q.id,'run_id',q.run_id,'event_id',q.event_id,'claim_token',token,'template_id',e.template_id,'metier',metier,'role',e.recipient_role) || CASE WHEN e.template_id='storage_client_reminder' THEN jsonb_build_object('appointment_kind',(SELECT s.appointment_kind FROM private.hc_storage_reminder_scope_v132 s WHERE s.run_id=p_run AND s.source_id=e.source_id)) WHEN e.template_id='document_request' AND e.source_table='hc_documents_client_mails_v171' THEN jsonb_build_object('client_documents',private.hc_documents_client_mail_render_v171(p_run,e.id)) ELSE '{}'::jsonb END;
END;$function$;
