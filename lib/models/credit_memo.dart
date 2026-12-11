import '../utils/money.dart';

/// A credit memo: reduces what is owed on an invoice after it was sent or
/// paid (returns, price corrections). Credit memos can't be changed.
class CreditMemo {
  const CreditMemo({
    required this.id,
    required this.invoiceId,
    required this.memoNo,
    required this.issueDate,
    required this.reason,
    required this.amount,
    required this.vatAmount,
  });

  factory CreditMemo.fromMap(Map<String, dynamic> map) => CreditMemo(
        id: map['id'] as String,
        invoiceId: map['invoice_id'] as String,
        memoNo: asDouble(map['memo_no']).toInt(),
        issueDate: DateTime.tryParse('${map['issue_date']}') ?? DateTime.now(),
        reason: (map['reason'] as String?) ?? '',
        amount: asDouble(map['amount']),
        vatAmount: asDouble(map['vat_amount']),
      );

  final String id;
  final String invoiceId;
  final int memoNo;
  final DateTime issueDate;
  final String reason;

  /// Amount credited, VAT included.
  final double amount;

  /// The VAT part of [amount] (0 for non-VAT sellers).
  final double vatAmount;

  /// "CM-000001"
  String get displayNumber => 'CM-${memoNo.toString().padLeft(6, '0')}';
}

/// What the credit memo form sends (not saved yet).
class CreditMemoDraft {
  const CreditMemoDraft({
    required this.issueDate,
    required this.reason,
    required this.amount,
  });

  final DateTime issueDate;
  final String reason;
  final double amount;
}
