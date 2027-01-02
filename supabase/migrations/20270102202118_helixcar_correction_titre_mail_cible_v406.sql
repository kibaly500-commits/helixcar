-- Exact scoped vehicle title correction. No new mail, payment or storage policy.
create or replace function private.hc_titre_mail_contexte_v406(p_piece uuid)
returns table(piece_id uuid,client_id uuid,devis_id uuid,version integer,vehicule_id uuid,lot text,libelle text,compte uuid)
language sql stable security definer set search_path='' as $$
 select p.id,p.client_id,c.devis_id,c.version,c.vehicule_id,c.lot,c.libelle,c.compte
 from public.pieces_mission p
 cross join lateral private.hc_documents_client_contexte_v168(p.client_id) c
 join private.hc_documents_client_titres_v168 t on t.piece_id=p.id and t.client_id=p.client_id and t.devis_id=c.devis_id and t.version=c.version and t.vehicule_id=c.vehicule_id and t.lot=c.lot and t.identite=c.identite and t.auteur=c.compte
 where auth.uid() is not null and p.id=p_piece and p.auteur=auth.uid() and c.compte=auth.uid() and p.auteur_role='Client' and p.categorie='document' and p.mission_id is null and p.etat='a_corriger'
 and exists(select 1 from storage.objects o join storage.buckets b on b.id=o.bucket_id where o.bucket_id='pieces-missions' and o.name=p.chemin and b.public is false)
 and t.id=(select t1.id from private.hc_documents_client_titres_v168 t1 where t1.devis_id=c.devis_id and t1.version=c.version and t1.vehicule_id=c.vehicule_id and t1.lot=c.lot and t1.identite=c.identite order by t1.cree_le desc,t1.id desc limit 1)
 and not exists(select 1 from public.pieces_mission x where x.remplace_piece_id=p.id)
 and not exists(select 1 from public.missions m where m.client_id=p.client_id and private.hc_mission_cloturee(m.statut,m.validee_paiement) and m.vehicule_source_id=c.vehicule_id)
$$;
revoke all on function private.hc_titre_mail_contexte_v406(uuid) from public,anon,authenticated;
create or replace function public.hc_titre_mail_cible_v406(p_piece uuid)
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(x),'[]'::jsonb) from (select piece_id,client_id,devis_id,version,vehicule_id,lot,libelle from private.hc_titre_mail_contexte_v406(p_piece)) x
$$;
revoke all on function public.hc_titre_mail_cible_v406(uuid) from public,anon,authenticated;
grant execute on function public.hc_titre_mail_cible_v406(uuid) to authenticated;
create or replace function public.hc_titre_mail_corriger_v406(p_piece uuid,p_nom text,p_chemin text)
returns uuid language plpgsql security definer set search_path='' as $$
declare d record; pid uuid; oldp public.pieces_mission%rowtype;
begin
 if auth.uid() is null or p_piece is null or p_nom is null or length(btrim(p_nom)) not between 1 and 180 then raise exception 'Document invalide' using errcode='42501';end if;
 select * into oldp from public.pieces_mission where id=p_piece and auteur=auth.uid();
 if not found then raise exception 'Document non autorisé' using errcode='42501';end if;
 -- Same scoped client/devis; lock the scope to serialize concurrent title replacements.
 perform 1 from private.hc_documents_client_scope_v168 s where s.client_id=oldp.client_id and s.expire_le>clock_timestamp() for update;
 if not found then raise exception 'Dossier non autorisé' using errcode='42501';end if;
 select * into oldp from public.pieces_mission where id=p_piece and auteur=auth.uid() for update;
 if not found then raise exception 'Document non autorisé' using errcode='42501';end if;
 select * into d from private.hc_titre_mail_contexte_v406(p_piece);
 if not found then raise exception 'La version ne peut plus être corrigée' using errcode='42501';end if;
 if p_chemin is null or p_chemin not like d.client_id::text||'/'||auth.uid()::text||'/%' or p_chemin=oldp.chemin or not exists(select 1 from storage.objects o join storage.buckets b on b.id=o.bucket_id where o.bucket_id='pieces-missions' and o.name=p_chemin and b.public is false and o.owner_id=auth.uid()::text) then raise exception 'Fichier privé non autorisé' using errcode='42501';end if;
 if exists(select 1 from public.pieces_mission p where p.chemin=p_chemin) then raise exception 'Fichier déjà utilisé' using errcode='42501';end if;
 insert into public.pieces_mission(client_id,mission_id,nom,chemin,auteur_role,categorie,partage_partenaire,partage_client,obligatoire,libelle,remplace_piece_id)
 values(d.client_id,null,p_nom,p_chemin,'Client','document',false,true,oldp.obligatoire,d.libelle,oldp.id) returning id into pid;
 perform private.hc_documents_client_associer_v168(d.client_id,d.vehicule_id,d.lot,pid);
 if not exists(select 1 from private.hc_documents_client_etat_v168(d.client_id) x where x.vehicule_id=d.vehicule_id and x.lot=d.lot and x.piece_id=pid and x.etat='recu_a_verifier') then raise exception 'Correction non confirmée';end if;
 return pid;
end $$;
revoke all on function public.hc_titre_mail_corriger_v406(uuid,text,text) from public,anon,authenticated;
grant execute on function public.hc_titre_mail_corriger_v406(uuid,text,text) to authenticated;

-- Preserve the ordinary upload flow; the same scoped lock serializes direct and ordinary correction.
create or replace function public.hc_documents_client_deposer_v168(p_client_id uuid,p_vehicule_id uuid,p_lot text,p_nom text,p_chemin text)
returns uuid language plpgsql security definer set search_path='' as $$
declare c record; pid uuid; old_id uuid; old_state text;
begin
 if auth.uid() is null or not exists(select 1 from public.clients x where x.id=p_client_id and x.auth_user_id=auth.uid()) then raise exception 'Dossier non autorisé';end if;
 perform 1 from private.hc_documents_client_scope_v168 s where s.client_id=p_client_id and s.expire_le>clock_timestamp() for update;
 if not found then raise exception 'Dossier non autorisé';end if;
 select * into c from private.hc_documents_client_contexte_v168(p_client_id) x where x.vehicule_id=p_vehicule_id and x.lot=p_lot and x.compte=auth.uid();
 if not found then raise exception 'Véhicule ou devis non éligible';end if;
 if p_nom is null or length(btrim(p_nom)) not between 1 and 180 then raise exception 'Nom de fichier invalide';end if;
 select p.id,p.etat into old_id,old_state from private.hc_documents_client_titres_v168 t join public.pieces_mission p on p.id=t.piece_id where t.devis_id=c.devis_id and t.version=c.version and t.vehicule_id=c.vehicule_id and t.lot=c.lot and t.identite=c.identite order by t.cree_le desc,t.id desc limit 1;
 if old_state='a_corriger' then return public.hc_titre_mail_corriger_v406(old_id,p_nom,p_chemin);end if;
 insert into public.pieces_mission(client_id,mission_id,nom,chemin,auteur_role,categorie,partage_partenaire,partage_client,obligatoire,libelle)
 values(p_client_id,null,p_nom,p_chemin,'Client','document',false,true,false,c.libelle) returning id into pid;
 perform private.hc_documents_client_associer_v168(p_client_id,p_vehicule_id,p_lot,pid);
 return pid;
end $$;
