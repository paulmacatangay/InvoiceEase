-- InvoiceEase database update 003: Philippine invoicing details.
-- Business profile (TIN, VAT status, address), customer TIN and address,
-- VAT breakdown, withholding tax, separate numbering for each business,
-- cancel instead of delete, locking sent/paid invoices, credit memos.
--
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to run again. It also includes update 002 (due dates), so you can run
-- this file even if you skipped 002. New projects can run schema.sql instead.

-- ===========================================================================
-- 1. Due dates (same as update 002)
-- ===========================================================================

alter table public.invoices add column if not exists due_date date;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'invoices_due_after_issue') then
    alter table public.invoices
      add constraint invoices_due_after_issue
      check (due_date is null or due_date >= issue_date);
  end if;
end $$;

-- ===========================================================================
-- 2. Business profile: the seller details printed on every document
-- ===========================================================================

create table if not exists public.business_profiles (
  user_id         uuid primary key default auth.uid()
                    references auth.users (id) on delete cascade,
  registered_name text not null check (char_length(trim(registered_name)) between 1 and 150),
  trade_name      text check (trade_name is null or char_length(trade_name) <= 150),
  tin             text not null check (tin ~ '^[0-9]{9}$'),
  branch_code     text not null default '00000' check (branch_code ~ '^[0-9]{5}$'),
  vat_registered  boolean not null default false,
  address         text not null check (char_length(trim(address)) between 1 and 300),
  updated_at      timestamptz not null default now()
);

grant select, insert, update on public.business_profiles to authenticated;
alter table public.business_profiles enable row level security;

drop policy if exists "profiles: select own" on public.business_profiles;
drop policy if exists "profiles: insert own" on public.business_profiles;
drop policy if exists "profiles: update own" on public.business_profiles;

create policy "profiles: select own" on public.business_profiles
  for select to authenticated using ((select auth.uid()) = user_id);
create policy "profiles: insert own" on public.business_profiles
  for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "profiles: update own" on public.business_profiles
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

-- ===========================================================================
-- 3. New invoice and item columns
-- ===========================================================================

alter table public.invoices
  add column if not exists seller_no              int,
  add column if not exists customer_tin           text,
  add column if not exists customer_address       text,
  add column if not exists bir_invoice_no         text,
  add column if not exists cwt_pct                numeric(5,2)  not null default 0,
  add column if not exists vatable_sales          numeric(12,2) not null default 0,
  add column if not exists vat_exempt_sales       numeric(12,2) not null default 0,
  add column if not exists zero_rated_sales       numeric(12,2) not null default 0,
  add column if not exists withholding_amount     numeric(12,2) not null default 0,
  add column if not exists amount_due             numeric(12,2),
  add column if not exists credited_amount        numeric(12,2) not null default 0,
  add column if not exists issued_at              timestamptz,
  add column if not exists cancelled_at           timestamptz,
  add column if not exists cancel_reason          text,
  add column if not exists seller_registered_name text,
  add column if not exists seller_trade_name      text,
  add column if not exists seller_tin             text,
  add column if not exists seller_address         text,
  add column if not exists seller_vat_registered  boolean;

alter table public.invoice_items
  add column if not exists vat_class text not null default 'vatable';

-- Fill the new columns for invoices made before this update.
update public.invoices set amount_due = total where amount_due is null;
update public.invoices
  set vatable_sales = subtotal - discount_amount
  where tax_amount > 0 and vatable_sales = 0;

with numbered as (
  select id, row_number() over (partition by user_id order by created_at, number) as rn
  from public.invoices
)
update public.invoices i
  set seller_no = n.rn
  from numbered n
  where n.id = i.id and i.seller_no is null;

alter table public.invoices alter column amount_due set not null;

create unique index if not exists invoices_user_seller_no_idx
  on public.invoices (user_id, seller_no);

-- Status can now also be 'cancelled'; other checks for the new columns.
alter table public.invoices drop constraint if exists invoices_status_check;
alter table public.invoices
  add constraint invoices_status_check check (status in ('unpaid', 'paid', 'cancelled'));

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'invoices_new_amounts_check') then
    alter table public.invoices add constraint invoices_new_amounts_check check (
      cwt_pct between 0 and 100
      and vatable_sales >= 0 and vat_exempt_sales >= 0 and zero_rated_sales >= 0
      and withholding_amount >= 0 and amount_due >= 0
      and credited_amount >= 0 and credited_amount <= amount_due
      and (customer_tin is null or char_length(customer_tin) <= 20)
      and (customer_address is null or char_length(customer_address) <= 300)
      and (bir_invoice_no is null or char_length(bir_invoice_no) <= 50)
      and (cancel_reason is null or char_length(cancel_reason) <= 300)
    );
  end if;
  if not exists (select 1 from pg_constraint where conname = 'invoice_items_vat_class_check') then
    alter table public.invoice_items add constraint invoice_items_vat_class_check
      check (vat_class in ('vatable', 'exempt', 'zero'));
  end if;
end $$;

-- ===========================================================================
-- 4. Numbering: 1, 2, 3 ... for each business, with no gaps
-- ===========================================================================

create or replace function public.invoices_assign_number()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.seller_no is null then
    -- One invoice number at a time per business.
    perform pg_advisory_xact_lock(hashtext('invoice_no:' || new.user_id::text));
    select coalesce(max(seller_no), 0) + 1 into new.seller_no
      from public.invoices where user_id = new.user_id;
  end if;
  return new;
end;
$$;

drop trigger if exists invoices_assign_number on public.invoices;
create trigger invoices_assign_number
  before insert on public.invoices
  for each row execute function public.invoices_assign_number();

-- ===========================================================================
-- 5. No deleting: invoices are cancelled instead, so numbers are never lost
-- ===========================================================================

drop policy if exists "invoices: delete own" on public.invoices;
revoke delete on public.invoices from authenticated;

-- ===========================================================================
-- 6. Locking: once an invoice is sent (issued_at set), paid or cancelled,
--    its contents can't change. Changes go through a credit memo.
-- ===========================================================================

create or replace function public.invoices_guard()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if old.status = 'cancelled' then
    raise exception 'This invoice is cancelled and can no longer be changed.'
      using errcode = 'P0001';
  end if;

  if new.status = 'cancelled' and old.status = 'paid' then
    raise exception 'A paid invoice can''t be cancelled. Issue a credit memo instead.'
      using errcode = 'P0001';
  end if;

  if (old.issued_at is not null or old.status <> 'unpaid') and (
       new.customer_name     is distinct from old.customer_name
    or new.customer_contact  is distinct from old.customer_contact
    or new.customer_tin      is distinct from old.customer_tin
    or new.customer_address  is distinct from old.customer_address
    or new.notes             is distinct from old.notes
    or new.issue_date        is distinct from old.issue_date
    or new.due_date          is distinct from old.due_date
    or new.discount_pct      is distinct from old.discount_pct
    or new.tax_pct           is distinct from old.tax_pct
    or new.cwt_pct           is distinct from old.cwt_pct
    or new.subtotal          is distinct from old.subtotal
    or new.discount_amount   is distinct from old.discount_amount
    or new.tax_amount        is distinct from old.tax_amount
    or new.total             is distinct from old.total
    or new.amount_due        is distinct from old.amount_due
    or new.seller_no         is distinct from old.seller_no
    or new.seller_tin        is distinct from old.seller_tin
  ) then
    raise exception 'This invoice is locked because it was sent or paid. Issue a credit memo instead.'
      using errcode = 'P0001';
  end if;

  return new;
end;
$$;

drop trigger if exists invoices_guard on public.invoices;
create trigger invoices_guard
  before update on public.invoices
  for each row execute function public.invoices_guard();

create or replace function public.invoice_items_guard()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_invoice uuid;
  v_locked  boolean;
begin
  if tg_op = 'DELETE' then
    v_invoice := old.invoice_id;
  else
    v_invoice := new.invoice_id;
  end if;

  select (issued_at is not null or status <> 'unpaid') into v_locked
    from public.invoices where id = v_invoice;

  if coalesce(v_locked, false) then
    raise exception 'This invoice is locked because it was sent or paid. Issue a credit memo instead.'
      using errcode = 'P0001';
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists invoice_items_guard on public.invoice_items;
create trigger invoice_items_guard
  before insert or update or delete on public.invoice_items
  for each row execute function public.invoice_items_guard();

-- ===========================================================================
-- 7. Create and edit an invoice with its items in ONE transaction.
--    Both run with the caller's permissions, so Row Level Security applies.
-- ===========================================================================

create or replace function public.create_invoice(p_invoice jsonb, p_items jsonb)
returns uuid
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_id uuid;
begin
  insert into public.invoices (
    customer_name, customer_contact, customer_tin, customer_address, notes,
    bir_invoice_no, issue_date, due_date, discount_pct, tax_pct, cwt_pct,
    subtotal, discount_amount, tax_amount, total,
    vatable_sales, vat_exempt_sales, zero_rated_sales, withholding_amount, amount_due,
    seller_registered_name, seller_trade_name, seller_tin, seller_address,
    seller_vat_registered
  ) values (
    p_invoice->>'customer_name',
    nullif(p_invoice->>'customer_contact', ''),
    nullif(p_invoice->>'customer_tin', ''),
    nullif(p_invoice->>'customer_address', ''),
    nullif(p_invoice->>'notes', ''),
    nullif(p_invoice->>'bir_invoice_no', ''),
    (p_invoice->>'issue_date')::date,
    nullif(p_invoice->>'due_date', '')::date,
    (p_invoice->>'discount_pct')::numeric,
    (p_invoice->>'tax_pct')::numeric,
    coalesce((p_invoice->>'cwt_pct')::numeric, 0),
    (p_invoice->>'subtotal')::numeric,
    (p_invoice->>'discount_amount')::numeric,
    (p_invoice->>'tax_amount')::numeric,
    (p_invoice->>'total')::numeric,
    coalesce((p_invoice->>'vatable_sales')::numeric, 0),
    coalesce((p_invoice->>'vat_exempt_sales')::numeric, 0),
    coalesce((p_invoice->>'zero_rated_sales')::numeric, 0),
    coalesce((p_invoice->>'withholding_amount')::numeric, 0),
    (p_invoice->>'amount_due')::numeric,
    nullif(p_invoice->>'seller_registered_name', ''),
    nullif(p_invoice->>'seller_trade_name', ''),
    nullif(p_invoice->>'seller_tin', ''),
    nullif(p_invoice->>'seller_address', ''),
    (p_invoice->>'seller_vat_registered')::boolean
  )
  returning id into v_id;

  insert into public.invoice_items
    (invoice_id, position, description, quantity, unit_price, line_total, vat_class)
  select
    v_id,
    (item->>'position')::int,
    item->>'description',
    (item->>'quantity')::numeric,
    (item->>'unit_price')::numeric,
    (item->>'line_total')::numeric,
    coalesce(item->>'vat_class', 'vatable')
  from jsonb_array_elements(p_items) as item;

  return v_id;
end;
$$;

create or replace function public.update_invoice(p_id uuid, p_invoice jsonb, p_items jsonb)
returns void
language plpgsql
security invoker
set search_path = public
as $$
begin
  update public.invoices set
    customer_name          = p_invoice->>'customer_name',
    customer_contact       = nullif(p_invoice->>'customer_contact', ''),
    customer_tin           = nullif(p_invoice->>'customer_tin', ''),
    customer_address       = nullif(p_invoice->>'customer_address', ''),
    notes                  = nullif(p_invoice->>'notes', ''),
    bir_invoice_no         = nullif(p_invoice->>'bir_invoice_no', ''),
    issue_date             = (p_invoice->>'issue_date')::date,
    due_date               = nullif(p_invoice->>'due_date', '')::date,
    discount_pct           = (p_invoice->>'discount_pct')::numeric,
    tax_pct                = (p_invoice->>'tax_pct')::numeric,
    cwt_pct                = coalesce((p_invoice->>'cwt_pct')::numeric, 0),
    subtotal               = (p_invoice->>'subtotal')::numeric,
    discount_amount        = (p_invoice->>'discount_amount')::numeric,
    tax_amount             = (p_invoice->>'tax_amount')::numeric,
    total                  = (p_invoice->>'total')::numeric,
    vatable_sales          = coalesce((p_invoice->>'vatable_sales')::numeric, 0),
    vat_exempt_sales       = coalesce((p_invoice->>'vat_exempt_sales')::numeric, 0),
    zero_rated_sales       = coalesce((p_invoice->>'zero_rated_sales')::numeric, 0),
    withholding_amount     = coalesce((p_invoice->>'withholding_amount')::numeric, 0),
    amount_due             = coalesce((p_invoice->>'amount_due')::numeric, (p_invoice->>'total')::numeric),
    seller_registered_name = nullif(p_invoice->>'seller_registered_name', ''),
    seller_trade_name      = nullif(p_invoice->>'seller_trade_name', ''),
    seller_tin             = nullif(p_invoice->>'seller_tin', ''),
    seller_address         = nullif(p_invoice->>'seller_address', ''),
    seller_vat_registered  = (p_invoice->>'seller_vat_registered')::boolean
  where id = p_id;

  if not found then
    raise exception 'Invoice not found' using errcode = 'P0002';
  end if;

  delete from public.invoice_items where invoice_id = p_id;

  insert into public.invoice_items
    (invoice_id, position, description, quantity, unit_price, line_total, vat_class)
  select
    p_id,
    (item->>'position')::int,
    item->>'description',
    (item->>'quantity')::numeric,
    (item->>'unit_price')::numeric,
    (item->>'line_total')::numeric,
    coalesce(item->>'vat_class', 'vatable')
  from jsonb_array_elements(p_items) as item;
end;
$$;

revoke all on function public.create_invoice(jsonb, jsonb) from public, anon;
revoke all on function public.update_invoice(uuid, jsonb, jsonb) from public, anon;
grant execute on function public.create_invoice(jsonb, jsonb) to authenticated;
grant execute on function public.update_invoice(uuid, jsonb, jsonb) to authenticated;

-- ===========================================================================
-- 8. Credit memos: the way to change an invoice after it is locked
-- ===========================================================================

create table if not exists public.credit_memos (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  invoice_id  uuid not null references public.invoices (id) on delete restrict,
  memo_no     int,
  issue_date  date not null default current_date,
  reason      text not null check (char_length(trim(reason)) between 1 and 300),
  amount      numeric(12,2) not null check (amount > 0),
  vat_amount  numeric(12,2) not null default 0 check (vat_amount >= 0 and vat_amount <= amount),
  created_at  timestamptz not null default now()
);

create unique index if not exists credit_memos_user_memo_no_idx
  on public.credit_memos (user_id, memo_no);
create index if not exists credit_memos_invoice_idx on public.credit_memos (invoice_id);

grant select, insert on public.credit_memos to authenticated;
alter table public.credit_memos enable row level security;

drop policy if exists "memos: select own" on public.credit_memos;
drop policy if exists "memos: insert own" on public.credit_memos;

create policy "memos: select own" on public.credit_memos
  for select to authenticated using ((select auth.uid()) = user_id);
create policy "memos: insert own" on public.credit_memos
  for insert to authenticated
  with check (
    (select auth.uid()) = user_id
    and exists (
      select 1 from public.invoices i
      where i.id = invoice_id and i.user_id = (select auth.uid())
    )
  );
-- No update or delete policies: credit memos are final.

create or replace function public.credit_memos_before_insert()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_inv public.invoices%rowtype;
begin
  select * into v_inv from public.invoices where id = new.invoice_id;
  if not found then
    raise exception 'Invoice not found' using errcode = 'P0002';
  end if;
  if v_inv.status = 'cancelled' then
    raise exception 'This invoice is cancelled.' using errcode = 'P0001';
  end if;
  if v_inv.issued_at is null and v_inv.status = 'unpaid' then
    raise exception 'This invoice can still be edited. Change it directly instead of issuing a credit memo.'
      using errcode = 'P0001';
  end if;
  if new.amount > v_inv.amount_due - v_inv.credited_amount then
    raise exception 'The credit memo is larger than what is left on the invoice.'
      using errcode = 'P0001';
  end if;
  if new.issue_date < v_inv.issue_date then
    raise exception 'The credit memo date can''t be before the invoice date.'
      using errcode = 'P0001';
  end if;

  perform pg_advisory_xact_lock(hashtext('memo_no:' || new.user_id::text));
  select coalesce(max(memo_no), 0) + 1 into new.memo_no
    from public.credit_memos where user_id = new.user_id;
  return new;
end;
$$;

drop trigger if exists credit_memos_before_insert on public.credit_memos;
create trigger credit_memos_before_insert
  before insert on public.credit_memos
  for each row execute function public.credit_memos_before_insert();

create or replace function public.credit_memos_after_insert()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  update public.invoices
    set credited_amount = credited_amount + new.amount
    where id = new.invoice_id;
  return new;
end;
$$;

drop trigger if exists credit_memos_after_insert on public.credit_memos;
create trigger credit_memos_after_insert
  after insert on public.credit_memos
  for each row execute function public.credit_memos_after_insert();

-- Make the API see the new tables, columns and functions right away.
notify pgrst, 'reload schema';
