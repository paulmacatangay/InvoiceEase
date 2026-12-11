// Unit tests for the business rules. Run with: flutter test
// TC numbers match Worksheet B of Lab Activity 3.

import 'package:flutter_test/flutter_test.dart';
import 'package:invoiceease/data/invoice_repository.dart';
import 'package:invoiceease/models/business_profile.dart';
import 'package:invoiceease/models/credit_memo.dart';
import 'package:invoiceease/models/invoice.dart';
import 'package:invoiceease/services/invoice_service.dart';
import 'package:invoiceease/services/pdf_exporter.dart';

/// In-memory repository so tests never touch Supabase.
class FakeRepository implements InvoiceRepository {
  final List<InvoiceDraft> saved = [];
  final Map<String, InvoiceDraft> updated = {};
  final List<String> cancelled = [];
  final List<CreditMemoDraft> memos = [];
  bool failSave = false;
  List<PaidEntry> paid = [];
  BusinessProfile? profile;

  @override
  Future<Invoice> saveInvoice(InvoiceDraft draft, InvoiceTotals totals) async {
    if (failSave) throw const RepositoryException('Save failed, try again.');
    saved.add(draft);
    return _invoice(draft, totals, number: saved.length);
  }

  @override
  Future<Invoice> updateInvoice(String id, InvoiceDraft draft, InvoiceTotals totals) async {
    updated[id] = draft;
    return _invoice(draft, totals);
  }

  @override
  Future<List<Invoice>> fetchInvoices() async => [];

  @override
  Future<Invoice?> fetchInvoice(String id) async => null;

  @override
  Future<Invoice> updateStatus(String id, InvoiceStatus status) async =>
      _invoice(_draft(), _service.calculateTotals([_itemA], 0, 0), status: status);

  @override
  Future<Invoice> cancelInvoice(String id, String reason) async {
    cancelled.add(id);
    return _invoice(_draft(), _service.calculateTotals([_itemA], 0, 0),
        status: InvoiceStatus.cancelled);
  }

  @override
  Future<Invoice> markIssued(String id) async => _invoice(
        _draft(),
        _service.calculateTotals([_itemA], 0, 0),
        issuedAt: DateTime(2026, 12, 11),
      );

  @override
  Future<Invoice> updateBirInvoiceNo(String id, String value) async =>
      _invoice(_draft(), _service.calculateTotals([_itemA], 0, 0));

  @override
  Future<List<PaidEntry>> fetchPaidSince(DateTime start) async => paid;

  @override
  Future<BusinessProfile?> fetchProfile() async => profile;

  @override
  Future<BusinessProfile> saveProfile(BusinessProfile value) async => profile = value;

  @override
  Future<List<CreditMemo>> fetchCreditMemos(String invoiceId) async => [];

  @override
  Future<CreditMemo> createCreditMemo(
    String invoiceId,
    CreditMemoDraft draft,
    double vatAmount,
  ) async {
    memos.add(draft);
    return CreditMemo(
      id: 'm${memos.length}',
      invoiceId: invoiceId,
      memoNo: memos.length,
      issueDate: draft.issueDate,
      reason: draft.reason,
      amount: draft.amount,
      vatAmount: vatAmount,
    );
  }
}

/// Used by the fake repository to build totals.
final _service = InvoiceService(FakeRepository());

Invoice _invoice(
  InvoiceDraft draft,
  InvoiceTotals totals, {
  int number = 1,
  InvoiceStatus status = InvoiceStatus.unpaid,
  DateTime? issuedAt,
  double credited = 0,
}) {
  return Invoice(
    id: 'test-$number',
    number: number,
    sellerNo: number,
    customerName: draft.customerName,
    customerContact: draft.customerContact,
    customerTin: draft.customerTin,
    customerAddress: draft.customerAddress,
    issueDate: draft.issueDate,
    dueDate: draft.dueDate,
    items: draft.items,
    discountPct: draft.discountPct,
    taxPct: draft.taxPct,
    cwtPct: draft.cwtPct,
    totals: totals,
    status: status,
    paidAt: null,
    notes: draft.notes,
    creditedAmount: credited,
    issuedAt: issuedAt,
    seller: draft.seller,
    createdAt: draft.issueDate,
  );
}

const _itemA = LineItem(description: 'Item A', quantity: 2, unitPrice: 250);
const _itemB = LineItem(description: 'Item B', quantity: 3, unitPrice: 99.5);

const _vatSeller = BusinessProfile(
  registeredName: 'Juan Dela Cruz',
  tradeName: 'Juan Store',
  tin: '123456789',
  vatRegistered: true,
  address: 'Olo-Olo, Lobo, Batangas',
);

InvoiceDraft _draft({
  String customer = 'Test Customer',
  List<LineItem> items = const [_itemA, _itemB],
  double discount = 10,
  double tax = 12,
  double cwt = 0,
  String customerTin = '',
  DateTime? issueDate,
  DateTime? dueDate,
}) =>
    InvoiceDraft(
      customerName: customer,
      customerTin: customerTin,
      items: items,
      discountPct: discount,
      taxPct: tax,
      cwtPct: cwt,
      issueDate: issueDate ?? DateTime(2026, 12, 11),
      dueDate: dueDate,
      seller: _vatSeller,
    );

void main() {
  late FakeRepository repo;
  late InvoiceService service;

  setUp(() {
    repo = FakeRepository();
    service = InvoiceService(repo);
  });

  group('calculateTotals', () {
    test('TC-01: 2 items, 10% discount, 12% VAT', () {
      final t = service.calculateTotals([_itemA, _itemB], 10, 12);
      expect(t.subtotal, 798.50);
      expect(t.discount, 79.85);
      expect(t.vatableSales, 718.65);
      expect(t.tax, 86.24);
      expect(t.total, 804.89);
      expect(t.amountDue, 804.89);
    });

    test('TC-03: rounding (3 x 33.33 with 12% VAT)', () {
      final t = service.calculateTotals(
        [const LineItem(description: 'X', quantity: 3, unitPrice: 33.33)],
        0,
        12,
      );
      expect(t.subtotal, 99.99);
      expect(t.tax, 12.00);
      expect(t.total, 111.99);
    });

    test('VAT only applies to VATable items', () {
      const exemptB = LineItem(
        description: 'Item B',
        quantity: 3,
        unitPrice: 99.5,
        vatClass: VatClass.exempt,
      );
      final t = service.calculateTotals([_itemA, exemptB], 10, 12);
      expect(t.vatableSales, 450.00);
      expect(t.vatExemptSales, 268.65);
      expect(t.zeroRatedSales, 0);
      expect(t.tax, 54.00);
      expect(t.total, 772.65);
    });

    test('discount rounding still adds up across VAT classes', () {
      final t = service.calculateTotals(const [
        LineItem(description: 'A', quantity: 1, unitPrice: 0.10),
        LineItem(description: 'B', quantity: 1, unitPrice: 0.10, vatClass: VatClass.exempt),
        LineItem(description: 'C', quantity: 1, unitPrice: 0.10, vatClass: VatClass.zeroRated),
      ], 33, 12);
      expect(t.vatableSales + t.vatExemptSales + t.zeroRatedSales, closeTo(0.20, 0.0001));
      expect(t.netSales, 0.20);
    });

    test('withholding tax comes off sales before VAT', () {
      final t = service.calculateTotals([_itemA, _itemB], 10, 12, cwtPct: 2);
      expect(t.withholding, 14.37);
      expect(t.total, 804.89);
      expect(t.amountDue, 790.52);
    });

    test('non-VAT seller: no VAT and no VAT breakdown', () {
      final t = service.calculateTotals([_itemA, _itemB], 10, 0, cwtPct: 1);
      expect(t.tax, 0);
      expect(t.vatableSales, 0);
      expect(t.total, 718.65);
      expect(t.withholding, 7.19);
      expect(t.amountDue, 711.46);
    });

    test('boundary: 100% discount gives 0 total', () {
      expect(service.calculateTotals([_itemA], 100, 12).total, 0);
    });

    test('TC-02: rejects empty items', () {
      expect(() => service.calculateTotals([], 0, 0),
          throwsA(isA<ValidationException>()));
    });

    test('TC-02: rejects negative quantity', () {
      expect(
        () => service.calculateTotals(
            [const LineItem(description: 'X', quantity: -1, unitPrice: 10)], 0, 0),
        throwsA(isA<ValidationException>()),
      );
    });

    test('TC-02: rejects a rate of 150%', () {
      expect(() => service.calculateTotals([_itemA], 0, 150),
          throwsA(isA<ValidationException>()));
    });
  });

  group('validate', () {
    test('valid draft has no errors', () {
      expect(service.validate(_draft()), isEmpty);
    });

    test('reports each bad field by key', () {
      final errors = service.validate(_draft(
        customer: ' ',
        items: const [LineItem(description: '', quantity: 0, unitPrice: -5)],
        discount: -1,
        cwt: 101,
        customerTin: '12345',
      ));
      expect(
        errors.keys,
        containsAll([
          'customer',
          'customerTin',
          'item.0.description',
          'item.0.quantity',
          'item.0.price',
          'discount',
          'cwt',
        ]),
      );
    });

    test('customer TIN accepts 9, 12 or 14 digits', () {
      for (final tin in ['123-456-789', '123-456-789-000', '123456789-00000']) {
        expect(service.validate(_draft(customerTin: tin)), isEmpty, reason: tin);
      }
    });

    test('description over 100 characters is rejected', () {
      final errors = service.validate(_draft(
        items: [LineItem(description: 'x' * 101, quantity: 1, unitPrice: 1)],
      ));
      expect(errors.containsKey('item.0.description'), isTrue);
    });
  });

  group('createInvoice', () {
    test('saves a valid invoice with computed totals', () async {
      final invoice = await service.createInvoice(_draft());
      expect(repo.saved, hasLength(1));
      expect(invoice.totals.total, 804.89);
      expect(invoice.status, InvoiceStatus.unpaid);
      expect(invoice.isLocked, isFalse);
    });

    test('TC-02: invalid input is not sent to the repository', () async {
      await expectLater(
        service.createInvoice(_draft(items: const [])),
        throwsA(isA<ValidationException>()),
      );
      expect(repo.saved, isEmpty);
    });

    test('TC-04: repository failure is passed up with a user message', () async {
      repo.failSave = true;
      await expectLater(
        service.createInvoice(_draft()),
        throwsA(isA<RepositoryException>()
            .having((e) => e.message, 'message', 'Save failed, try again.')),
      );
    });
  });

  group('dates', () {
    test('due date on or after the invoice date is valid', () {
      expect(service.validate(_draft(dueDate: DateTime(2026, 12, 11))), isEmpty);
      expect(service.validate(_draft(dueDate: DateTime(2026, 12, 26))), isEmpty);
    });

    test('due date before the invoice date is rejected', () {
      final errors = service.validate(_draft(dueDate: DateTime(2026, 12, 10)));
      expect(errors.containsKey('dueDate'), isTrue);
    });

    test('an unpaid invoice past its due date is overdue', () {
      final totals = service.calculateTotals([_itemA], 0, 0);
      final overdue = _invoice(
          _draft(issueDate: DateTime(2020, 1, 1), dueDate: DateTime(2020, 1, 15)), totals);
      final noDue = _invoice(_draft(issueDate: DateTime(2020, 1, 1)), totals);
      expect(overdue.isOverdue, isTrue);
      expect(noDue.isOverdue, isFalse);
    });
  });

  group('editing, locking and cancelling', () {
    final totals = InvoiceService(FakeRepository()).calculateTotals([_itemA, _itemB], 10, 12);

    test('an unlocked invoice can be edited', () async {
      final invoice = await service.updateInvoice(_invoice(_draft(), totals), _draft(discount: 0));
      expect(repo.updated.keys, ['test-1']);
      expect(invoice.totals.total, 894.32);
    });

    test('a sent invoice is locked', () async {
      final sent = _invoice(_draft(), totals, issuedAt: DateTime(2026, 12, 11));
      expect(sent.isLocked, isTrue);
      await expectLater(
        service.updateInvoice(sent, _draft()),
        throwsA(isA<InvoiceRuleException>()),
      );
      expect(repo.updated, isEmpty);
    });

    test('a paid invoice is locked', () {
      expect(_invoice(_draft(), totals, status: InvoiceStatus.paid).isLocked, isTrue);
    });

    test('cancelling needs a reason', () async {
      await expectLater(
        service.cancelInvoice(_invoice(_draft(), totals), '  '),
        throwsA(isA<ValidationException>()),
      );
      await service.cancelInvoice(_invoice(_draft(), totals), 'Wrong customer');
      expect(repo.cancelled, ['test-1']);
    });

    test("a paid invoice can't be cancelled", () async {
      await expectLater(
        service.cancelInvoice(_invoice(_draft(), totals, status: InvoiceStatus.paid), 'x'),
        throwsA(isA<InvoiceRuleException>()),
      );
    });

    test('a cancelled invoice keeps its status', () async {
      final cancelled = _invoice(_draft(), totals, status: InvoiceStatus.cancelled);
      expect(cancelled.status.toggled, InvoiceStatus.cancelled);
      await expectLater(
        service.setStatus(cancelled, InvoiceStatus.paid),
        throwsA(isA<InvoiceRuleException>()),
      );
    });
  });

  group('credit memos', () {
    final totals = InvoiceService(FakeRepository()).calculateTotals([_itemA, _itemB], 10, 12);
    final sent = _invoice(_draft(), totals, issuedAt: DateTime(2026, 12, 11));
    CreditMemoDraft memo(double amount, {String reason = 'Returned 1 item', DateTime? date}) =>
        CreditMemoDraft(issueDate: date ?? DateTime(2026, 12, 12), reason: reason, amount: amount);

    test('only for locked invoices', () {
      expect(
        () => service.validateCreditMemo(_invoice(_draft(), totals), memo(10)),
        throwsA(isA<InvoiceRuleException>()),
      );
    });

    test('amount, reason and date are checked', () {
      expect(service.validateCreditMemo(sent, memo(0)).containsKey('amount'), isTrue);
      expect(service.validateCreditMemo(sent, memo(900)).containsKey('amount'), isTrue);
      expect(service.validateCreditMemo(sent, memo(10, reason: '')).containsKey('reason'), isTrue);
      expect(
        service.validateCreditMemo(sent, memo(10, date: DateTime(2026, 12, 1)))
            .containsKey('issueDate'),
        isTrue,
      );
      expect(service.validateCreditMemo(sent, memo(50)), isEmpty);
    });

    test('VAT part follows the invoice and the balance goes down', () async {
      final saved = await service.createCreditMemo(sent, memo(50));
      expect(saved.vatAmount, 5.36);
      expect(saved.displayNumber, 'CM-000001');
      final after = _invoice(_draft(), totals, issuedAt: DateTime(2026, 12, 11), credited: 50);
      expect(after.balanceDue, 754.89);
    });
  });

  group('business profile', () {
    test('valid profile', () {
      expect(service.validateProfile(_vatSeller), isEmpty);
      expect(_vatSeller.tinLine, 'VAT REG TIN: 123-456-789-00000');
    });

    test('bad TIN, branch code and missing fields are reported', () {
      const bad = BusinessProfile(registeredName: '', tin: '1234', branchCode: '12', address: '');
      expect(
        service.validateProfile(bad).keys,
        containsAll(['registeredName', 'tin', 'branchCode', 'address']),
      );
    });

    test('non-VAT label', () {
      const nonVat = BusinessProfile(registeredName: 'A', tin: '123456789', address: 'B');
      expect(nonVat.tinLine, 'NON-VAT REG TIN: 123-456-789-00000');
      expect(nonVat.vatRate, 0);
    });
  });

  group('monthlyEarnings', () {
    test('groups paid totals by month and fills empty months', () async {
      repo.paid = [
        PaidEntry(DateTime(2026, 12, 2), 100),
        PaidEntry(DateTime(2026, 12, 20), 50.5),
        PaidEntry(DateTime(2026, 10, 5), 200),
        PaidEntry(DateTime(2026, 1, 5), 999), // older than 6 months: ignored
      ];
      final months = await service.monthlyEarnings(now: DateTime(2026, 12, 11));
      expect(months, hasLength(6));
      expect(months.first.month, DateTime(2026, 7));
      expect(months.last.month, DateTime(2026, 12));
      expect(months.last.total, 150.5);
      expect(months[3].total, 200); // October
      expect(months[0].total, 0);
    });
  });

  group('PdfExporter', () {
    test('TC-07: builds a billing statement with 40 items', () async {
      final items = [
        for (var i = 1; i <= 40; i++)
          LineItem(description: 'Item $i', quantity: 1, unitPrice: 10),
      ];
      final draft = _draft(items: items, discount: 0, tax: 12, cwt: 2);
      final totals = service.calculateTotals(items, 0, 12, cwtPct: 2);
      final bytes = await PdfExporter().buildInvoice(
        _invoice(draft, totals),
        seller: _vatSeller,
        fallbackName: 'Test Shop',
      );
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
      expect(totals.total, 448);
    });

    test('titles follow the status', () {
      final totals = service.calculateTotals([_itemA], 0, 12);
      expect(PdfExporter.titleFor(_invoice(_draft(), totals)), 'BILLING STATEMENT');
      expect(
        PdfExporter.titleFor(_invoice(_draft(), totals, status: InvoiceStatus.paid)),
        'ACKNOWLEDGMENT RECEIPT',
      );
    });

    test('builds a credit memo', () async {
      final totals = service.calculateTotals([_itemA, _itemB], 10, 12);
      final invoice = _invoice(_draft(), totals, issuedAt: DateTime(2026, 12, 11), credited: 50);
      final bytes = await PdfExporter().buildCreditMemo(
        CreditMemo(
          id: 'm1',
          invoiceId: invoice.id,
          memoNo: 1,
          issueDate: DateTime(2026, 12, 12),
          reason: 'Returned 1 item',
          amount: 50,
          vatAmount: 5.36,
        ),
        invoice,
        seller: _vatSeller,
        fallbackName: 'Test Shop',
      );
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    });
  });
}
