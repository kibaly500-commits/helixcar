create function private.hc_penalite_refus_message_qa_v188(code text) returns text language sql immutable security definer set search_path='' as $$ select case when code in('insuffisant','incomplet','date','autre') then case code when 'insuffisant' then 'Les éléments transmis ne permettent pas de justifier votre annulation tardive au regard de votre contrat.' when 'incomplet' then 'Le document transmis est incomplet ou illisible et ne permet pas de vérifier le motif de votre annulation.' when 'date' then 'Le justificatif transmis ne permet pas d’établir un empêchement à la date ou à l’heure de la mission.' else 'Le motif précis de la décision est consultable dans votre espace partenaire.' end else null end $$;
revoke all on function private.hc_penalite_refus_message_qa_v188(text) from public,anon,authenticated,service_role;
create or replace function public.hc_penalite_decider_qa_v188(did uuid,accepter boolean,code text,p_precision text) returns jsonb language plpgsql security definer set search_path='' as $$
declare d private.hc_penalite_dossier_qa_v188%rowtype; ctx jsonb; message text;
begin
 select * into d from private.hc_penalite_dossier_qa_v188 where id=did for update;
 if not found then raise exception 'QA_INELIGIBLE';end if;
 ctx:=private.hc_penalite_current_qa_v188(d.mission_id);if ctx is null or ctx->>'role'<>'admin' or d.etat<>'a_examiner' or accepter is null then raise exception 'DECISION_INTERDITE';end if;
 if accepter then
  update private.hc_penalite_dossier_qa_v188 set etat='justifie',taux=0,montant_centimes=0,code_refus=null,precision_refus=null,decide_par=auth.uid(),decide_le=clock_timestamp() where id=did;
  message:='Votre justificatif est accepté. Aucune pénalité.';
 else
  if code is null or code not in('insuffisant','incomplet','date','autre') or length(coalesce(p_precision,''))>2000 or (code='autre' and nullif(btrim(p_precision),'') is null) then raise exception 'MOTIF_INVALIDE';end if;
  message:=private.hc_penalite_refus_message_qa_v188(code);
  update private.hc_penalite_dossier_qa_v188 set etat='penalite_decidee_fictive',taux=100,montant_centimes=brut_centimes,code_refus=code,precision_refus=nullif(btrim(p_precision),''),decide_par=auth.uid(),decide_le=clock_timestamp() where id=did;
 end if;
 select * into d from private.hc_penalite_dossier_qa_v188 where id=did;
 return jsonb_build_object('id',d.id,'etat',d.etat,'taux',d.taux,'montant_centimes',d.montant_centimes,'message',message,'financier_reel',false,'autorisation_envoi',false);
end $$;
create or replace function public.hc_penalite_lire_qa_v188(mid uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare ctx jsonb; rl text; res jsonb;
begin
 ctx:=private.hc_penalite_current_qa_v188(mid); if ctx is null then raise exception 'QA_INELIGIBLE';end if;rl:=ctx->>'role';
 select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'initiateur',d.initiateur,'delai_minutes',d.delai_minutes,'etat',d.etat,'taux',d.taux,'montant_centimes',d.montant_centimes,'preuve_deposee',case when rl='admin' then d.preuve_id is not null else null end,'code_refus',case when rl='admin' or rl='partenaire' then d.code_refus else null end,'precision_refus',case when rl='admin' or rl='partenaire' then d.precision_refus else null end,'message_refus',case when rl in('admin','partenaire') then private.hc_penalite_refus_message_qa_v188(d.code_refus) else null end,'motif_demande',case when rl='admin' or rl='partenaire' and d.initiateur='partenaire' then d.motif_demande else null end,'commentaire_contestation',case when rl='admin' or rl='partenaire' then d.commentaire_contestation else null end,'decision_le',case when rl in('admin','partenaire') then d.decide_le else null end,'contestation_le',case when rl in('admin','partenaire') then d.conteste_le else null end,'financier_reel',false) order by d.created_at), '[]'::jsonb) into res from private.hc_penalite_dossier_qa_v188 d where d.mission_id=mid and (rl<>'client' or d.initiateur in('client','helixcar'));
 -- A client never sees indemnity payable to the professional or gross partner remuneration.
 if rl='client' then select coalesce(jsonb_agg(x-'taux'-'montant_centimes'-'preuve_deposee'-'code_refus'-'precision_refus'-'motif_demande'-'commentaire_contestation'-'decision_le'-'contestation_le'-'message_refus'),'[]'::jsonb) into res from jsonb_array_elements(res) x;end if;
 return jsonb_build_object('role',rl,'reference',ctx->>'reference','dossiers',res,'financier_reel',false);
end $$;
