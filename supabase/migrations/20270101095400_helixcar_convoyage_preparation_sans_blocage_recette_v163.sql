CREATE OR REPLACE FUNCTION private.hc_stockage_assurance_garde_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; vid text; doit_verifier boolean:=false;
begin
 if tg_table_name in ('validations_preparation_dossiers','planning_passages_clients','missions') then
   cid:=new.client_id;
 end if;
 if tg_table_name='validations_preparation_dossiers' then
   -- Une demande/devis de convoyage reste préparée sans exiger la déclaration de garde ; la protection subsiste au début du trajet entrant et à la réception réelle.
   doit_verifier:=exists(select 1 from public.clients c where c.id=cid and c.type_service in ('stockage','convoyage_stockage'));
 elsif tg_table_name='planning_passages_clients' then
   vid:=split_part(new.evenement,':',3);
   doit_verifier:=new.evenement like 'client:'||cid::text||':%:avant_stockage' and new.cles_effectuees_le is not null and coalesce(new.cles_reponse,true)
       and (case when tg_op='INSERT' then true else new.cles_effectuees_le is distinct from old.cles_effectuees_le or coalesce(old.cles_reponse,true) is false or new.evenement is distinct from old.evenement or new.client_id is distinct from old.client_id end);
 elsif tg_table_name='missions' then
   -- Garde seulement démarrage du trajet entrant; permettre une restitution/sortie après révocation.
   doit_verifier:=coalesce(new.type_mission,'convoyage')='convoyage' and new.statut='en_cours'
     and (case when tg_op='INSERT' then true else new.statut is distinct from old.statut end)
     and exists(select 1 from public.preparations_missions p where p.id=new.preparation_id and p.client_id=cid and p.plan->>'kind'='avant_stockage');
   if doit_verifier then select p.plan->>'vehicule_id' into vid from public.preparations_missions p where p.id=new.preparation_id and p.client_id=cid; if vid is distinct from new.vehicule_source_id::text then vid:=null;end if;end if;
 elsif tg_table_name='planning_helixcar' then
   select p.client_id,(p.plan->>'kind'='avant_stockage'),p.plan->>'vehicule_id' into cid,doit_verifier,vid from public.preparations_missions p where p.id=new.preparation_id;
   doit_verifier:=coalesce(doit_verifier,false) and new.cles_effectuees_le is not null and coalesce(new.cles_reponse,true)
       and (case when tg_op='INSERT' then true else new.cles_effectuees_le is distinct from old.cles_effectuees_le or coalesce(old.cles_reponse,true) is false or new.preparation_id is distinct from old.preparation_id end);
 elsif tg_table_name='planning_restitutions' then
   select p.client_id,(p.plan->>'vehicule_id')||':retour' into cid,vid from public.preparations_missions p where p.id=new.preparation_id;
   doit_verifier:=new.reception_effectuee_le is not null and coalesce(new.reception_reponse,true)
       and (case when tg_op='INSERT' then true else new.reception_effectuee_le is distinct from old.reception_effectuee_le or coalesce(old.reception_reponse,true) is false or new.preparation_id is distinct from old.preparation_id end);

 end if;
 if doit_verifier and exists(select 1 from private.hc_stockage_assurance_scope_v1 where client_id=cid) then
  -- Sérialise déclaration et passage pour éviter 'oui contrôlé'→'non' simultané.
  perform 1 from public.clients where id=cid for update;
  -- La révision écrite sur chaque déclaration/contrôle impose une relecture ou une erreur de sérialisation.
  perform 1 from private.hc_stockage_assurance_scope_v1 where client_id=cid for update;
  if not found then raise exception 'Périmètre de recette clôturé : stockage non confirmé.' using errcode='23514';end if;
  -- Bloquer la révocation/mutation concurrente d'une preuve au moment de ce passage.
  perform 1 from public.pieces_mission p where p.id in
    (select d.piece_id from private.hc_stockage_assurance_declarations_v1 d where d.client_id=cid and d.piece_id is not null) for share;
  perform 1 from storage.objects o where o.bucket_id='pieces-missions' and exists(
    select 1 from public.pieces_mission p join private.hc_stockage_assurance_declarations_v1 d on d.piece_id=p.id
    where d.client_id=cid and p.chemin=o.name) for share;
  if tg_table_name='validations_preparation_dossiers' then
    if private.hc_stockage_assurance_verifier_v162(cid,null,true) is distinct from true then raise exception 'Stockage non confirmé : déclaration et justificatif à contrôler pour le véhicule principal.' using errcode='23514';end if;
  elsif nullif(vid,'') is null or private.hc_stockage_assurance_verifier_v162(cid,vid,false) is distinct from true then raise exception 'Stockage non confirmé : déclaration et justificatif à contrôler pour le véhicule concerné.' using errcode='23514';end if;
 end if;
 return new;
end $function$
;