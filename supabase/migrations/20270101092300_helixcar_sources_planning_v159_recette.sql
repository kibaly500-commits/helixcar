create or replace function public.hc_sources_planning_v159(p_client_ids uuid[])
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare cid uuid; src jsonb; out_rows jsonb := '[]'::jsonb; msg text;
begin
 if auth.uid() is null or not public.est_admin() then
  raise exception 'Accès réservé à HelixCar' using errcode='42501';
 end if;
 if coalesce(cardinality(p_client_ids),0)>20 then
  raise exception 'Maximum 20 dossiers par vérification' using errcode='22023';
 end if;
 for cid in select distinct x from unnest(p_client_ids) as u(x) where x is not null order by x loop
  begin
   src:=public.source_preparation_missions(cid);
   out_rows:=out_rows||jsonb_build_array(jsonb_build_object('client_id',cid,'source',src,'ready',true));
  exception when raise_exception then
   get stacked diagnostics msg=message_text;
   if msg not in ('Dossier incomplet : informations manquantes ou à vérifier','Le devis doit être accepté et le paiement confirmé','Demande introuvable','Dossier non validé : validation administrateur requise') then raise; end if;
   out_rows:=out_rows||jsonb_build_array(jsonb_build_object('client_id',cid,'ready',false));
  end;
 end loop;
 return out_rows;
end
$$;
revoke all on function public.hc_sources_planning_v159(uuid[]) from public, anon, authenticated;
grant execute on function public.hc_sources_planning_v159(uuid[]) to authenticated;