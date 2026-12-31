create table split_receipts (
 id uuid primary key default gen_random_uuid(),
 ref text not null unique, payload jsonb not null,
 journal bigint unique references journals, reversal bigint unique references journals,
 replaces uuid unique references split_receipts,
 created_at timestamptz not null default now()
);
create table split_receipt_claims (
 receipt uuid references split_receipts not null,
 claim text references receivable_claims not null unique,
 primary key(receipt,claim)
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
 from journals where kind='expense' and source='receivables' and details->>'action'='split' union all
 select j.id,j.on_date,r.claim,case when j.id=b.journal then c.original else -c.original end
 from split_receipts b join split_receipt_claims r on r.receipt=b.id
 join receivable_claims c on c.id=r.claim join journals j on j.id in (b.journal,b.reversal) union all
 select j.id,j.on_date,'expense',case when j.id=b.journal then -(j.details->>'recoverable')::numeric else (j.details->>'recoverable')::numeric end
 from split_receipts b join journals j on j.id in (b.journal,b.reversal);

create or replace view activity as
 select j.*,case when debit='expense' then amount-
    case when source='receivables' and details->>'action' in ('split','receipt') then (details->>'recoverable')::numeric else 0 end
   when credit='expense' then -amount+
    case when source='receivables' and details->>'action'='receipt_reverse' then (details->>'recoverable')::numeric else 0 end else 0 end spending,
 case when credit='income' then amount when debit='income' then -amount else 0 end earnings
 from journals j;

create or replace function guard_receivable_posting() returns trigger language plpgsql set search_path=pg_catalog,public,pg_temp as $$
declare action text:=new.details->>'action';
begin
 if tg_op='UPDATE' and old.source='receivables' then
  raise exception using errcode='22023',message='Receivable journal entries require an explicit adjustment';
 end if;
 if new.source='receivables' then
  if action in ('receipt','receipt_reverse') then
   if not exists(select 1 from split_receipts r where r.id::text=new.details->>'receipt'
      and ((action='receipt' and r.journal is null and new.kind='expense' and r.ref=new.external_ref)
         or (action='receipt_reverse' and r.journal is not null and r.reversal is null and new.kind='refund'
             and new.external_ref='reverse:'||r.id::text))) then
    raise exception using errcode='22023',message='Use the receipt workflow';
   end if;
  elsif action is null or action not in ('lend','split','collect','write_off','opening') then
   raise exception using errcode='22023',message='Use the receivables workflow';
  end if;
 elsif new.details ? 'recoverable' or new.debit='receivable-loss' or new.credit='receivable-loss'
  or exists(select 1 from accounts where kind='receivable' and id in (new.debit,new.credit)) then
  raise exception using errcode='22023',message='Use the receivables workflow';
 end if;
 return new;
end $$;

create function receipt_amount(raw text)
returns numeric language plpgsql immutable set search_path=pg_catalog,public,pg_temp as $$
begin
 if coalesce(raw,'') !~ '^[0-9]{1,18}(\.[0-9]{1,12})?$' then
  raise exception using errcode='22023',message='Use an exact nonnegative receipt amount';
 end if;
 return raw::numeric;
end $$;

create function record_split_receipt(p jsonb,request_ref text)
returns bigint language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare prior split_receipts;
declare old_bill split_receipts;
declare old_entry journals;
declare replaces_id uuid:=nullif(p->>'replaces','')::uuid;
declare receipt_id uuid;
declare journal_id bigint;
declare reversal_id bigint;
declare counterparty uuid;
declare claim_id text;
declare participant jsonb;
declare item jsonb;
declare share numeric;
declare recoverable numeric:=0;
declare gross numeric:=receipt_amount(p->>'total');
declare subtotal numeric:=receipt_amount(p->>'subtotal');
declare personal numeric:=receipt_amount(p->>'own');
declare item_subtotal numeric:=0;
declare quantity numeric;
declare occurred date:=(p->>'date')::date;
declare due_date date:=nullif(p->>'due','')::date;
declare merchant text:=btrim(p->>'merchant');
declare display_name text;
declare names text[]:='{}';
begin
 if length(coalesce(request_ref,'')) not between 1 and 120 or request_ref like 'reverse:%' then
  raise exception using errcode='22023',message='Use a receipt idempotency reference';
 end if;
 perform pg_advisory_xact_lock(hashtext('split receipt'),hashtext(request_ref));
 select * into prior from split_receipts where ref=request_ref;
 if found then
  if prior.payload<>p then raise exception using errcode='23505',message='Reference already used with a different receipt';end if;
  return prior.journal;
 end if;
 if occurred is null or occurred>(now() at time zone 'Asia/Jakarta')::date or due_date<occurred or
  length(coalesce(merchant,'')) not between 1 and 120 or gross<=0 or
  subtotal+receipt_amount(p->>'tax')+receipt_amount(p->>'service')-receipt_amount(p->>'discount')<>gross then
  raise exception using errcode='22023',message='Check the merchant, date and receipt totals';
 end if;
 if not exists(select 1 from accounts where id=p->>'account' and kind in ('cash','bank','wallet','credit') and not archived) then
  raise exception using errcode='22023',message='Choose an active payment account';
 end if;
 if coalesce(jsonb_typeof(p->'people'),'')<>'array' or jsonb_array_length(p->'people') not between 1 and 20 or
    coalesce(jsonb_typeof(p->'items'),'')<>'array' or jsonb_array_length(p->'items')>50 then
  raise exception using errcode='22023',message='Review the receipt items and people';
 end if;
 for item in select value from jsonb_array_elements(p->'items') loop
  quantity:=receipt_amount(item->>'quantity');
  share:=quantity*receipt_amount(item->>'price')-receipt_amount(item->>'discount');
  if quantity<=0 or share<0 or length(coalesce(btrim(item->>'name'),'')) not between 1 and 120 then
   raise exception using errcode='22023',message='Review item quantity, name and discount';
  end if;
  item_subtotal:=item_subtotal+share;
 end loop;
 if jsonb_array_length(p->'items')>0 and item_subtotal<>subtotal then
  raise exception using errcode='22023',message='Item totals do not match the receipt subtotal';
 end if;
 for participant in select value from jsonb_array_elements(p->'people') loop
  display_name:=btrim(participant->>'person');
  share:=receipt_amount(participant->>'amount');
  if length(coalesce(display_name,'')) not between 1 and 120 or share<=0 or lower(display_name)=any(names) then
   raise exception using errcode='22023',message='Give each person a distinct name and a positive share';
  end if;
  names:=array_append(names,lower(display_name));
  recoverable:=recoverable+share;
 end loop;
 if recoverable+personal<>gross then
  raise exception using errcode='22023',message='Personal and reimbursable shares must equal the receipt total';
 end if;
 if replaces_id is not null then
  select * into old_bill from split_receipts where id=replaces_id for update;
  if not found or old_bill.reversal is not null then
   raise exception using errcode='23505',message='This receipt was already corrected. Reload and try again';
  end if;
  perform c.id from split_receipt_claims r join receivable_claims c on c.id=r.claim
   where r.receipt=old_bill.id order by c.id for update of c;
  if exists(select 1 from split_receipt_claims r join journals j on j.credit=r.claim where r.receipt=old_bill.id) then
   raise exception using errcode='22023',message='This receipt has a collection or write-off. Review the remaining claims separately';
  end if;
  select * into old_entry from journals where id=old_bill.journal;
  reversal_id:=record_transaction(jsonb_build_object('kind','refund','action','receipt_reverse','receipt',old_bill.id,
   'date',old_entry.on_date,'to',old_entry.credit,'category',old_entry.category,'plan',old_entry.plan,
   'amount',old_entry.amount::text,'recoverable',old_entry.details->>'recoverable','note','Receipt correction · '||old_entry.note),
   'receivables','reverse:'||old_bill.id);
  update split_receipts set reversal=reversal_id where id=old_bill.id;
 end if;
 insert into split_receipts(ref,payload,replaces) values(request_ref,p,replaces_id) returning id into receipt_id;
 for participant in select value from jsonb_array_elements(p->'people') loop
  display_name:=btrim(participant->>'person');
  insert into counterparties(id,name) values(gen_random_uuid(),display_name)
   on conflict(lower(trim(name))) do update set name=counterparties.name returning id into counterparty;
  claim_id:='receivable:'||gen_random_uuid();
  insert into accounts(id,name,kind) values(claim_id,display_name,'receivable');
  insert into receivable_claims(id,person,opened,due,memo,forecast,original) values
    (claim_id,counterparty,occurred,due_date,merchant,coalesce((p->>'forecast')::boolean,false),receipt_amount(participant->>'amount'));
  insert into split_receipt_claims values(receipt_id,claim_id);
 end loop;
 journal_id:=record_transaction(jsonb_build_object('kind','expense','action','receipt','receipt',receipt_id,
  'date',occurred,'from',p->>'account','category',p->>'category','plan',nullif(p->>'plan',''),
  'amount',gross::text,'recoverable',recoverable::text,'note',merchant),'receivables',request_ref);
 update split_receipts set journal=journal_id where id=receipt_id;
 return journal_id;
end $$;
revoke all on split_receipts,split_receipt_claims from public;
revoke execute on function record_split_receipt(jsonb,text),receipt_amount(text) from public;
do $$ begin
 if exists(select 1 from pg_roles where rolname='moneybook_app') then
  grant select on split_receipts,split_receipt_claims to moneybook_app;
  grant execute on function record_split_receipt(jsonb,text) to moneybook_app;
 end if;
end $$;
