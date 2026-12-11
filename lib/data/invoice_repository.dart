import '../models/business_profile.dart';
import '../models/credit_memo.dart';
import '../models/invoice.dart';

/// Thrown by a repository when the backend call fails. The message is safe
/// to show to the user.
class RepositoryException implements Exception {
  const RepositoryException(this.message, {this.sessionExpired = false});

  final String message;
  final bool sessionExpired;

  @override
  String toString() => message;
}

/// What a paid invoice brought in, and when it was paid (monthly earnings).
class PaidEntry {
  const PaidEntry(this.paidAt, this.total);

  final DateTime paidAt;

  /// Amount received: amount due minus credit memos.
  final double total;
}

/// All data access goes through this interface (LA2, Worksheet B).
///
/// The app uses [SupabaseInvoiceRepository]. Moving to another backend means
/// writing a new class that implements this; the service and UI stay the same.
abstract class InvoiceRepository {
  /// Saves a new invoice and its items in one step. Returns it with its
  /// number.
  Future<Invoice> saveInvoice(InvoiceDraft draft, InvoiceTotals totals);

  /// All invoices of the signed-in user, newest first.
  Future<List<Invoice>> fetchInvoices();

  /// One invoice, or null if it does not exist or belongs to someone else.
  Future<Invoice?> fetchInvoice(String id);

  /// Paid or unpaid.
  Future<Invoice> updateStatus(String id, InvoiceStatus status);

  /// Replaces an unlocked invoice's details and items in one step.
  Future<Invoice> updateInvoice(String id, InvoiceDraft draft, InvoiceTotals totals);

  /// Marks an unpaid invoice as cancelled. Invoices are never deleted.
  Future<Invoice> cancelInvoice(String id, String reason);

  /// Records that the document was sent, which locks it.
  Future<Invoice> markIssued(String id);

  /// Sets the number of the seller's BIR-registered invoice for this sale.
  Future<Invoice> updateBirInvoiceNo(String id, String value);

  /// Paid invoices with a payment date on or after [start].
  Future<List<PaidEntry>> fetchPaidSince(DateTime start);

  /// The signed-in user's business profile, or null if not set up yet.
  Future<BusinessProfile?> fetchProfile();

  Future<BusinessProfile> saveProfile(BusinessProfile profile);

  Future<List<CreditMemo>> fetchCreditMemos(String invoiceId);

  Future<CreditMemo> createCreditMemo(
    String invoiceId,
    CreditMemoDraft draft,
    double vatAmount,
  );
}
