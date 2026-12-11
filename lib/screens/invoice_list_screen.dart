import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_services.dart';
import '../controllers/invoice_controller.dart';
import '../data/invoice_repository.dart';
import '../models/business_profile.dart';
import '../models/invoice.dart';
import '../services/draft_store.dart';
import '../services/invoice_service.dart';
import '../theme.dart';
import '../utils/money.dart';
import '../widgets/brand_app_bar.dart';
import '../widgets/status_pill.dart';
import 'business_profile_screen.dart';
import 'invoice_detail_screen.dart';
import 'invoice_form_screen.dart';

/// Invoices tab: overview cards, search, and the invoice list with the
/// Paid / Unpaid toggle.
class InvoiceListScreen extends StatefulWidget {
  const InvoiceListScreen({super.key, required this.services, this.onViewEarnings});

  final AppServices services;

  /// Switches to the Earnings tab ("View earnings" on the Paid card).
  final VoidCallback? onViewEarnings;

  @override
  State<InvoiceListScreen> createState() => _InvoiceListScreenState();
}

class _InvoiceListScreenState extends State<InvoiceListScreen> {
  static final DateFormat _date = DateFormat('MMM d, yyyy');

  final _search = TextEditingController();
  final Set<String> _updating = {};

  List<Invoice> _invoices = const [];
  FormDraft? _newDraft;
  bool _profileChecked = false;
  bool _loading = true;
  bool _refreshing = false;
  String? _error;

  InvoiceController get _controller => widget.services.invoices;

  @override
  void initState() {
    super.initState();
    _fetch();
    _loadDraft();
    _checkProfile();
  }

  Future<void> _checkProfile() async {
    try {
      await _controller.loadProfile();
    } on RepositoryException {
      // Shown again next time; the list still works without it.
      return;
    }
    if (mounted) setState(() => _profileChecked = true);
  }

  Future<void> _openProfile() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BusinessProfileScreen(services: widget.services),
      ),
    );
  }

  /// Unsaved new-invoice form kept on the phone, if any.
  Future<void> _loadDraft() async {
    final draft = await widget.services.drafts.load(DraftStore.newInvoiceKey);
    if (mounted) setState(() => _newDraft = draft);
  }

  Future<void> _discardDraft() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard draft?'),
        content: const Text('The unsaved invoice will be deleted from this phone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.services.drafts.clear(DraftStore.newInvoiceKey);
    if (mounted) setState(() => _newDraft = null);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    try {
      final list = await _controller.loadInvoices();
      if (!mounted) return;
      setState(() {
        _invoices = list;
        _error = null;
        _loading = false;
      });
    } on RepositoryException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
      if (_invoices.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    await _fetch();
    if (mounted) setState(() => _refreshing = false);
  }

  List<Invoice> get _filtered {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return _invoices;
    return _invoices
        .where((i) =>
            i.customerName.toLowerCase().contains(query) ||
            i.displayNumber.toLowerCase().contains(query))
        .toList();
  }

  Future<void> _toggle(Invoice invoice) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _updating.add(invoice.id));
    try {
      final updated = await _controller.toggleStatus(invoice);
      if (!mounted) return;
      setState(() {
        _invoices = [for (final i in _invoices) i.id == updated.id ? updated : i];
      });
      messenger.showSnackBar(SnackBar(
        content: Text('${updated.displayNumber} marked as ${updated.status.label}'),
      ));
    } on InvoiceRuleException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on RepositoryException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _updating.remove(invoice.id));
    }
  }

  Future<void> _openForm() async {
    final created = await Navigator.of(context).push<Invoice>(
      MaterialPageRoute(builder: (_) => InvoiceFormScreen(services: widget.services)),
    );
    await _loadDraft();
    if (created == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${created.displayNumber} saved')),
    );
    setState(() => _invoices = [created, ..._invoices]);
    await _openDetail(created.id);
  }

  Future<void> _openDetail(String id) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => InvoiceDetailScreen(services: widget.services, invoiceId: id),
      ),
    );
    if (mounted) _fetch();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: BrandAppBar(services: widget.services),
      floatingActionButton: FloatingActionButton(
        tooltip: 'New invoice',
        onPressed: _openForm,
        child: const Icon(Icons.add_rounded, size: 28),
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _invoices.isEmpty) {
      return Center(child: SingleChildScrollView(child: _errorMessage()));
    }
    return _buildContent(context);
  }

  Widget _errorMessage() {
    return _Message(
        icon: Icons.cloud_off_outlined,
        title: 'Something went wrong',
        text: _error!,
        action: FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(160, 48)),
          onPressed: () {
            setState(() => _loading = true);
            _fetch();
          },
          child: const Text('Try again'),
        ),
      );
  }

  Widget _buildContent(BuildContext context) {
    final unpaid = _invoices.where((i) => i.status == InvoiceStatus.unpaid).toList();
    final paid = _invoices.where((i) => i.status == InvoiceStatus.paid).toList();
    double sum(List<Invoice> list) =>
        Money.round2(list.fold<double>(0, (total, i) => total + i.balanceDue));

    return RefreshIndicator(
      onRefresh: _fetch,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 120),
        children: [
          const PageHeader(
            overline: 'Overview',
            title: 'Invoices',
            subtitle: 'A clear view of your business, in one place.',
          ),
          ValueListenableBuilder<BusinessProfile?>(
            valueListenable: _controller.profile,
            builder: (context, profile, _) => (_profileChecked && profile == null)
                ? Padding(
                    padding: const EdgeInsets.only(top: 18),
                    child: _ProfileReminder(onSetUp: _openProfile),
                  )
                : const SizedBox.shrink(),
          ),
          const SizedBox(height: 22),
          _NewInvoiceButton(onPressed: _openForm),
          if (_newDraft != null) ...[
            const SizedBox(height: 14),
            _DraftCard(
              draft: _newDraft!,
              onContinue: _openForm,
              onDiscard: _discardDraft,
            ),
          ],
          const SizedBox(height: 22),
          _OutstandingCard(
            amount: sum(unpaid),
            count: unpaid.length,
            overdue: unpaid.where((i) => i.isOverdue).length,
          ),
          const SizedBox(height: 14),
          _PaidCard(amount: sum(paid), onViewEarnings: widget.onViewEarnings),
          const SizedBox(height: 14),
          _buildListCard(context),
        ],
      ),
    );
  }

  Widget _buildListCard(BuildContext context) {
    final items = _filtered;
    final searching = _search.text.trim().isNotEmpty;

    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search customer or invoice',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () {
                        _search.clear();
                        setState(() {});
                      },
                    ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Overline(searching ? 'Results (${items.length})' : 'Recent'),
                ),
              ),
              TextButton.icon(
                onPressed: _refreshing ? null : _refresh,
                style: TextButton.styleFrom(foregroundColor: AppColors.muted),
                icon: _refreshing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Refresh'),
              ),
            ],
          ),
          const Divider(),
          if (_invoices.isEmpty)
            const _Message(
              icon: Icons.receipt_long_outlined,
              title: 'No invoices yet',
              text: 'Tap "New invoice" to create your first one.',
            )
          else if (items.isEmpty)
            const _Message(
              icon: Icons.search_off_rounded,
              title: 'No matches',
              text: 'Try a different name or invoice number.',
            ),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const Divider(),
            _InvoiceRow(
              invoice: items[i],
              dateText: _date.format(items[i].issueDate),
              busy: _updating.contains(items[i].id),
              onTap: () => _openDetail(items[i].id),
              onToggle: () => _toggle(items[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _NewInvoiceButton extends StatelessWidget {
  const _NewInvoiceButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kRadius),
        boxShadow: const [
          BoxShadow(color: Color(0x402F5DB8), blurRadius: 18, offset: Offset(0, 8)),
        ],
      ),
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.add_rounded),
        label: const Text('New invoice'),
      ),
    );
  }
}

/// Blue hero card: total still owed.
class _OutstandingCard extends StatelessWidget {
  const _OutstandingCard({required this.amount, required this.count, this.overdue = 0});

  final double amount;
  final int count;
  final int overdue;

  @override
  Widget build(BuildContext context) {
    final caption = count == 0
        ? 'Nothing waiting for payment.'
        : '$count invoice${count == 1 ? '' : 's'} awaiting payment'
            '${overdue > 0 ? ' · $overdue overdue' : ''}';

    return HeroCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Overline('Outstanding', color: Color(0xCCFFFFFF)),
          const SizedBox(height: 16),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              Money.format(amount),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 40,
                fontWeight: FontWeight.w600,
                letterSpacing: -1,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            caption,
            style: const TextStyle(
              color: Color(0xE6FFFFFF),
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// White card: everything collected so far, with a link to Earnings.
class _PaidCard extends StatelessWidget {
  const _PaidCard({required this.amount, this.onViewEarnings});

  final double amount;
  final VoidCallback? onViewEarnings;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: Overline('Paid to date')),
              Container(
                width: 40,
                height: 40,
                decoration: const BoxDecoration(
                  color: AppColors.paidBg,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.bar_chart_rounded, color: AppColors.paid, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              Money.format(amount),
              style: const TextStyle(
                color: AppColors.ink,
                fontSize: 34,
                fontWeight: FontWeight.w600,
                letterSpacing: -1,
              ),
            ),
          ),
          if (onViewEarnings != null) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: onViewEarnings,
              borderRadius: BorderRadius.circular(8),
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'View earnings',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(width: 4),
                    Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.muted),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Asks the user to add their TIN, VAT status and address.
class _ProfileReminder extends StatelessWidget {
  const _ProfileReminder({required this.onSetUp});

  final VoidCallback onSetUp;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: AppColors.unpaidBg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const Icon(Icons.storefront_outlined, color: AppColors.unpaid),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Add your TIN, VAT status and business address so they appear on your documents.',
              style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(onPressed: onSetUp, child: const Text('Set up')),
        ],
      ),
    );
  }
}

/// Shown when a new invoice was left unsaved (kept on the phone).
class _DraftCard extends StatelessWidget {
  static final DateFormat _savedAt = DateFormat('MMM d, h:mm a');

  const _DraftCard({
    required this.draft,
    required this.onContinue,
    required this.onDiscard,
  });

  final FormDraft draft;
  final VoidCallback onContinue;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final saved = draft.savedAt;
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: AppColors.brandSoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.edit_note_rounded, color: AppColors.brand, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Overline('Unsaved draft'),
                    const SizedBox(height: 2),
                    Text(
                      draft.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (saved != null)
                      Text(
                        'Saved ${_savedAt.format(saved)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: onDiscard,
                style: TextButton.styleFrom(foregroundColor: AppColors.muted),
                child: const Text('Discard'),
              ),
              TextButton(onPressed: onContinue, child: const Text('Continue')),
            ],
          ),
        ],
      ),
    );
  }
}

class _InvoiceRow extends StatelessWidget {
  static final DateFormat _shortDate = DateFormat('MMM d');

  const _InvoiceRow({
    required this.invoice,
    required this.dateText,
    required this.busy,
    required this.onTap,
    required this.onToggle,
  });

  final Invoice invoice;
  final String dateText;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = invoice.customerName.trim();
    final initial = name.isEmpty ? '?' : name[0].toUpperCase();

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: AppColors.brandSoft,
              child: Text(
                initial,
                style: const TextStyle(color: AppColors.brand, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    invoice.customerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(fontSize: 15),
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: '${invoice.displayNumber}  ·  '),
                        if (invoice.isOverdue)
                          TextSpan(
                            text: 'Overdue',
                            style: TextStyle(
                              color: theme.colorScheme.error,
                              fontWeight: FontWeight.w700,
                            ),
                          )
                        else if (invoice.dueDate != null &&
                            invoice.status == InvoiceStatus.unpaid)
                          TextSpan(text: 'Due ${_shortDate.format(invoice.dueDate!)}')
                        else
                          TextSpan(text: dateText),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  Money.format(invoice.isCancelled ? invoice.totals.total : invoice.balanceDue),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: invoice.isCancelled ? AppColors.muted : null,
                    decoration: invoice.isCancelled ? TextDecoration.lineThrough : null,
                  ),
                ),
                const SizedBox(height: 6),
                StatusPill(status: invoice.status, busy: busy, onTap: onToggle),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: const BoxDecoration(
              color: AppColors.brandSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: AppColors.brand, size: 26),
          ),
          const SizedBox(height: 14),
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(text, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
          if (action != null) ...[const SizedBox(height: 20), action!],
        ],
      ),
    );
  }
}
