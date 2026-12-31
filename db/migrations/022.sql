create table reconciliation_observations (
 ref text primary key check(length(ref) between 1 and 180),
 account text not null references accounts,
 observed_at timestamptz not null,
 measure text not null check(measure in ('posted','outstanding','statement','available','market_value','units')),
 observed numeric,
 source text not null check(source in ('manual','statement_import')),
 verified boolean not null,
 payload jsonb not null,
 book_at_capture numeric,
 comparable_at_capture numeric,
 recorded_at timestamptz not null default now()
);
create index reconciliation_account_date on reconciliation_observations(account,observed_at desc);
create table reconciliation_corrections (
 ref text primary key check(length(ref) between 1 and 180),
 payload jsonb not null,
 original_id bigint references journals,
 result_id bigint not null references journals,
 recorded_at timestamptz not null default now()
);
create unique index reconciliation_single_reversal on reconciliation_corrections(original_id) where payload->>'action'='reverse';

create function reconciliation_record(p jsonb,p_today date) returns text
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare ref_id text:=p->>'ref';
declare old reconciliation_observations;
declare stamp timestamptz;
declare account_kind text;
declare comparison jsonb;
begin
 if coalesce(p->>'observedAt','') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}:\d{2})$'
  or p->>'currency' is distinct from 'IDR' or jsonb_typeof(p->'verified') is distinct from 'boolean'
  or p->>'observed' is not null and (jsonb_typeof(p->'observed')<>'string' or p->>'observed' !~ '^-?[0-9]{1,18}(\.[0-9]{1,12})?$') then
  raise exception using errcode='22023',message='Provide an offset timestamp, IDR, a verification flag and an exact amount or null';
 end if;
 stamp=(p->>'observedAt')::timestamptz;
 select kind into account_kind from accounts where id=p->>'account';
 if (stamp at time zone 'Asia/Jakarta')::date>p_today or not coalesce(
  case when account_kind in ('cash','bank','wallet') then p->>'measure' in ('posted','available')
       when account_kind='credit' then p->>'measure' in ('outstanding','statement','available')
       when account_kind='investment' then p->>'measure' in ('market_value','units') end,false) then
  raise exception using errcode='22023',message='Measure is unsupported for this account or timestamp';
 end if;
 if p->>'measure'<>'posted' and (p->>'observed')::numeric<0 then
  raise exception using errcode='22023',message='This measure requires a nonnegative amount';
 end if;
 perform pg_advisory_xact_lock(hashtext('reconciliation'),hashtext(ref_id));
 select * into old from reconciliation_observations o where o.ref=ref_id;
 if found then
  if old.payload<>p then raise exception using errcode='23505',message='Reference already used with a different payload';end if;
  return ref_id;
 end if;
 if p ? 'supersedes' and not exists(select 1 from reconciliation_observations o where o.ref=p->>'supersedes'
    and o.account=p->>'account' and o.observed_at=stamp and o.measure=p->>'measure') then
  raise exception using errcode='22023',message='Superseded observation must have the same account, cutoff and measure';
 end if;
 insert into reconciliation_observations(ref,account,observed_at,measure,observed,source,verified,payload)
 values(ref_id,p->>'account',stamp,p->>'measure',(p->>'observed')::numeric,p->>'source',(p->>'verified')::boolean,p);
 select entry into comparison from jsonb_array_elements(reconciliation_report(p->>'account',p_today)->'observations') entry
 where entry->>'ref'=ref_id;
 update reconciliation_observations set book_at_capture=(comparison->>'bookBalance')::numeric,
  comparable_at_capture=(comparison->>'comparable')::numeric where ref=ref_id;
 return ref_id;
end $$;

create function reconciliation_report(p_account text,p_today date) returns jsonb
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
with evidence as (
 select ref,observed_at,measure,observed,source,verified,payload,recorded_at,book_at_capture,comparable_at_capture
 from reconciliation_observations where account=p_account
 union all
 select 'legacy:'||s.on_date, (s.on_date+time '23:59:59.999999') at time zone 'Asia/Jakarta',
  case a.kind when 'credit' then 'outstanding' when 'investment' then 'legacy_basis' else 'posted' end,
  case when a.kind='credit' then -s.reported else s.reported end,'manual',s.verified,'{}'::jsonb,null::timestamptz,null::numeric,null::numeric
 from snapshots s join accounts a on a.id=s.account where s.account=p_account
), cutoffs as (
 select *, (observed_at at time zone 'Asia/Jakarta')::date as day,
  (observed_at at time zone 'Asia/Jakarta')::time>=time '23:59:59' end_of_day
 from evidence
), comparisons as (
 select c.*,b.balance,h.valuation_status,
  case when c.end_of_day then case c.measure when 'posted' then b.balance when 'outstanding' then -b.balance
    when 'legacy_basis' then b.balance when 'market_value' then h.current_value when 'units' then
     case when h.quantity_mode='units' then h.quantity end
    when 'statement' then e.statement_left end end comparable,
  exists(select 1 from reconciliation_observations newer where newer.payload->>'supersedes'=c.ref) superseded
 from cutoffs c
 cross join lateral (select coalesce(sum(delta),0) balance from postings where account=p_account and on_date<=c.day) b
 left join lateral (select * from wealth_holdings(c.day) where account=p_account and c.measure in ('market_value','units')) h on true
 left join card_statement_estimates e on e.account=p_account and e.as_of=c.day and e.verified
), results as (
 select *,observed-comparable variance,
  case when superseded then 'superseded'
   when observed is null or comparable is null then case when valuation_status='stale' then 'stale' else 'unknown' end
   when not verified then 'review'
   when nullif(trim(payload->>'pendingNote'),'') is not null then 'pending'
   when observed=comparable then 'reconciled' else 'review' end status
 from comparisons
)
select jsonb_build_object('account',p_account,'asOf',p_today,'currency','IDR',
 'lastReconciled',max(observed_at) filter(where status='reconciled' and day<=p_today),
 'corrections',coalesce((select jsonb_agg(jsonb_build_object(
  'ref',r.ref,'action',r.payload->>'action','reason',r.payload->>'reason','evidence',r.payload->>'evidence',
  'originalJournal',r.original_id::text,'journal',r.result_id::text,'recordedAt',r.recorded_at
 ) order by r.recorded_at desc,r.ref)
 from reconciliation_corrections r
 where r.result_id in (select id from postings where account=p_account)
    or r.original_id in (select id from postings where account=p_account)
    or exists(select 1 from journal_audit a where a.journal_id=r.original_id
      and p_account in (a.payload->>'from',a.payload->>'to'))),'[]'),
 'observations',coalesce(jsonb_agg(jsonb_build_object(
  'ref',ref,'observedAt',observed_at,'day',day,'measure',measure,'source',source,'verified',verified,
  'observed',observed::text,'bookBalance',balance::text,'comparable',comparable::text,'variance',variance::text,
  'bookAtCapture',book_at_capture::text,'comparableAtCapture',comparable_at_capture::text,
  'varianceAtCapture',(observed-comparable_at_capture)::text,
  'status',case when status='reconciled' and p_today-day>(
   select value::text::numeric from owner_setting_versions where name='Reconciliation Max Age (days)'
   and effective<=p_today order by effective desc limit 1) then 'stale' else status end,'valuationStatus',valuation_status,'pendingNote',payload->>'pendingNote',
  'evidence',payload->>'evidence','supersedes',payload->>'supersedes','recordedAt',recorded_at,
  'candidateJournals',case when variance<>0 and measure in ('posted','outstanding') then
   (select coalesce(jsonb_agg(x.id::text),'[]') from (
    select p.id from postings p where p.account=p_account and p.on_date=results.day
    group by p.id having abs(sum(p.delta))=abs(results.variance) order by p.id limit 20
   ) x) else '[]'::jsonb end
 ) order by observed_at desc,ref),'[]'::jsonb))
from results;
$$;

create function reconciliation_correct(p jsonb,p_today date) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare ref_id text:=p->>'ref';
declare command text:=p->>'action';
declare entry jsonb:=p->'transaction';
declare original journals;
declare prior reconciliation_corrections;
declare result bigint;
declare occurred date:=(p->>'date')::date;
begin
 if coalesce(p->'verified','false'::jsonb)<>'true'::jsonb or
  coalesce(length(trim(p->>'reason')),0)=0 or coalesce(length(trim(p->>'evidence')),0)=0
  or coalesce(length(ref_id),0) not between 1 and 180 then
  raise exception using errcode='22023',message='Verified evidence, reason and reference are required';
 end if;
 perform pg_advisory_xact_lock(hashtext('reconciliation correction'),hashtext(ref_id));
 select * into prior from reconciliation_corrections where ref=ref_id;
 if found then
  if prior.payload<>p then raise exception using errcode='23505',message='Reference already used with a different payload';end if;
  return jsonb_build_object('journal',prior.result_id::text);
 end if;
 if command in ('revise','reverse') then
  select * into original from journals where id=(p->>'journal')::bigint for update;
  if not found or original.revision is distinct from (p->>'revision')::integer then
   raise exception using errcode='23505',message='Journal revision changed';
  end if;
  if original.source not in ('web','dot','reconciliation') or original.kind not in ('expense','refund','fee','tax','transfer')
   or original.details ? 'claim' or exists(select 1 from reconciliation_corrections where original_id=original.id and payload->>'action'='reverse')
   or exists(select 1 from reconciliation_corrections where result_id=original.id and payload->>'action'='reverse') then
   raise exception using errcode='22023',message='This journal requires its dedicated correction workflow';
  end if;
 end if;
 if command='reverse' then
  if occurred<original.on_date then raise exception using errcode='22023',message='Reversal cannot predate the original';end if;
  entry=original.details||jsonb_build_object('kind',case original.kind when 'transfer' then 'transfer' when 'refund' then 'expense' else 'refund' end,
   'from',case original.kind when 'transfer' then original.debit when 'refund' then original.debit end,
   'to',case when original.kind<>'refund' then original.credit end,'date',occurred);
 elsif command not in ('record','revise') or command is null then
  raise exception using errcode='22023',message='Unsupported correction action';
 end if;
 if entry->>'kind' is null or entry->>'kind' not in ('expense','refund','fee','tax','transfer') or
  (entry->>'date')::date is null or (entry->>'date')::date>p_today then
  raise exception using errcode='22023',message='Enter a supported transaction and actual date';
 end if;
 result=record_transaction(entry,'reconciliation',ref_id,case when command='revise' then original.id end,
  case when command='revise' then original.revision end);
 insert into reconciliation_corrections(ref,payload,original_id,result_id) values(ref_id,p,original.id,result);
 return jsonb_build_object('journal',result::text);
end $$;

create function reconciliation_journal_guard() returns trigger
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 if exists(select 1 from reconciliation_corrections r where r.payload->>'action'='reverse'
  and old.id in (r.original_id,r.result_id)) then
  raise exception using errcode='22023',message='A linked reversal and its original journal are immutable';
 end if;
 if tg_op='DELETE' then return old;end if;
 return new;
end $$;
create trigger reconciliation_journal_guard before update or delete on journals
 for each row execute function reconciliation_journal_guard();
revoke execute on function reconciliation_journal_guard() from public;

revoke all on reconciliation_observations,reconciliation_corrections from public;
revoke execute on function reconciliation_record(jsonb,date),reconciliation_report(text,date),reconciliation_correct(jsonb,date) from public;
do $$ begin
 if exists(select 1 from pg_roles where rolname='moneybook_app') then
  grant execute on function reconciliation_record(jsonb,date),reconciliation_report(text,date),reconciliation_correct(jsonb,date) to moneybook_app;
 end if;
end $$;
