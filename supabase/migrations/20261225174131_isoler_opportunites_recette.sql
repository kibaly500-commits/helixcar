-- Les paiements de recette (simulation locale OU Stripe test) ne doivent jamais
-- exposer les opportunités à des partenaires hors recette.
create or replace function private.devis_est_recette(p_devis uuid)
returns boolean language sql stable security definer set search_path = '' as $$
 select exists (select 1 from public.paiement_evenements e where e.devis_id=p_devis
 and (e.fournisseur='test' or e.detail->>'simulation'='true' or e.detail->>'livemode'='false'))
$$;
create or replace function private.partenaire_recette_autorise(p_partenaire uuid)
returns boolean language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.convoyeurs c where c.id=p_partenaire
 and lower(btrim(c.email)) in ('kibaly500@gmail.com','kibaly500+qa-final01@gmail.com'))
$$;
create or replace function private.mission_partenaire_recette_autorisee(p_mission uuid,p_partenaire uuid)
returns boolean language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.missions m
 left join public.preparations_missions p on p.id=m.preparation_id
 where m.id=p_mission and (
 (m.devis_source_id is null and coalesce(m.reference,'') not like 'TEST-%'
 and not private.devis_est_recette(p.devis_id))
 or private.partenaire_recette_autorise(p_partenaire)))
$$;
revoke all on function private.devis_est_recette(uuid), private.partenaire_recette_autorise(uuid), private.mission_partenaire_recette_autorisee(uuid,uuid) from public, anon, authenticated;

-- Préserver les contrôles de publication, de badge et de candidature existants.
do $migration$
declare f text; a text; b text; r record;
begin
 for r in select * from (values
 ('public.publier_preparation_mission(uuid)',
  $a$select exists(select 1 from public.paiement_evenements where devis_id=p.devis_id and detail->>'livemode'='false') into is_test;$a$,
  $b$select private.devis_est_recette(p.devis_id) into is_test;$b$),
 ('public.badge_autorise_mission(uuid)',
  $a$where m.id=p_mission and c.statut='actif'$a$,
  $b$where m.id=p_mission and private.mission_partenaire_recette_autorisee(m.id,c.id) and c.statut='actif'$b$),
 ('public.postuler_opportunite(uuid)',
  $a$if not (o.badges_requis && v_valid) or not (o.categorie = any(v_valid)) then$a$,
  $b$if not private.mission_partenaire_recette_autorisee(o.mission_id,v_conv) then
    return jsonb_build_object('ok',false,'code','INTROUVABLE');
  end if;
  if not (o.badges_requis && v_valid) or not (o.categorie = any(v_valid)) then$b$),
 ('private.garder_badge_candidature()',
  $a$if auth.uid() is not null and not public.est_admin()$a$,
  $b$if new.etat in ('a_etudier','preselectionne','retenu') and exists(
 select 1 from public.opportunites o where o.id=new.opportunite_id
 and not private.mission_partenaire_recette_autorisee(o.mission_id,new.convoyeur_id)) then
 raise exception 'Cette opportunité de recette est réservée aux comptes de test'; end if;
 if auth.uid() is not null and not public.est_admin()$b$),
 ('public.decider_candidature(uuid,text)',
  $a$if o.statut = 'brouillon' then$a$,
  $b$if p_etat in ('a_etudier','preselectionne','retenu') and not private.mission_partenaire_recette_autorisee(o.mission_id,c.convoyeur_id) then
    return jsonb_build_object('ok',false,'code','NON_AUTORISE');
  end if;
  if o.statut = 'brouillon' then$b$),
 ('private.publier_opportunite_avant_validation(uuid)',
  $a$where c.statut is distinct from 'refuse'$a$,
  $b$where c.statut is distinct from 'refuse'
     and private.mission_partenaire_recette_autorisee(o.mission_id,c.id)$b$),
 ('public.filtrer_notification_opportunite_test()',
  $a$if exists(select 1 from public.opportunites o join public.missions m$a$,
  $b$if new.convoyeur_id is not null and exists(select 1 from public.opportunites o
 where o.id=new.opportunite_id and not private.mission_partenaire_recette_autorisee(o.mission_id,new.convoyeur_id)) then
 return null; end if;
 if exists(select 1 from public.opportunites o join public.missions m$b$)
 ) as x(signature,ancienne,nouvelle) loop
 f:=pg_get_functiondef(r.signature::regprocedure); a:=r.ancienne; b:=r.nouvelle;
 if strpos(f,a)=0 then raise exception 'Ancre de migration absente: %',r.signature; end if;
 if (length(f)-length(replace(f,a,'')))/length(a)<>1 then raise exception 'Ancre ambiguë: %',r.signature; end if;
 execute replace(f,a,b);
 end loop;
end $migration$;

