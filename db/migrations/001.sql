create table if not exists accounts (
 id text primary key, name text not null, kind text not null check (kind in ('cash','bank','wallet','credit','investment','arisan','system')),
 archived boolean not null default false, credit_limit numeric
);
insert into accounts(id,name,kind) values ('equity','Opening equity','system'),('income','Income','system'),('expense','Expense','system') on conflict do nothing;
create table if not exists categories (
 id text primary key, name text not null, parent text references categories, archived boolean not null default false
);
create table if not exists plans (
 id text primary key, name text not null, kind text not null check(kind in ('annual','event')), starts date not null, ends date not null check(ends>=starts), budget numeric not null check(budget>=0)
);
create table if not exists journals (
 id bigint generated always as identity primary key, source text not null, external_ref text not null, original jsonb not null, details jsonb not null, on_date date not null, kind text not null,
 debit text not null references accounts, credit text not null references accounts, amount numeric not null check(amount>0), category text references categories, plan text references plans, note text not null default '', revision integer not null default 1,
 unique(source, external_ref), check(debit<>credit)
);
create index if not exists journals_date on journals(on_date desc,id desc);
create index if not exists journals_category on journals(category,on_date);
create index if not exists journals_plan on journals(plan,on_date);
create index if not exists journals_debit on journals(debit,on_date);
create index if not exists journals_credit on journals(credit,on_date);
create table if not exists journal_audit (
 journal_id bigint references journals, revision integer, recorded_at timestamptz default now(), actor text not null, payload jsonb not null, primary key(journal_id,revision)
);
create table if not exists budget_versions (
 category text references categories, effective date not null, amount numeric not null check (amount>=0), mode text not null check(mode in ('daily','fixed','flexible')), primary key(category,effective)
);
create table if not exists snapshots (
 account text references accounts, on_date date not null, reported numeric not null, verified boolean not null, primary key(account,on_date)
);
create table if not exists forecast_items (
 id bigint generated always as identity primary key, on_date date not null, title text not null, amount numeric not null, optional boolean not null default false, settled_by bigint unique references journals
);
create or replace view postings as
 select id,on_date,debit account,amount delta from journals union all
 select id,on_date,credit,-amount from journals;
create or replace view account_balances as
 select a.*, coalesce(sum(p.delta) filter(where p.on_date <= (now() at time zone 'Asia/Jakarta')::date),0) balance
 from accounts a left join postings p on p.account=a.id where a.kind<>'system' group by a.id;
create or replace view activity as
 select j.*,case when debit='expense' then amount when credit='expense' then -amount else 0 end spending,
 case when credit='income' then amount when debit='income' then -amount else 0 end earnings
 from journals j;
create or replace function record_transaction(p jsonb, actor text, ref text, target bigint default null, expected integer default null)
returns bigint language plpgsql set search_path=public,pg_temp as $$
declare j journals; k text:=p->>'kind'; d text; c text; a numeric; cat text:=nullif(p->>'category',''); planid text:=nullif(p->>'plan','');
begin
 if coalesce(actor,'')='' or coalesce(ref,'')='' then raise exception using errcode='22023',message='Source and reference required'; end if;
 perform pg_advisory_xact_lock(hashtext(actor),hashtext(ref));
 if target is null then
  select * into j from journals where source=actor and external_ref=ref;
  if found then
   if j.original is distinct from p then raise exception using errcode='23505',message='Reference already used with a different payload'; end if;
   return j.id;
  end if;
 else
  select * into j from journals where id=target for update;
  if not found or j.revision is distinct from expected then raise exception using errcode='23505',message='Transaction changed. Reload and try again'; end if;
 end if;
 if coalesce(p->>'amount','') !~ '^[0-9]{1,18}(\.[0-9]{1,12})?$' then raise exception using errcode='22023',message='Use an exact decimal amount'; end if;
 a:=(p->>'amount')::numeric;
 if a<=0 then raise exception using errcode='22023',message='Amount must be positive'; end if;
 case
 when k in ('expense','fee','tax') then d:='expense'; c:=p->>'from';
 when k in ('income','dividend','interest') then c:='income'; d:=p->>'to';
 when k in ('refund','reimbursement') then c:='expense'; d:=p->>'to';
 when k in ('transfer','card_payment','investment_buy','investment_sell','arisan_contribution','arisan_payout') then c:=p->>'from';d:=p->>'to';
 when k='opening' and actor in ('demo','import','opening') then
   if p->>'side'='credit' then d:='equity';c:=p->>'from';else c:='equity';d:=p->>'to';end if;
 else raise exception using errcode='22023',message='Unsupported transaction type';
 end case;
 if d is null or c is null or d=c or (p->>'from' in ('equity','expense','income','capital')) is true or (p->>'to' in ('equity','expense','income','capital')) is true then
   raise exception using errcode='22023',message='Choose valid and distinct accounts';
 end if;
 if k='investment_buy' and not exists(select 1 from accounts where id=d and kind='investment') then
  raise exception using errcode='22023',message='Select an investment destination';
 end if;
 if k='investment_sell' then
  if not exists(select 1 from accounts where id=c and kind='investment') or
    coalesce(p->>'cost_basis','') !~ '^[0-9]{1,18}(\.[0-9]{1,12})?$' then
    raise exception using errcode='22023',message='Select an investment account and enter the cost basis sold';
  end if;
 end if;
 if (d='expense' or c='expense') and cat is null then raise exception using errcode='22023',message='Choose a spending category'; end if;
 if planid is not null and d<>'expense' and c<>'expense' then raise exception using errcode='22023',message='Only expenses or expense refunds can have a plan'; end if;
 if target is null then
  insert into journals(source,external_ref,original,details,on_date,kind,debit,credit,amount,category,plan,note)
  values(actor,ref,p,p,(p->>'date')::date,k,d,c,a,cat,planid,coalesce(p->>'note','')) returning * into j;
 else
  update journals set details=p,on_date=(p->>'date')::date,kind=k,debit=d,credit=c,amount=a,category=cat,plan=planid,note=coalesce(p->>'note',''),revision=revision+1
  where id=target returning * into j;
 end if;
 insert into journal_audit(journal_id,revision,actor,payload) values(j.id,j.revision,actor,p);
 return j.id;
end $$;
revoke all on accounts,categories,plans,journals,journal_audit,postings,account_balances,activity,budget_versions,snapshots,forecast_items from public;
revoke execute on function record_transaction(jsonb,text,text,bigint,integer) from public;
