-- A broker cash account remains cash, with an optional reporting link to the holding.
alter table accounts add column broker_for text references accounts;
alter table accounts add check (broker_for is null or (kind in ('cash','bank','wallet') and broker_for<>id));

create or replace view account_balances as
 select a.id,a.name,a.kind,a.archived,a.credit_limit,
 coalesce(sum(p.delta) filter(where p.on_date <= (now() at time zone 'Asia/Jakarta')::date),0) balance,
 a.statement_day,a.due_day,a.icon_key,a.broker_for
 from accounts a left join postings p on p.account=a.id where a.kind<>'system' group by a.id;

create function verify_broker_link() returns trigger language plpgsql set search_path=pg_catalog,public,pg_temp as $$
begin
 if new.broker_for is not null and not exists(select 1 from accounts where id=new.broker_for and kind='investment') then
  raise exception using errcode='22023',message='Choose a tracked portfolio for this broker cash account';
 end if;
 return new;
end $$;
create trigger verify_broker_link before insert or update of broker_for on accounts
 for each row execute function verify_broker_link();

-- Serialize basis-changing activity per holding. Review historical changes against
-- downstream sales rather than validating the edited line in isolation.
create function investment_cost_lock() returns trigger language plpgsql set search_path=pg_catalog,public,pg_temp as $$
declare ids text[];
declare asset text;
begin
 ids:=array[new.debit,new.credit];
 if tg_op='UPDATE' then ids:=ids||array[old.debit,old.credit];end if;
 for asset in select id from accounts where id=any(ids) and kind='investment' order by id loop
  perform pg_advisory_xact_lock(hashtext('investment cost basis'),hashtext(asset));
 end loop;
 return new;
end $$;
create trigger investment_cost_lock before insert or update on journals for each row execute function investment_cost_lock();

create function investment_check_history() returns trigger language plpgsql set search_path=pg_catalog,public,pg_temp as $$
declare ids text[];
declare asset text;
begin
 ids:=array[new.debit,new.credit];
 if tg_op='UPDATE' then ids:=ids||array[old.debit,old.credit];end if;
 for asset in select id from accounts where id=any(ids) and kind='investment' loop
  if exists(select 1 from (
       select sum(sum(delta)) over(order by on_date) basis from postings where account=asset group by on_date
      ) history where basis<0) then
   raise exception using errcode='22023',message='This transaction would leave a later investment sale without cost basis';
  end if;
 end loop;
 return new;
end $$;
create trigger investment_check_history after insert or update on journals for each row execute function investment_check_history();
revoke execute on function verify_broker_link(),investment_cost_lock(),investment_check_history() from public;
