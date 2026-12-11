import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One line item of a draft, exactly as typed.
class DraftItem {
  const DraftItem({
    this.description = '',
    this.quantity = '1',
    this.price = '',
    this.vatClass = 'vatable',
  });

  factory DraftItem.fromJson(Map<String, dynamic> json) => DraftItem(
        description: (json['description'] as String?) ?? '',
        quantity: (json['quantity'] as String?) ?? '1',
        price: (json['price'] as String?) ?? '',
        vatClass: (json['vatClass'] as String?) ?? 'vatable',
      );

  final String description;
  final String quantity;
  final String price;

  /// 'vatable', 'exempt' or 'zero'.
  final String vatClass;

  Map<String, dynamic> toJson() => {
        'description': description,
        'quantity': quantity,
        'price': price,
        'vatClass': vatClass,
      };
}

/// Everything typed into the invoice form, kept as raw text so it comes back
/// exactly as the user left it.
class FormDraft {
  const FormDraft({
    this.customerName = '',
    this.customerContact = '',
    this.customerTin = '',
    this.customerAddress = '',
    this.notes = '',
    this.birInvoiceNo = '',
    this.discount = '0',
    this.tax = '0',
    this.cwt = 0,
    required this.issueDate,
    this.dueDate,
    this.items = const [DraftItem()],
    this.savedAt,
  });

  factory FormDraft.fromJson(Map<String, dynamic> json) {
    final rawItems = (json['items'] as List<dynamic>?) ?? const <dynamic>[];
    return FormDraft(
      customerName: (json['customerName'] as String?) ?? '',
      customerContact: (json['customerContact'] as String?) ?? '',
      customerTin: (json['customerTin'] as String?) ?? '',
      customerAddress: (json['customerAddress'] as String?) ?? '',
      notes: (json['notes'] as String?) ?? '',
      birInvoiceNo: (json['birInvoiceNo'] as String?) ?? '',
      discount: (json['discount'] as String?) ?? '0',
      tax: (json['tax'] as String?) ?? '0',
      cwt: (json['cwt'] is num) ? (json['cwt'] as num).toDouble() : 0.0,
      issueDate: _parseDate(json['issueDate']) ?? DateTime.now(),
      dueDate: _parseDate(json['dueDate']),
      items: [
        for (final item in rawItems)
          DraftItem.fromJson(Map<String, dynamic>.from(item as Map)),
      ],
      savedAt: DateTime.tryParse('${json['savedAt']}'),
    );
  }

  final String customerName;
  final String customerContact;
  final String customerTin;
  final String customerAddress;
  final String notes;

  /// Number of the seller's BIR-registered invoice for this sale.
  final String birInvoiceNo;

  final String discount;

  /// No longer typed by the user (VAT comes from the business profile);
  /// kept so older drafts still load.
  final String tax;

  /// Withholding tax rate picked in the form.
  final double cwt;
  final DateTime issueDate;
  final DateTime? dueDate;
  final List<DraftItem> items;
  final DateTime? savedAt;

  /// Name to show for the draft.
  String get title =>
      customerName.trim().isEmpty ? 'Untitled invoice' : customerName.trim();

  /// The content without the timestamp, used to tell whether two drafts
  /// differ.
  String get contentKey => jsonEncode(_content());

  Map<String, dynamic> toJson() => {
        ..._content(),
        'savedAt': (savedAt ?? DateTime.now()).toIso8601String(),
      };

  Map<String, dynamic> _content() => {
        'customerName': customerName,
        'customerContact': customerContact,
        'customerTin': customerTin,
        'customerAddress': customerAddress,
        'notes': notes,
        'birInvoiceNo': birInvoiceNo,
        'discount': discount,
        'tax': tax,
        'cwt': cwt,
        'issueDate': _formatDate(issueDate),
        'dueDate': dueDate == null ? null : _formatDate(dueDate!),
        'items': [for (final item in items) item.toJson()],
      };

  static String _formatDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static DateTime? _parseDate(Object? value) {
    if (value is! String || value.isEmpty) return null;
    final parsed = DateTime.tryParse(value);
    return parsed == null ? null : DateTime(parsed.year, parsed.month, parsed.day);
  }
}

/// Saves unsaved invoice forms on the phone, so closing the app (or the
/// phone killing it) does not lose what was typed. One draft for a new
/// invoice, and one per invoice being edited.
class DraftStore {
  DraftStore([SharedPreferencesAsync? prefs]) : _prefs = prefs ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;

  static const String _prefix = 'invoice_draft:';

  /// Key of the draft for a new invoice.
  static const String newInvoiceKey = 'new';

  /// Key of the draft for changes to an existing invoice.
  static String editKey(String invoiceId) => 'edit:$invoiceId';

  Future<FormDraft?> load(String key) async {
    try {
      final raw = await _prefs.getString('$_prefix$key');
      if (raw == null) return null;
      return FormDraft.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('[DraftStore] could not read draft "$key": $e');
      return null;
    }
  }

  Future<void> save(String key, FormDraft draft) async {
    try {
      await _prefs.setString('$_prefix$key', jsonEncode(draft.toJson()));
    } catch (e) {
      debugPrint('[DraftStore] could not save draft "$key": $e');
    }
  }

  Future<void> clear(String key) async {
    try {
      await _prefs.remove('$_prefix$key');
    } catch (e) {
      debugPrint('[DraftStore] could not remove draft "$key": $e');
    }
  }
}
