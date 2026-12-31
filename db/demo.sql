insert into accounts(id,name,kind,credit_limit) values
 ('bank','BCA Bank','bank',null),('card','BCA Credit Card','credit',8500000),('wallet','GoPay','wallet',null),('portfolio','Investment Portfolio','investment',null),('arisan','Family Savings Circle','arisan',null)
 on conflict do nothing;
update accounts set name='Family Savings Circle' where id='arisan' and name='Family Arisan';
insert into categories(id,name,parent) values ('food','Food & Beverage',null),('coffee','Coffee','food'),('meals','Meals','food'),('transport','Transport',null),('care','Personal Care',null),('bills','Bills',null) on conflict do nothing;
insert into budget_versions values ('coffee','2026-12-01',600000,'daily'),('meals','2026-12-01',2000000,'daily'),('transport','2026-12-01',600000,'flexible'),('care','2026-12-01',900000,'flexible'),('bills','2026-12-01',2200000,'fixed') on conflict do nothing;
insert into plans values ('retreat','Weekend retreat','event','2027-01-09','2027-01-10',2000000),('insurance','Annual insurance','annual','2027-02-01','2027-02-28',1800000) on conflict do nothing;
select record_transaction('{"kind":"opening","date":"2026-10-01","to":"bank","amount":"8200000"}','demo','opening-bank');
select record_transaction('{"kind":"opening","date":"2026-10-01","to":"portfolio","amount":"11200000"}','demo','opening-portfolio');
select record_transaction('{"kind":"opening","date":"2026-10-01","to":"arisan","amount":"1200000"}','demo','opening-arisan');
select record_transaction(jsonb_build_object('kind','income','date',day,'to','bank','amount','6500000','note','Monthly salary'),'demo','salary-'||day)
 from unnest(array['2026-10-25','2026-11-25','2026-12-25']) day;
select record_transaction(jsonb_build_object('kind','expense','date',day,'from','bank','amount',amount,'category','bills','note','Housing'),'demo','bill-'||day)
 from (values ('2026-10-03','2250000'),('2026-11-03','2150000'),('2026-12-03','2200000')) x(day,amount);
select record_transaction(jsonb_build_object('kind','expense','date',date '2026-12-01'+n,'from','bank','amount',(28000+n*900)::text,'category','meals','note','Lunch'),'demo','meal-'||n) from generate_series(0,27,2) n;
select record_transaction(jsonb_build_object('kind','expense','date',date '2026-12-01'+n,'from','bank','amount','33000','category','coffee','note','Coffee stop'),'demo','coffee-'||n) from generate_series(0,27,3) n;
select record_transaction('{"kind":"expense","date":"2026-12-28","from":"card","amount":"410000","category":"transport","note":"Train tickets"}','demo','train');
select record_transaction('{"kind":"transfer","date":"2026-12-28","from":"bank","to":"wallet","amount":"200000","note":"Wallet top-up"}','demo','wallet');
insert into forecast_items(on_date,title,amount,optional)
 select x.* from (values ('2027-01-03'::date,'Housing',-2200000,false),('2027-01-17','Card payment',-410000,false),('2027-01-25','Salary',6500000,false),('2027-02-18','Freelance bonus',1200000,true)) x
 where not exists(select 1 from forecast_items);
update accounts set statement_day=coalesce(statement_day,1),due_day=coalesce(due_day,17) where id='card';
insert into arisan_slots(id,account,name,payout_due,payout_right,opening_paid) values
 ('demo-slot-1','arisan','Slot A','2027-04-18',2800000,600000),
 ('demo-slot-2','arisan','Slot B','2027-06-18',2800000,600000)
 on conflict do nothing;
select record_receivable('{"action":"opening","date":"2026-12-01","person":"Demo Contact","amount":"275000","due":"2027-01-12","note":"Shared dinner, opening balance","forecast":false}', 'demo-pocket-receivable');
