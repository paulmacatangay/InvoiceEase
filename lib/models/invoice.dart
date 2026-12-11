import '../utils/money.dart';
import 'business_profile.dart';

enum InvoiceStatus {
  unpaid('Unpaid'),
  paid('Paid'),
  cancelled('Cancelled');

  const InvoiceStatus(this.label);

  final String label;

  /// Paid <-> Unpaid. A cancelled invoice stays cancelled.
  InvoiceStatus get toggled => switch (this) {
        InvoiceStatus.unpaid => InvoiceStatus.paid,
        InvoiceStatus.paid => InvoiceStatus.unpaid,
        InvoiceStatus.cancelled => InvoiceStatus.cancelled,
      };

  static InvoiceStatus fromDb(Object? value) => switch (value) {
        'paid' => InvoiceStatus.paid,
        'cancelled' => InvoiceStatus.cancelled,
        _ => InvoiceStatus.unpaid,
      };
}

/// How VAT applies to a line item (only used by VAT-registered sellers).
enum VatClass {
  vatable('VATable', 'V', 'vatable'),
  exempt('VAT-exempt', 'E', 'exempt'),
  zeroRated('Zero-rated', 'Z', 'zero');

  const VatClass(this.label, this.code, this.dbValue);

  final String label;

  /// One-letter code printed in the PDF's VAT column.
  final String code;

  final String dbValue;

  static VatClass fromDb(Object? value) => switch (value) {
        'exempt' => VatClass.exempt,
        'zero' => VatClass.zeroRated,
        _ => VatClass.vatable,
      };
}

/// One row of the invoice (description, quantity, unit price).
class LineItem {
  const LineItem({
    required this.description,
    required this.quantity,
    required this.unitPrice,
    this.vatClass = VatClass.vatable,
  });

  factory LineItem.fromMap(Map<String, dynamic> map) => LineItem(
        description: (map['description'] as String?) ?? '',
        quantity: asDouble(map['quantity']),
        unitPrice: asDouble(map['unit_price']),
        vatClass: VatClass.fromDb(map['vat_class']),
      );

  final String description;
  final double quantity;
  final double unitPrice;
  final VatClass vatClass;

  double get lineTotal => Money.round2(quantity * unitPrice);

  Map<String, dynamic> toRow(int position) => {
        'position': position,
        'description': description.trim(),
        'quantity': quantity,
        'unit_price': unitPrice,
        'line_total': lineTotal,
        'vat_class': vatClass.dbValue,
      };
}

/// Output of InvoiceService.calculateTotals().
class InvoiceTotals {
  const InvoiceTotals({
    required this.subtotal,
    required this.discount,
    required this.tax,
    required this.total,
    this.vatableSales = 0,
    this.vatExemptSales = 0,
    this.zeroRatedSales = 0,
    this.withholding = 0,
  });

  static const zero = InvoiceTotals(subtotal: 0, discount: 0, tax: 0, total: 0);

  /// Sum of the line amounts, before discount.
  final double subtotal;
  final double discount;

  /// VAT amount (0 for non-VAT sellers).
  final double tax;

  /// Sales after discount, plus VAT.
  final double total;

  /// Sales after discount, by VAT class (net of VAT).
  final double vatableSales;
  final double vatExemptSales;
  final double zeroRatedSales;

  /// Creditable withholding tax the customer keeps and pays to the BIR.
  final double withholding;

  /// What the customer pays: total minus withholding tax.
  double get amountDue => Money.round2(total - withholding);

  /// Sales after discount, without VAT (the base for withholding tax).
  double get netSales => Money.round2(total - tax);
}

/// What the Invoice Form sends to the controller (not saved yet).
class InvoiceDraft {
  const InvoiceDraft({
    required this.customerName,
    this.customerContact = '',
    this.customerTin = '',
    this.customerAddress = '',
    required this.items,
    this.discountPct = 0,
    this.taxPct = 0,
    this.cwtPct = 0,
    this.notes = '',
    this.birInvoiceNo = '',
    required this.issueDate,
    this.dueDate,
    this.seller,
  });

  final String customerName;
  final String customerContact;
  final String customerTin;
  final String customerAddress;
  final List<LineItem> items;
  final double discountPct;

  /// VAT rate: 12 for VAT-registered sellers, 0 otherwise.
  final double taxPct;

  /// Creditable withholding tax rate, if the customer withholds (0 if not).
  final double cwtPct;

  final String notes;

  /// Number of the seller's own BIR-registered invoice for this sale.
  final String birInvoiceNo;

  final DateTime issueDate;

  /// Optional. Must be on or after [issueDate].
  final DateTime? dueDate;

  /// Seller details to save with the invoice.
  final BusinessProfile? seller;
}

/// A saved invoice, as stored in Supabase.
class Invoice {
  const Invoice({
    required this.id,
    required this.number,
    this.sellerNo,
    required this.customerName,
    required this.customerContact,
    this.customerTin,
    this.customerAddress,
    required this.issueDate,
    this.dueDate,
    required this.items,
    required this.discountPct,
    required this.taxPct,
    this.cwtPct = 0,
    required this.totals,
    required this.status,
    required this.paidAt,
    required this.notes,
    this.birInvoiceNo,
    this.creditedAmount = 0,
    this.issuedAt,
    this.cancelledAt,
    this.cancelReason,
    this.seller,
    required this.createdAt,
  });

  factory Invoice.fromMap(Map<String, dynamic> map) {
    final rawItems = (map['invoice_items'] as List<dynamic>?) ?? const <dynamic>[];
    final itemMaps = rawItems
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList()
      ..sort((a, b) => asDouble(a['position']).compareTo(asDouble(b['position'])));

    return Invoice(
      id: map['id'] as String,
      number: asDouble(map['number']).toInt(),
      sellerNo: map['seller_no'] == null ? null : asDouble(map['seller_no']).toInt(),
      customerName: (map['customer_name'] as String?) ?? '',
      customerContact: map['customer_contact'] as String?,
      customerTin: map['customer_tin'] as String?,
      customerAddress: map['customer_address'] as String?,
      issueDate: _parseDate(map['issue_date']) ?? DateTime.now(),
      dueDate: _parseDate(map['due_date']),
      items: itemMaps.map(LineItem.fromMap).toList(),
      discountPct: asDouble(map['discount_pct']),
      taxPct: asDouble(map['tax_pct']),
      cwtPct: asDouble(map['cwt_pct']),
      totals: InvoiceTotals(
        subtotal: asDouble(map['subtotal']),
        discount: asDouble(map['discount_amount']),
        tax: asDouble(map['tax_amount']),
        total: asDouble(map['total']),
        vatableSales: asDouble(map['vatable_sales']),
        vatExemptSales: asDouble(map['vat_exempt_sales']),
        zeroRatedSales: asDouble(map['zero_rated_sales']),
        withholding: asDouble(map['withholding_amount']),
      ),
      status: InvoiceStatus.fromDb(map['status']),
      paidAt: _parseDate(map['paid_at']),
      notes: map['notes'] as String?,
      birInvoiceNo: map['bir_invoice_no'] as String?,
      creditedAmount: asDouble(map['credited_amount']),
      issuedAt: _parseDate(map['issued_at']),
      cancelledAt: _parseDate(map['cancelled_at']),
      cancelReason: map['cancel_reason'] as String?,
      seller: BusinessProfile.fromInvoiceSnapshot(map),
      createdAt: _parseDate(map['created_at']) ?? DateTime.now(),
    );
  }

  final String id;

  /// Database-wide number (kept for older data).
  final int number;

  /// This business's own invoice number: 1, 2, 3 ... with no gaps.
  final int? sellerNo;

  final String customerName;
  final String? customerContact;
  final String? customerTin;
  final String? customerAddress;
  final DateTime issueDate;
  final DateTime? dueDate;
  final List<LineItem> items;
  final double discountPct;
  final double taxPct;
  final double cwtPct;
  final InvoiceTotals totals;
  final InvoiceStatus status;
  final DateTime? paidAt;
  final String? notes;

  /// Number of the seller's BIR-registered invoice for this sale, if given.
  final String? birInvoiceNo;

  /// Total of credit memos issued against this invoice.
  final double creditedAmount;

  /// When the document was first shared. From then on it is locked.
  final DateTime? issuedAt;

  final DateTime? cancelledAt;
  final String? cancelReason;

  /// Seller details saved with the invoice (null for older invoices).
  final BusinessProfile? seller;

  final DateTime createdAt;

  /// "INV-000123"
  String get displayNumber =>
      'INV-${(sellerNo ?? number).toString().padLeft(6, '0')}';

  bool get isCancelled => status == InvoiceStatus.cancelled;

  /// Sent, paid or cancelled: the contents can no longer be edited.
  bool get isLocked => issuedAt != null || status != InvoiceStatus.unpaid;

  bool get isEditable => !isLocked;

  /// Amount due minus credit memos.
  double get balanceDue {
    final value = Money.round2(totals.amountDue - creditedAmount);
    return value < 0 ? 0 : value;
  }

  /// Unpaid, something still owed, and the due date has passed.
  bool get isOverdue {
    final due = dueDate;
    if (status != InvoiceStatus.unpaid || due == null || balanceDue <= 0) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return DateTime(due.year, due.month, due.day).isBefore(today);
  }

  static DateTime? _parseDate(Object? value) {
    if (value is! String || value.isEmpty) return null;
    return DateTime.tryParse(value)?.toLocal();
  }
}

/// Total of paid invoices for one month (for the earnings chart).
class MonthTotal {
  const MonthTotal(this.month, this.total);

  final DateTime month;
  final double total;
}
