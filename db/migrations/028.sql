create function reverse_goal_cash_transfer(p jsonb,p_today date) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare reference text:=p->>'ref';
declare reversal_day date:=(p->>'date')::date;
declare original journals;
declare prior reconciliation_corrections;
declare goal_id text;
declare reversed bigint;
begin
 if p->'verified' is distinct from 'true'::jsonb or coalesce(length(trim(p->>'reason')),0)=0
  or coalesce(length(trim(p->>'evidence')),0)=0 or coalesce(length(reference),0) not between 1 and 180 then
  raise exception using errcode='22023',message='Verified evidence, reason and reference are required';
 end if;

 -- Use the reconciliation reference lock followed by the existing wealth mutation lock.
 perform pg_advisory_xact_lock(hashtext('reconciliation correction'),hashtext(reference));
 perform pg_advisory_xact_lock(184381792);
 select * into prior from reconciliation_corrections where ref=reference;
 if found then
  if prior.payload is distinct from (p||'{"action":"reverse","workflow":"goal_cash_transfer"}'::jsonb) then
   raise exception using errcode='23505',message='Reference already used with a different payload';
  end if;
  return jsonb_build_object('journal',prior.result_id::text,'originalJournal',prior.original_id::text);
 end if;

 select * into original from journals where id=(p->>'journal')::bigint;
 if not found or original.revision is distinct from (p->>'revision')::integer then
  raise exception using errcode='23505',message='Journal or revision changed';
 end if;
 if exists(select 1 from reconciliation_corrections
  where payload->>'action'='reverse' and original.id in (original_id,result_id)) then
  raise exception using errcode='23505',message='This transfer is already reversed or is a reversal';
 end if;
 goal_id=original.details->>'goal';
 if original.source<>'wealth-goal' or original.kind<>'transfer' or goal_id is null
  or not exists(select 1 from wealth_requests w where w.ref=original.external_ref
   and w.payload->>'action'='goal_cash' and w.result->>'journal'=original.id::text) then
  raise exception using errcode='22023',message='Only documented goal cash transfers are supported. Use the applicable domain workflow for this journal';
 end if;
 if reversal_day is null or reversal_day<original.on_date or reversal_day>p_today then
  raise exception using errcode='22023',message='Use an actual cancellation date on or after the transfer';
 end if;

 -- Allocation rows before this migration have no journal ID. Require an unambiguous
 -- pair and leave the transfer intact if subsequent activity could have used it.
 if (select count(*) from wealth_allocations a
      where a.account in (original.debit,original.credit) and a.day>=original.on_date)<>2
  or not exists(select 1 from wealth_allocations where account=original.credit
   and goal=goal_id and day=original.on_date and delta=-original.amount)
  or not exists(select 1 from wealth_allocations where account=original.debit
   and goal=goal_id and day=original.on_date and delta=original.amount)
  or exists(select 1 from postings x where x.account in (original.debit,original.credit)
    and (x.on_date,x.id)>(original.on_date,original.id))
  or exists(select 1 from forecast_items f where f.settled_by=original.id) then
  raise exception using errcode='22023',
   message='Transfer has later cash activity, ambiguous allocations or a forecast reference. Review dependencies or record a separately verified new goal cash movement';
 end if;

 insert into wealth_allocations(goal,account,day,delta)
 values(goal_id,original.debit,reversal_day,-original.amount),
       (goal_id,original.credit,reversal_day,original.amount);
 reversed=record_transaction(jsonb_build_object('kind','transfer','date',reversal_day,
  'from',original.debit,'to',original.credit,'goal',goal_id,'amount',original.amount::text,
  'reverses',original.id::text,'note','Verified goal cash transfer reversal'),'wealth-reversal',reference);
 insert into reconciliation_corrections(ref,payload,original_id,result_id)
 values(reference,p||'{"action":"reverse","workflow":"goal_cash_transfer"}'::jsonb,original.id,reversed);
 return jsonb_build_object('journal',reversed::text,'originalJournal',original.id::text);
end $$;
revoke execute on function reverse_goal_cash_transfer(jsonb,date) from public;
do $$ begin
 if exists(select 1 from pg_roles where rolname='moneybook_app') then
  grant execute on function reverse_goal_cash_transfer(jsonb,date) to moneybook_app;
 end if;
end $$;
