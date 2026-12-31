create table if not exists arisan_slots (
 id text primary key, account text not null references accounts, name text not null,
 payout_due date, payout_right numeric check(payout_right >= 0),
 opening_paid numeric not null default 0 check(opening_paid >= 0),
 opening_received numeric not null default 0 check(opening_received >= 0)
);
alter table forecast_items add column if not exists arisan_slot text references arisan_slots;
revoke all on arisan_slots from public;
