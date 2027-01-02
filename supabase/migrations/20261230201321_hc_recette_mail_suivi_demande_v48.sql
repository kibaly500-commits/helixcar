create or replace function public.hc_email_recette_etat_admin()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not public.est_admin() then raise exception 'HC_NON_AUTORISE';end if;
 return coalesce((
  with dossiers as (
   select c.id,c.numero_client,cfg.email
   from private.hc_email_recette_config cfg join public.clients c on c.id=cfg.request_id
   where cfg.email='helixcarpro+qa-mail-v44-2031@gmail.com'
  ), expected as (
   select d.id,d.numero_client,d.email,t.kind,t.prefix
   from dossiers d cross join (values ('qa_client_confirmation','qa-confirmation/'),('qa_admin_demande','qa-admin/')) t(kind,prefix)
  ), rows as (
   select e.numero_client as reference,e.kind as type,coalesce(q.state,'missing') as etat,coalesce(q.delivery,'unknown') as remise,
    q.receipt_verified_manually_at as reception_verifiee,coalesce(q.attempts,0) as tentatives,q.created_at as cree_le,
    q.accepted_at as accepte_le,q.delivery_at as remise_le,coalesce(q.last_error,q.delivery_check_error) as erreur
   from expected e left join private.hc_email_outbox q on q.entity_id=e.id and q.recipient=e.email and q.event_type=e.kind and q.event_key=e.prefix||e.id
   union all
   select d.numero_client,'qa_statut_remise',q.state,q.delivery,q.receipt_verified_manually_at,q.attempts,q.created_at,q.accepted_at,q.delivery_at,coalesce(q.last_error,q.delivery_check_error)
   from dossiers d join private.hc_email_outbox q on q.entity_id=d.id and q.recipient=d.email and q.event_key like 'qa:webhook-delivery-check:%'
  )
  select jsonb_agg(to_jsonb(r) order by r.reference,case when r.type='qa_client_confirmation' then 0 when r.type='qa_admin_demande' then 1 else 2 end) from rows r
 ),'[]'::jsonb);
end $$;
revoke all on function public.hc_email_recette_etat_admin() from public,anon;
grant execute on function public.hc_email_recette_etat_admin() to authenticated;