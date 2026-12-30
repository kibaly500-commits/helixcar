-- RECETTE LOCALE UNIQUEMENT. Aucun branchement à public.missions/factures.
-- Entrées fictives : l'intégration devra lire un instantané serveur verrouillé
-- au moment de la transition réelle de la mission, et non le navigateur.
create schema hc_annulation_recette;
set search_path = hc_annulation_recette, public;
create table configuration (
  id boolean primary key default true check(id),
  simulation boolean not null default false,
  effets_financiers_reels boolean not null default false check(not effets_financiers_reels)
);
insert into configuration default values;
create table dossier(
  affectation_id text primary key,
  evenement_id text unique not null,
  mission_ref text not null,
  partenaire_id text not null,
  metier text not null check(metier='convoyage'),
  planning_version integer not null check(planning_version>0),
  debut timestamptz not null,
  accepte_le timestamptz not null,
  annule_le timestamptz not null,
  initiateur text not null check(initiateur in ('client','helixcar','convoyeur')),
  brut bigint not null check(brut between 1 and 1000000000),
  contrat_version text,
  regle_explicite boolean not null,
  etat text not null,
  proposition bigint check(proposition between 0 and brut),
  sens text check(sens in ('vers_convoyeur','vers_helixcar')),
  preuve_ref text, -- référence opaque : pas de lien public ni contenu
  motif text,
  decision_motif text,
  contestation text,
  simulation_eligible boolean not null default false,
  check(accepte_le<=annule_le),
  check (not simulation_eligible or (etat='dette_validee_simulation' and sens='vers_helixcar'))
);
create table journal(
  seq bigint generated always as identity primary key,
  affectation_id text not null references dossier,
  action text not null,
  acteur text not null,
  date_action timestamptz not null default now()
);
create table compensation_simulee(
  affectation_id text not null references dossier,
  reglement_id text not null,
  brut bigint not null check(brut>0),
  reglement_net bigint not null check(reglement_net>=0),
  imputation bigint not null check(imputation>=0),
  reste bigint not null check(reste>=0),
  primary key(affectation_id,reglement_id),
  unique(reglement_id),
  check(brut=reglement_net+imputation)
);
-- Aucun appel de ces fonctions n'est exposé à un navigateur : couche locale.
create function exige_simulation() returns void language plpgsql as $$
begin
  if not (select simulation from configuration where id) then
    raise exception 'prototype désactivé';
  end if;
end $$;
create function enregistre_annulation(
  a text,e text,ref text,p text,met text,ver integer,version_courante integer,
  debut timestamptz,accepte timestamptz,annule timestamptz,qui text,
  brut bigint,contrat text,explicite boolean
) returns text language plpgsql as $$
declare d dossier%rowtype; et text; prop bigint; direction text;
begin
  perform exige_simulation();
  if met <> 'convoyage' then return 'hors_perimetre'; end if;
  if ver<>version_courante then return 'planning_obsolete'; end if;
  select * into d from dossier where affectation_id=a;
  if found then
    if d.evenement_id=e then
      if (d.mission_ref,d.partenaire_id,d.planning_version,d.debut,d.accepte_le,d.annule_le,d.initiateur,d.brut,d.contrat_version,d.regle_explicite)
       is distinct from (ref,p,ver,debut,accepte,annule,qui,brut,contrat,explicite) then
       raise exception 'conflit de rejeu';
      end if;
      return 'deja_enregistre';
    end if;
    return 'annulation_deja_enregistree';
  end if;
  if annule>=debut or accepte>=debut or annule<accepte then et:='examen_exception';
  elsif qui='convoyeur' and annule < debut-interval '24 hours' then et:='sans_indemnite';
  elsif qui='convoyeur' then
    -- Une urgence permet le désistement immédiat; pièce encore attendue.
    et:='justificatif_attendu';
  elsif qui in ('helixcar','client') and annule>debut-interval '24 hours' then
    et:='indemnite_convoyeur_a_preparer'; direction:='vers_convoyeur';
    prop:=round(brut::numeric*80/100);
  elsif qui in ('helixcar','client') and annule>=debut-interval '48 hours' then
    et:='indemnite_convoyeur_a_preparer'; direction:='vers_convoyeur';
    prop:=round(brut::numeric*40/100);
  elsif qui in ('helixcar','client') then et:='sans_indemnite';
  else raise exception 'initiateur invalide'; end if;
  -- Contrat non validé, règle jamais présentée ou attribution tardive non explicitée :
  -- on collecte le justificatif mais aucune indemnité juridiquement exigible.
  if prop is not null and (not coalesce(explicite,false) or nullif(btrim(contrat),'') is null) then
     et:='examen_exception'; prop:=null; direction:=null;
  end if;
  insert into dossier(affectation_id,evenement_id,mission_ref,partenaire_id,metier,planning_version,debut,accepte_le,annule_le,initiateur,brut,contrat_version,regle_explicite,etat,proposition,sens)
  values(a,e,ref,p,met,ver,debut,accepte,annule,qui,brut,contrat,explicite,et,prop,direction)
  on conflict (affectation_id) do nothing;
  if not found then return 'annulation_deja_enregistree'; end if;
  insert into journal(affectation_id,action,acteur) values(a,et,qui);
  return et;
end $$;
create function soumet_justificatif(a text,partenaire text,raison text,preuve text) returns void language plpgsql as $$
begin
  perform exige_simulation();
  if nullif(btrim(raison),'') is null or nullif(btrim(preuve),'') is null then raise exception 'motif et justificatif requis'; end if;
  update dossier set preuve_ref=preuve,motif=raison,etat='a_examiner'
    where affectation_id=a and partenaire_id=partenaire and etat='justificatif_attendu';
  if not found then raise exception 'dossier non accessible'; end if;
  insert into journal(affectation_id,action,acteur) values(a,'justificatif_depose',partenaire);
end $$;
create function decision_admin(a text,accepte boolean,raison text) returns text language plpgsql as $$
declare d dossier%rowtype; et text;
begin
  perform exige_simulation();
  if nullif(btrim(raison),'') is null then raise exception 'motif de décision obligatoire'; end if;
  select * into strict d from dossier where affectation_id=a for update;
  if d.etat<>'a_examiner' then raise exception 'dossier non examinable'; end if;
  if accepte then et:='justifie';
  elsif not d.regle_explicite or nullif(btrim(d.contrat_version),'') is null then et:='examen_exception';
  else et:='indemnite_helixcar_proposee'; end if;
  update dossier set etat=et,decision_motif=raison,
    sens=case when et='indemnite_helixcar_proposee' then 'vers_helixcar' end,
    proposition=case when et='indemnite_helixcar_proposee' then brut end
    where affectation_id=a;
  insert into journal(affectation_id,action,acteur) values(a,et,'admin_recette');
  return et;
end $$;
create function conteste(a text,p text,raison text) returns void language plpgsql as $$
begin
  perform exige_simulation();
  if nullif(btrim(raison),'') is null then raise exception 'motif obligatoire'; end if;
  update dossier set etat='contestee',contestation=raison,simulation_eligible=false
   where affectation_id=a and partenaire_id=p and etat in ('indemnite_helixcar_proposee','dette_validee_simulation');
  if not found then raise exception 'contestation non accessible'; end if;
  insert into journal(affectation_id,action,acteur) values(a,'contestee',p);
end $$;
-- Conditions fictives uniquement; aucune fonction réelle de mise en dette
-- ni appel vers paiement/facturation. Un litige bloque toujours.
create function valide_dette_fictive(a text, certaine boolean, liquide boolean, exigible boolean, delai_ecoule boolean, non_contestee boolean) returns void language plpgsql as $$
begin
  perform exige_simulation();
  if (certaine and liquide and exigible and delai_ecoule and non_contestee) is not true then raise exception 'conditions non réunies'; end if;
  update dossier set etat='dette_validee_simulation',simulation_eligible=true
  where affectation_id=a and etat='indemnite_helixcar_proposee' and contestation is null;
  if not found then raise exception 'proposition non validable'; end if;
  insert into journal(affectation_id,action,acteur) values(a,'dette_fictive_validee','admin_recette');
end $$;
create function impute_fictif(a text,r text,montant bigint) returns compensation_simulee language plpgsql as $$
declare d dossier%rowtype; s compensation_simulee%rowtype; reste bigint; imputation bigint;
begin
  perform exige_simulation();
  if montant<=0 then raise exception 'règlement invalide'; end if;
  select * into strict d from dossier where affectation_id=a for update;
  select * into s from compensation_simulee where reglement_id=r;
  if found then
    if s.affectation_id<>a or s.brut<>montant then raise exception 'conflit de rejeu'; end if;
    return s;
  end if;
  if not d.simulation_eligible or d.etat<>'dette_validee_simulation' then raise exception 'compensation bloquée'; end if;
  select greatest(d.proposition-coalesce(sum(c.imputation),0),0) into reste from compensation_simulee c where c.affectation_id=a;
  imputation:=least(montant,reste);
  insert into compensation_simulee values(a,r,montant,montant-imputation,imputation,reste-imputation) returning * into s;
  insert into journal(affectation_id,action,acteur) values(a,'compensation_fictive','admin_recette');
  return s;
end $$;
revoke all on schema hc_annulation_recette from public;
revoke all on all tables in schema hc_annulation_recette from public;
revoke all on all functions in schema hc_annulation_recette from public;
