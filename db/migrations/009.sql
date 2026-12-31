-- Investments record the actual cash paid or received, inclusive of the fees
-- that are separately disclosed. This avoids double posting those costs.
create or replace function journal_integrity()
returns trigger language plpgsql set search_path=pg_catalog,public,pg_temp as $$
declare dx text;
declare cx text;
declare aid text;
declare charges numeric;
declare k text;
begin
 select kind into dx from accounts where id=new.debit;
 select kind into cx from accounts where id=new.credit;
 if new.kind='card_payment' and (dx<>'credit' or cx not in ('bank','cash','wallet')) then
  raise exception using errcode='22023',message='Card payments move cash to a credit card account';
 end if;
 if (new.kind='arisan_contribution' and (dx<>'arisan' or cx not in ('bank','cash','wallet'))) or
    (new.kind='arisan_payout' and (cx<>'arisan' or dx not in ('bank','cash','wallet'))) then
  raise exception using errcode='22023',message='Choose a cash account and an arisan account';
 end if;
 if new.kind='investment_buy' and cx not in ('bank','cash','wallet') or
    new.kind='investment_sell' and dx not in ('bank','cash','wallet') then
  raise exception using errcode='22023',message='Choose a cash account for the trade settlement';
 end if;
 if new.kind in ('investment_buy','investment_sell','dividend','interest') then
  foreach k in array array['fees','taxes','units'] loop
   if nullif(new.details->>k,'') is not null and (new.details->>k) !~ '^[0-9]{1,18}(\.[0-9]{1,12})?$' then
    raise exception using errcode='22023',message='Enter an exact nonnegative amount for costs and units';
   end if;
  end loop;
  charges=coalesce(nullif(new.details->>'fees','')::numeric,0)+coalesce(nullif(new.details->>'taxes','')::numeric,0);
  if new.kind='investment_buy' and charges>new.amount then
   raise exception using errcode='22023',message='Investment costs cannot exceed cash paid';
  end if;
  aid=nullif(new.details->>'asset_account','');
  if aid is not null and not exists(select 1 from accounts where id=aid and kind='investment') then
   raise exception using errcode='22023',message='Select a tracked investment';
  end if;
 end if;
 if new.kind='investment_sell' then
  perform pg_advisory_xact_lock(hashtext('investment cost basis'),hashtext(new.credit));
  if (new.details->>'cost_basis')::numeric > coalesce((select sum(delta) from postings
     where account=new.credit and on_date<=new.on_date and id is distinct from new.id),0) then
   raise exception using errcode='22023',message='Cost basis sold exceeds the balance on that date';
  end if;
 end if;
 return new;
end $$;
drop trigger if exists journal_integrity_check on journals;
create trigger journal_integrity_check before insert or update on journals for each row execute function journal_integrity();

create or replace view investment_cash_returns as
 select a.asset_account account,
  sum(case when a.kind in ('dividend','interest') then a.amount else 0 end) investment_income,
  sum(coalesce(nullif(a.details->>'fees','')::numeric,0)+coalesce(nullif(a.details->>'taxes','')::numeric,0)) fees_and_taxes,
  sum(case when a.kind='investment_buy' then coalesce(nullif(a.details->>'units','')::numeric,0)
           when a.kind='investment_sell' then -coalesce(nullif(a.details->>'units','')::numeric,0) else 0 end) unit_delta
 from (select j.*, case when kind='investment_buy' then debit when kind='investment_sell' then credit else nullif(details->>'asset_account','') end asset_account from journals j) a
 where a.asset_account is not null and a.on_date<=(now() at time zone 'Asia/Jakarta')::date
 group by a.asset_account;
revoke all on investment_cash_returns from public;
revoke execute on function journal_integrity() from public;
do $$
declare role_name text;
begin
 foreach role_name in array array['anon','authenticated','service_role'] loop
  if exists(select 1 from pg_roles where rolname=role_name) then
   execute format('revoke all on public.investment_cash_returns from %I',role_name);
   execute format('revoke execute on function public.journal_integrity() from %I',role_name);
  end if;
 end loop;
end $$;
