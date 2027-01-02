-- CANDIDAT DE MIGRATION, RECETTE ISOLEE. Installer avec le coeur source
-- mission. Une classification serveur minimale ; aucun nom, adresse, prix
-- ou détail du paiement n'est retourné. Aucun mail ni changement de dossier.
begin;

-- Keep the existing private QA journal completely out of live operations.
-- Preserve its current definition/allowlist without copying private data.
do $$
declare def text;
begin
 select pg_get_functiondef('public.journaliser_etape_mission_test()'::regprocedure) into def;
 if position(' if new.devis_source_id is null then return null; end if;' in def)=0 then
    raise exception 'Contrat du journal QA inattendu';
 end if;
 def:=replace(def,' if new.devis_source_id is null then return null; end if;',
 ' if new.devis_source_id is null or private.hc_mode_mission(new.id) is distinct from ''recette'' then return null; end if;');
 execute def;
end $$;

create function private.hc_document_paiement_test_possible(p_devis uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.devis d join public.paiement_evenements e on e.devis_id=d.id
    where d.id=p_devis and d.paiement_statut='paye' and private.hc_mode_paiement_devis(d.id)='recette'
      and e.fournisseur='stripe' and e.type='paiement_confirme' and e.resultat in ('PAYE','DEJA_PAYE')
      and e.detail->>'livemode'='false' and e.detail->>'version'=d.version::text
      and e.montant=d.prix and upper(e.devise)='EUR')
$$;
revoke all on function private.hc_document_paiement_test_possible(uuid) from public,anon,authenticated;

create function private.hc_modes_missions_admin(p_ids uuid[])
returns table(mission_id uuid,mode text,document_test boolean,relance_test boolean)
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not public.est_admin() then
   raise exception 'Accès réservé à HelixCar' using errcode='42501';
 end if;
 if cardinality(coalesce(p_ids,'{}'::uuid[]))>200 then raise exception 'Trop de missions demandées'; end if;
 return query select m.id,s.mode,
   s.mode='recette' and m.devis_source_id is not null and private.hc_document_paiement_test_possible(m.devis_source_id),
   s.mode='recette' and m.devis_source_id is not null
 from public.missions m cross join lateral(select private.hc_mode_mission(m.id) mode) s
 where m.id=any(p_ids);
end $$;
revoke all on function private.hc_modes_missions_admin(uuid[]) from public,anon;
grant execute on function private.hc_modes_missions_admin(uuid[]) to authenticated;
create function public.hc_modes_missions_admin(p_ids uuid[])
returns table(mission_id uuid,mode text,document_test boolean,relance_test boolean)
language sql stable security invoker set search_path='' as $$
 select * from private.hc_modes_missions_admin(p_ids)
$$;
revoke all on function public.hc_modes_missions_admin(uuid[]) from public,anon;
grant execute on function public.hc_modes_missions_admin(uuid[]) to authenticated;

-- For the client's own request history, only an authorized document ID, never
-- the payment mode of another account or the email/identity of a QA client.
create function private.hc_documents_paiement_test_accessibles(p_ids uuid[])
returns table(devis_id uuid)
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Connexion requise' using errcode='42501';end if;
 if cardinality(coalesce(p_ids,'{}'::uuid[]))>200 then raise exception 'Trop de devis demandés';end if;
 return query select d.id from public.devis d join public.clients c on c.id=d.client_id
 where d.id=any(p_ids) and (c.auth_user_id=auth.uid() or public.est_admin())
 and private.hc_document_paiement_test_possible(d.id);
end $$;
revoke all on function private.hc_documents_paiement_test_accessibles(uuid[]) from public,anon;
grant execute on function private.hc_documents_paiement_test_accessibles(uuid[]) to authenticated;
create function public.hc_documents_paiement_test_accessibles(p_ids uuid[])
returns table(devis_id uuid)
language sql stable security invoker set search_path='' as $$
 select * from private.hc_documents_paiement_test_accessibles(p_ids)
$$;
revoke all on function public.hc_documents_paiement_test_accessibles(uuid[]) from public,anon;
grant execute on function public.hc_documents_paiement_test_accessibles(uuid[]) to authenticated;

-- Service-role guard used by the existing isolated test-notification Edge
-- worker, even if an old browser attempts to call the endpoint directly.
create function public.hc_mission_notifications_test_autorisee(p_mission_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is null and exists(select 1 from public.missions m where m.id=p_mission_id
  and m.devis_source_id is not null and private.hc_mode_mission(m.id)='recette')
$$;
revoke all on function public.hc_mission_notifications_test_autorisee(uuid) from public,anon,authenticated;
grant execute on function public.hc_mission_notifications_test_autorisee(uuid) to service_role;
commit;
