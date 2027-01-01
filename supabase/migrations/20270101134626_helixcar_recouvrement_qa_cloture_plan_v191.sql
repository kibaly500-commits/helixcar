alter table private.hc_plan_qa_v190 drop constraint hc_plan_qa_v190_etat_check, add constraint hc_plan_qa_v190_etat_check check(etat in('propose','accepte','revision_requise','solde_fictivement'));
create or replace function public.hc_recouvrement_terminer_qa_v190(rid uuid,confirmer boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare r private.hc_releve_qa_v190%rowtype; did uuid;
begin
 select dossier_id into did from private.hc_releve_qa_v190 where id=rid;
 if private.hc_recouvrement_role_qa_v190(did) is distinct from 'admin' or confirmer is null then raise exception 'QA_INELIGIBLE';end if;
 perform 1 from private.hc_penalite_dossier_qa_v188 where id=did for update;
 select * into r from private.hc_releve_qa_v190 where id=rid for update;
 if r.etat<>'prepare' then if r.etat=(case when confirmer then 'confirme' else 'annule' end) then return jsonb_build_object('etat',r.etat,'solde_centimes',private.hc_recouvrement_solde_qa_v190(did),'financier_reel',false,'rejeu',true);end if;raise exception 'ACTION_DEJA_TERMINEE';end if;
 if confirmer and not private.hc_recouvrement_autorise_qa_v190(did) then raise exception 'RECOUVREMENT_BLOQUE';end if;
 update private.hc_releve_qa_v190 set etat=case when confirmer then 'confirme' else 'annule' end,decide_par=auth.uid(),decide_le=clock_timestamp() where id=rid returning * into r;
 if confirmer then update private.hc_plan_qa_v190 set etat=case when private.hc_recouvrement_solde_qa_v190(did)=0 then 'solde_fictivement' else 'revision_requise' end where dossier_id=did and etat in('propose','accepte');end if;
 return jsonb_build_object('etat',r.etat,'solde_centimes',private.hc_recouvrement_solde_qa_v190(did),'financier_reel',false);
end $$;
update private.hc_plan_qa_v190 set etat='solde_fictivement' where operation_id='10000000-0000-4000-8000-000000000192' and exists(select 1 from private.hc_penalite_dossier_qa_v188 d where d.id=hc_plan_qa_v190.dossier_id and d.reference='HC-2027-0006' and d.delai_minutes=1439 and not d.financier_reel) and etat='revision_requise' and accepte_par is not null and not financier_reel and private.hc_recouvrement_solde_qa_v190(dossier_id)=0;
