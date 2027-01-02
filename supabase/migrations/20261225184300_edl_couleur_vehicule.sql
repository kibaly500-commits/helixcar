-- Conserver la couleur constatée sur chaque rapport, sans toucher aux
-- rapports historiques ni aux 19 photos, signatures, droits et transitions.
alter table public.etats_des_lieux add column if not exists couleur text;
do $migration$
declare
  def text;
  colonnes_anciennes constant text := 'vehicule_source_id,km,carburant,etat_general,observations';
  colonnes_nouvelles constant text := 'vehicule_source_id,km,carburant,couleur,etat_general,observations';
  valeurs_anciennes constant text := $a$v_km,p_payload->>'carburant',p_payload->>'etat_general'$a$;
  valeurs_nouvelles constant text := $b$v_km,p_payload->>'carburant',nullif(left(btrim(p_payload->>'couleur'),120),''),p_payload->>'etat_general'$b$;
begin
 select pg_get_functiondef('private.enregistrer_edl_mission(uuid,text,uuid,jsonb)'::regprocedure) into def;
 -- La migration ciblée recette V10 a pu être appliquée en premier sur la base de test.
 if position(colonnes_nouvelles in def)>0 and (position(valeurs_nouvelles in def)>0
 or (position('DETAIL_EDL_MANQUANT' in def)>0 and position($q$case when strict_edl then nullif(left(btrim(p_payload->>'couleur'),120),'') else null end$q$ in def)>0)) then return; end if;
 if (length(def)-length(replace(def,colonnes_anciennes,'')))/length(colonnes_anciennes)<>1
 or (length(def)-length(replace(def,valeurs_anciennes,'')))/length(valeurs_anciennes)<>1 then
  raise exception 'Insertion EDL inattendue : migration interrompue.';
 end if;
 execute replace(replace(def,colonnes_anciennes,colonnes_nouvelles),valeurs_anciennes,valeurs_nouvelles);
end $migration$;
