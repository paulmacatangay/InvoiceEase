import 'package:flutter/foundation.dart';

import '../data/invoice_repository.dart';
import '../models/business_profile.dart';
import '../models/credit_memo.dart';
import '../models/invoice.dart';
import '../services/invoice_service.dart';
import '../services/pdf_exporter.dart';

/// Result of submitting the invoice form.
sealed class SaveResult {
  const SaveResult();
}

final class SaveSuccess extends SaveResult {
  const SaveSuccess(this.invoice);
  final Invoice invoice;
}

final class SaveInvalid extends SaveResult {
  const SaveInvalid(this.errors);
  final Map<String, String> errors;
}

final class SaveFailure extends SaveResult {
  const SaveFailure(this.message, {this.sessionExpired = false});
  final String message;
  final bool sessionExpired;
}

/// Receives requests from the screens and coordinates the steps.
/// Holds no business rules and no database code (LA2, Worksheet B).
///
/// Methods other than [submit] and [submitEdit] throw [ValidationException],
/// [InvoiceRuleException] or [RepositoryException] for the screen to show.
class InvoiceController {
  InvoiceController({
    required InvoiceService service,
    required PdfExporter pdfExporter,
  })  : _service = service,
        _pdf = pdfExporter;

  final InvoiceService _service;
  final PdfExporter _pdf;

  /// The business profile, shared by all screens. Null until loaded or if
  /// it was never set up.
  final ValueNotifier<BusinessProfile?> profile = ValueNotifier(null);
  bool _profileLoaded = false;

  // -------------------------------------------------------------- profile

  Future<BusinessProfile?> loadProfile({bool refresh = false}) async {
    if (_profileLoaded && !refresh) return profile.value;
    profile.value = await _service.loadProfile();
    _profileLoaded = true;
    return profile.value;
  }

  Map<String, String> validateProfile(BusinessProfile value) =>
      _service.validateProfile(value);

  Future<BusinessProfile> saveProfile(BusinessProfile value) async {
    final saved = await _service.saveProfile(value);
    profile.value = saved;
    _profileLoaded = true;
    return saved;
  }

  // ------------------------------------------------------------- invoices

  InvoiceTotals previewTotals(
    List<LineItem> items,
    double discountPct,
    double taxPct, {
    double cwtPct = 0,
  }) =>
      _service.previewTotals(items, discountPct, taxPct, cwtPct: cwtPct);

  /// Steps 2-6 of the LA2 workflow: validate, compute, save.
  Future<SaveResult> submit(InvoiceDraft draft) async {
    debugPrint('[InvoiceController] received: customer="${draft.customerName}", '
        'items=${draft.items.length}, discount=${draft.discountPct}%, '
        'vat=${draft.taxPct}%, cwt=${draft.cwtPct}%');
    try {
      final invoice = await _service.createInvoice(draft);
      final t = invoice.totals;
      debugPrint('[InvoiceService] totals: subtotal=${t.subtotal}, '
          'discount=${t.discount}, vat=${t.tax}, total=${t.total}, '
          'withholding=${t.withholding}, due=${t.amountDue}');
      return SaveSuccess(invoice);
    } on ValidationException catch (e) {
      return SaveInvalid(e.errors);
    } on RepositoryException catch (e) {
      return SaveFailure(e.message, sessionExpired: e.sessionExpired);
    }
  }

  /// Saves changes to an invoice that is not locked yet.
  Future<SaveResult> submitEdit(Invoice existing, InvoiceDraft draft) async {
    debugPrint('[InvoiceController] edit ${existing.id}: '
        'customer="${draft.customerName}", items=${draft.items.length}');
    try {
      return SaveSuccess(await _service.updateInvoice(existing, draft));
    } on ValidationException catch (e) {
      return SaveInvalid(e.errors);
    } on InvoiceRuleException catch (e) {
      return SaveFailure(e.message);
    } on RepositoryException catch (e) {
      return SaveFailure(e.message, sessionExpired: e.sessionExpired);
    }
  }

  Future<List<Invoice>> loadInvoices() => _service.listInvoices();

  Future<Invoice?> loadInvoice(String id) => _service.getInvoice(id);

  Future<Invoice> toggleStatus(Invoice invoice) =>
      _service.setStatus(invoice, invoice.status.toggled);

  Future<Invoice> cancelInvoice(Invoice invoice, String reason) =>
      _service.cancelInvoice(invoice, reason);

  Future<Invoice> updateBirInvoiceNo(Invoice invoice, String value) =>
      _service.updateBirInvoiceNo(invoice, value);

  Future<List<MonthTotal>> loadMonthlyEarnings() => _service.monthlyEarnings();

  // --------------------------------------------------------- credit memos

  Future<List<CreditMemo>> loadCreditMemos(Invoice invoice) =>
      _service.listCreditMemos(invoice);

  Map<String, String> validateCreditMemo(Invoice invoice, CreditMemoDraft draft) =>
      _service.validateCreditMemo(invoice, draft);

  double creditMemoVat(Invoice invoice, double amount) =>
      _service.creditMemoVat(invoice, amount);

  Future<CreditMemo> createCreditMemo(Invoice invoice, CreditMemoDraft draft) =>
      _service.createCreditMemo(invoice, draft);

  // ----------------------------------------------------------------- PDFs

  /// Step 7 of the LA2 workflow: share the billing statement (unpaid) or
  /// acknowledgment receipt (paid) as a PDF.
  ///
  /// Sharing an unlocked invoice first records it as sent, which locks it,
  /// so what the customer received can't be changed afterwards. Returns the
  /// invoice as it is after sharing.
  Future<Invoice> shareInvoicePdf(
    Invoice invoice, {
    required String fallbackName,
    String? email,
  }) async {
    final current = invoice.isLocked ? invoice : await _service.markIssued(invoice);
    await _pdf.shareInvoice(
      current,
      seller: current.seller ?? await _profileOrNull(),
      fallbackName: fallbackName,
      email: email,
    );
    return current;
  }

  Future<void> shareCreditMemoPdf(
    CreditMemo memo,
    Invoice invoice, {
    required String fallbackName,
    String? email,
  }) async {
    await _pdf.shareCreditMemo(
      memo,
      invoice,
      seller: invoice.seller ?? await _profileOrNull(),
      fallbackName: fallbackName,
      email: email,
    );
  }

  Future<BusinessProfile?> _profileOrNull() async {
    try {
      return await loadProfile();
    } on RepositoryException {
      return null;
    }
  }
}
