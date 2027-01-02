DO $lot226$
DECLARE jid bigint;
BEGIN
 IF EXISTS(SELECT 1 FROM private.hc_stockage_lot_scope_v226) OR EXISTS(SELECT 1 FROM private.hc_stockage_lot_retrait_mails_v226) THEN RAISE EXCEPTION 'Scope ou file lot non vide'; END IF;
 SELECT jobid INTO jid FROM cron.job WHERE jobname='hc-stockage-avenant-mail-v216' AND schedule='* * * * *' AND active
 AND command='select private.hc_stockage_avenant_mail_pump_v216(),private.hc_stockage_prolongation_mail_pump_v217(),private.hc_stockage_retrait_mail_pump_v221()';
 IF jid IS NULL THEN RAISE EXCEPTION 'Job QA attendu introuvable'; END IF;
 PERFORM cron.alter_job(jid,command:='select private.hc_stockage_avenant_mail_pump_v216(),private.hc_stockage_prolongation_mail_pump_v217(),private.hc_stockage_retrait_mail_pump_v221(),private.hc_stockage_lot_retrait_mail_pump_v226()');
END $lot226$;