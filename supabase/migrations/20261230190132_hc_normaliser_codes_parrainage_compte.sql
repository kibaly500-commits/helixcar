-- Canonical personal referral code. Legacy four-digit inputs remain compatible.
-- No discount logic, invitation tokens, invoices or client identifiers are changed.
set local lock_timeout = '5s';
lock table public.clients in share row exclusive mode;

do $$
begin
  if exists (
    select 1 from public.clients where code_parrainage is not null
      and code_parrainage !~ '^(HC)?[0-9]{4}$'
  ) then raise exception 'Unexpected personal referral code format'; end if;
  if exists (
    select 1 from public.clients where code_parrainage is not null
    group by case when code_parrainage ~ '^[0-9]{4}$' then 'HC'||code_parrainage else code_parrainage end
    having count(*) > 1
  ) then raise exception 'Canonical personal referral code collision'; end if;
end $$;

create or replace function private.hc_normaliser_code_parrainage_compte()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if new.code_parrainage is not null then
    new.code_parrainage := upper(btrim(new.code_parrainage));
    if new.code_parrainage ~ '^[0-9]{4}$' then
      new.code_parrainage := 'HC' || new.code_parrainage;
    end if;
    if new.code_parrainage !~ '^HC[0-9]{4}$' then
      raise exception using errcode = '23514', message = 'HC_CODE_PARRAINAGE_FORMAT';
    end if;
  end if;
  if new.parraine_par ~ '^[0-9]{4}$' then
    new.parraine_par := 'HC' || new.parraine_par;
  elsif upper(btrim(new.parraine_par)) ~ '^HC[0-9]{4}$' then
    new.parraine_par := upper(btrim(new.parraine_par));
  end if;
  return new;
end $$;
revoke all on function private.hc_normaliser_code_parrainage_compte() from public, anon, authenticated;
create trigger hc_normaliser_code_parrainage_compte
before insert or update of code_parrainage, parraine_par on public.clients
for each row execute function private.hc_normaliser_code_parrainage_compte();

update public.clients set code_parrainage = 'HC'||code_parrainage
where code_parrainage ~ '^[0-9]{4}$';

alter table public.clients add constraint clients_code_parrainage_format_check
check (code_parrainage is null or code_parrainage ~ '^HC[0-9]{4}$');
