DO $patch$
DECLARE def text; ancien text; nouveau text;
BEGIN
 SELECT pg_get_functiondef('private.enregistrer_edl_mission(uuid,text,uuid,jsonb)'::regprocedure) INTO def;
 ancien := $a$return jsonb_build_object('ok',true,'code','ENREGISTRE','id',eid,'statut',cible);$a$;
 nouveau := $b$return jsonb_build_object('ok',true,'code','ENREGISTRE','id',eid,'statut',cible,'notification_recette',coalesce(private.hc_mode_mission(m.id)='recette',false));$b$;
 IF (length(def)-length(replace(def,ancien,'')))/length(ancien)<>1 THEN RAISE EXCEPTION 'Contrat EDL divergent'; END IF;
 EXECUTE replace(def,ancien,nouveau);
END $patch$;
