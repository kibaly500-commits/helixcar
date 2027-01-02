-- A fresh, claimed QA title-correction event. No send, no replay, no recipient override.
create or replace function public.hc_mail_qa_titre_correction_route_v407(p_run uuid,p_queue uuid,p_claim uuid)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('id',p.id,'kind','titre','template_id',e.template_id,'role',e.recipient_role,'reference',c.numero_client,'label',left(btrim(t.libelle),120),'lot',t.lot,'rank',t.rang)
 from private.hc_mail_qa_queue_v77 q join private.hc_mail_qa_run_v72 r on r.id=q.run_id
 join private.hc_mail_source_events_v71 e on e.id=q.event_id
 join public.pieces_mission p on p.id=e.source_id and p.client_id=e.client_id and p.mission_id is null and e.mission_id is null
 join public.clients c on c.id=p.client_id and c.auth_user_id=p.auteur
 cross join lateral private.hc_documents_client_contexte_v168(c.id) t
 join private.hc_documents_client_titres_v168 a on a.piece_id=p.id and a.client_id=c.id and a.devis_id=t.devis_id and a.version=t.version and a.vehicule_id=t.vehicule_id and a.lot=t.lot and a.identite=t.identite and a.auteur=t.compte
 where auth.uid() is null and q.id=p_queue and q.run_id=p_run and q.claim_token=p_claim and q.state='claimed' and q.dispatch_confirmed_at is null and q.claimed_at>=clock_timestamp()-interval '2 minutes'
 and not r.closed and r.ends_at>clock_timestamp() and e.mode='recette' and e.state='a_verifier' and e.template_id='document_correction' and e.recipient_role='client' and e.source_table='pieces_mission'
 and private.hc_mail_qa_proof_v77(p_run,q.event_id)=q.identity_fingerprint
 and c.email~*'^helixcarpro\+qa[-a-z0-9._]+@gmail\.com$' and c.numero_client~'^HC-[0-9]{4}-[0-9]{4,8}$'
 and p.auteur_role='Client' and p.categorie='document' and p.etat='a_corriger' and length(btrim(coalesce(p.commentaire,''))) between 3 and 500 and t.compte=c.auth_user_id
 and a.id=(select a1.id from private.hc_documents_client_titres_v168 a1 where a1.devis_id=t.devis_id and a1.version=t.version and a1.vehicule_id=t.vehicule_id and a1.lot=t.lot and a1.identite=t.identite order by a1.cree_le desc,a1.id desc limit 1)
 and not exists(select 1 from public.pieces_mission n where n.remplace_piece_id=p.id)
 and not exists(select 1 from public.missions m where m.client_id=c.id and private.hc_mission_cloturee(m.statut,m.validee_paiement) and m.vehicule_source_id=t.vehicule_id)
 and exists(select 1 from storage.objects o join storage.buckets b on b.id=o.bucket_id where o.bucket_id='pieces-missions' and o.name=p.chemin and b.public is false and o.owner_id=p.auteur::text)
$$;
revoke all on function public.hc_mail_qa_titre_correction_route_v407(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.hc_mail_qa_titre_correction_route_v407(uuid,uuid,uuid) to service_role;
