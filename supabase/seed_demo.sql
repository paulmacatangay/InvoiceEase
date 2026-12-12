-- InvoiceEase demo data (for presentations and screen recordings)
--
-- Loads a sample business and 14 invoices into ONE account:
--   - paid invoices spread over the last 6 months (fills the Earnings chart)
--   - unpaid ones, one of them overdue, one still editable
--   - one cancelled invoice (with a reason) and one credit memo
-- Dates are counted back from today, so the data always looks recent.
--
-- How to use:
--   1. In the app, sign up a separate demo account (for example
--      yourname+demo@gmail.com). Invoices can never be deleted in the app,
--      so keep demo data out of your real account.
--   2. Put that account's email on the line marked "CHANGE THIS" below.
--   3. Supabase dashboard -> SQL Editor -> New query -> paste this file -> Run.
--   4. In the app, log in as the demo account and pull down to refresh.
--
-- Everything is fictional: the business, TINs, customers and phone numbers.
-- The script stops without changing anything if the account already has
-- invoices. To load it again, run supabase/demo_reset.sql first.
-- Needs schema.sql (or update_003_compliance.sql) to have been run.

do $$
declare
  v_email text := 'paulmacatangay+demo@gmail.com';   -- CHANGE THIS to the demo account's email

  v_uid    uuid;
  v_spec   jsonb;
  v_items  jsonb;
  v_id     uuid;
  v_issue  date;
  v_sub    numeric;
  v_disc   numeric;
  v_net    numeric;
  v_tax    numeric;
  v_total  numeric;
  v_wht    numeric;
  v_due    numeric;
  v_tz     constant text := 'Asia/Manila';

  -- The sample business (printed on every document).
  c_name    constant text := 'Maria Clara Santos';
  c_trade   constant text := 'Santos Prints & Crafts';
  c_tin     constant text := '000123456';
  c_branch  constant text := '00000';
  c_address constant text := '123 Rizal Street, Brgy. Alangilan, Batangas City, Batangas 4200';

  -- One entry per invoice, oldest first so the numbers run INV-000001 upward.
  --   ago: days before today it was issued   due: days after issue (optional)
  --   disc / cwt: discount and withholding tax rates in %
  --   sent: shared as a billing statement    paid: days before today it was paid
  --   cancel: cancel reason                  memo: credit memo
  c_specs constant jsonb := $json$[
    {"customer": "Bea's Bakeshop", "contact": "0917 000 1001", "address": "Kumintang Ilaya, Batangas City",
     "ago": 157, "due": 15, "items": [["Sticker labels (per sheet)", 40, 25], ["Calling cards (box of 100)", 2, 350]],
     "sent": true, "paid": 150},
    {"customer": "JM Events & Catering Corp.", "contact": "0917 000 1002", "tin": "000234567000",
     "address": "P. Burgos Street, Batangas City", "ago": 143, "due": 15, "cwt": 1,
     "items": [["Tarpaulin print, 3 x 6 ft", 4, 450]], "sent": true, "paid": 132},
    {"customer": "Carlo Reyes", "contact": "0917 000 1003", "ago": 124, "disc": 5,
     "items": [["T-shirt print, front design", 12, 280]], "sent": true, "paid": 116},
    {"customer": "Andrea Villanueva", "contact": "0917 000 1004", "ago": 107,
     "items": [["Personalized mug print", 6, 180]], "sent": true, "paid": 100},
    {"customer": "Batangas Smile Dental Clinic", "contact": "0917 000 1005", "tin": "000345678000",
     "address": "Alangilan, Batangas City", "ago": 91, "due": 30, "cwt": 2,
     "items": [["Logo design", 1, 1500], ["Calling cards (box of 100)", 3, 350]], "sent": true, "paid": 73,
     "memo": {"ago": 70, "amount": 392, "reason": "Returned 1 box of calling cards (misprint)"}},
    {"customer": "Alangilan Coffee Corner", "contact": "0917 000 1006", "address": "Alangilan, Batangas City",
     "ago": 78, "items": [["Menu board layout (per page)", 2, 500], ["Tarpaulin print, 3 x 6 ft", 1, 450]],
     "sent": true, "paid": 68},
    {"customer": "Bea's Bakeshop", "contact": "0917 000 1001", "address": "Kumintang Ilaya, Batangas City",
     "ago": 64, "due": 15, "items": [["Sticker labels (per sheet)", 60, 25]], "sent": true, "paid": 53},
    {"customer": "JM Events & Catering Corp.", "contact": "0917 000 1002", "tin": "000234567000",
     "address": "P. Burgos Street, Batangas City", "ago": 50, "due": 30, "disc": 10, "cwt": 1,
     "items": [["Tarpaulin print, 3 x 6 ft", 6, 450], ["T-shirt print, front design", 20, 280]],
     "sent": true, "paid": 32},
    {"customer": "Carlo Reyes", "contact": "0917 000 1003", "ago": 36,
     "items": [["Calling cards (box of 100)", 1, 350]],
     "cancel": "Customer changed the design. Replaced by the next invoice."},
    {"customer": "Carlo Reyes", "contact": "0917 000 1003", "ago": 35,
     "items": [["Calling cards (box of 100)", 2, 350]], "sent": true, "paid": 28,
     "notes": "Replaces the cancelled invoice for the old design."},
    {"customer": "Andrea Villanueva", "contact": "0917 000 1004", "ago": 24, "due": 14,
     "items": [["Personalized mug print", 10, 180]], "sent": true},
    {"customer": "Alangilan Coffee Corner", "contact": "0917 000 1006", "address": "Alangilan, Batangas City",
     "ago": 9, "items": [["Menu board layout (per page)", 3, 500], ["Sticker labels (per sheet)", 20, 25]],
     "sent": true, "paid": 3},
    {"customer": "Batangas Smile Dental Clinic", "contact": "0917 000 1005", "tin": "000345678000",
     "address": "Alangilan, Batangas City", "ago": 4, "due": 14,
     "items": [["Tarpaulin print, 3 x 6 ft", 2, 450]], "sent": true},
    {"customer": "Bea's Bakeshop", "contact": "0917 000 1001", "address": "Kumintang Ilaya, Batangas City",
     "ago": 1, "due": 15, "items": [["Calling cards (box of 100)", 4, 350]],
     "notes": "Thank you for your business!"}
  ]$json$;
begin
  select id into v_uid from auth.users where lower(email) = lower(trim(v_email));
  if v_uid is null then
    raise exception 'No account uses the email "%". Sign it up in the app first, then put its email in this script.', v_email;
  end if;
  if exists (select 1 from public.invoices where user_id = v_uid) then
    raise exception 'The account "%" already has invoices, so nothing was loaded. Use a new demo account, or run supabase/demo_reset.sql for this account first.', v_email;
  end if;

  -- Act as that user for this transaction, the same way the app does:
  -- auth.uid() returns the demo account, so new rows belong to it.
  perform set_config('request.jwt.claims', json_build_object('sub', v_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', v_uid::text, true);

  insert into public.business_profiles (user_id, registered_name, trade_name, tin, branch_code, vat_registered, address)
  values (v_uid, c_name, c_trade, c_tin, c_branch, true, c_address)
  on conflict (user_id) do update set
    registered_name = excluded.registered_name, trade_name = excluded.trade_name,
    tin = excluded.tin, branch_code = excluded.branch_code,
    vat_registered = excluded.vat_registered, address = excluded.address, updated_at = now();

  for v_spec in select value from jsonb_array_elements(c_specs) loop
    v_issue := current_date - (v_spec->>'ago')::int;

    -- Line items, totalled the same way the app's InvoiceService does
    -- (all items VATable, 12% VAT, amounts rounded to the centavo).
    select jsonb_agg(jsonb_build_object(
             'position', ord - 1,
             'description', it->>0,
             'quantity', (it->>1)::numeric,
             'unit_price', (it->>2)::numeric,
             'line_total', round((it->>1)::numeric * (it->>2)::numeric, 2),
             'vat_class', 'vatable') order by ord),
           round(sum(round((it->>1)::numeric * (it->>2)::numeric, 2)), 2)
      into v_items, v_sub
      from jsonb_array_elements(v_spec->'items') with ordinality as t(it, ord);

    v_disc  := round(v_sub * coalesce((v_spec->>'disc')::numeric, 0) / 100, 2);
    v_net   := v_sub - v_disc;
    v_tax   := round(v_net * 12 / 100, 2);
    v_total := v_net + v_tax;
    v_wht   := round(v_net * coalesce((v_spec->>'cwt')::numeric, 0) / 100, 2);
    v_due   := v_total - v_wht;

    v_id := public.create_invoice(
      jsonb_build_object(
        'customer_name', v_spec->>'customer',
        'customer_contact', coalesce(v_spec->>'contact', ''),
        'customer_tin', coalesce(regexp_replace(v_spec->>'tin', '^(\d{3})(\d{3})(\d{3})(\d+)$', '\1-\2-\3-\4'), ''),
        'customer_address', coalesce(v_spec->>'address', ''),
        'notes', coalesce(v_spec->>'notes', ''),
        'bir_invoice_no', '',
        'issue_date', v_issue::text,
        'due_date', coalesce((v_issue + (v_spec->>'due')::int)::text, ''),
        'discount_pct', coalesce((v_spec->>'disc')::numeric, 0),
        'tax_pct', 12,
        'cwt_pct', coalesce((v_spec->>'cwt')::numeric, 0),
        'subtotal', v_sub,
        'discount_amount', v_disc,
        'tax_amount', v_tax,
        'total', v_total,
        'vatable_sales', v_net,
        'vat_exempt_sales', 0,
        'zero_rated_sales', 0,
        'withholding_amount', v_wht,
        'amount_due', v_due,
        'seller_registered_name', c_name,
        'seller_trade_name', c_trade,
        'seller_tin', substr(c_tin, 1, 3) || '-' || substr(c_tin, 4, 3) || '-' || substr(c_tin, 7, 3) || '-' || c_branch,
        'seller_address', c_address,
        'seller_vat_registered', true
      ),
      v_items
    );

    -- Back-date it and set where it is in its life: sent, paid or cancelled.
    update public.invoices set
      created_at    = (v_issue + time '09:30') at time zone v_tz,
      issued_at     = case when (v_spec->>'sent')::boolean then (v_issue + time '10:00') at time zone v_tz end,
      status        = case when v_spec ? 'cancel' then 'cancelled'
                           when v_spec ? 'paid' then 'paid' else 'unpaid' end,
      paid_at       = case when v_spec ? 'paid'
                           then (current_date - (v_spec->>'paid')::int + time '15:00') at time zone v_tz end,
      cancelled_at  = case when v_spec ? 'cancel' then (v_issue + 1 + time '11:00') at time zone v_tz end,
      cancel_reason = v_spec->>'cancel'
    where id = v_id;

    if v_spec ? 'memo' then
      insert into public.credit_memos (user_id, invoice_id, issue_date, reason, amount, vat_amount, created_at)
      values (
        v_uid, v_id,
        current_date - (v_spec->'memo'->>'ago')::int,
        v_spec->'memo'->>'reason',
        (v_spec->'memo'->>'amount')::numeric,
        -- VAT part of the memo, worked out like the app does.
        round((v_spec->'memo'->>'amount')::numeric * v_tax / v_total, 2),
        (current_date - (v_spec->'memo'->>'ago')::int + time '14:00') at time zone v_tz
      );
    end if;
  end loop;

  raise notice 'Loaded the demo business and % invoices into %.', jsonb_array_length(c_specs), v_email;
end $$;
