-- Only the existing QA outbox may be reconciled via the signed Resend callback.
create or replace function public.hc_record_email_recette_webhook_event(
 p_event_id text,p_provider_id text,p_type text,p_time timestamptz,p_recipient text
) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if p_recipient is distinct from 'helixcarpro+qa-mail-v44-2031@gmail.com'
    or p_event_id is null or length(p_event_id) not between 1 and 200
    or p_provider_id is null or length(p_provider_id) not between 1 and 100
    or p_time is null or p_type is null
    or p_type not in ('sent','delayed','delivered','bounced','complained','failed','suppressed') then
   return false;
 end if;
 if not exists(select 1 from private.hc_email_outbox 
    where provider_id=p_provider_id and recipient=p_recipient and state='accepted') then
   -- If the provider callback wins the race against saving its ID, retry rather than storing an unlinked event.
   if exists(select 1 from private.hc_email_outbox where recipient=p_recipient and state='sending') then
     raise exception 'HC_QA_PROVIDER_PENDING';
   end if;
   return false;
 end if;
 perform public.hc_record_email_event(p_event_id,p_provider_id,p_type,p_time);
 update private.hc_email_outbox set last_delivery_check=now(),delivery_check_error=null
 where provider_id=p_provider_id and recipient=p_recipient;
 return true;
end $$;
revoke all on function public.hc_record_email_recette_webhook_event(text,text,text,timestamptz,text) from public,anon,authenticated;
grant execute on function public.hc_record_email_recette_webhook_event(text,text,text,timestamptz,text) to service_role;

create or replace function public.hc_email_recette_delivery_error(p_id uuid,p_error text)
returns void language sql security definer set search_path='' as $$
 update private.hc_email_outbox set delivery_check_error=left(p_error,100) where id=p_id and state='accepted' and delivery in ('unknown','sent','delayed');
$$;
revoke all on function public.hc_email_recette_delivery_error(uuid,text) from public,anon,authenticated;
grant execute on function public.hc_email_recette_delivery_error(uuid,text) to service_role;