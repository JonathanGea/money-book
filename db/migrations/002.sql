alter table plans add column if not exists pause_daily boolean not null default false;
create table if not exists valuations (
 account text references accounts, on_date date, value numeric not null check(value>=0), units numeric check(units>=0),
 verified boolean not null default false, primary key(account,on_date)
);
revoke all on valuations from public;
insert into accounts(id,name,kind) values ('capital', 'Capital gains', 'system') on conflict do nothing;
create or replace view postings as
 select id,on_date,debit account,amount delta from journals union all
 select id,on_date,credit,-amount from journals union all
 select id,on_date,credit,amount-(details->>'cost_basis')::numeric
 from journals where kind='investment_sell' and details ? 'cost_basis' union all
 select id,on_date,'capital', (details->>'cost_basis')::numeric-amount
 from journals where kind='investment_sell' and details ? 'cost_basis';
create or replace view investment_returns as
 select credit as account,
 sum(amount-(details->>'cost_basis')::numeric) realized
 from journals
 where kind='investment_sell' and details ? 'cost_basis' and on_date <= (now() at time zone 'Asia/Jakarta')::date
 group by credit;
revoke all on investment_returns from public;
alter table accounts add column if not exists statement_day integer check(statement_day between 1 and 31);
alter table accounts add column if not exists due_day integer check(due_day between 1 and 31);
create or replace view account_balances as
 select a.id,a.name,a.kind,a.archived,a.credit_limit,
 coalesce(sum(p.delta) filter(where p.on_date <= (now() at time zone 'Asia/Jakarta')::date),0) balance,
 a.statement_day,a.due_day
 from accounts a left join postings p on p.account=a.id where a.kind<>'system' group by a.id;
