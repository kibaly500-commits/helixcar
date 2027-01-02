-- Extension locale V57 : lecture par mission, pas de nouveau droit sur données.
-- Jamais déployer sur Supabase partagé. Exécuter uniquement après staging.sql.
begin;
create function private.hc_annulation_contexte_local(p_mission uuid,p_role text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare m public.missions%rowtype; d private.hc_annulation_staging_dossiers%rowtype;
 a uuid:=auth.uid(); partenaire uuid; client uuid; delai interval; taux int; vue jsonb;
begin
 perform private.hc_annulation_staging_enabled();
 select * into m from public.missions where id=p_mission;
 if not found then raise exception 'mission indisponible'; end if;
 select auth_user_id into partenaire from public.convoyeurs where id=m.convoyeur_id;
 select auth_user_id into client from public.clients where id=m.client_id;
 if not coalesce(((p_role='admin' and private.hc_annulation_staging_admin()) or (p_role='convoyeur' and partenaire=a) or (p_role='client' and client=a)),false) then raise exception 'accès refusé';end if;
 select * into d from private.hc_annulation_staging_dossiers where mission_id=m.id;
 if found then
   if d.client_id is distinct from m.client_id then raise exception 'dossier modifié – examen manuel';end if;
   if p_role='client' then
     return jsonb_build_object('ok',true,'reference',d.mission_reference,'role',p_role,'dossier',jsonb_build_object('id',d.id,'etat',case when d.finalisee_le is not null then 'annulee' else 'demande_enregistree' end,'finalisee',d.finalisee_le is not null));
   end if;
   if d.partenaire_id is distinct from m.convoyeur_id or d.compte_partenaire is distinct from partenaire then raise exception 'affectation modifiée – examen manuel';end if;
   vue:=private.hc_annulation_staging_lire(d.id);
   return jsonb_build_object('ok',true,'reference',d.mission_reference,'role',p_role,'dossier',vue||jsonb_build_object('finalisee',d.finalisee_le is not null,'motif_demande',d.motif,'initiateur',d.initiateur,'depart',d.date_depart));
 end if;
 if m.type_mission is distinct from 'convoyage' or m.statut is distinct from 'acceptee'
  or partenaire is null or client is null or m.date_prise_en_charge is null or m.remuneration_prevue is null or m.remuneration_prevue<=0
  or m.validee_paiement is true or m.prestation_validee_le is not null
  or exists(select 1 from public.etats_des_lieux e where e.mission_id=m.id and e.phase='depart' and e.signature_url is not null)
  or exists(select 1 from public.factures_convoyeur f where f.mission_ids @> jsonb_build_array(m.id::text)) then
   return jsonb_build_object('ok',false,'reference',coalesce(m.reference_courte,m.reference,m.id::text),'raison','Mission hors périmètre : examen manuel.');
 end if;
 delai:=(m.date_prise_en_charge at time zone 'Europe/Paris')-now();
 if delai<=interval '0' then return jsonb_build_object('ok',false,'raison','Départ atteint : examen manuel.');end if;
 if p_role='convoyeur' then
   taux:=case when delai<interval '24 hours' then 100 else 0 end;
 else
   taux:=case when delai<interval '24 hours' then 80 when delai<=interval '48 hours' then 40 else 0 end;
 end if;
 vue:=jsonb_build_object('ok',true,'reference',coalesce(m.reference_courte,m.reference,m.id::text),'role',p_role,'depart',m.date_prise_en_charge at time zone 'Europe/Paris','preuve_requise',p_role='convoyeur' and taux=100);
 if p_role<>'client' then vue:=vue||jsonb_build_object('taux',taux,'montant_centimes',round(m.remuneration_prevue*100*taux/100),'brut_centimes',round(m.remuneration_prevue*100));end if;
 return vue;
end $$;
create function public.hc_annulation_recette_contexte(p_mission uuid,p_role text) returns jsonb language sql security invoker set search_path='' as $$select private.hc_annulation_contexte_local($1,$2)$$;
-- La garde est rejouée avant la mutation V57, qui prend son verrou de mission.
-- Recette seulement : le contrôle de tous les chemins concurrents reste à faire.
create or replace function public.hc_annulation_recette_demande(p_mission uuid,p_demande uuid,p_initiateur text,p_motif text,p_preuve text)
returns uuid language plpgsql security invoker set search_path='' as $$
declare c jsonb;
begin
 c:=private.hc_annulation_contexte_local(p_mission,case when p_initiateur='helixcar' then 'admin' else p_initiateur end);
 if c->>'ok' is distinct from 'true' then raise exception '%',coalesce(c->>'raison','mission indisponible');end if;
 return private.hc_annulation_staging_demande(p_mission,p_demande,p_initiateur,p_motif,p_preuve);
end $$;
-- Référence de la preuve : RPC privée de lecture exclusivement au serveur local.
create function private.hc_annulation_preuve_locale(p_dossier uuid) returns text language plpgsql stable security definer set search_path='' as $$
declare p text;
begin
 perform private.hc_annulation_staging_enabled();
 if not private.hc_annulation_staging_admin() then raise exception 'administrateur propriétaire requis';end if;
 select preuve_ref into p from private.hc_annulation_staging_dossiers where id=p_dossier;
 if p is null then raise exception 'justificatif indisponible';end if;
 return p;
end $$;
-- Le HARNAIS appelle la fonction en contexte authentifié, pas le navigateur.
revoke all on function private.hc_annulation_contexte_local(uuid,text),private.hc_annulation_preuve_locale(uuid),public.hc_annulation_recette_contexte(uuid,text) from public,anon,authenticated;
grant execute on function private.hc_annulation_contexte_local(uuid,text),private.hc_annulation_preuve_locale(uuid),public.hc_annulation_recette_contexte(uuid,text) to authenticated;
commit;
