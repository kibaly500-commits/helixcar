-- Préparation locale uniquement. Requiert validation séparée avant migration Supabase.
ALTER TABLE public.signalements_mission DROP CONSTRAINT signalements_mission_type_check;
ALTER TABLE public.signalements_mission ADD CONSTRAINT signalements_mission_type_check CHECK(type IN ('retard','empechement','panne','accident','sur_place','document','autre'));
-- Le calendrier théorique ne fait pas démarrer une mission. Les étapes reposent sur le statut serveur.
CREATE FUNCTION private.hc_signalement_types(st text,metier text)
RETURNS text[] LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT CASE
 WHEN st IN ('en_attente','proposee','acceptee','restitution_requise') THEN ARRAY['retard','empechement']::text[]
 WHEN st IN ('en_cours','restitution_en_cours') AND metier='convoyage' THEN ARRAY['retard','empechement','panne','accident','sur_place','autre']::text[]
 WHEN st='en_cours' AND metier IN ('nettoyage','professionnel') THEN ARRAY['retard','empechement','panne','accident','sur_place','autre']::text[]
 WHEN st IN ('edl_termine','fini') THEN ARRAY['document','autre']::text[]
 ELSE ARRAY[]::text[] END
$$;
REVOKE ALL ON FUNCTION private.hc_signalement_types(text,text) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.hc_signalement_categories(mid uuid)
RETURNS text[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT coalesce((SELECT private.hc_signalement_types(m.statut,m.type_mission) FROM public.missions m WHERE m.id=mid AND auth.uid() IS NOT NULL AND NOT public.est_admin() AND m.convoyeur_id=public.convoyeur_de_session() AND public.hc_signalement_disponible(mid)),ARRAY[]::text[])
$$;
REVOKE ALL ON FUNCTION public.hc_signalement_categories(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.hc_signalement_categories(uuid) TO authenticated;
-- Revalidation atomique sous verrou au moment de créer ; les anciens signalements et leur historique ne sont pas modifiés.
CREATE OR REPLACE FUNCTION public.hc_creer_signalement(mid uuid, sid uuid, msgid uuid, kind text, urg boolean, body text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
declare m public.missions%rowtype; s public.signalements_mission%rowtype; pid uuid:=public.convoyeur_de_session(); prio text:=case when urg or kind='accident' then 'urgente' else 'normale' end;
begin
 select * into m from public.missions where id=mid for update;
 if auth.uid() is null or pid is null or public.est_admin() or not public.hc_signalement_disponible(mid) or m.convoyeur_id is distinct from pid or m.statut in ('terminee','annule','annulee') then raise exception 'Signalement indisponible pour cette mission';end if;
 select * into s from public.signalements_mission where id=sid;
 if found then
  if s.mission_id=mid and s.auteur=auth.uid() and s.type=kind and s.priorite=prio and exists(select 1 from public.signalements_messages x where x.id=msgid and x.signalement_id=sid and x.message=btrim(body)) then return sid;end if;
  raise exception 'Identifiant déjà utilisé';
 end if;
 if kind is null or not(kind=ANY(private.hc_signalement_types(m.statut,m.type_mission))) then raise exception 'Cette situation ne correspond plus à l’étape actuelle de la mission. Revenez en arrière et choisissez un motif adapté.';end if;
 insert into public.signalements_mission(id,mission_id,partenaire_id,auteur,type,priorite) values(sid,mid,pid,auth.uid(),kind,prio);
 insert into public.signalements_messages values(msgid,sid,auth.uid(),'convoyeur',btrim(body),now());
 perform private.hc_notification_creer('admin','signalement_mission',mid,null,'signalement:'||sid::text);
 return sid;
end$$;
