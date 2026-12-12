-- InvoiceEase: clear a DEMO account so supabase/seed_demo.sql can load it again
--
-- Deletes every invoice, invoice item, credit memo and the business profile
-- of one account. The app itself never deletes invoices; this is only for
-- resetting demo data before a recording.
--
-- Safety: it only works on an account whose business profile has the demo
-- TIN (000-123-456) that seed_demo.sql uses. Any other account is refused
-- and nothing is deleted.
--
-- How to use: put the demo account's email on the "CHANGE THIS" line, then
-- Supabase dashboard -> SQL Editor -> New query -> paste -> Run.
-- Then run seed_demo.sql again.

do $$
declare
  v_email text := 'yourname+demo@gmail.com';   -- CHANGE THIS to the demo account's email
  v_uid   uuid;
  v_count int;
begin
  select id into v_uid from auth.users where lower(email) = lower(trim(v_email));
  if v_uid is null then
    raise exception 'No account uses the email "%". Nothing was deleted.', v_email;
  end if;
  if not exists (
    select 1 from public.business_profiles where user_id = v_uid and tin = '000123456'
  ) then
    raise exception 'Only demo accounts can be reset, and "%" does not have the demo business (TIN 000-123-456). Nothing was deleted.', v_email;
  end if;

  select count(*) into v_count from public.invoices where user_id = v_uid;

  delete from public.credit_memos where user_id = v_uid;
  delete from public.invoices where user_id = v_uid;   -- their items are deleted with them
  delete from public.business_profiles where user_id = v_uid;

  raise notice 'Cleared % invoices and the demo business from %.', v_count, v_email;
end $$;
