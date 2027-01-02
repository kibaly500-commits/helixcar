-- Scope recette seulement; activation générale explicitement désactivée.
create table private.hc_stockage_zone_config_v155(id boolean primary key default true check(id),general_actif boolean not null default false);
insert into private.hc_stockage_zone_config_v155 values(true,false);
create table private.hc_stockage_zone_scope_v155(email text primary key check(email=lower(email)),expire_at timestamptz not null);
alter table private.hc_stockage_zone_config_v155 enable row level security;
alter table private.hc_stockage_zone_scope_v155 enable row level security;
revoke all on private.hc_stockage_zone_config_v155,private.hc_stockage_zone_scope_v155 from public,anon,authenticated;
create function private.hc_stockage_zone_garde_v155() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='UPDATE' and new.type_service is not distinct from old.type_service and new.stockage_code_postal is not distinct from old.stockage_code_postal and new.stockage_ville is not distinct from old.stockage_ville then return new; end if;
 if coalesce(new.type_service,'') not in ('stockage','convoyage_stockage') and new.stockage_code_postal is null and new.stockage_ville is null then return new; end if;
 if not exists(select 1 from private.hc_stockage_zone_config_v155 where id=true and general_actif)
 and not exists(select 1 from private.hc_stockage_zone_scope_v155 where email=lower(btrim(coalesce(new.email,''))) and expire_at>now()) then return new; end if;
 if coalesce(btrim(new.stockage_code_postal),'') !~ '^(75|77|78|91|92|93|94|95)[0-9]{3}$' or nullif(btrim(coalesce(new.stockage_ville,'')),'') is null then
  raise exception 'STOCKAGE_IDF_UNIQUEMENT' using errcode='22023';
 end if;
 return new;
end $$;
revoke all on function private.hc_stockage_zone_garde_v155() from public,anon,authenticated;
create trigger hc_stockage_zone_v155 before insert or update of type_service,stockage_code_postal,stockage_ville on public.clients for each row execute function private.hc_stockage_zone_garde_v155();