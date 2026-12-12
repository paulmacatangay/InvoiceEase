// Makes the presentation screenshots and PDFs from the app's real screens
// and PDF code, using the same demo business and invoices as
// supabase/seed_demo.sql. Nothing touches Supabase.
//
// Run from the project folder:
//   flutter test tool/demo_screenshots_test.dart
//
// Output: build/demo_screenshots/  (PNG screenshots, 1080 x 2400, and PDFs)
// It lives in tool/, not test/, so a normal `flutter test` doesn't run it.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:invoiceease/app_services.dart';
import 'package:invoiceease/controllers/invoice_controller.dart';
import 'package:invoiceease/data/invoice_repository.dart';
import 'package:invoiceease/models/business_profile.dart';
import 'package:invoiceease/models/credit_memo.dart';
import 'package:invoiceease/models/invoice.dart';
import 'package:invoiceease/screens/business_profile_screen.dart';
import 'package:invoiceease/screens/credit_memo_screen.dart';
import 'package:invoiceease/screens/home_shell.dart';
import 'package:invoiceease/screens/invoice_detail_screen.dart';
import 'package:invoiceease/screens/invoice_form_screen.dart';
import 'package:invoiceease/screens/login_screen.dart';
import 'package:invoiceease/services/auth_service.dart';
import 'package:invoiceease/services/draft_store.dart';
import 'package:invoiceease/services/invoice_service.dart';
import 'package:invoiceease/services/pdf_exporter.dart';
import 'package:invoiceease/theme.dart';
import 'package:invoiceease/widgets/totals_card.dart';

const String outDir = 'build/demo_screenshots';

// ------------------------------------------------------------------ demo data

const String businessName = 'Santos Prints & Crafts';
const String businessEmail = 'santosprints.demo@example.com';

const BusinessProfile demoSeller = BusinessProfile(
  registeredName: 'Maria Clara Santos',
  tradeName: businessName,
  tin: '000123456',
  branchCode: '00000',
  vatRegistered: true,
  address: '123 Rizal Street, Brgy. Alangilan, Batangas City, Batangas 4200',
);

DateTime _today() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day);
}

const _labels = LineItem(description: 'Sticker labels (per sheet)', quantity: 1, unitPrice: 25);
const _cards = LineItem(description: 'Calling cards (box of 100)', quantity: 1, unitPrice: 350);
const _tarp = LineItem(description: 'Tarpaulin print, 3 x 6 ft', quantity: 1, unitPrice: 450);
const _shirt = LineItem(description: 'T-shirt print, front design', quantity: 1, unitPrice: 280);
const _mug = LineItem(description: 'Personalized mug print', quantity: 1, unitPrice: 180);
const _logo = LineItem(description: 'Logo design', quantity: 1, unitPrice: 1500);
const _menu = LineItem(description: 'Menu board layout (per page)', quantity: 1, unitPrice: 500);

LineItem _qty(LineItem item, double quantity) => LineItem(
      description: item.description,
      quantity: quantity,
      unitPrice: item.unitPrice,
    );

/// The walkthrough invoice: the TC-01 values (2 x 250.00, 3 x 99.50,
/// 10% discount, 12% VAT -> PHP 804.89).
const List<LineItem> tc01Items = [
  LineItem(description: 'Calling cards (box of 50)', quantity: 2, unitPrice: 250),
  LineItem(description: 'Sticker labels (pack)', quantity: 3, unitPrice: 99.5),
];

/// In-memory data for the screens: the 14 invoices of seed_demo.sql plus the
/// walkthrough invoice INV-000015.
class DemoRepository implements InvoiceRepository {
  DemoRepository({bool walkthroughPaid = true}) {
    final calc = InvoiceService(this);
    final bea = (customer: "Bea's Bakeshop", contact: '0917 000 1001', tin: null, address: 'Kumintang Ilaya, Batangas City');
    final jm = (customer: 'JM Events & Catering Corp.', contact: '0917 000 1002', tin: '000-234-567-000', address: 'P. Burgos Street, Batangas City');
    final carlo = (customer: 'Carlo Reyes', contact: '0917 000 1003', tin: null, address: null);
    final andrea = (customer: 'Andrea Villanueva', contact: '0917 000 1004', tin: null, address: null);
    final dental = (customer: 'Batangas Smile Dental Clinic', contact: '0917 000 1005', tin: '000-345-678-000', address: 'Alangilan, Batangas City');
    final coffee = (customer: 'Alangilan Coffee Corner', contact: '0917 000 1006', tin: null, address: 'Alangilan, Batangas City');

    Invoice make(
      int no,
      ({String customer, String contact, String? tin, String? address}) c, {
      required int ago,
      int? due,
      double disc = 0,
      double cwt = 0,
      required List<LineItem> items,
      bool sent = false,
      int? paid,
      String? cancel,
      String? notes,
      double credited = 0,
    }) {
      final today = _today();
      final issue = today.subtract(Duration(days: ago));
      final totals = calc.calculateTotals(items, disc, 12, cwtPct: cwt);
      final status = cancel != null
          ? InvoiceStatus.cancelled
          : paid != null
              ? InvoiceStatus.paid
              : InvoiceStatus.unpaid;
      return Invoice(
        id: 'demo-$no',
        number: no,
        sellerNo: no,
        customerName: c.customer,
        customerContact: c.contact,
        customerTin: c.tin,
        customerAddress: c.address,
        issueDate: issue,
        dueDate: due == null ? null : issue.add(Duration(days: due)),
        items: items,
        discountPct: disc,
        taxPct: 12,
        cwtPct: cwt,
        totals: totals,
        status: status,
        paidAt: paid == null ? null : today.subtract(Duration(days: paid)).add(const Duration(hours: 15)),
        notes: notes,
        creditedAmount: credited,
        issuedAt: sent ? issue.add(const Duration(hours: 10)) : null,
        cancelledAt: cancel == null ? null : issue.add(const Duration(days: 1, hours: 11)),
        cancelReason: cancel,
        seller: demoSeller,
        createdAt: issue.add(const Duration(hours: 9, minutes: 30)),
      );
    }

    invoices = [
      make(1, bea, ago: 157, due: 15, items: [_qty(_labels, 40), _qty(_cards, 2)], sent: true, paid: 150),
      make(2, jm, ago: 143, due: 15, cwt: 1, items: [_qty(_tarp, 4)], sent: true, paid: 132),
      make(3, carlo, ago: 124, disc: 5, items: [_qty(_shirt, 12)], sent: true, paid: 116),
      make(4, andrea, ago: 107, items: [_qty(_mug, 6)], sent: true, paid: 100),
      make(5, dental, ago: 91, due: 30, cwt: 2, items: [_qty(_logo, 1), _qty(_cards, 3)], sent: true, paid: 73, credited: 392),
      make(6, coffee, ago: 78, items: [_qty(_menu, 2), _qty(_tarp, 1)], sent: true, paid: 68),
      make(7, bea, ago: 64, due: 15, items: [_qty(_labels, 60)], sent: true, paid: 53),
      make(8, jm, ago: 50, due: 30, disc: 10, cwt: 1, items: [_qty(_tarp, 6), _qty(_shirt, 20)], sent: true, paid: 32),
      make(9, carlo, ago: 36, items: [_qty(_cards, 1)], cancel: 'Customer changed the design. Replaced by the next invoice.'),
      make(10, carlo, ago: 35, items: [_qty(_cards, 2)], sent: true, paid: 28, notes: 'Replaces the cancelled invoice for the old design.'),
      make(11, andrea, ago: 24, due: 14, items: [_qty(_mug, 10)], sent: true),
      make(12, coffee, ago: 9, items: [_qty(_menu, 3), _qty(_labels, 20)], sent: true, paid: 3),
      make(13, dental, ago: 4, due: 14, items: [_qty(_tarp, 2)], sent: true),
      make(14, bea, ago: 1, due: 15, items: [_qty(_cards, 4)], notes: 'Thank you for your business!'),
      make(15, bea, ago: 0, due: 15, disc: 10, items: tc01Items, sent: true, paid: walkthroughPaid ? 0 : null),
    ];

    memos = [
      CreditMemo(
        id: 'demo-cm-1',
        invoiceId: 'demo-5',
        memoNo: 1,
        issueDate: _today().subtract(const Duration(days: 70)),
        reason: 'Returned 1 box of calling cards (misprint)',
        amount: 392,
        vatAmount: 42,
      ),
    ];
  }

  late final List<Invoice> invoices;
  late final List<CreditMemo> memos;

  Invoice byNo(int no) => invoices.firstWhere((i) => i.sellerNo == no);

  Invoice _find(String id) => invoices.firstWhere(
        (i) => i.id == id,
        orElse: () => throw const RepositoryException('Invoice not found'),
      );

  @override
  Future<List<Invoice>> fetchInvoices() async =>
      [...invoices]..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  @override
  Future<Invoice?> fetchInvoice(String id) async {
    for (final i in invoices) {
      if (i.id == id) return i;
    }
    return null;
  }

  @override
  Future<List<PaidEntry>> fetchPaidSince(DateTime start) async => [
        for (final i in invoices)
          if (i.status == InvoiceStatus.paid && i.paidAt != null && !i.paidAt!.isBefore(start))
            PaidEntry(i.paidAt!, i.totals.amountDue - i.creditedAmount),
      ];

  @override
  Future<BusinessProfile?> fetchProfile() async => demoSeller;

  @override
  Future<BusinessProfile> saveProfile(BusinessProfile profile) async => profile;

  @override
  Future<List<CreditMemo>> fetchCreditMemos(String invoiceId) async =>
      memos.where((m) => m.invoiceId == invoiceId).toList();

  // The screenshots never save anything.
  @override
  Future<Invoice> saveInvoice(InvoiceDraft draft, InvoiceTotals totals) =>
      throw const RepositoryException('Demo only');

  @override
  Future<Invoice> updateInvoice(String id, InvoiceDraft draft, InvoiceTotals totals) =>
      throw const RepositoryException('Demo only');

  @override
  Future<Invoice> updateStatus(String id, InvoiceStatus status) async => _find(id);

  @override
  Future<Invoice> cancelInvoice(String id, String reason) async => _find(id);

  @override
  Future<Invoice> markIssued(String id) async => _find(id);

  @override
  Future<Invoice> updateBirInvoiceNo(String id, String value) async => _find(id);

  @override
  Future<CreditMemo> createCreditMemo(String invoiceId, CreditMemoDraft draft, double vatAmount) =>
      throw const RepositoryException('Demo only');
}

/// Signed-in look without a real Supabase session.
class DemoAuth extends AuthService {
  DemoAuth()
      : super(GoTrueClient(
          url: 'http://localhost',
          autoRefreshToken: false,
          flowType: AuthFlowType.implicit,
        ));

  @override
  String get businessName => 'Santos Prints & Crafts';

  @override
  String? get email => businessEmail;
}

/// No drafts on this "phone".
class NoDrafts implements DraftStore {
  @override
  Future<FormDraft?> load(String key) async => null;

  @override
  Future<void> save(String key, FormDraft draft) async {}

  @override
  Future<void> clear(String key) async {}
}

AppServices demoServices(DemoRepository repo) => AppServices(
      auth: DemoAuth(),
      invoices: InvoiceController(
        service: InvoiceService(repo),
        pdfExporter: PdfExporter(),
      ),
      drafts: NoDrafts(),
    );

// ------------------------------------------------------------------ helpers

const String symbolFont = 'DemoSymbols';
const String symbolFontFile = 'C:/Windows/Fonts/seguisym.ttf';

/// The app theme, plus a symbol font for characters Manrope doesn't have
/// (a phone falls back to its system font; tests have none).
final ThemeData appTheme = () {
  final base = buildAppTheme();
  if (!File(symbolFontFile).existsSync()) return base;
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamilyFallback: const [symbolFont]),
  );
}();
final GlobalKey shotKey = GlobalKey();

/// Flutter tests draw text with a placeholder font unless the real fonts
/// are loaded: Manrope and the Material icons from the app's FontManifest.
Future<void> loadAppFonts() async {
  final manifest = json.decode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
  for (final entry in manifest) {
    final map = entry as Map<String, dynamic>;
    final family = (map['family'] as String).replaceFirst(RegExp(r'^packages/[^/]+/'), '');
    final loader = FontLoader(family);
    for (final font in map['fonts'] as List<dynamic>) {
      loader.addFont(rootBundle.load((font as Map<String, dynamic>)['asset'] as String));
    }
    await loader.load();
  }
  final symbols = File(symbolFontFile);
  if (symbols.existsSync()) {
    final bytes = symbols.readAsBytesSync();
    await (FontLoader(symbolFont)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}

const double phoneRatio = 2.625;

/// A 1080 x 2400 phone (411 x 914 dp, a common Android size). Real shadows
/// instead of the test outlines; switched back in [finish].
void usePhoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = phoneRatio;
  addTearDown(tester.view.reset);
  debugDisableShadows = false;
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Shows [screen]. With [pushed], it is opened on top of another page, the
/// way the app opens it, so it gets a back arrow.
Future<void> show(WidgetTester tester, Widget screen, {bool pushed = false}) async {
  await tester.pumpWidget(
    RepaintBoundary(
      key: shotKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTheme,
        home: pushed ? const Scaffold() : screen,
      ),
    ),
  );
  if (pushed) {
    await tester.pump();
    tester.state<NavigatorState>(find.byType(Navigator)).push(
          MaterialPageRoute<void>(builder: (_) => screen),
        );
  }
  await settle(tester);
  // Asset images (the logo) load outside the fake clock.
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      final image = element.widget as Image;
      await precacheImage(image.image, element);
    }
  });
  await settle(tester);
}

/// The ListView of the screen (the outermost scrollable).
Finder mainScrollable() => find.byType(Scrollable).first;

/// Scrolls until [target] is built, then places it [alignment] of the way
/// down the screen (0 = top, 1 = bottom). Starts from the top each time, so
/// it also finds things above the current position.
Future<void> scrollTo(WidgetTester tester, Finder target, {double alignment = 0.5}) async {
  tester.state<ScrollableState>(mainScrollable()).position.jumpTo(0);
  await tester.pump();
  await tester.scrollUntilVisible(target, 250, scrollable: mainScrollable());
  await tester.pump();
  await Scrollable.ensureVisible(tester.element(target.first), alignment: alignment);
  await settle(tester);
}

Future<void> capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(shotKey));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: phoneRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('$outDir/$name.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(data!.buffer.asUint8List());
  });
  // ignore: avoid_print
  print('saved $outDir/$name.png');
}

Finder field(String label) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
      description: 'TextField "$label"',
    );

/// A field with this label that currently holds [text]. Unlike `.at(1)`,
/// it simply finds nothing while the field is not built yet.
Finder fieldWith(String label, String text) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label && w.controller?.text == text,
      description: 'TextField "$label" with "$text"',
    );

Future<void> type(WidgetTester tester, Finder target, String text) async {
  await scrollTo(tester, target);
  await tester.enterText(target, text);
  await tester.pump();
}

void unfocus() => FocusManager.instance.primaryFocus?.unfocus();

/// Removes the screen so its timers stop before the test ends.
Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
  debugDisableShadows = true;
}

// ------------------------------------------------------------------ screenshots

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await loadAppFonts();
  });

  testWidgets('01 login', (tester) async {
    usePhoneSize(tester);
    await show(tester, LoginScreen(services: demoServices(DemoRepository())));
    await capture(tester, '01_login');
    await finish(tester);
  });

  testWidgets('02 business profile', (tester) async {
    usePhoneSize(tester);
    await show(tester, BusinessProfileScreen(services: demoServices(DemoRepository())), pushed: true);
    await capture(tester, '02_business_profile');
    await finish(tester);
  });

  testWidgets('03 new invoice form (TC-01 values)', (tester) async {
    usePhoneSize(tester);
    await show(tester, InvoiceFormScreen(services: demoServices(DemoRepository())), pushed: true);

    await type(tester, field('Customer name'), "Bea's Bakeshop");
    await type(tester, field('Address (optional)'), 'Kumintang Ilaya, Batangas City');
    await type(tester, field('Email or phone (optional)'), '0917 000 1001');
    // The new form starts with one empty item (quantity 1).
    await type(tester, fieldWith('Description', ''), tc01Items[0].description);
    await type(tester, fieldWith('Qty', '1'), '2');
    await type(tester, fieldWith('Unit price', ''), '250');
    await scrollTo(tester, find.text('Add item'));
    await tester.tap(find.text('Add item'));
    await settle(tester);
    await type(tester, fieldWith('Description', ''), tc01Items[1].description);
    await type(tester, fieldWith('Qty', '1'), '3');
    await type(tester, fieldWith('Unit price', ''), '99.50');
    await type(tester, field('Discount'), '10');
    unfocus();
    await settle(tester);

    await scrollTo(tester, field('Customer name'), alignment: 0);
    await capture(tester, '03a_form_customer');
    await scrollTo(tester, fieldWith('Description', tc01Items[0].description), alignment: 0.05);
    await capture(tester, '03b_form_items');
    await scrollTo(tester, find.byType(TotalsCard), alignment: 1);
    await capture(tester, '03c_form_totals');
    await finish(tester);
  });

  testWidgets('04 invoice detail, paid', (tester) async {
    usePhoneSize(tester);
    final repo = DemoRepository();
    await show(tester, InvoiceDetailScreen(services: demoServices(repo), invoiceId: 'demo-15'), pushed: true);
    await capture(tester, '04a_detail_paid_top');
    await scrollTo(tester, find.textContaining('not BIR-registered invoices'), alignment: 1);
    await capture(tester, '04b_detail_paid_bottom');
    await finish(tester);
  });

  testWidgets('05 invoice detail, unpaid (before marking paid)', (tester) async {
    usePhoneSize(tester);
    final repo = DemoRepository(walkthroughPaid: false);
    await show(tester, InvoiceDetailScreen(services: demoServices(repo), invoiceId: 'demo-15'), pushed: true);
    await capture(tester, '05a_detail_unpaid_top');
    await scrollTo(tester, find.textContaining('not BIR-registered invoices'), alignment: 1);
    await capture(tester, '05b_detail_unpaid_bottom');
    await finish(tester);
  });

  testWidgets('06 credit memo form', (tester) async {
    usePhoneSize(tester);
    final repo = DemoRepository();
    await show(tester, CreditMemoScreen(services: demoServices(repo), invoice: repo.byNo(13)), pushed: true);
    await type(tester, field('Amount to credit'), '504');
    await type(tester, field('Reason'), 'Returned 1 tarpaulin (wrong size)');
    unfocus();
    await settle(tester);
    await scrollTo(tester, field('Amount to credit'), alignment: 0);
    await capture(tester, '06_credit_memo');
    await finish(tester);
  });

  testWidgets('07 credit memo on an invoice', (tester) async {
    usePhoneSize(tester);
    final repo = DemoRepository();
    await show(tester, InvoiceDetailScreen(services: demoServices(repo), invoiceId: 'demo-5'), pushed: true);
    await scrollTo(tester, find.textContaining('CM-000001'), alignment: 0.5);
    await capture(tester, '07_detail_with_credit_memo');
    await finish(tester);
  });

  testWidgets('08 invoices and earnings tabs', (tester) async {
    usePhoneSize(tester);
    await show(tester, HomeShell(services: demoServices(DemoRepository())));
    await capture(tester, '08a_invoices_tab');
    await scrollTo(tester, find.textContaining('INV-000014'), alignment: 0.3);
    await capture(tester, '08b_invoices_list');
    await tester.tap(find.byIcon(Icons.bar_chart_outlined).last);
    await settle(tester);
    await capture(tester, '08c_earnings_tab');
    await finish(tester);
  });

  // ------------------------------------------------------------------ PDFs

  test('PDFs: billing statement, acknowledgment receipt, credit memo', () async {
    final pdf = PdfExporter();
    final unpaid = DemoRepository(walkthroughPaid: false).byNo(15);
    final paidRepo = DemoRepository();
    final paid = paidRepo.byNo(15);
    final withMemo = paidRepo.byNo(5);

    Future<void> save(String name, Future<List<int>> bytes) async {
      final file = File('$outDir/$name.pdf');
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(await bytes);
      // ignore: avoid_print
      print('saved $outDir/$name.pdf');
    }

    await save(
      '10_billing_statement_INV-000015',
      pdf.buildInvoice(unpaid, seller: demoSeller, fallbackName: businessName, email: businessEmail),
    );
    await save(
      '11_acknowledgment_receipt_INV-000015',
      pdf.buildInvoice(paid, seller: demoSeller, fallbackName: businessName, email: businessEmail),
    );
    await save(
      '12_credit_memo_CM-000001',
      pdf.buildCreditMemo(paidRepo.memos.first, withMemo,
          seller: demoSeller, fallbackName: businessName, email: businessEmail),
    );
  });
}
