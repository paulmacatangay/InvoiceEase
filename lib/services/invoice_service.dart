import '../data/invoice_repository.dart';
import '../models/business_profile.dart';
import '../models/credit_memo.dart';
import '../models/invoice.dart';
import '../utils/money.dart';
import '../utils/tin.dart';

/// Thrown when input breaks a business rule. Keys name the field:
/// 'customer', 'items', 'discount', 'cwt', 'item.0.quantity', ...
class ValidationException implements Exception {
  const ValidationException(this.errors);

  final Map<String, String> errors;

  @override
  String toString() => 'ValidationException: ${errors.values.join(' ')}';
}

/// Thrown when an action is not allowed in the invoice's current state
/// (locked, paid, cancelled). The message is safe to show.
class InvoiceRuleException implements Exception {
  const InvoiceRuleException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Business rules: validation, the calculator (VAT and withholding tax),
/// and what can be done to an invoice once it is sent, paid or cancelled.
///
/// Knows nothing about the UI or the database. It saves through the
/// [InvoiceRepository] interface (LA2, Worksheet B).
class InvoiceService {
  InvoiceService(this._repository);

  final InvoiceRepository _repository;

  static const int maxDescriptionLength = 100;
  static const int maxCustomerLength = 100;
  static const int maxAddressLength = 300;
  static const int maxNotesLength = 500;
  static const int maxBirInvoiceNoLength = 50;
  static const int maxReasonLength = 300;

  /// Common creditable withholding tax rates offered in the form.
  static const List<double> withholdingRates = [0, 1, 2, 5, 10, 15];

  static const String lockedMessage =
      'This invoice is locked because it was sent or paid. Issue a credit memo instead.';
  static const String cancelledMessage =
      'This invoice is cancelled and can no longer be changed.';

  // ------------------------------------------------------------ validation

  /// Checks a whole draft. An empty map means it is valid.
  Map<String, String> validate(InvoiceDraft draft) {
    final errors = <String, String>{};

    final customer = draft.customerName.trim();
    if (customer.isEmpty) {
      errors['customer'] = 'Customer name is required.';
    } else if (customer.length > maxCustomerLength) {
      errors['customer'] = 'Use $maxCustomerLength characters or fewer.';
    }
    if (draft.customerContact.trim().length > maxCustomerLength) {
      errors['contact'] = 'Use $maxCustomerLength characters or fewer.';
    }
    if (draft.customerTin.trim().isNotEmpty && !Tin.isValid(draft.customerTin)) {
      errors['customerTin'] = 'Enter 9, 12 or 14 digits, e.g. 123-456-789-000.';
    }
    if (draft.customerAddress.trim().length > maxAddressLength) {
      errors['customerAddress'] = 'Use $maxAddressLength characters or fewer.';
    }
    if (draft.notes.trim().length > maxNotesLength) {
      errors['notes'] = 'Use $maxNotesLength characters or fewer.';
    }
    if (draft.birInvoiceNo.trim().length > maxBirInvoiceNoLength) {
      errors['birInvoiceNo'] = 'Use $maxBirInvoiceNoLength characters or fewer.';
    }
    final due = draft.dueDate;
    if (due != null && _dateOnly(due).isBefore(_dateOnly(draft.issueDate))) {
      errors['dueDate'] = "Due date can't be before the invoice date.";
    }

    for (var i = 0; i < draft.items.length; i++) {
      final description = draft.items[i].description.trim();
      if (description.isEmpty) {
        errors['item.$i.description'] = 'Description is required.';
      } else if (description.length > maxDescriptionLength) {
        errors['item.$i.description'] =
            'Use $maxDescriptionLength characters or fewer.';
      }
    }

    errors.addAll(
      _amountErrors(draft.items, draft.discountPct, draft.taxPct, draft.cwtPct),
    );
    return errors;
  }

  // ------------------------------------------------------------ calculator

  /// LA2 interface: items, discount %, tax % in; subtotal, discount, tax,
  /// total out (plus the VAT breakdown, withholding tax and amount due).
  /// Rejects empty items, quantity <= 0, negative price, and rates outside
  /// 0-100 with a [ValidationException].
  ///
  /// [taxPct] is the VAT rate, added only to VATable items. [cwtPct] is the
  /// withholding tax rate, taken from sales after discount and before VAT.
  InvoiceTotals calculateTotals(
    List<LineItem> items,
    double discountPct,
    double taxPct, {
    double cwtPct = 0,
  }) {
    final errors = _amountErrors(items, discountPct, taxPct, cwtPct);
    if (errors.isNotEmpty) throw ValidationException(errors);
    return _compute(items, discountPct, taxPct, cwtPct);
  }

  /// Live totals for the form while the user types. Skips rows that are not
  /// valid yet instead of throwing.
  InvoiceTotals previewTotals(
    List<LineItem> items,
    double discountPct,
    double taxPct, {
    double cwtPct = 0,
  }) {
    final usable = items.where((i) => i.quantity > 0 && i.unitPrice >= 0).toList();
    return _compute(
      usable,
      _clampPercent(discountPct),
      _clampPercent(taxPct),
      _clampPercent(cwtPct),
    );
  }

  /// VAT part of a credit memo, in the same proportion as the invoice.
  double creditMemoVat(Invoice invoice, double amount) {
    final total = invoice.totals.total;
    if (total <= 0 || invoice.totals.tax <= 0) return 0;
    return Money.round2(amount * invoice.totals.tax / total);
  }

  // --------------------------------------------------------------- invoices

  /// Validates, computes totals, then saves through the repository.
  Future<Invoice> createInvoice(InvoiceDraft draft) async {
    final errors = validate(draft);
    if (errors.isNotEmpty) throw ValidationException(errors);
    final totals = calculateTotals(
      draft.items,
      draft.discountPct,
      draft.taxPct,
      cwtPct: draft.cwtPct,
    );
    return _repository.saveInvoice(draft, totals);
  }

  /// Saves changes to an invoice that is not locked yet.
  Future<Invoice> updateInvoice(Invoice existing, InvoiceDraft draft) async {
    _ensureEditable(existing);
    final errors = validate(draft);
    if (errors.isNotEmpty) throw ValidationException(errors);
    final totals = calculateTotals(
      draft.items,
      draft.discountPct,
      draft.taxPct,
      cwtPct: draft.cwtPct,
    );
    return _repository.updateInvoice(existing.id, draft, totals);
  }

  Future<List<Invoice>> listInvoices() => _repository.fetchInvoices();

  Future<Invoice?> getInvoice(String id) => _repository.fetchInvoice(id);

  /// Paid or unpaid. Not allowed for cancelled invoices.
  Future<Invoice> setStatus(Invoice invoice, InvoiceStatus status) async {
    if (invoice.isCancelled || status == InvoiceStatus.cancelled) {
      throw const InvoiceRuleException(cancelledMessage);
    }
    return _repository.updateStatus(invoice.id, status);
  }

  /// Cancels an unpaid invoice. It stays in the records, marked CANCELLED,
  /// and its number is not reused.
  Future<Invoice> cancelInvoice(Invoice invoice, String reason) async {
    if (invoice.isCancelled) throw const InvoiceRuleException(cancelledMessage);
    if (invoice.status == InvoiceStatus.paid) {
      throw const InvoiceRuleException(
        "A paid invoice can't be cancelled. Issue a credit memo instead.",
      );
    }
    final trimmed = reason.trim();
    if (trimmed.isEmpty) {
      throw const ValidationException({'reason': 'Give a reason for cancelling.'});
    }
    if (trimmed.length > maxReasonLength) {
      throw const ValidationException(
        {'reason': 'Use $maxReasonLength characters or fewer.'},
      );
    }
    return _repository.cancelInvoice(invoice.id, trimmed);
  }

  /// Records that the document was sent. From then on it is locked.
  Future<Invoice> markIssued(Invoice invoice) async {
    if (invoice.isCancelled) throw const InvoiceRuleException(cancelledMessage);
    if (invoice.issuedAt != null) return invoice;
    return _repository.markIssued(invoice.id);
  }

  /// The BIR invoice number can be added or corrected at any time, except
  /// on cancelled invoices.
  Future<Invoice> updateBirInvoiceNo(Invoice invoice, String value) async {
    if (invoice.isCancelled) throw const InvoiceRuleException(cancelledMessage);
    if (value.trim().length > maxBirInvoiceNoLength) {
      throw const ValidationException(
        {'birInvoiceNo': 'Use $maxBirInvoiceNoLength characters or fewer.'},
      );
    }
    return _repository.updateBirInvoiceNo(invoice.id, value);
  }

  // ----------------------------------------------------------- credit memos

  Future<List<CreditMemo>> listCreditMemos(Invoice invoice) =>
      _repository.fetchCreditMemos(invoice.id);

  /// Checks a credit memo. An empty map means it is valid. Throws
  /// [InvoiceRuleException] if the invoice can't take a credit memo.
  Map<String, String> validateCreditMemo(Invoice invoice, CreditMemoDraft draft) {
    if (invoice.isCancelled) throw const InvoiceRuleException(cancelledMessage);
    if (!invoice.isLocked) {
      throw const InvoiceRuleException(
        'This invoice can still be edited. Change it directly instead of issuing a credit memo.',
      );
    }
    final errors = <String, String>{};
    if (draft.amount.isNaN || draft.amount <= 0) {
      errors['amount'] = 'Enter an amount greater than 0.';
    } else if (Money.round2(draft.amount) > invoice.balanceDue) {
      errors['amount'] =
          "Can't be more than ${Money.format(invoice.balanceDue)} left on the invoice.";
    }
    final reason = draft.reason.trim();
    if (reason.isEmpty) {
      errors['reason'] = 'Give a reason, e.g. "Returned 1 item".';
    } else if (reason.length > maxReasonLength) {
      errors['reason'] = 'Use $maxReasonLength characters or fewer.';
    }
    if (_dateOnly(draft.issueDate).isBefore(_dateOnly(invoice.issueDate))) {
      errors['issueDate'] = "Can't be before the invoice date.";
    }
    return errors;
  }

  Future<CreditMemo> createCreditMemo(Invoice invoice, CreditMemoDraft draft) async {
    final errors = validateCreditMemo(invoice, draft);
    if (errors.isNotEmpty) throw ValidationException(errors);
    final amount = Money.round2(draft.amount);
    final rounded = CreditMemoDraft(
      issueDate: draft.issueDate,
      reason: draft.reason,
      amount: amount,
    );
    return _repository.createCreditMemo(
      invoice.id,
      rounded,
      creditMemoVat(invoice, amount),
    );
  }

  // ------------------------------------------------------- business profile

  Future<BusinessProfile?> loadProfile() => _repository.fetchProfile();

  /// Checks a business profile. An empty map means it is valid.
  Map<String, String> validateProfile(BusinessProfile profile) {
    final errors = <String, String>{};
    final name = profile.registeredName.trim();
    if (name.isEmpty) {
      errors['registeredName'] = 'Enter the name on your BIR registration.';
    } else if (name.length > 150) {
      errors['registeredName'] = 'Use 150 characters or fewer.';
    }
    if (profile.tradeName.trim().length > 150) {
      errors['tradeName'] = 'Use 150 characters or fewer.';
    }
    if (Tin.digits(profile.tin).length != 9) {
      errors['tin'] = 'Enter the 9-digit TIN, e.g. 123-456-789.';
    }
    final branch = Tin.digits(profile.branchCode);
    if (!(branch.isEmpty || branch.length == 3 || branch.length == 5)) {
      errors['branchCode'] = 'Enter 5 digits (00000 for the head office).';
    }
    final address = profile.address.trim();
    if (address.isEmpty) {
      errors['address'] = 'Enter your registered business address.';
    } else if (address.length > maxAddressLength) {
      errors['address'] = 'Use $maxAddressLength characters or fewer.';
    }
    return errors;
  }

  Future<BusinessProfile> saveProfile(BusinessProfile profile) async {
    final errors = validateProfile(profile);
    if (errors.isNotEmpty) throw ValidationException(errors);
    return _repository.saveProfile(profile);
  }

  // ------------------------------------------------------------- earnings

  /// What paid invoices brought in per month for the last [months] months,
  /// oldest first. Months with no payments are included with a total of 0.
  Future<List<MonthTotal>> monthlyEarnings({int months = 6, DateTime? now}) async {
    final today = now ?? DateTime.now();
    final start = DateTime(today.year, today.month - (months - 1));
    final entries = await _repository.fetchPaidSince(start);

    final byMonth = <int, double>{};
    for (final entry in entries) {
      if (entry.paidAt.isBefore(start)) continue;
      final key = entry.paidAt.year * 12 + entry.paidAt.month;
      byMonth[key] = (byMonth[key] ?? 0) + entry.total;
    }

    final result = <MonthTotal>[];
    for (var i = 0; i < months; i++) {
      final month = DateTime(start.year, start.month + i);
      final total = byMonth[month.year * 12 + month.month] ?? 0;
      result.add(MonthTotal(month, Money.round2(total)));
    }
    return result;
  }

  // ---------------------------------------------------------------- helpers

  void _ensureEditable(Invoice invoice) {
    if (invoice.isCancelled) throw const InvoiceRuleException(cancelledMessage);
    if (invoice.isLocked) throw const InvoiceRuleException(lockedMessage);
  }

  Map<String, String> _amountErrors(
    List<LineItem> items,
    double discountPct,
    double taxPct,
    double cwtPct,
  ) {
    final errors = <String, String>{};
    if (items.isEmpty) {
      errors['items'] = 'Add at least one item.';
    }
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item.quantity.isNaN || item.quantity <= 0) {
        errors['item.$i.quantity'] = 'Enter a quantity greater than 0.';
      }
      if (item.unitPrice.isNaN || item.unitPrice < 0) {
        errors['item.$i.price'] = 'Enter a price of 0 or more.';
      }
    }
    if (!_isPercent(discountPct)) {
      errors['discount'] = 'Enter a discount from 0 to 100.';
    }
    if (!_isPercent(taxPct)) {
      errors['tax'] = 'Enter a tax rate from 0 to 100.';
    }
    if (!_isPercent(cwtPct)) {
      errors['cwt'] = 'Enter a withholding tax rate from 0 to 100.';
    }
    return errors;
  }

  InvoiceTotals _compute(
    List<LineItem> items,
    double discountPct,
    double taxPct,
    double cwtPct,
  ) {
    double grossOf(VatClass c) => Money.round2(items
        .where((i) => i.vatClass == c)
        .fold<double>(0, (sum, item) => sum + item.lineTotal));

    final subtotal =
        Money.round2(items.fold<double>(0, (sum, item) => sum + item.lineTotal));
    final discount = Money.round2(subtotal * discountPct / 100);

    // Spread the discount over the VAT classes; any rounding centavo goes to
    // the largest class so the parts always add up to the whole.
    final gross = {for (final c in VatClass.values) c: grossOf(c)};
    final share = {
      for (final c in VatClass.values) c: Money.round2(gross[c]! * discountPct / 100),
    };
    final leftover =
        Money.round2(discount - share.values.fold<double>(0, (a, b) => a + b));
    if (leftover != 0) {
      final largest = VatClass.values.reduce((a, b) => gross[a]! >= gross[b]! ? a : b);
      share[largest] = Money.round2(share[largest]! + leftover);
    }
    double netOf(VatClass c) => Money.round2(gross[c]! - share[c]!);

    final vatable = netOf(VatClass.vatable);
    final net = Money.round2(subtotal - discount);
    final tax = Money.round2(vatable * taxPct / 100);
    final total = Money.round2(net + tax);
    final withholding = Money.round2(net * cwtPct / 100);

    // Non-VAT sellers (rate 0) have no VAT breakdown.
    final vatSeller = taxPct > 0;
    return InvoiceTotals(
      subtotal: subtotal,
      discount: discount,
      tax: tax,
      total: total,
      vatableSales: vatSeller ? vatable : 0,
      vatExemptSales: vatSeller ? netOf(VatClass.exempt) : 0,
      zeroRatedSales: vatSeller ? netOf(VatClass.zeroRated) : 0,
      withholding: withholding,
    );
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static bool _isPercent(double value) =>
      !value.isNaN && value >= 0 && value <= 100;

  static double _clampPercent(double value) {
    if (value.isNaN || value < 0) return 0;
    return value > 100 ? 100 : value;
  }
}
