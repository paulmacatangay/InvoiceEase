![InvoiceEase](assets/images/wordmark.png)

# InvoiceEase

An Android app for freelancers and small online sellers: create invoices with
automatic totals, export them as PDF, track Paid / Unpaid, and see monthly
earnings. CS 413 final project (Macatangay & Medina).

Built with Flutter and Supabase (Auth + Postgres), following the layered
design from Lab Activity 2.

## How the code maps to the LA2 design

| LA2 component | File |
|---|---|
| Invoice Form (UI) | `lib/screens/invoice_form_screen.dart` |
| InvoiceController | `lib/controllers/invoice_controller.dart` |
| InvoiceService (validation + calculator) | `lib/services/invoice_service.dart` |
| InvoiceRepository (interface) | `lib/data/invoice_repository.dart` |
| InvoiceRepository (Supabase wrapper) | `lib/data/supabase_invoice_repository.dart` |
| PdfExporter (wrapper around `pdf` / `printing`) | `lib/services/pdf_exporter.dart` |
| Supabase API + Auth, Postgres | `supabase/schema.sql`, `lib/services/auth_service.dart` |

Other screens: login / sign-up, business profile, invoice list with search
and status toggle, invoice detail, credit memos, monthly earnings chart
(`fl_chart`).

## Philippine invoicing details

- **Business profile** (account menu → Business profile): registered name,
  trade name, TIN and branch code, VAT status and registered address. Printed
  on every document and saved with each invoice, so old documents keep the
  details they were issued with.
- **Customer TIN and address** on each invoice.
- **VAT:** VAT-registered sellers add 12% VAT to VATable items and get the
  VATable / VAT-exempt / zero-rated breakdown. Non-VAT sellers get no VAT
  line and "NON-VAT REG TIN".
- **Withholding tax:** "Less: Withholding Tax" (1%, 2%, 5%, 10% or 15%) taken
  from sales before VAT, and the amount due after it.
- **Numbering:** each business has its own numbers (INV-000001, 000002, ...)
  with no gaps. Credit memos are numbered the same way (CM-000001, ...).
- **Honest labels:** the app is not a BIR-registered invoicing system, so
  unpaid invoices print as a **Billing Statement** and paid ones as an
  **Acknowledgment Receipt**, with "This document is not a BIR-registered
  invoice. THIS DOCUMENT IS NOT VALID FOR CLAIM OF INPUT TAX." on every page.
  An optional **BIR invoice no.** links the document to the seller's own
  BIR-registered invoice.
- **No deleting, and locking:** invoices are cancelled (with a reason), never
  deleted. Sharing a billing statement or marking it paid locks it; after
  that, changes go through a **credit memo**. The database enforces all of
  this with triggers, not just the app.

Invoices have an invoice date and an optional due date (unpaid invoices past
their due date show as Overdue). Unsaved forms are kept on the phone as
drafts (`lib/services/draft_store.dart`, using `shared_preferences`), so
closing the app before saving does not lose them.

Flow: Invoice Form → InvoiceController → InvoiceService (`calculateTotals()`)
→ InvoiceRepository (`saveInvoice()`) → Supabase → Postgres, then
InvoiceController → PdfExporter for the PDF.

## Setup (matches LA3 Worksheet C)

### 1. Prerequisites

- Flutter SDK **3.35 or newer** (Dart 3.9+). Check with `flutter --version`.
- Android Studio with the Android SDK, or the Android command-line tools
- An Android phone with USB debugging on, or an emulator
- VS Code with the **Flutter** extension (optional but recommended)

Run `flutter doctor` and fix anything marked with an X for Flutter and the
Android toolchain.

### 2. Generate the Android project files

This repository holds the app code only. Run this once inside the project
folder to create the `android/` build files around it:

```bash
flutter create . --platforms=android --org com.invoiceease --project-name invoiceease
```

`flutter create` does not overwrite files that already exist, so `lib/`,
`test/`, `pubspec.yaml` and `android/app/src/main/AndroidManifest.xml`
(which already has the INTERNET permission) stay as they are.

Then get the packages:

```bash
flutter pub get
```

Commit the generated `android/` folder and `pubspec.lock`. After that, anyone
who clones the repository skips `flutter create` and only runs
`flutter pub get`.

### 3. Create the Supabase backend

1. Create a free project at supabase.com.
2. Open **SQL Editor → New query**, paste all of `supabase/schema.sql`, and
   click **Run**. This creates the `invoices` and `invoice_items` tables,
   their Row Level Security policies, the due date column and the
   `update_invoice` function used for editing.
   **Already set up the database earlier?** Run
   `supabase/update_003_compliance.sql` once instead (it includes update
   002). It's safe to run again.
3. In **Table Editor**, check that both tables show RLS as enabled.
4. For testing only, you may turn off **Authentication → Sign In / Providers
   → Email → Confirm email** so new test accounts can log in right away.

### 4. Configure the app

```bash
cp .env.example .env
```

Open `.env` and fill in `SUPABASE_URL` and `SUPABASE_ANON_KEY` from
**Project Settings → API Keys** (the anon / publishable key).
Never use the service_role / secret key: `.env` is bundled inside the app.
`.env` is in `.gitignore`, so it is never committed.

If the values are missing, the app opens a "Setup needed" screen instead of
crashing.

### 5. Run

```bash
flutter run
```

Or in VS Code: open the folder, pick your device in the status bar, and press
F5 (launch configs are in `.vscode/launch.json`).

Sign up with a test account. If email confirmation is on, confirm the email
first, then log in.

### 6. Build the release APK

```bash
flutter build apk --release
```

The APK is at `build/app/outputs/flutter-apk/app-release.apk`. Copy it to a
phone and install it. (Release builds are signed with the debug key by
default, which is fine for testing and demos, not for the Play Store.)

### 7. End-to-end check

Log in, create an invoice (for example 2 × PHP 250.00 and 3 × PHP 99.50,
10% discount, 12% tax → total PHP 804.89), export the PDF, then mark it Paid
and open **Monthly earnings**.

## Demo data (for presentations)

`supabase/seed_demo.sql` fills one account with a sample business
("Santos Prints & Crafts", demo TIN 000-123-456) and 14 invoices: paid
invoices over the last 6 months (so the Earnings chart has bars), unpaid ones
(one overdue, one still editable), one cancelled invoice and one credit memo.
Dates are counted back from the day you run it. Everything is fictional.

1. Sign up a separate demo account in the app (for example
   `yourname+demo@gmail.com`). Invoices can't be deleted, so keep demo data
   out of your real account.
2. Put its email on the `CHANGE THIS` line of `supabase/seed_demo.sql`.
3. Run the file in **SQL Editor**, then log in as the demo account and pull
   down to refresh.

The script refuses an account that already has invoices. To load the demo
data again, run `supabase/demo_reset.sql` (same email line) first; it only
works on an account with the demo TIN.

**Screenshots and PDFs for the presentation:** `tool/demo_screenshots_test.dart`
renders the app's real screens and PDFs with the same demo business and
invoices, without Supabase:

```bash
flutter test tool/demo_screenshots_test.dart
```

The PNGs (1080 px wide) and PDFs go to `build/demo_screenshots/`.

## Tests

```bash
flutter test
```

`test/invoice_service_test.dart` covers the calculator (VAT classes,
withholding tax), validation, locking, cancelling, credit memos, the
business profile and the PDFs (LA3 TC-01 to TC-04 and TC-07) without
touching Supabase.

## Known limitations

These are the weaknesses recorded in LA3, not fixed yet:

- **Drafts, not offline saving (TC-04).** Unsaved forms are now kept on the
  phone as drafts, so closing the app no longer loses them. Saving to Supabase
  still needs internet; there is no automatic retry yet. Drafts stay on the
  phone they were typed on.
- **Money as doubles (TC-03).** Totals are rounded to 2 decimals at every
  step and stored as `numeric(12,2)`. Planned: compute in centavos.
- **Not a BIR-registered system.** The documents are billing statements and
  acknowledgment receipts, not BIR invoices. Real BIR invoices still need an
  ATP booklet or a BIR-registered system (Acknowledgement Certificate), and
  covered taxpayers need BIR e-invoicing (EIS).
- **Credit memos are amount-based**, not per item.
