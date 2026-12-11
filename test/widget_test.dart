// Widget tests. Run with: flutter test

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invoiceease/models/invoice.dart';
import 'package:invoiceease/widgets/status_pill.dart';
import 'package:invoiceease/widgets/totals_card.dart';

void main() {
  testWidgets('StatusPill shows the status and handles taps', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatusPill(status: InvoiceStatus.unpaid, onTap: () => taps++),
      ),
    ));

    expect(find.text('Unpaid'), findsOneWidget);
    await tester.tap(find.text('Unpaid'));
    expect(taps, 1);
  });

  testWidgets('StatusPill for a cancelled invoice ignores taps', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatusPill(status: InvoiceStatus.cancelled, onTap: () => taps++),
      ),
    ));

    expect(find.text('Cancelled'), findsOneWidget);
    await tester.tap(find.text('Cancelled'));
    expect(taps, 0);
  });

  testWidgets('TotalsCard shows withholding tax and amount due', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: TotalsCard(
            totals: InvoiceTotals(
              subtotal: 798.5,
              discount: 79.85,
              tax: 86.24,
              total: 804.89,
              vatableSales: 718.65,
              withholding: 14.37,
            ),
            discountPct: 10,
            taxPct: 12,
            cwtPct: 2,
          ),
        ),
      ),
    ));

    expect(find.text('Less: Withholding tax (2%)'), findsOneWidget);
    expect(find.text('Amount due'), findsOneWidget);
    expect(find.text('₱790.52'), findsOneWidget);
  });

  testWidgets('TotalsCard shows the totals', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: TotalsCard(
          totals: InvoiceTotals(subtotal: 798.5, discount: 79.85, tax: 86.24, total: 804.89),
          discountPct: 10,
          taxPct: 12,
        ),
      ),
    ));

    expect(find.text('₱804.89'), findsOneWidget);
    expect(find.text('Discount (10%)'), findsOneWidget);
    expect(find.text('VAT (12%)'), findsOneWidget);
  });
}
