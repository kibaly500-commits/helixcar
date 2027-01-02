alter table private.hc_email_outbox add column if not exists receipt_verified_manually_at timestamptz;
create or replace function public.hc_email_recette_etat_admin()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if auth.uid() is null or not public.est_admin() then raise exception 'HC_NON_AUTORISE';end if;
  return coalesce((select jsonb_agg(jsonb_build_object('reference',c.numero_client,'type',case when q.event_key like 'qa:webhook-delivery-check:%' then 'qa_statut_remise' else q.event_type end,'etat',q.state,'remise',q.delivery,'reception_verifiee',q.receipt_verified_manually_at,'tentatives',q.attempts,'cree_le',q.created_at,'accepte_le',q.accepted_at,'remise_le',q.delivery_at,'erreur',coalesce(q.last_error,q.delivery_check_error)) order by q.created_at,q.event_type)
    from private.hc_email_outbox q join public.clients c on c.id=q.entity_id),'[]'::jsonb);
end $$;
revoke all on function public.hc_email_recette_etat_admin() from public,anon;
grant execute on function public.hc_email_recette_etat_admin() to authenticated;

