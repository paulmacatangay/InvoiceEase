import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/business_profile.dart';
import '../models/credit_memo.dart';
import '../models/invoice.dart';
import '../utils/money.dart';

/// Builds the PDFs and opens the phone's share sheet.
///
/// Same contract as in LA2 (invoice object in, PDF file out). On mobile it
/// uses the Dart `pdf` and `printing` packages instead of jsPDF.
///
/// The app is not a BIR-registered invoicing system, so its documents are
/// labelled honestly: unpaid invoices print as a BILLING STATEMENT, paid ones
/// as an ACKNOWLEDGMENT RECEIPT, and every page says they are not
/// BIR-registered invoices and not valid for claiming input tax.
class PdfExporter {
  static final DateFormat _date = DateFormat('MMM d, yyyy');

  static const String invoiceDisclaimer =
      'This document is not a BIR-registered invoice. '
      'THIS DOCUMENT IS NOT VALID FOR CLAIM OF INPUT TAX.';
  static const String memoDisclaimer =
      'This document is not a BIR-registered credit memo. '
      'THIS DOCUMENT IS NOT VALID FOR CLAIM OF INPUT TAX.';

  static const PdfColor _accent = PdfColors.blueGrey800;
  static const PdfColor _muted = PdfColors.grey700;

  /// "BILLING STATEMENT" or "ACKNOWLEDGMENT RECEIPT".
  static String titleFor(Invoice invoice) => invoice.status == InvoiceStatus.paid
      ? 'ACKNOWLEDGMENT RECEIPT'
      : 'BILLING STATEMENT';

  // -------------------------------------------------------------- invoices

  Future<Uint8List> buildInvoice(
    Invoice invoice, {
    BusinessProfile? seller,
    required String fallbackName,
    String? email,
  }) async {
    final title = titleFor(invoice);
    final vat = seller?.vatRegistered ?? invoice.taxPct > 0;
    final sellerName = seller?.registeredName ?? fallbackName;

    final doc = pw.Document(title: '$title ${invoice.displayNumber}', author: sellerName);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 28),
        header: (context) => _continuedHeader(context, '$sellerName - ${invoice.displayNumber}'),
        footer: (context) => _footer(context, invoiceDisclaimer),
        build: (context) => [
          _heading(
            seller: seller,
            fallbackName: fallbackName,
            email: email,
            title: title,
            lines: [
              'No. ${invoice.displayNumber}',
              'Date: ${_date.format(invoice.issueDate)}',
              if (invoice.dueDate != null) 'Due: ${_date.format(invoice.dueDate!)}',
              if ((invoice.birInvoiceNo ?? '').isNotEmpty)
                'BIR Invoice No.: ${invoice.birInvoiceNo}',
            ],
          ),
          if (invoice.isCancelled) ...[
            pw.SizedBox(height: 12),
            _cancelledBanner(invoice),
          ],
          pw.SizedBox(height: 18),
          _customer(invoice),
          pw.SizedBox(height: 14),
          _itemsTable(invoice, vat),
          if (vat)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 4),
              child: pw.Text(
                'VAT: V = VATable, E = VAT-exempt, Z = Zero-rated',
                style: const pw.TextStyle(fontSize: 8, color: _muted),
              ),
            ),
          pw.SizedBox(height: 10),
          _invoiceTotals(invoice, vat),
          if (invoice.status == InvoiceStatus.paid) ...[
            pw.SizedBox(height: 16),
            pw.Text(
              'Received ${Money.formatPdf(invoice.balanceDue)}'
              '${invoice.paidAt == null ? '' : ' on ${_date.format(invoice.paidAt!)}'}. Thank you!',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.green800),
            ),
          ],
          if ((invoice.notes ?? '').isNotEmpty) ...[
            pw.SizedBox(height: 16),
            pw.Text('Notes', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.Text(invoice.notes!),
          ],
        ],
      ),
    );
    return doc.save();
  }

  Future<void> shareInvoice(
    Invoice invoice, {
    BusinessProfile? seller,
    required String fallbackName,
    String? email,
  }) async {
    final bytes = await buildInvoice(
      invoice,
      seller: seller,
      fallbackName: fallbackName,
      email: email,
    );
    await Printing.sharePdf(bytes: bytes, filename: '${invoice.displayNumber}.pdf');
  }

  // ---------------------------------------------------------- credit memos

  Future<Uint8List> buildCreditMemo(
    CreditMemo memo,
    Invoice invoice, {
    BusinessProfile? seller,
    required String fallbackName,
    String? email,
  }) async {
    final vat = memo.vatAmount > 0;
    final sellerName = seller?.registeredName ?? fallbackName;

    final doc = pw.Document(title: 'CREDIT MEMO ${memo.displayNumber}', author: sellerName);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 28),
        header: (context) => _continuedHeader(context, '$sellerName - ${memo.displayNumber}'),
        footer: (context) => _footer(context, memoDisclaimer),
        build: (context) => [
          _heading(
            seller: seller,
            fallbackName: fallbackName,
            email: email,
            title: 'CREDIT MEMO',
            lines: [
              'No. ${memo.displayNumber}',
              'Date: ${_date.format(memo.issueDate)}',
              'For: ${invoice.displayNumber} (${_date.format(invoice.issueDate)})',
              if ((invoice.birInvoiceNo ?? '').isNotEmpty)
                'BIR Invoice No.: ${invoice.birInvoiceNo}',
            ],
          ),
          pw.SizedBox(height: 18),
          _customer(invoice),
          pw.SizedBox(height: 16),
          pw.Text('REASON', style: const pw.TextStyle(fontSize: 9, color: _muted)),
          pw.SizedBox(height: 2),
          pw.Text(memo.reason),
          pw.SizedBox(height: 16),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.SizedBox(
              width: 260,
              child: pw.Column(
                children: [
                  if (vat) ...[
                    _totalRow('Net of VAT', Money.formatPdf(Money.round2(memo.amount - memo.vatAmount))),
                    _totalRow('VAT included', Money.formatPdf(memo.vatAmount)),
                  ],
                  pw.Divider(color: PdfColors.grey600),
                  _totalRow('AMOUNT CREDITED', Money.formatPdf(memo.amount), bold: true),
                  pw.SizedBox(height: 10),
                  _totalRow('Amount due on ${invoice.displayNumber}',
                      Money.formatPdf(invoice.totals.amountDue)),
                  _totalRow('Total credited so far', '- ${Money.formatPdf(invoice.creditedAmount)}'),
                  _totalRow('Balance after credits', Money.formatPdf(invoice.balanceDue), bold: true),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return doc.save();
  }

  Future<void> shareCreditMemo(
    CreditMemo memo,
    Invoice invoice, {
    BusinessProfile? seller,
    required String fallbackName,
    String? email,
  }) async {
    final bytes = await buildCreditMemo(
      memo,
      invoice,
      seller: seller,
      fallbackName: fallbackName,
      email: email,
    );
    await Printing.sharePdf(bytes: bytes, filename: '${memo.displayNumber}.pdf');
  }

  // ----------------------------------------------------------------- parts

  pw.Widget _continuedHeader(pw.Context context, String text) {
    if (context.pageNumber == 1) return pw.SizedBox();
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 8),
      child: pw.Text('$text (continued)', style: const pw.TextStyle(fontSize: 9, color: _muted)),
    );
  }

  pw.Widget _footer(pw.Context context, String disclaimer) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Divider(color: PdfColors.grey400, height: 12),
        pw.Text(disclaimer, style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
        pw.SizedBox(height: 2),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text('Generated with InvoiceEase',
                style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
            pw.Text('Page ${context.pageNumber} of ${context.pagesCount}',
                style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
          ],
        ),
      ],
    );
  }

  /// Seller details on the left, document title and numbers on the right.
  pw.Widget _heading({
    required BusinessProfile? seller,
    required String fallbackName,
    required String? email,
    required String title,
    required List<String> lines,
  }) {
    final small = const pw.TextStyle(fontSize: 9.5);
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                seller?.registeredName ?? fallbackName,
                style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold),
              ),
              if (seller != null && seller.tradeName.trim().isNotEmpty)
                pw.Text('Trade name: ${seller.tradeName.trim()}', style: small),
              if (seller != null) ...[
                pw.Text(seller.address, style: small),
                pw.Text(seller.tinLine,
                    style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
              ],
              if (email != null && email.isNotEmpty) pw.Text(email, style: small),
            ],
          ),
        ),
        pw.SizedBox(width: 12),
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Text(
              title,
              style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: _accent),
            ),
            pw.SizedBox(height: 2),
            for (final line in lines) pw.Text(line, style: small),
          ],
        ),
      ],
    );
  }

  pw.Widget _cancelledBanner(Invoice invoice) {
    final when = invoice.cancelledAt == null ? '' : ' on ${_date.format(invoice.cancelledAt!)}';
    final why = (invoice.cancelReason ?? '').isEmpty ? '' : ' Reason: ${invoice.cancelReason}';
    return pw.Container(
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.red700, width: 1.5),
      ),
      child: pw.Text(
        'CANCELLED$when.$why',
        style: pw.TextStyle(color: PdfColors.red700, fontWeight: pw.FontWeight.bold),
      ),
    );
  }

  pw.Widget _customer(Invoice invoice) {
    final small = const pw.TextStyle(fontSize: 10);
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text('BILL TO', style: const pw.TextStyle(fontSize: 9, color: _muted)),
        pw.Text(invoice.customerName,
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
        if ((invoice.customerAddress ?? '').isNotEmpty)
          pw.Text(invoice.customerAddress!, style: small),
        if ((invoice.customerTin ?? '').isNotEmpty)
          pw.Text('TIN: ${invoice.customerTin}', style: small),
        if ((invoice.customerContact ?? '').isNotEmpty)
          pw.Text(invoice.customerContact!, style: small),
      ],
    );
  }

  pw.Widget _itemsTable(Invoice invoice, bool vat) {
    final headers = ['#', 'Description', if (vat) 'VAT', 'Qty', 'Unit price', 'Amount'];
    final data = [
      for (var i = 0; i < invoice.items.length; i++)
        [
          '${i + 1}',
          invoice.items[i].description,
          if (vat) invoice.items[i].vatClass.code,
          Money.number(invoice.items[i].quantity),
          Money.plain(invoice.items[i].unitPrice),
          Money.plain(invoice.items[i].lineTotal),
        ],
    ];

    // Column positions shift by one when the VAT column is shown.
    final offset = vat ? 1 : 0;
    final alignments = <int, pw.Alignment>{
      0: pw.Alignment.center,
      1: pw.Alignment.centerLeft,
      if (vat) 2: pw.Alignment.center,
      2 + offset: pw.Alignment.centerRight,
      3 + offset: pw.Alignment.centerRight,
      4 + offset: pw.Alignment.centerRight,
    };
    final widths = <int, pw.TableColumnWidth>{
      0: const pw.FixedColumnWidth(22),
      1: const pw.FlexColumnWidth(5),
      if (vat) 2: const pw.FixedColumnWidth(30),
      2 + offset: const pw.FlexColumnWidth(1.2),
      3 + offset: const pw.FlexColumnWidth(2),
      4 + offset: const pw.FlexColumnWidth(2),
    };

    // Header rows of TableHelper tables repeat on every page of a MultiPage.
    return pw.TableHelper.fromTextArray(
      headers: headers,
      data: data,
      headerStyle: pw.TextStyle(
        fontSize: 9.5,
        fontWeight: pw.FontWeight.bold,
        color: PdfColors.white,
      ),
      headerDecoration: const pw.BoxDecoration(color: _accent),
      cellStyle: const pw.TextStyle(fontSize: 9.5),
      oddRowDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      border: null,
      cellAlignments: alignments,
      columnWidths: widths,
    );
  }

  pw.Widget _invoiceTotals(Invoice invoice, bool vat) {
    final t = invoice.totals;
    final rows = <pw.Widget>[
      _totalRow('Subtotal', Money.formatPdf(t.subtotal)),
      if (t.discount > 0)
        _totalRow('Discount (${Money.number(invoice.discountPct)}%)',
            '- ${Money.formatPdf(t.discount)}'),
      if (vat) ...[
        _totalRow('VATable sales', Money.formatPdf(t.vatableSales)),
        _totalRow('VAT-exempt sales', Money.formatPdf(t.vatExemptSales)),
        _totalRow('Zero-rated sales', Money.formatPdf(t.zeroRatedSales)),
        _totalRow('VAT (${Money.number(invoice.taxPct)}%)', Money.formatPdf(t.tax)),
      ],
      pw.Divider(color: PdfColors.grey600),
      _totalRow('TOTAL AMOUNT', Money.formatPdf(t.total), bold: true),
      if (t.withholding > 0) ...[
        _totalRow('Less: Withholding Tax (${Money.number(invoice.cwtPct)}%)',
            '- ${Money.formatPdf(t.withholding)}'),
        _totalRow('AMOUNT DUE', Money.formatPdf(t.amountDue), bold: true),
      ],
      if (invoice.creditedAmount > 0) ...[
        _totalRow('Less: Credit memos', '- ${Money.formatPdf(invoice.creditedAmount)}'),
        _totalRow('BALANCE DUE', Money.formatPdf(invoice.balanceDue), bold: true),
      ],
    ];
    return pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.SizedBox(width: 260, child: pw.Column(children: rows)),
    );
  }

  pw.Widget _totalRow(String label, String value, {bool bold = false}) {
    final style = pw.TextStyle(
      fontSize: bold ? 11.5 : 9.5,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Expanded(child: pw.Text(label, style: style)),
          pw.SizedBox(width: 8),
          pw.Text(value, style: style),
        ],
      ),
    );
  }
}
