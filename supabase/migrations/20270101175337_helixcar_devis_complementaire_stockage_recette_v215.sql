-- Devis complémentaire de recette distinct; le devis initial n'est jamais réédité.
CREATE TABLE private.hc_stockage_avenants_v215(
 prolongation_id uuid PRIMARY KEY REFERENCES private.hc_stockage_prolongations_v1(id),
 client_id uuid NOT NULL REFERENCES public.clients(id),devis_id uuid NOT NULL REFERENCES public.devis(id),
 reference text UNIQUE NOT NULL,version integer NOT NULL DEFAULT 1,snapshot jsonb NOT NULL,empreinte text NOT NULL,
 cree_le timestamptz NOT NULL DEFAULT now(),valable_jusqua timestamptz NOT NULL,
 accepte_le timestamptz,accepte_par uuid,
 CHECK((accepte_le IS NULL AND accepte_par IS NULL) OR (accepte_le IS NOT NULL AND accepte_par IS NOT NULL))
);
ALTER TABLE private.hc_stockage_avenants_v215 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.hc_stockage_avenants_v215 FROM public,anon,authenticated,service_role;

CREATE FUNCTION private.hc_stockage_avenant_creer_v215() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE c public.clients%rowtype; d public.devis%rowtype; v public.vehicules%rowtype; ref text; no int; snap jsonb; validite timestamptz;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM private.hc_stockage_prolongation_scope_v1 WHERE client_id=new.client_id AND devis_id=new.devis_id AND expire_at>now() AND projection_autorisee)
 OR private.hc_mode_paiement_devis(new.devis_id) IS DISTINCT FROM 'recette' THEN RETURN new;END IF;
 SELECT * INTO c FROM public.clients WHERE id=new.client_id;
 SELECT * INTO d FROM public.devis WHERE id=new.devis_id AND client_id=new.client_id;
 SELECT * INTO v FROM public.vehicules WHERE id=new.vehicule AND dossier_id=new.client_id;
 IF c.id IS NULL OR d.id IS NULL OR v.id IS NULL OR c.email !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$' THEN RETURN new; END IF;
 SELECT count(*)+1 INTO no FROM private.hc_stockage_avenants_v215 WHERE devis_id=d.id;
 ref:=d.reference||'-C'||lpad(no::text,2,'0');
 validite:=least(now()+interval '24 hours',(new.date_apres::text||' '||new.heure_apres)::timestamp AT TIME ZONE 'Europe/Paris');
 snap:=jsonb_build_object('reference',ref,'devis_initial',d.reference,'dossier',c.numero_client,'prenom',split_part(btrim(coalesce(c.prenom,'')),' ',1),
 'vehicule',v.marque_modele,'immatriculation',v.immatriculation,'depot',c.stockage_date_debut,'heure_depot',left(c.stockage_heure_entree::text,5),
 'ancienne',new.date_avant,'heure_ancienne',new.heure_avant,'nouvelle',new.date_apres,'heure_nouvelle',new.heure_apres,
 'montant_centimes',new.montant_centimes,'devise','EUR','valable_jusqua',validite,'recette',true,
 'conditions','Le devis initial reste inchangé. Le supplément TTC concerne uniquement la prolongation. La nouvelle date n’est effective qu’après acceptation du devis complémentaire, confirmation du paiement du supplément et validation du créneau et de la couverture par HelixCar.');
 INSERT INTO private.hc_stockage_avenants_v215(prolongation_id,client_id,devis_id,reference,snapshot,empreinte,valable_jusqua)
 VALUES(new.id,c.id,d.id,ref,snap,md5(snap::text),validite) ON CONFLICT(prolongation_id) DO NOTHING;
 RETURN new;
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_avenant_creer_v215() FROM public,anon,authenticated,service_role;
CREATE TRIGGER hc_stockage_avenant_creation_v215 AFTER INSERT ON private.hc_stockage_prolongations_v1 FOR EACH ROW EXECUTE FUNCTION private.hc_stockage_avenant_creer_v215();

CREATE FUNCTION public.hc_stockage_avenant_lire_v215(p_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE q private.hc_stockage_avenants_v215%rowtype;
BEGIN
 SELECT * INTO q FROM private.hc_stockage_avenants_v215 WHERE prolongation_id=p_id;
 IF NOT FOUND OR auth.uid() IS NULL OR (public.est_admin() IS DISTINCT FROM true AND NOT EXISTS(SELECT 1 FROM public.clients WHERE id=q.client_id AND auth_user_id=auth.uid()))
 THEN RETURN jsonb_build_object('code','NON_DISPONIBLE'); END IF;
 RETURN jsonb_build_object('code','OK','snapshot',q.snapshot,'empreinte',q.empreinte,'version',q.version,'accepte_le',q.accepte_le,'valable_jusqua',q.valable_jusqua);
END $$;

CREATE FUNCTION public.hc_stockage_avenant_accepter_v215(p_id uuid,p_hash text,p_version integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE q private.hc_stockage_avenants_v215%rowtype;p private.hc_stockage_prolongations_v1%rowtype;r jsonb;
BEGIN
 SELECT * INTO q FROM private.hc_stockage_avenants_v215 WHERE prolongation_id=p_id;
 IF NOT FOUND OR auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.clients WHERE id=q.client_id AND auth_user_id=auth.uid())
 THEN RAISE EXCEPTION 'Accès interdit' USING errcode='42501';END IF;
 PERFORM 1 FROM public.clients WHERE id=q.client_id FOR UPDATE;
 SELECT * INTO q FROM private.hc_stockage_avenants_v215 WHERE prolongation_id=p_id FOR UPDATE;
 SELECT * INTO p FROM private.hc_stockage_prolongations_v1 WHERE id=p_id;
 IF q.empreinte IS DISTINCT FROM p_hash OR q.version IS DISTINCT FROM p_version THEN RETURN jsonb_build_object('code','DEVIS_COMPLEMENTAIRE_A_RECONTROLER');END IF;
 IF q.accepte_le IS NOT NULL THEN RETURN jsonb_build_object('code','DEJA_ENREGISTREE'); END IF;
 IF q.valable_jusqua<=clock_timestamp() THEN RETURN jsonb_build_object('code','DEVIS_COMPLEMENTAIRE_EXPIRE');END IF;
 -- L'écriture et l'accord métier sont atomiques. Le refus de l'accord annule ce sous-bloc.
 BEGIN
  UPDATE private.hc_stockage_avenants_v215 SET accepte_le=clock_timestamp(),accepte_par=auth.uid() WHERE prolongation_id=p_id;
  r:=public.hc_stockage_prolongation_decider_v1(p_id,'acceptee',p.version_texte,p.empreinte);
  IF r->>'code' IS DISTINCT FROM 'DECISION_ENREGISTREE' THEN RAISE EXCEPTION 'ACCORD_REFUSE';END IF;
 EXCEPTION WHEN raise_exception THEN RETURN coalesce(r,jsonb_build_object('code','DEVIS_COMPLEMENTAIRE_A_RECONTROLER')); END;
 RETURN r;
END $$;
REVOKE ALL ON FUNCTION public.hc_stockage_avenant_lire_v215(uuid),public.hc_stockage_avenant_accepter_v215(uuid,text,integer) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.hc_stockage_avenant_lire_v215(uuid),public.hc_stockage_avenant_accepter_v215(uuid,text,integer) TO authenticated;
CREATE OR REPLACE FUNCTION public.hc_stockage_prolongation_decider_v1(p_id uuid,p_decision text,p_version_texte text,p_empreinte text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare p private.hc_stockage_prolongations_v1%rowtype; ctx jsonb; etat text;
begin
 select * into p from private.hc_stockage_prolongations_v1 where id=p_id;
 if auth.uid() is null or not found or not exists(select 1 from public.clients c where c.id=p.client_id and c.auth_user_id=auth.uid()) then
 raise exception 'Compte client requis' using errcode='42501';end if;
 perform 1 from public.clients where id=p.client_id for update;
 IF p_decision='acceptee' AND EXISTS(SELECT 1 FROM private.hc_stockage_avenants_v215 WHERE prolongation_id=p.id) AND NOT EXISTS(SELECT 1 FROM private.hc_stockage_avenants_v215 WHERE prolongation_id=p.id AND accepte_le IS NOT NULL AND accepte_par=auth.uid()) THEN RETURN jsonb_build_object('code','DEVIS_COMPLEMENTAIRE_REQUIS'); END IF;
 ctx:=private.hc_stockage_prolongation_contexte_v1(p.client_id);
 if ctx->>'code' is distinct from 'OK' or ctx->>'scope_ouvert' is distinct from 'true' or ctx->>'devis_id' is distinct from p.devis_id::text or
 ctx->>'empreinte' is distinct from p.empreinte or p_empreinte is distinct from p.empreinte or p_version_texte is distinct from p.version_texte
 or p_decision is null or p_decision not in ('acceptee','refusee') then return jsonb_build_object('code','PROPOSITION_A_RECONTROLER');end if;
 etat:=private.hc_stockage_prolongation_etat_v1(p.id);
 if etat=p_decision then return jsonb_build_object('code','DEJA_ENREGISTREE');end if;
 if etat<>'proposee' or p.date_avant is distinct from (ctx->>'date_fin')::date or p.heure_avant is distinct from ctx->>'heure_fin'
 or (p.date_apres::text||' '||p.heure_apres)::timestamp at time zone 'Europe/Paris'<=now() then return jsonb_build_object('code','PROPOSITION_CADUQUE');end if;
 insert into private.hc_stockage_prolongation_decisions_v1(prolongation_id,decision,auteur) values(p.id,p_decision,auth.uid());
 return jsonb_build_object('code','DECISION_ENREGISTREE','etat',p_decision);
end $$;
revoke all on function public.hc_stockage_prolongation_decider_v1(uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.hc_stockage_prolongation_decider_v1(uuid,text,text,text) to authenticated;


CREATE OR REPLACE FUNCTION private.hc_stockage_prolongation_pay_context_v213(p_uid uuid,p_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p private.hc_stockage_prolongations_v1%rowtype;c public.clients%rowtype;x jsonb;
BEGIN
 SELECT * INTO p FROM private.hc_stockage_prolongations_v1 WHERE id=p_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','NON_AUTORISE');END IF;
 SELECT * INTO c FROM public.clients WHERE id=p.client_id AND auth_user_id=p_uid FOR UPDATE;
 IF NOT FOUND OR c.email !~* '^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$'
 OR private.hc_mode_paiement_devis(p.devis_id) IS DISTINCT FROM 'recette' THEN RETURN jsonb_build_object('code','NON_AUTORISE');END IF;
 x:=private.hc_stockage_prolongation_contexte_v1(p.client_id);
 IF x->>'code' IS DISTINCT FROM 'OK' OR x->>'scope_ouvert' IS DISTINCT FROM 'true' OR x->>'projection_autorisee' IS DISTINCT FROM 'true'
 OR x->>'empreinte' IS DISTINCT FROM p.empreinte OR x->>'date_fin' IS DISTINCT FROM p.date_avant::text OR x->>'heure_fin' IS DISTINCT FROM p.heure_avant
 OR private.hc_stockage_prolongation_etat_v1(p.id) IS DISTINCT FROM 'acceptee' OR p.montant_centimes<=0
 OR (p.date_apres::text||' '||p.heure_apres)::timestamp AT TIME ZONE 'Europe/Paris'<=clock_timestamp()
 THEN RETURN jsonb_build_object('code','DOSSIER_A_RECONTROLER');END IF;
 IF NOT EXISTS(SELECT 1 FROM private.hc_stockage_avenants_v215 q WHERE q.prolongation_id=p.id AND q.accepte_le IS NOT NULL AND q.accepte_par=p_uid AND q.valable_jusqua>clock_timestamp()) THEN RETURN jsonb_build_object('code','DEVIS_COMPLEMENTAIRE_REQUIS'); END IF;
 RETURN jsonb_build_object('code','OK','id',p.id,'client_id',p.client_id,'devis_id',p.devis_id,'email',c.email,'montant',p.montant_centimes);
END $$;
REVOKE ALL ON FUNCTION private.hc_stockage_prolongation_pay_context_v213(uuid,uuid) FROM public,anon,authenticated,service_role;

