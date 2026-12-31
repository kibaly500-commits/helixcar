-- CANDIDAT DE RECETTE V104 — ne pas installer ni planifier avant tests SQL.
-- Renouvellement annuel distinct de l’expiration individuelle d’un document.
-- Le moteur de production et le calendrier général restent inchangés.
create table private.hc_renewal_mail_proofs_v104(
 partenaire_id uuid not null, campagne integer not null,
 template_id text not null check(template_id in ('renewal_open','renewal_mid','renewal_final','renewal_overdue')),
 empreinte text not null, observe_le timestamptz not null default clock_timestamp(),
 primary key(partenaire_id,campagne,template_id)
);
alter table private.hc_renewal_mail_proofs_v104 enable row level security;
revoke all on private.hc_renewal_mail_proofs_v104 from public,anon,authenticated,service_role;

create or replace function private.hc_renewal_mail_current_v104(p_pid uuid,p_day date)
returns jsonb language sql stable security definer set search_path to '' as $$
 with etat as (
  select private.hc_renouvellement_etat(p_pid,null,p_day) d,
   case when extract(month from p_day)=12 and extract(day from p_day)<15 then 'renewal_open'
        when extract(month from p_day)=12 and extract(day from p_day)<28 then 'renewal_mid'
        when extract(month from p_day)=12 then 'renewal_final'
        when extract(month from p_day)=1 and extract(day from p_day)<=7 then 'renewal_overdue' end t
  from private.hc_renouvellement_recette r join public.convoyeurs c on c.id=r.partenaire_id
  join auth.users u on u.id=c.auth_user_id
  where r.partenaire_id=p_pid and r.actif and r.origine='recette' and c.statut='actif' and c.bloque is false
    and u.email_confirmed_at is not null and u.deleted_at is null
 ), pieces as (
  select d,t,(select coalesce(jsonb_agg(jsonb_build_object('code',x->>'code','etat',x->>'etat','id',x->>'id')
                         order by x->>'code'),'[]'::jsonb)
              from jsonb_array_elements(coalesce(d->'pieces','[]'::jsonb)) x
              where x->>'etat' in ('a_transmettre','a_corriger')) m
  from etat where d->>'active'='true' and t is not null and (d->>'manquant')::int>0
 )
 select jsonb_build_object('template',t,'campagne',(d->>'annee')::int,'annee_concernee',(d->>'annee')::int+1,
   'echeance',make_date((d->>'annee')::int,12,31),'manquant',jsonb_array_length(m),
   'empreinte',md5(jsonb_build_object('campagne',d->>'annee','template',t,'pieces',m)::text))
 from pieces where jsonb_array_length(m)>0
$$;
revoke all on function private.hc_renewal_mail_current_v104(uuid,date) from public,anon,authenticated,service_role;

create or replace function private.hc_renewal_mail_proof_v104(p_pid uuid,p_campaign integer,p_template text)
returns boolean language sql stable security definer set search_path to '' as $$
 select exists(
  select 1 from private.hc_renewal_mail_proofs_v104 p
  cross join lateral (select private.hc_renewal_mail_current_v104(p_pid,(clock_timestamp() at time zone 'Europe/Paris')::date) d) x
  where p.partenaire_id=p_pid and p.campagne=p_campaign and p.template_id=p_template
    and x.d->>'template'=p_template and (x.d->>'campagne')::int=p_campaign
    and p.empreinte=x.d->>'empreinte'
    and exists(select 1 from private.hc_mail_source_config_v71 where singleton and mode='recette')
    and exists(select 1 from private.hc_mail_source_scope_v71 s where s.kind='partenaire' and s.entity_id=p_pid)
 );
$$;
revoke all on function private.hc_renewal_mail_proof_v104(uuid,integer,text) from public,anon,authenticated,service_role;

-- Fonction privée, sans date fournie par le navigateur ; scope et cohorte
-- exacte préalables obligatoires. Aucun appel de transport ni cron ajouté.
create or replace function private.hc_renewal_mail_observe_v104()
returns integer language plpgsql security definer set search_path to '' as $$
declare rec record; d jsonb; inserted integer; count_new integer:=0; jour date:=(clock_timestamp() at time zone 'Europe/Paris')::date;
begin
 if not exists(select 1 from private.hc_mail_source_config_v71 where singleton and mode='recette') then return 0;end if;
 for rec in select distinct c.source_id,c.template_id from private.hc_mail_qa_cohort_v77 c
   join private.hc_mail_qa_run_v72 r on r.id=c.run_id and not r.closed and r.started_at<=clock_timestamp() and clock_timestamp()<r.ends_at
   join private.hc_mail_source_scope_v71 s on s.kind='partenaire' and s.entity_id=c.source_id
   where c.source_table='convoyeurs' and c.recipient_role='partenaire'
     and c.template_id in ('renewal_open','renewal_mid','renewal_final','renewal_overdue')
     and c.declared_at>=r.started_at and c.declared_at<clock_timestamp()
 loop
   d:=private.hc_renewal_mail_current_v104(rec.source_id,jour);
   if d is null or d->>'template' is distinct from rec.template_id then continue;end if;
   insert into private.hc_renewal_mail_proofs_v104(partenaire_id,campagne,template_id,empreinte)
     values(rec.source_id,(d->>'campagne')::int,rec.template_id,d->>'empreinte') on conflict do nothing;
   get diagnostics inserted=row_count;
   if inserted=0 then continue;end if;
   perform private.hc_mail_source_append_v71(rec.template_id,'convoyeurs',rec.source_id,(d->>'campagne'), 'partenaire',null,rec.source_id,null,null,null,(d->>'campagne')::int);
   if not exists(select 1 from private.hc_mail_source_events_v71 e where e.source_table='convoyeurs' and e.source_id=rec.source_id
         and e.partenaire_id=rec.source_id and e.template_id=rec.template_id and e.recipient_role='partenaire'
         and e.source_version=(d->>'campagne')::int and e.mode='recette' and e.state='a_verifier') then
     raise exception 'Intention de renouvellement non enregistrée';
   end if;
   count_new:=count_new+1;
 end loop;
 return count_new;
end $$;
revoke all on function private.hc_renewal_mail_observe_v104() from public,anon,authenticated,service_role;

-- À installer seulement avec le changement de contrainte de cohorte QA
-- existante (34 -> 38, sans supprimer une valeur), vérifié sur l'état réel.
-- À intégrer à hc_mail_qa_proof_v72 après les règles générales de run,
-- scope, rôle partenaire actif et compte auth confirmé :
-- WHEN 'renewal_open','renewal_mid','renewal_final','renewal_overdue' THEN
--   ok:=e.source_table='convoyeurs' AND p.id=e.source_id AND e.recipient_role='partenaire'
--       AND private.hc_renewal_mail_proof_v104(p.id,e.source_version,e.template_id);
-- Les quatre nouvelles lignes du manifeste seront classe planifie, roles {partenaire}.
-- Le worker QA recevra toujours seulement des données synthétiques, sans adresse ou pièce réelle.
-- Test SQL local requis : compte ordinaire refusé, scope absent, délais futurs,
-- campagne d’année suivante, quatre jalons et rattrapage limité, document en examen/validé non relancé,
-- remplacement après queue => preuve invalide, double exécution => un seul événement,
-- fermeture scope => preuve invalide, statut bloqué => preuve invalide, anciennes preuves inchangées.
