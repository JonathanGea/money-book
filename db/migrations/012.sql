alter table accounts drop constraint accounts_kind_check;
alter table accounts add constraint accounts_kind_check check (kind in ('cash','bank','wallet','credit','investment','arisan','receivable','system'));
insert into accounts(id,name,kind) values ('receivable-loss','Receivable write-off','system') on conflict do nothing;
create table counterparties(id uuid primary key, name text not null check(length(trim(name)) between 1 and 120));
create unique index counterparties_unique_name on counterparties(lower(trim(name)));
create table receivable_claims(
 id text primary key references accounts, person uuid not null references counterparties,
 opened date not null, due date check(due is null or due>=opened),
 memo text not null check(length(memo)<=300), forecast boolean not null default false,
 original numeric not null check(original>0)
);
create table receivable_requests(
 ref text primary key, payload jsonb not null, result bigint not null references journals
);

create or replace view postings as
 select id,on_date,debit account,amount delta from journals union all
 select id,on_date,credit,-amount from journals union all
 select id,on_date,credit,amount-(details->>'cost_basis')::numeric
 from journals where kind='investment_sell' and details ? 'cost_basis' union all
 select id,on_date,'capital',(details->>'cost_basis')::numeric-amount
 from journals where kind='investment_sell' and details ? 'cost_basis' union all
 select id,on_date,details->>'claim',(details->>'recoverable')::numeric
 from journals where kind='expense' and source='receivables' and details->>'action'='split' union all
 select id,on_date,'expense',-(details->>'recoverable')::numeric
 from journals where kind='expense' and source='receivables' and details->>'action'='split';

create or replace view activity as
 select j.*,case when debit='expense' then amount-case when source='receivables' and details->>'action'='split' then (details->>'recoverable')::numeric else 0 end
                 when credit='expense' then -amount else 0 end spending,
 case when credit='income' then amount when debit='income' then -amount else 0 end earnings
 from journals j;

create or replace view receivable_overview as
 select r.id,r.person,p.name,r.opened,r.due,r.memo,r.forecast,r.original,a.balance outstanding,
 coalesce((select sum(j.amount) from journals j where j.credit=r.id and j.source='receivables' and j.details->>'action'='collect'
  and j.on_date<=(now() at time zone 'Asia/Jakarta')::date),0) collected,
 coalesce((select sum(j.amount) from journals j where j.credit=r.id and j.source='receivables' and j.details->>'action'='write_off'
  and j.on_date<=(now() at time zone 'Asia/Jakarta')::date),0) written_off,
 case when a.balance=0 and exists(select 1 from journals j where j.credit=r.id and j.details->>'action'='write_off') then 'Written off'
      when a.balance=0 then 'Settled'
      when r.due<(now() at time zone 'Asia/Jakarta')::date then 'Overdue'
      when a.balance<r.original then 'Partially paid' else 'Open' end status
 from receivable_claims r join counterparties p on p.id=r.person join account_balances a on a.id=r.id;

create function guard_receivable_posting() returns trigger language plpgsql set search_path=pg_catalog,public,pg_temp as $$
declare action text:=new.details->>'action';
begin
 if tg_op='UPDATE' and old.source='receivables' then
  raise exception using errcode='22023',message='Receivable journal entries require an explicit adjustment';
 end if;
 if new.source='receivables' then
  if action is null or action not in ('lend','split','collect','write_off','opening') then
   raise exception using errcode='22023',message='Use the receivables workflow';
  end if;
 elsif new.details ? 'recoverable' or new.debit='receivable-loss' or new.credit='receivable-loss'
  or exists(select 1 from accounts where kind='receivable' and id in (new.debit,new.credit)) then
  raise exception using errcode='22023',message='Use the receivables workflow';
 end if;
 return new;
end $$;
create trigger guard_receivable_posting before insert or update on journals for each row execute function guard_receivable_posting();

create function record_receivable(p jsonb,request_ref text)
returns bigint language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare action text:=p->>'action';
declare found_request receivable_requests;
declare claim receivable_claims;
declare claim_id text;
declare person_id uuid;
declare person_name text:=btrim(p->>'person');
declare transaction_id bigint;
declare occurred date:=(p->>'date')::date;
declare due_date date:=nullif(p->>'due','')::date;
declare value numeric;
declare recoverable numeric;
declare available numeric;
declare account_id text:=p->>'account';
declare category_id text:=nullif(p->>'category','');
declare note text:=coalesce(p->>'note','');
declare journal jsonb;
declare from_kind text;
begin
 if length(coalesce(request_ref,'')) not between 1 and 200 then
  raise exception using errcode='22023',message='An idempotency reference is required';
 end if;
 perform pg_advisory_xact_lock(hashtext('receivable request'),hashtext(request_ref));
 select * into found_request from receivable_requests where ref=request_ref;
 if found then
  if found_request.payload<>p then raise exception using errcode='23505',message='Reference already used with a different payload';end if;
  return found_request.result;
 end if;
 if occurred is null or occurred>(now() at time zone 'Asia/Jakarta')::date or length(note)>300 or
    coalesce(p->>'amount','') !~ '^[0-9]{1,18}(\.[0-9]{1,12})?$' then
  raise exception using errcode='22023',message='Enter a valid transaction date and decimal amount';
 end if;
 value=(p->>'amount')::numeric;
 if value<=0 then raise exception using errcode='22023',message='Amount must be positive';end if;
 select kind into from_kind from accounts where id=account_id and not archived;
 if action in ('lend','split','opening') then
  if length(coalesce(person_name,'')) not between 1 and 120 or due_date<occurred then
   raise exception using errcode='22023',message='Enter a person and a valid due date';
  end if;
  if action='split' then
   if coalesce(p->>'recoverable','') !~ '^[0-9]{1,18}(\.[0-9]{1,12})?$' then
    raise exception using errcode='22023',message='Enter the amount to be reimbursed';
   end if;
   recoverable=(p->>'recoverable')::numeric;
   if recoverable<=0 or recoverable>value or (recoverable<value and category_id is null) or coalesce(from_kind,'') not in ('bank','cash','wallet','credit') then
    raise exception using errcode='22023',message='Check the recoverable portion, expense category and payment account';
   end if;
   if recoverable=value then action='lend'; end if;
  elsif action='lend' and coalesce(from_kind,'') not in ('bank','cash','wallet') then
   raise exception using errcode='22023',message='Choose a cash account for lending';
  end if;
  recoverable=coalesce(recoverable,value);
  insert into counterparties(id,name) values(gen_random_uuid(),person_name)
  on conflict(lower(trim(name))) do update set name=counterparties.name returning id into person_id;
  claim_id='receivable:'||gen_random_uuid();
  insert into accounts(id,name,kind) values(claim_id,person_name,'receivable');
  insert into receivable_claims(id,person,opened,due,memo,forecast,original)
  values(claim_id,person_id,occurred,due_date,note,coalesce((p->>'forecast')::boolean,false),recoverable);
  if action='opening' then
   -- Opening equity records balances that already existed before tracking.
   insert into journals(source,external_ref,original,details,on_date,kind,debit,credit,amount,note)
   values('receivables',request_ref,p,jsonb_build_object('action','opening','claim',claim_id),occurred,'opening',claim_id,'equity',value,note)
   returning id into transaction_id;
   insert into journal_audit(journal_id,revision,actor,payload) values(transaction_id,1,'receivables',p);
  elsif action='split' then
   journal=jsonb_build_object('kind','expense','from',account_id,'category',category_id,
    'plan',nullif(p->>'plan',''),'amount',value::text,'action','split','claim',claim_id,'recoverable',recoverable::text,'date',occurred,'note',note);
  else
   journal=jsonb_build_object('kind','transfer','from',account_id,'to',claim_id,'amount',value::text,'action','lend','claim',claim_id,'date',occurred,'note',note);
  end if;
 elsif action in ('collect','write_off') then
  claim_id=p->>'claim';
  select * into claim from receivable_claims where id=claim_id for update;
  if not found or occurred<claim.opened then raise exception using errcode='22023',message='Choose an open receivable and a valid date';end if;
  -- Check the lowest subsequent balance as well as the balance at the posting date.
  select min(balance) into available from (
   select sum(sum(delta)) over(order by on_date) balance,on_date from postings where account=claim_id group by on_date
  ) daily where on_date>=occurred;
  if available is null then
   select coalesce(sum(delta),0) into available from postings where account=claim_id and on_date<=occurred;
  else
   available=least(available,(select coalesce(sum(delta),0) from postings where account=claim_id and on_date<=occurred));
  end if;
  if value>available then raise exception using errcode='22023',message='Amount exceeds outstanding balance on this date';end if;
  if action='collect' and coalesce(from_kind,'') not in ('bank','cash','wallet') then
   raise exception using errcode='22023',message='Choose the cash account that received payment';
  end if;
  journal=jsonb_build_object('kind','transfer','from',claim_id,'to',case when action='collect' then account_id else 'receivable-loss' end,
   'amount',value::text,'action',action,'claim',claim_id,'date',occurred,'note',note);
 else raise exception using errcode='22023',message='Unsupported receivable action';
 end if;
 if transaction_id is null then transaction_id=record_transaction(journal,'receivables',request_ref);end if;
 insert into receivable_requests values(request_ref,p,transaction_id);
 return transaction_id;
end $$;

create function update_receivable(p_id text,p_due date,p_forecast boolean)
returns void language sql security definer set search_path=pg_catalog,public,pg_temp as $$
 update receivable_claims set due=p_due,forecast=p_forecast where id=p_id
$$;

revoke all on counterparties,receivable_claims,receivable_requests,receivable_overview from public;
revoke execute on function record_receivable(jsonb,text),update_receivable(text,date,boolean),guard_receivable_posting() from public;
do $$
declare role_name text;
begin
 foreach role_name in array array['anon','authenticated','service_role'] loop
  if exists(select 1 from pg_roles where rolname=role_name) then
   execute format('revoke all on counterparties,receivable_claims,receivable_requests,receivable_overview from %I',role_name);
   execute format('revoke execute on function record_receivable(jsonb,text),update_receivable(text,date,boolean),guard_receivable_posting() from %I',role_name);
  end if;
 end loop;
end $$;
