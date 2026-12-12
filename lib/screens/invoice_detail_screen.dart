import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_services.dart';
import '../data/invoice_repository.dart';
import '../models/credit_memo.dart';
import '../models/invoice.dart';
import '../services/draft_store.dart';
import '../services/invoice_service.dart';
import '../services/pdf_exporter.dart';
import '../theme.dart';
import '../utils/money.dart';
import '../widgets/status_pill.dart';
import '../widgets/totals_card.dart';
import 'credit_memo_screen.dart';
import 'invoice_form_screen.dart';

/// One saved invoice: details, totals, credit memos, status, sharing.
///
/// Editing is only possible until the invoice is shared or paid. After that
/// it is locked and changes go through a credit memo. Invoices are cancelled,
/// never deleted, so their numbers are never lost.
class InvoiceDetailScreen extends StatefulWidget {
  const InvoiceDetailScreen({
    super.key,
    required this.services,
    required this.invoiceId,
  });

  final AppServices services;
  final String invoiceId;

  @override
  State<InvoiceDetailScreen> createState() => _InvoiceDetailScreenState();
}

class _InvoiceDetailScreenState extends State<InvoiceDetailScreen> {
  static final DateFormat _date = DateFormat('MMM d, yyyy');

  Invoice? _invoice;
  List<CreditMemo> _memos = const [];
  bool _loading = true;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final invoice = await widget.services.invoices.loadInvoice(widget.invoiceId);
      var memos = const <CreditMemo>[];
      if (invoice != null && (invoice.creditedAmount > 0 || invoice.isLocked)) {
        memos = await widget.services.invoices.loadCreditMemos(invoice);
      }
      if (!mounted) return;
      setState(() {
        _invoice = invoice;
        _memos = memos;
        _error = null;
        _loading = false;
      });
    } on RepositoryException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  /// Runs an action with a busy state and shows any error as a snackbar.
  Future<void> _run(Future<void> Function() action) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await action();
    } on ValidationException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.errors.values.join(' '))));
    } on InvoiceRuleException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on RepositoryException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      debugPrint('Action failed: $e');
      messenger.showSnackBar(const SnackBar(content: Text('Something went wrong. Try again.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Once an invoice is locked, an old edit draft no longer applies.
  void _dropEditDraft(Invoice invoice) {
    if (invoice.isLocked) widget.services.drafts.clear(DraftStore.editKey(invoice.id));
  }

  Future<void> _toggle(Invoice invoice) => _run(() async {
        final updated = await widget.services.invoices.toggleStatus(invoice);
        if (!mounted) return;
        setState(() => _invoice = updated);
        _dropEditDraft(updated);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Marked as ${updated.status.label}')),
        );
      });

  Future<void> _share(Invoice invoice) async {
    if (!invoice.isLocked) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Share and lock?'),
          content: const Text(
            'Once you share this billing statement, it is locked so it always '
            'matches what your customer received. Later changes need a credit memo.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Share and lock'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await _run(() async {
      final updated = await widget.services.invoices.shareInvoicePdf(
        invoice,
        fallbackName: widget.services.auth.businessName,
        email: widget.services.auth.email,
      );
      if (!mounted) return;
      setState(() => _invoice = updated);
      _dropEditDraft(updated);
    });
  }

  Future<void> _edit(Invoice invoice) async {
    final updated = await Navigator.of(context).push<Invoice>(
      MaterialPageRoute(
        builder: (_) => InvoiceFormScreen(services: widget.services, existing: invoice),
      ),
    );
    if (updated == null || !mounted) return;
    setState(() => _invoice = updated);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${updated.displayNumber} updated')),
    );
  }

  Future<void> _cancel(Invoice invoice) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => _CancelDialog(invoice: invoice),
    );
    if (reason == null || !mounted) return;
    await _run(() async {
      final updated = await widget.services.invoices.cancelInvoice(invoice, reason);
      if (!mounted) return;
      setState(() => _invoice = updated);
      _dropEditDraft(updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${updated.displayNumber} cancelled')),
      );
    });
  }

  Future<void> _issueCreditMemo(Invoice invoice) async {
    final memo = await Navigator.of(context).push<CreditMemo>(
      MaterialPageRoute(
        builder: (_) => CreditMemoScreen(services: widget.services, invoice: invoice),
      ),
    );
    if (memo == null || !mounted) return;
    await _fetch();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${memo.displayNumber} saved'),
        action: SnackBarAction(label: 'Share', onPressed: () => _shareMemo(memo)),
      ),
    );
  }

  Future<void> _shareMemo(CreditMemo memo) async {
    final invoice = _invoice;
    if (invoice == null) return;
    await _run(() => widget.services.invoices.shareCreditMemoPdf(
          memo,
          invoice,
          fallbackName: widget.services.auth.businessName,
          email: widget.services.auth.email,
        ));
  }

  Future<void> _editBirInvoiceNo(Invoice invoice) async {
    final value = await showDialog<String>(
      context: context,
      builder: (context) => _BirInvoiceNoDialog(initial: invoice.birInvoiceNo ?? ''),
    );
    if (value == null || !mounted) return;
    await _run(() async {
      final updated = await widget.services.invoices.updateBirInvoiceNo(invoice, value);
      if (mounted) setState(() => _invoice = updated);
    });
  }

  // ----------------------------------------------------------------- layout

  @override
  Widget build(BuildContext context) {
    final invoice = _invoice;
    return Scaffold(
      appBar: AppBar(
        title: Text(invoice?.displayNumber ?? 'Invoice'),
        actions: [
          if (invoice != null && invoice.isEditable)
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _busy ? null : () => _edit(invoice),
            ),
          if (invoice != null && !invoice.isCancelled)
            PopupMenuButton<String>(
              tooltip: 'More',
              enabled: !_busy,
              onSelected: (value) {
                switch (value) {
                  case 'memo':
                    _issueCreditMemo(invoice);
                  case 'bir':
                    _editBirInvoiceNo(invoice);
                  case 'cancel':
                    _cancel(invoice);
                }
              },
              itemBuilder: (context) => [
                if (invoice.isLocked && invoice.balanceDue > 0)
                  const PopupMenuItem(value: 'memo', child: Text('Issue credit memo')),
                const PopupMenuItem(value: 'bir', child: Text('BIR invoice no.')),
                if (invoice.status == InvoiceStatus.unpaid)
                  PopupMenuItem(
                    value: 'cancel',
                    child: Text(
                      'Cancel invoice',
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
              ],
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(160, 48)),
                onPressed: () {
                  setState(() => _loading = true);
                  _fetch();
                },
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }

    final invoice = _invoice;
    if (invoice == null) {
      // Missing, or owned by another account (RLS returns no row): LA3 TC-05.
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search_off, size: 48),
              SizedBox(height: 12),
              Text('Invoice not found', style: TextStyle(fontSize: 18)),
              SizedBox(height: 4),
              Text(
                'It belongs to another account or does not exist.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final theme = Theme.of(context);
    final isPaid = invoice.status == InvoiceStatus.paid;
    final vat = invoice.seller?.vatRegistered ?? invoice.taxPct > 0;
    final heroLabel = invoice.isCancelled
        ? 'Cancelled'
        : isPaid
            ? 'Amount received'
            : 'Balance due';
    final heroAmount = invoice.isCancelled ? invoice.totals.total : invoice.balanceDue;

    return RefreshIndicator(
      onRefresh: _fetch,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          HeroCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Overline(heroLabel, color: const Color(0xCCFFFFFF)),
                    ),
                    StatusPill(
                      status: invoice.status,
                      busy: _busy,
                      onTap: () => _toggle(invoice),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    Money.format(heroAmount),
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 38,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -1,
                      decoration: invoice.isCancelled ? TextDecoration.lineThrough : null,
                      decorationColor: Colors.white70,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${invoice.displayNumber}  ·  ${PdfExporter.titleFor(invoice).toLowerCase()}',
                  style: const TextStyle(
                    color: Color(0xE6FFFFFF),
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (invoice.isCancelled)
            _Notice(
              icon: Icons.block_rounded,
              color: AppColors.muted,
              background: const Color(0xFFEFF1F4),
              text: 'Cancelled'
                  '${invoice.cancelledAt == null ? '' : ' on ${_date.format(invoice.cancelledAt!)}'}'
                  '${(invoice.cancelReason ?? '').isEmpty ? '' : ': ${invoice.cancelReason}'}. '
                  'It stays in your records and its number is not reused.',
            )
          else if (invoice.isLocked)
            _Notice(
              icon: Icons.lock_outline_rounded,
              color: AppColors.brand,
              background: AppColors.brandSoft,
              text: '${invoice.issuedAt != null ? 'Locked since it was shared on ${_date.format(invoice.issuedAt!)}' : 'Locked because it is paid'}. '
                  'To change it, issue a credit memo from the ⋮ menu.',
            ),
          if (invoice.isLocked || invoice.isCancelled) const SizedBox(height: 14),
          SurfaceCard(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                _InfoRow(
                  icon: Icons.person_outline,
                  label: 'Billed to',
                  value: invoice.customerName,
                  sub: invoice.customerContact,
                ),
                if ((invoice.customerAddress ?? '').isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _InfoRow(
                    icon: Icons.place_outlined,
                    label: 'Address',
                    value: invoice.customerAddress!,
                  ),
                ],
                if ((invoice.customerTin ?? '').isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _InfoRow(
                    icon: Icons.badge_outlined,
                    label: 'TIN',
                    value: invoice.customerTin!,
                  ),
                ],
                const SizedBox(height: 14),
                _InfoRow(
                  icon: Icons.calendar_today_outlined,
                  label: 'Issued',
                  value: _date.format(invoice.issueDate),
                ),
                if (invoice.dueDate != null) ...[
                  const SizedBox(height: 14),
                  _InfoRow(
                    icon: Icons.event_outlined,
                    label: 'Due',
                    value: _date.format(invoice.dueDate!),
                    sub: invoice.isOverdue ? 'Overdue' : null,
                    subColor: theme.colorScheme.error,
                  ),
                ],
                if (invoice.paidAt != null) ...[
                  const SizedBox(height: 14),
                  _InfoRow(
                    icon: Icons.check_circle_outline,
                    label: 'Paid',
                    value: _date.format(invoice.paidAt!),
                  ),
                ],
                const SizedBox(height: 14),
                InkWell(
                  onTap: invoice.isCancelled || _busy ? null : () => _editBirInvoiceNo(invoice),
                  borderRadius: BorderRadius.circular(8),
                  child: _InfoRow(
                    icon: Icons.confirmation_number_outlined,
                    label: 'BIR inv. no.',
                    value: (invoice.birInvoiceNo ?? '').isEmpty ? 'Not set' : invoice.birInvoiceNo!,
                    sub: invoice.isCancelled ? null : 'Tap to change',
                  ),
                ),
              ],
            ),
          ),
          const SectionLabel('Items'),
          Card(
            child: Column(
              children: [
                for (var i = 0; i < invoice.items.length; i++) ...[
                  if (i > 0) const Divider(indent: 16, endIndent: 16),
                  ListTile(
                    title: Text(
                      invoice.items[i].description,
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                    subtitle: Text(
                      '${Money.number(invoice.items[i].quantity)} × '
                      '${Money.format(invoice.items[i].unitPrice)}'
                      '${vat ? '  ·  ${invoice.items[i].vatClass.label}' : ''}',
                      style: theme.textTheme.bodySmall,
                    ),
                    trailing: Text(
                      Money.format(invoice.items[i].lineTotal),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SectionLabel('Summary'),
          TotalsCard(
            totals: invoice.totals,
            discountPct: invoice.discountPct,
            taxPct: invoice.taxPct,
            cwtPct: invoice.cwtPct,
            showVat: vat,
            creditedAmount: invoice.creditedAmount,
          ),
          if (_memos.isNotEmpty) ...[
            const SectionLabel('Credit memos'),
            Card(
              child: Column(
                children: [
                  for (var i = 0; i < _memos.length; i++) ...[
                    if (i > 0) const Divider(indent: 16, endIndent: 16),
                    ListTile(
                      title: Text(
                        '${_memos[i].displayNumber}  ·  ${_date.format(_memos[i].issueDate)}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(_memos[i].reason, style: theme.textTheme.bodySmall),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '- ${Money.format(_memos[i].amount)}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          IconButton(
                            tooltip: 'Share credit memo',
                            icon: const Icon(Icons.ios_share_rounded, size: 20),
                            onPressed: _busy ? null : () => _shareMemo(_memos[i]),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if ((invoice.notes ?? '').isNotEmpty) ...[
            const SectionLabel('Notes'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(width: double.infinity, child: Text(invoice.notes!)),
              ),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : () => _share(invoice),
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.ios_share_rounded),
            // One centred line: on narrow phones or with large text, the label
            // shrinks a little instead of wrapping.
            label: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(isPaid ? 'Share acknowledgment receipt' : 'Share billing statement'),
            ),
          ),
          if (!invoice.isCancelled) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _toggle(invoice),
              icon: Icon(isPaid ? Icons.undo_rounded : Icons.check_rounded),
              label: Text(isPaid ? 'Mark as unpaid' : 'Mark as paid'),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            'Documents from InvoiceEase are not BIR-registered invoices and are '
            'not valid for claiming input tax.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.color,
    required this.background,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final Color background;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(color: AppColors.ink))),
        ],
      ),
    );
  }
}

/// Asks for the reason before cancelling. Returns the reason, or null.
class _CancelDialog extends StatefulWidget {
  const _CancelDialog({required this.invoice});

  final Invoice invoice;

  @override
  State<_CancelDialog> createState() => _CancelDialogState();
}

class _CancelDialogState extends State<_CancelDialog> {
  final _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _reason.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Give a reason for cancelling.');
      return;
    }
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Cancel ${widget.invoice.displayNumber}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'The invoice stays in your records marked CANCELLED, and its number '
            'is not reused. This cannot be undone.',
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _reason,
            autofocus: true,
            maxLength: InvoiceService.maxReasonLength,
            decoration: InputDecoration(
              labelText: 'Reason',
              hintText: 'e.g. Wrong customer',
              errorText: _error,
              counterText: '',
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Keep invoice'),
        ),
        TextButton(
          onPressed: _submit,
          style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          child: const Text('Cancel invoice'),
        ),
      ],
    );
  }
}

/// Edits the BIR invoice number. Returns the new value, or null.
class _BirInvoiceNoDialog extends StatefulWidget {
  const _BirInvoiceNoDialog({required this.initial});

  final String initial;

  @override
  State<_BirInvoiceNoDialog> createState() => _BirInvoiceNoDialogState();
}

class _BirInvoiceNoDialogState extends State<_BirInvoiceNoDialog> {
  late final TextEditingController _value = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('BIR invoice no.'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'The number of the BIR-registered invoice you issued for this sale, '
            'so both documents can be matched.',
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _value,
            autofocus: true,
            maxLength: InvoiceService.maxBirInvoiceNoLength,
            decoration: const InputDecoration(
              labelText: 'BIR invoice no.',
              hintText: 'e.g. 0001234',
              counterText: '',
            ),
            onSubmitted: (value) => Navigator.pop(context, value),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(context, _value.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.sub,
    this.subColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? sub;
  final Color? subColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: AppColors.muted),
        const SizedBox(width: 12),
        SizedBox(
          width: 84,
          child: Text(label, style: theme.textTheme.bodySmall),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(value, style: const TextStyle(fontWeight: FontWeight.w500)),
              if ((sub ?? '').isNotEmpty)
                Text(
                  sub!,
                  style: subColor == null
                      ? theme.textTheme.bodySmall
                      : theme.textTheme.bodySmall
                          ?.copyWith(color: subColor, fontWeight: FontWeight.w700),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
