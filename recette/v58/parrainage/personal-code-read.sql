-- CANDIDAT DE MIGRATION PR6, RECETTE ISOLEE. NE PAS EXECUTER EN PRODUCTION.
-- Installer uniquement avec le moteur de parrainage et sa résolution HC0000.
begin;
-- Choix stable : premier code réellement attribué à ce compte confirmé.
-- Pas de code généré depuis la référence, pas de paramètre client/UUID.
create function private.hc_mon_code_parrainage() returns text
language sql stable security definer set search_path='' as $$
 select c.code_parrainage
 from public.clients c
 join auth.users u on u.id=c.auth_user_id
 join public.comptes_clients a on a.auth_user_id=u.id
 where u.id=auth.uid() and u.email_confirmed_at is not null and u.deleted_at is null
 and c.code_parrainage ~ '^HC[0-9]{4}$'
 order by c.created_at asc nulls last,c.id
 limit 1
$$;
revoke all on function private.hc_mon_code_parrainage() from public,anon;
grant execute on function private.hc_mon_code_parrainage() to authenticated;
create function public.hc_mon_code_parrainage() returns text
language sql stable security invoker set search_path='' as $$select private.hc_mon_code_parrainage()$$;
revoke all on function public.hc_mon_code_parrainage() from public,anon;
grant execute on function public.hc_mon_code_parrainage() to authenticated;
commit;
