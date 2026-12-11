-- InvoiceEase database update 002: due dates and editing invoices.
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to run again. (New projects can run schema.sql instead; it already
-- includes everything below.)

-- 1. Optional due date on each invoice -----------------------------------------

alter table public.invoices add column if not exists due_date date;

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'invoices_due_after_issue'
  ) then
    alter table public.invoices
      add constraint invoices_due_after_issue
      check (due_date is null or due_date >= issue_date);
  end if;
end $$;

-- 2. Edit an invoice and replace its items in ONE transaction ------------------
-- Runs with the caller's permissions (security invoker), so the Row Level
-- Security policies still apply: users can only edit their own invoices.
-- If anything fails, nothing is changed.

create or replace function public.update_invoice(
  p_id uuid,
  p_invoice jsonb,
  p_items jsonb
)
returns void
language plpgsql
security invoker
set search_path = public
as $$
begin
  update public.invoices set
    customer_name    = p_invoice->>'customer_name',
    customer_contact = nullif(p_invoice->>'customer_contact', ''),
    notes            = nullif(p_invoice->>'notes', ''),
    issue_date       = (p_invoice->>'issue_date')::date,
    due_date         = nullif(p_invoice->>'due_date', '')::date,
    discount_pct     = (p_invoice->>'discount_pct')::numeric,
    tax_pct          = (p_invoice->>'tax_pct')::numeric,
    subtotal         = (p_invoice->>'subtotal')::numeric,
    discount_amount  = (p_invoice->>'discount_amount')::numeric,
    tax_amount       = (p_invoice->>'tax_amount')::numeric,
    total            = (p_invoice->>'total')::numeric
  where id = p_id;

  if not found then
    raise exception 'Invoice not found' using errcode = 'P0002';
  end if;

  delete from public.invoice_items where invoice_id = p_id;

  insert into public.invoice_items
    (invoice_id, position, description, quantity, unit_price, line_total)
  select
    p_id,
    (item->>'position')::int,
    item->>'description',
    (item->>'quantity')::numeric,
    (item->>'unit_price')::numeric,
    (item->>'line_total')::numeric
  from jsonb_array_elements(p_items) as item;
end;
$$;

revoke all on function public.update_invoice(uuid, jsonb, jsonb) from public, anon;
grant execute on function public.update_invoice(uuid, jsonb, jsonb) to authenticated;

-- Make the API see the new column and function right away.
notify pgrst, 'reload schema';
