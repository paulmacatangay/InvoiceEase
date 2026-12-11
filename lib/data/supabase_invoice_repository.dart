import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/business_profile.dart';
import '../models/credit_memo.dart';
import '../models/invoice.dart';
import '../utils/money.dart';
import '../utils/tin.dart';
import 'invoice_repository.dart';

/// InvoiceRepository backed by Supabase (Postgres + Auth).
///
/// Wraps the Supabase SDK so no other class talks to the database directly.
/// Row Level Security in supabase/schema.sql limits every query to the
/// signed-in user's own rows, and database triggers enforce numbering,
/// locking and credit memo rules.
class SupabaseInvoiceRepository implements InvoiceRepository {
  SupabaseInvoiceRepository(this._client);

  final SupabaseClient _client;

  static const Duration _timeout = Duration(seconds: 15);
  static const String _withItems = '*, invoice_items(*)';
  static final DateFormat _dateOnly = DateFormat('yyyy-MM-dd');

  // ------------------------------------------------------------- invoices

  @override
  Future<Invoice> saveInvoice(InvoiceDraft draft, InvoiceTotals totals) {
    return _guard('Save failed, try again.', () async {
      // One database function saves the invoice and its items in a single
      // transaction and gives it the next number for this business.
      final id = await _client.rpc('create_invoice', params: {
        'p_invoice': _invoicePayload(draft, totals),
        'p_items': _itemsPayload(draft),
      });
      final invoice = await _fetchById('$id');
      debugPrint('[InvoiceRepository] saved invoice ${invoice.id} '
          '(${invoice.displayNumber}) with ${invoice.items.length} items, '
          'status=${invoice.status.name}');
      return invoice;
    });
  }

  @override
  Future<Invoice> updateInvoice(String id, InvoiceDraft draft, InvoiceTotals totals) {
    return _guard('Could not save your changes, try again.', () async {
      await _client.rpc('update_invoice', params: {
        'p_id': id,
        'p_invoice': _invoicePayload(draft, totals),
        'p_items': _itemsPayload(draft),
      });
      debugPrint('[InvoiceRepository] updated invoice $id');
      return _fetchById(id);
    });
  }

  @override
  Future<List<Invoice>> fetchInvoices() {
    return _guard('Could not load invoices. Pull down to try again.', () async {
      final rows = await _client
          .from('invoices')
          .select(_withItems)
          .order('created_at', ascending: false);
      return rows.map(Invoice.fromMap).toList();
    });
  }

  @override
  Future<Invoice?> fetchInvoice(String id) {
    return _guard('Could not load the invoice. Try again.', () async {
      try {
        final row = await _client
            .from('invoices')
            .select(_withItems)
            .eq('id', id)
            .maybeSingle();
        return row == null ? null : Invoice.fromMap(row);
      } on PostgrestException catch (e) {
        // 22P02 = not a valid UUID: treat as "not found".
        if (e.code == '22P02') return null;
        rethrow;
      }
    });
  }

  @override
  Future<Invoice> updateStatus(String id, InvoiceStatus status) {
    return _guard('Could not update the status. Try again.', () async {
      final row = await _client
          .from('invoices')
          .update({
            'status': status.name,
            'paid_at': status == InvoiceStatus.paid
                ? DateTime.now().toUtc().toIso8601String()
                : null,
          })
          .eq('id', id)
          .select(_withItems)
          .single();
      return Invoice.fromMap(row);
    });
  }

  @override
  Future<Invoice> cancelInvoice(String id, String reason) {
    return _guard('Could not cancel the invoice. Try again.', () async {
      final row = await _client
          .from('invoices')
          .update({
            'status': InvoiceStatus.cancelled.name,
            'cancelled_at': DateTime.now().toUtc().toIso8601String(),
            'cancel_reason': reason.trim(),
          })
          .eq('id', id)
          .select(_withItems)
          .single();
      debugPrint('[InvoiceRepository] cancelled invoice $id');
      return Invoice.fromMap(row);
    });
  }

  @override
  Future<Invoice> markIssued(String id) {
    return _guard('Could not record that the document was sent. Try again.', () async {
      final row = await _client
          .from('invoices')
          .update({'issued_at': DateTime.now().toUtc().toIso8601String()})
          .eq('id', id)
          .select(_withItems)
          .single();
      debugPrint('[InvoiceRepository] invoice $id sent and locked');
      return Invoice.fromMap(row);
    });
  }

  @override
  Future<Invoice> updateBirInvoiceNo(String id, String value) {
    return _guard('Could not save the BIR invoice number. Try again.', () async {
      final trimmed = value.trim();
      final row = await _client
          .from('invoices')
          .update({'bir_invoice_no': trimmed.isEmpty ? null : trimmed})
          .eq('id', id)
          .select(_withItems)
          .single();
      return Invoice.fromMap(row);
    });
  }

  @override
  Future<List<PaidEntry>> fetchPaidSince(DateTime start) {
    return _guard('Could not load earnings. Try again.', () async {
      final rows = await _client
          .from('invoices')
          .select('total, amount_due, credited_amount, paid_at')
          .eq('status', 'paid')
          .gte('paid_at', start.toUtc().toIso8601String());
      final entries = <PaidEntry>[];
      for (final row in rows) {
        final paidAt = DateTime.tryParse('${row['paid_at']}');
        if (paidAt == null) continue;
        final due = row['amount_due'] == null
            ? asDouble(row['total'])
            : asDouble(row['amount_due']);
        final received = Money.round2(due - asDouble(row['credited_amount']));
        entries.add(PaidEntry(paidAt.toLocal(), received));
      }
      return entries;
    });
  }

  // ------------------------------------------------------ business profile

  @override
  Future<BusinessProfile?> fetchProfile() {
    return _guard('Could not load your business profile. Try again.', () async {
      final row = await _client.from('business_profiles').select().maybeSingle();
      return row == null ? null : BusinessProfile.fromMap(row);
    });
  }

  @override
  Future<BusinessProfile> saveProfile(BusinessProfile profile) {
    return _guard('Could not save your business profile. Try again.', () async {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) {
        throw const RepositoryException(
          'Session expired, please log in again.',
          sessionExpired: true,
        );
      }
      final row = await _client
          .from('business_profiles')
          .upsert({
            ...profile.toMap(),
            'user_id': userId,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .select()
          .single();
      return BusinessProfile.fromMap(row);
    });
  }

  // ---------------------------------------------------------- credit memos

  @override
  Future<List<CreditMemo>> fetchCreditMemos(String invoiceId) {
    return _guard('Could not load credit memos. Try again.', () async {
      final rows = await _client
          .from('credit_memos')
          .select()
          .eq('invoice_id', invoiceId)
          .order('memo_no');
      return rows.map(CreditMemo.fromMap).toList();
    });
  }

  @override
  Future<CreditMemo> createCreditMemo(
    String invoiceId,
    CreditMemoDraft draft,
    double vatAmount,
  ) {
    return _guard('Could not save the credit memo. Try again.', () async {
      final row = await _client
          .from('credit_memos')
          .insert({
            'invoice_id': invoiceId,
            'issue_date': _dateOnly.format(draft.issueDate),
            'reason': draft.reason.trim(),
            'amount': draft.amount,
            'vat_amount': vatAmount,
          })
          .select()
          .single();
      final memo = CreditMemo.fromMap(row);
      debugPrint('[InvoiceRepository] credit memo ${memo.displayNumber} '
          'for invoice $invoiceId');
      return memo;
    });
  }

  // --------------------------------------------------------------- helpers

  Future<Invoice> _fetchById(String id) async {
    final row = await _client.from('invoices').select(_withItems).eq('id', id).single();
    return Invoice.fromMap(row);
  }

  Map<String, dynamic> _invoicePayload(InvoiceDraft draft, InvoiceTotals totals) => {
        'customer_name': draft.customerName.trim(),
        'customer_contact': draft.customerContact.trim(),
        'customer_tin': draft.customerTin.trim().isEmpty ? '' : Tin.format(draft.customerTin),
        'customer_address': draft.customerAddress.trim(),
        'notes': draft.notes.trim(),
        'bir_invoice_no': draft.birInvoiceNo.trim(),
        'issue_date': _dateOnly.format(draft.issueDate),
        'due_date': draft.dueDate == null ? '' : _dateOnly.format(draft.dueDate!),
        'discount_pct': draft.discountPct,
        'tax_pct': draft.taxPct,
        'cwt_pct': draft.cwtPct,
        'subtotal': totals.subtotal,
        'discount_amount': totals.discount,
        'tax_amount': totals.tax,
        'total': totals.total,
        'vatable_sales': totals.vatableSales,
        'vat_exempt_sales': totals.vatExemptSales,
        'zero_rated_sales': totals.zeroRatedSales,
        'withholding_amount': totals.withholding,
        'amount_due': totals.amountDue,
        ...?draft.seller?.toInvoiceSnapshot(),
      };

  List<Map<String, dynamic>> _itemsPayload(InvoiceDraft draft) => [
        for (var i = 0; i < draft.items.length; i++) draft.items[i].toRow(i),
      ];

  /// Runs a Supabase call with a timeout and turns every failure into a
  /// [RepositoryException] with a message the UI can show.
  Future<T> _guard<T>(String failMessage, Future<T> Function() action) async {
    try {
      return await action().timeout(_timeout);
    } on RepositoryException {
      rethrow;
    } on AuthException catch (e) {
      debugPrint('Auth error: ${e.message} (${e.statusCode})');
      if (e.statusCode == '401' || e.statusCode == '403') {
        throw const RepositoryException(
          'Session expired, please log in again.',
          sessionExpired: true,
        );
      }
      throw RepositoryException(failMessage);
    } on PostgrestException catch (e) {
      debugPrint('Database error ${e.code}: ${e.message}');
      // Our own rule messages from the database (locked, cancelled, ...).
      if (e.code == 'P0001') throw RepositoryException(e.message);
      // Missing table, column or function: the latest update was not run.
      if (const {'PGRST202', 'PGRST204', 'PGRST205', '42703', '42883', '42P01'}
          .contains(e.code)) {
        throw const RepositoryException(
          'The database needs an update. Run supabase/update_003_compliance.sql '
          'in the Supabase SQL Editor, then try again.',
        );
      }
      final expired = e.code == 'PGRST301' ||
          e.code == 'PGRST303' ||
          e.message.toLowerCase().contains('jwt expired');
      if (expired) {
        throw const RepositoryException(
          'Session expired, please log in again.',
          sessionExpired: true,
        );
      }
      throw RepositoryException(failMessage);
    } on TimeoutException {
      debugPrint('Request timed out');
      throw RepositoryException(failMessage);
    } catch (e) {
      // Usually no internet (SocketException / ClientException).
      debugPrint('Request failed: $e');
      throw RepositoryException(failMessage);
    }
  }
}
