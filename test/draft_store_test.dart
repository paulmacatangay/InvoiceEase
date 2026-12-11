// Run with: flutter test

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:invoiceease/services/draft_store.dart';

void main() {
  test('a draft survives saving and loading unchanged', () {
    final draft = FormDraft(
      customerName: 'Maria Santos',
      customerContact: '0917 123 4567',
      customerTin: '123-456-789-000',
      customerAddress: 'Lobo, Batangas',
      notes: 'GCash',
      birInvoiceNo: '0001234',
      cwt: 2,
      discount: '10',
      tax: '12',
      issueDate: DateTime(2026, 12, 11),
      dueDate: DateTime(2026, 12, 26),
      items: const [
        DraftItem(description: 'Item A', quantity: '2', price: '250'),
        DraftItem(description: 'Item B', quantity: '3', price: '99.50', vatClass: 'exempt'),
      ],
      savedAt: DateTime(2026, 12, 11, 14, 30),
    );

    final restored = FormDraft.fromJson(
      jsonDecode(jsonEncode(draft.toJson())) as Map<String, dynamic>,
    );

    expect(restored.contentKey, draft.contentKey);
    expect(restored.dueDate, DateTime(2026, 12, 26));
    expect(restored.items[1].price, '99.50');
    expect(restored.items[1].vatClass, 'exempt');
    expect(restored.customerTin, '123-456-789-000');
    expect(restored.cwt, 2);
    expect(restored.savedAt, DateTime(2026, 12, 11, 14, 30));
  });

  test('the save time does not count as a change', () {
    final a = FormDraft(issueDate: DateTime(2026, 12, 11), savedAt: DateTime(2026, 1, 1));
    final b = FormDraft(issueDate: DateTime(2026, 12, 11), savedAt: DateTime(2026, 6, 1));
    expect(a.contentKey, b.contentKey);
  });

  test('a draft without a customer is called "Untitled invoice"', () {
    expect(FormDraft(issueDate: DateTime(2026, 12, 11)).title, 'Untitled invoice');
  });
}
