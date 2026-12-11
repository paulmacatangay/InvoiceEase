import 'dart:async';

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
import '../widgets/totals_card.dart';
import 'business_profile_screen.dart';

enum _LeaveChoice { keepEditing, keepDraft, discard }

/// Invoice Form (UI) for a new invoice or for editing one that is not
/// locked yet.
///
/// Collects the customer, dates, line items, discount and withholding tax,
/// and shows errors and live totals. VAT comes from the business profile.
/// It does not compute or save anything itself: it hands the draft to
/// InvoiceController (LA2, Worksheet B).
///
/// What the user types is also kept on the phone as a draft (DraftStore), so
/// closing the app before saving does not lose it.
class InvoiceFormScreen extends StatefulWidget {
  const InvoiceFormScreen({super.key, required this.services, this.existing});

  final AppServices services;

  /// The invoice to edit, or null for a new invoice.
  final Invoice? existing;

  @override
  State<InvoiceFormScreen> createState() => _InvoiceFormScreenState();
}

class _InvoiceFormScreenState extends State<InvoiceFormScreen>
    with WidgetsBindingObserver {
  static const _numberKeyboard =
      TextInputType.numberWithOptions(decimal: true, signed: true);
  static final RegExp _itemKey = RegExp(r'^item\.(\d+)\.(\w+)$');
  static final DateFormat _longDate = DateFormat('EEE, MMM d, yyyy');
  static final DateFormat _savedAt = DateFormat('MMM d, h:mm a');

  final _customer = TextEditingController();
  final _contact = TextEditingController();
  final _customerTin = TextEditingController();
  final _customerAddress = TextEditingController();
  final _notes = TextEditingController();
  final _birInvoiceNo = TextEditingController();
  final _discount = TextEditingController();
  List<_ItemFields> _items = [];
  late DateTime _issueDate;
  DateTime? _dueDate;
  double _cwt = 0;

  /// Seller details from the business profile (null if not set up).
  BusinessProfile? _seller;

  Map<String, String> _errors = const {};
  String? _saveError;
  bool _saving = false;

  /// False until the profile and the saved draft (if any) have been checked.
  bool _ready = false;

  /// When the restored draft was saved; shows the "Draft restored" banner.
  DateTime? _restoredFrom;

  /// Content of the form before the user changed anything.
  late String _initialKey;

  /// Set after saving or discarding, so no new draft is written.
  bool _finished = false;

  Timer? _draftTimer;

  bool get _isEdit => widget.existing != null;
  bool get _vat => _seller?.vatRegistered ?? false;
  double get _taxPct => _seller?.vatRate ?? 0;
  InvoiceController get _controller => widget.services.invoices;
  DraftStore get _drafts => widget.services.drafts;
  String get _draftKey => _isEdit
      ? DraftStore.editKey(widget.existing!.id)
      : DraftStore.newInvoiceKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _applyDraft(_startingDraft());
    _initialKey = _snapshot().contentKey;
    _prepare();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _draftTimer?.cancel();
    if (!_finished) _saveDraftNow(); // e.g. the route was closed another way
    for (final c in [
      _customer,
      _contact,
      _customerTin,
      _customerAddress,
      _notes,
      _birInvoiceNo,
      _discount,
    ]) {
      c.dispose();
    }
    for (final item in _items) {
      item.dispose();
    }
    super.dispose();
  }

  /// Save right away when the app goes to the background: the phone may close
  /// it from there without warning.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _saveDraftNow();
  }

  /// Loads the business profile and restores a saved draft, if any.
  Future<void> _prepare() async {
    BusinessProfile? seller;
    try {
      seller = await _controller.loadProfile();
    } on RepositoryException {
      seller = null;
    }
    final saved = await _drafts.load(_draftKey);
    if (!mounted) return;
    setState(() {
      _seller = seller;
      if (saved != null && saved.contentKey != _initialKey) {
        _applyDraft(saved);
        _restoredFrom = saved.savedAt ?? DateTime.now();
      }
      _ready = true;
    });
  }

  Future<void> _openProfile() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BusinessProfileScreen(services: widget.services),
      ),
    );
    if (!mounted) return;
    setState(() => _seller = _controller.profile.value);
  }

  // ---------------------------------------------------------------- drafts

  static DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  /// The form's content before any changes: empty for a new invoice, or the
  /// saved invoice's values when editing.
  FormDraft _startingDraft() {
    final e = widget.existing;
    if (e == null) {
      return FormDraft(issueDate: _today());
    }
    return FormDraft(
      customerName: e.customerName,
      customerContact: e.customerContact ?? '',
      customerTin: e.customerTin ?? '',
      customerAddress: e.customerAddress ?? '',
      notes: e.notes ?? '',
      birInvoiceNo: e.birInvoiceNo ?? '',
      discount: Money.number(e.discountPct),
      cwt: e.cwtPct,
      issueDate: e.issueDate,
      dueDate: e.dueDate,
      items: e.items.isEmpty
          ? const [DraftItem()]
          : [
              for (final item in e.items)
                DraftItem(
                  description: item.description,
                  quantity: Money.number(item.quantity),
                  price: Money.number(item.unitPrice),
                  vatClass: item.vatClass.dbValue,
                ),
            ],
    );
  }

  /// Puts a draft's values into the fields.
  void _applyDraft(FormDraft draft) {
    _customer.text = draft.customerName;
    _contact.text = draft.customerContact;
    _customerTin.text = draft.customerTin;
    _customerAddress.text = draft.customerAddress;
    _notes.text = draft.notes;
    _birInvoiceNo.text = draft.birInvoiceNo;
    _discount.text = draft.discount;
    _cwt = InvoiceService.withholdingRates.contains(draft.cwt) ? draft.cwt : 0;
    _issueDate = draft.issueDate;
    _dueDate = draft.dueDate;

    final old = _items;
    final source = draft.items.isEmpty ? const [DraftItem()] : draft.items;
    _items = [for (final item in source) _ItemFields.from(item)];
    if (old.isNotEmpty) {
      // Dispose after the frame, once their text fields are gone.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final item in old) {
          item.dispose();
        }
      });
    }
  }

  /// The fields' current values as a draft.
  FormDraft _snapshot() => FormDraft(
        customerName: _customer.text,
        customerContact: _contact.text,
        customerTin: _customerTin.text,
        customerAddress: _customerAddress.text,
        notes: _notes.text,
        birInvoiceNo: _birInvoiceNo.text,
        discount: _discount.text,
        cwt: _cwt,
        issueDate: _issueDate,
        dueDate: _dueDate,
        items: [for (final item in _items) item.toDraft()],
        savedAt: DateTime.now(),
      );

  void _scheduleDraftSave() {
    if (_finished) return;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 600), _saveDraftNow);
  }

  Future<void> _saveDraftNow() async {
    _draftTimer?.cancel();
    if (_finished || !_ready) return;
    final snapshot = _snapshot();
    if (snapshot.contentKey == _initialKey) {
      await _drafts.clear(_draftKey);
    } else {
      await _drafts.save(_draftKey, snapshot);
    }
  }

  /// "Discard" on the restored-draft banner: back to the starting values.
  void _discardRestoredDraft() {
    setState(() {
      _applyDraft(_startingDraft());
      _restoredFrom = null;
      _errors = const {};
      _saveError = null;
    });
    _drafts.clear(_draftKey);
  }

  bool get _isDirty => _ready && _snapshot().contentKey != _initialKey;

  // ------------------------------------------------------------- saving

  /// Builds the draft from the fields. Completely empty item rows are
  /// skipped; [rows] maps each draft item back to its row on screen.
  ({InvoiceDraft draft, List<int> rows}) _buildDraft() {
    final rows = <int>[];
    final items = <LineItem>[];
    for (var i = 0; i < _items.length; i++) {
      if (_items[i].isBlank) continue;
      rows.add(i);
      items.add(_items[i].toLineItem(vatSeller: _vat));
    }
    final draft = InvoiceDraft(
      customerName: _customer.text,
      customerContact: _contact.text,
      customerTin: _customerTin.text,
      customerAddress: _customerAddress.text,
      items: items,
      discountPct: _parsePercent(_discount.text),
      taxPct: _taxPct,
      cwtPct: _cwt,
      notes: _notes.text,
      birInvoiceNo: _birInvoiceNo.text,
      issueDate: _issueDate,
      dueDate: _dueDate,
      seller: _seller,
    );
    return (draft: draft, rows: rows);
  }

  Map<String, String> _mapErrors(Map<String, String> errors, List<int> rows) {
    final mapped = <String, String>{};
    errors.forEach((key, message) {
      final match = _itemKey.firstMatch(key);
      if (match == null) {
        mapped[key] = message;
      } else {
        final row = rows[int.parse(match.group(1)!)];
        mapped['item.$row.${match.group(2)}'] = message;
      }
    });
    return mapped;
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final built = _buildDraft();
    setState(() {
      _saving = true;
      _saveError = null;
    });

    final existing = widget.existing;
    final result = existing == null
        ? await _controller.submit(built.draft)
        : await _controller.submitEdit(existing, built.draft);
    if (!mounted) return;

    switch (result) {
      case SaveSuccess(:final invoice):
        _finished = true;
        _draftTimer?.cancel();
        await _drafts.clear(_draftKey);
        if (!mounted) return;
        Navigator.of(context).pop(invoice);
      case SaveInvalid(:final errors):
        setState(() {
          _saving = false;
          _errors = _mapErrors(errors, built.rows);
          _saveError = 'Please fix the highlighted fields.';
        });
      case SaveFailure(:final message):
        // Keep everything the user typed, and keep the draft on the phone.
        _saveDraftNow();
        setState(() {
          _saving = false;
          _errors = const {};
          _saveError = '$message Your entries are kept as a draft.';
        });
    }
  }

  // ------------------------------------------------------------ editing

  void _changed(String _) {
    setState(() {});
    _scheduleDraftSave();
  }

  void _addItem() {
    setState(() => _items.add(_ItemFields.from(const DraftItem())));
    _scheduleDraftSave();
  }

  void _removeItem(int index) {
    final removed = _items[index];
    setState(() {
      _items.removeAt(index);
      _errors = const {};
    });
    // Dispose after the frame, once its text fields are gone.
    WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose());
    _scheduleDraftSave();
  }

  void _setVatClass(_ItemFields fields, VatClass value) {
    setState(() => fields.vatClass = value);
    _scheduleDraftSave();
  }

  void _setCwt(double value) {
    setState(() => _cwt = value);
    _scheduleDraftSave();
  }

  Future<void> _pickIssueDate() async {
    final picked = await showDatePicker(
      context: context,
      helpText: 'Invoice date',
      initialDate: _issueDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() => _issueDate = picked);
    _scheduleDraftSave();
  }

  Future<void> _pickDueDate() async {
    var initial = _dueDate ?? _addDays(_issueDate, 15);
    if (initial.isBefore(_issueDate)) initial = _issueDate;
    final picked = await showDatePicker(
      context: context,
      helpText: 'Due date',
      initialDate: initial,
      firstDate: _issueDate,
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() => _dueDate = picked);
    _scheduleDraftSave();
  }

  void _setDueInDays(int days) {
    setState(() => _dueDate = _addDays(_issueDate, days));
    _scheduleDraftSave();
  }

  void _clearDueDate() {
    setState(() => _dueDate = null);
    _scheduleDraftSave();
  }

  static DateTime _addDays(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

  Future<_LeaveChoice> _askLeave() async {
    final choice = await showDialog<_LeaveChoice>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_isEdit ? 'Leave without saving?' : 'Leave this invoice?'),
        content: const Text(
          'Keep it as a draft to finish later, or discard what you typed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, _LeaveChoice.discard),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(_isEdit ? 'Discard changes' : 'Discard'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, _LeaveChoice.keepDraft),
            child: const Text('Keep as draft'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, _LeaveChoice.keepEditing),
            child: const Text('Keep editing'),
          ),
        ],
      ),
    );
    return choice ?? _LeaveChoice.keepEditing;
  }

  Future<void> _onBlockedPop() async {
    final navigator = Navigator.of(context);
    final choice = await _askLeave();
    if (!mounted) return;
    switch (choice) {
      case _LeaveChoice.keepEditing:
        return;
      case _LeaveChoice.keepDraft:
        await _saveDraftNow();
        _finished = true;
      case _LeaveChoice.discard:
        _finished = true;
        _draftTimer?.cancel();
        await _drafts.clear(_draftKey);
    }
    if (mounted) navigator.pop();
  }

  // ------------------------------------------------------------- layout

  InputDecoration _dec(
    String label, {
    String? error,
    String? prefix,
    String? suffix,
    String? hint,
    String? helper,
  }) {
    return InputDecoration(
      labelText: label,
      errorText: error,
      errorMaxLines: 2,
      prefixText: prefix,
      suffixText: suffix,
      hintText: hint,
      helperText: helper,
      helperMaxLines: 2,
    );
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    final title = existing == null ? 'New invoice' : 'Edit ${existing.displayNumber}';

    if (!_ready) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final theme = Theme.of(context);
    final built = _buildDraft();
    final preview = _controller.previewTotals(
      built.draft.items,
      built.draft.discountPct,
      _taxPct,
      cwtPct: _cwt,
    );
    final tinHelper = _vat && preview.total >= 1000
        ? 'Needed if your customer is VAT-registered (sale of ₱1,000 or more)'
        : null;

    return PopScope(
      canPop: _finished || !_isDirty,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _onBlockedPop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(title),
          actions: [
            TextButton(
              onPressed: _saving ? null : _save,
              child: const Text('Save'),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            if (_restoredFrom != null) _restoredBanner(),
            if (_seller == null) _profileMissingBanner(),
            const SectionLabel('Customer'),
            TextField(
              controller: _customer,
              textCapitalization: TextCapitalization.words,
              maxLength: InvoiceService.maxCustomerLength,
              decoration: _dec('Customer name', error: _errors['customer'])
                  .copyWith(counterText: ''),
              onChanged: _changed,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _customerAddress,
              textCapitalization: TextCapitalization.words,
              maxLength: InvoiceService.maxAddressLength,
              decoration: _dec('Address (optional)', error: _errors['customerAddress'])
                  .copyWith(counterText: ''),
              onChanged: _changed,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _customerTin,
              keyboardType: TextInputType.number,
              decoration: _dec(
                'TIN (optional)',
                hint: '123-456-789-000',
                helper: tinHelper,
                error: _errors['customerTin'],
              ),
              onChanged: _changed,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _contact,
              maxLength: InvoiceService.maxCustomerLength,
              decoration: _dec('Email or phone (optional)', error: _errors['contact'])
                  .copyWith(counterText: ''),
              onChanged: _changed,
            ),
            const SizedBox(height: 12),
            const SectionLabel('Dates'),
            _DateField(
              label: 'Invoice date',
              text: _longDate.format(_issueDate),
              onTap: _pickIssueDate,
            ),
            const SizedBox(height: 10),
            _DateField(
              label: 'Due date (optional)',
              text: _dueDate == null ? 'No due date' : _longDate.format(_dueDate!),
              muted: _dueDate == null,
              error: _errors['dueDate'],
              onTap: _pickDueDate,
              onClear: _dueDate == null ? null : _clearDueDate,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final days in const [7, 15, 30])
                  ActionChip(
                    label: Text('In $days days'),
                    onPressed: () => _setDueInDays(days),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            const SectionLabel('Items'),
            if (_errors['items'] != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _errors['items']!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            for (var i = 0; i < _items.length; i++) _buildItem(context, i),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
              onPressed: _addItem,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add item'),
            ),
            const SizedBox(height: 12),
            const SectionLabel('Adjustments'),
            TextField(
              controller: _discount,
              keyboardType: _numberKeyboard,
              decoration: _dec('Discount', suffix: '%', error: _errors['discount']),
              onChanged: _changed,
            ),
            const SizedBox(height: 10),
            _vatNote(),
            const SizedBox(height: 14),
            Text('Withholding tax', style: theme.textTheme.titleSmall),
            const SizedBox(height: 2),
            Text(
              'Only if your customer withholds tax and gives you BIR Form 2307.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final rate in InvoiceService.withholdingRates)
                  ChoiceChip(
                    label: Text(rate == 0 ? 'None' : '${Money.number(rate)}%'),
                    selected: _cwt == rate,
                    onSelected: (_) => _setCwt(rate),
                  ),
              ],
            ),
            const SectionLabel('Summary'),
            TotalsCard(
              totals: preview,
              discountPct: _safePercent(built.draft.discountPct),
              taxPct: _taxPct,
              cwtPct: _cwt,
              showVat: _vat,
            ),
            const SizedBox(height: 4),
            const SectionLabel('More (optional)'),
            TextField(
              controller: _birInvoiceNo,
              maxLength: InvoiceService.maxBirInvoiceNoLength,
              decoration: _dec(
                'BIR invoice no.',
                hint: 'e.g. 0001234',
                helper: 'If you also issued a BIR-registered invoice for this sale, '
                    'enter its number so both documents match.',
                error: _errors['birInvoiceNo'],
              ).copyWith(counterText: ''),
              onChanged: _changed,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notes,
              maxLines: 3,
              maxLength: InvoiceService.maxNotesLength,
              decoration: _dec(
                'Notes',
                hint: 'e.g. payment details',
                error: _errors['notes'],
              ),
              onChanged: _changed,
            ),
            if (_saveError != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _saveError!,
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.check_rounded),
              label: Text(_saving
                  ? 'Saving...'
                  : (_isEdit ? 'Save changes' : 'Save invoice')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _vatNote() {
    final text = _seller == null
        ? 'No VAT is added until you set up your business profile.'
        : _vat
            ? 'VAT 12% is added to VATable items (you are VAT-registered).'
            : 'No VAT is added (you are Non-VAT).';
    return Row(
      children: [
        const Icon(Icons.receipt_outlined, size: 18, color: AppColors.muted),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(color: AppColors.muted))),
      ],
    );
  }

  Widget _profileMissingBanner() {
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 4),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: AppColors.unpaidBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(Icons.storefront_outlined, color: AppColors.unpaid, size: 20),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Add your TIN, VAT status and address so they appear on your documents.',
              style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(onPressed: _openProfile, child: const Text('Set up')),
        ],
      ),
    );
  }

  Widget _restoredBanner() {
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 4),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: AppColors.brandSoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(Icons.restore_rounded, color: AppColors.brand, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Draft restored (saved ${_savedAt.format(_restoredFrom!)})',
              style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(
            onPressed: _discardRestoredDraft,
            child: const Text('Discard'),
          ),
        ],
      ),
    );
  }

  Widget _buildItem(BuildContext context, int index) {
    final fields = _items[index];
    final item = fields.toLineItem(vatSeller: _vat);
    final amount =
        (item.quantity > 0 && item.unitPrice >= 0) ? item.lineTotal : 0.0;

    return Card(
      key: ObjectKey(fields),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 4, 14),
        child: Column(
          children: [
            Row(
              children: [
                Text(
                  'Item ${index + 1}',
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(color: AppColors.muted),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Remove item',
                  icon: const Icon(Icons.delete_outline, size: 20),
                  onPressed: _items.length > 1 ? () => _removeItem(index) : null,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: fields.description,
                    textCapitalization: TextCapitalization.sentences,
                    maxLength: InvoiceService.maxDescriptionLength,
                    decoration: _dec(
                      'Description',
                      error: _errors['item.$index.description'],
                    ).copyWith(counterText: ''),
                    onChanged: _changed,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: fields.quantity,
                          keyboardType: _numberKeyboard,
                          decoration: _dec(
                            'Qty',
                            error: _errors['item.$index.quantity'],
                          ),
                          onChanged: _changed,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: fields.price,
                          keyboardType: _numberKeyboard,
                          decoration: _dec(
                            'Unit price',
                            prefix: '₱ ',
                            error: _errors['item.$index.price'],
                          ),
                          onChanged: _changed,
                        ),
                      ),
                    ],
                  ),
                  if (_vat) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      children: [
                        for (final vatClass in VatClass.values)
                          ChoiceChip(
                            label: Text(vatClass.label),
                            selected: fields.vatClass == vatClass,
                            onSelected: (_) => _setVatClass(fields, vatClass),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      Money.format(amount),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static double _safePercent(double value) =>
      (value.isNaN || value < 0) ? 0 : (value > 100 ? 100 : value);
}

/// Tappable field that shows a date and opens the date picker.
class _DateField extends StatelessWidget {
  const _DateField({
    required this.label,
    required this.text,
    required this.onTap,
    this.onClear,
    this.error,
    this.muted = false,
  });

  final String label;
  final String text;
  final VoidCallback onTap;
  final VoidCallback? onClear;
  final String? error;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          errorText: error,
          errorMaxLines: 2,
          prefixIcon: const Icon(Icons.event_outlined, size: 20),
          suffixIcon: onClear == null
              ? const Icon(Icons.expand_more_rounded, size: 20)
              : IconButton(
                  tooltip: 'Remove due date',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: onClear,
                ),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: muted ? AppColors.muted : AppColors.ink,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// The fields of one line item.
class _ItemFields {
  _ItemFields.from(DraftItem item)
      : description = TextEditingController(text: item.description),
        quantity = TextEditingController(text: item.quantity),
        price = TextEditingController(text: item.price),
        vatClass = VatClass.fromDb(item.vatClass);

  final TextEditingController description;
  final TextEditingController quantity;
  final TextEditingController price;
  VatClass vatClass;

  /// True when the row was never filled in (quantity still at its default).
  bool get isBlank =>
      description.text.trim().isEmpty &&
      price.text.trim().isEmpty &&
      (quantity.text.trim().isEmpty || quantity.text.trim() == '1');

  /// Non-VAT sellers have no VAT classes: every item counts as VATable,
  /// which adds nothing because their VAT rate is 0.
  LineItem toLineItem({required bool vatSeller}) => LineItem(
        description: description.text.trim(),
        quantity: _parseNumber(quantity.text),
        unitPrice: _parseNumber(price.text),
        vatClass: vatSeller ? vatClass : VatClass.vatable,
      );

  DraftItem toDraft() => DraftItem(
        description: description.text,
        quantity: quantity.text,
        price: price.text,
        vatClass: vatClass.dbValue,
      );

  void dispose() {
    description.dispose();
    quantity.dispose();
    price.dispose();
  }
}

/// Empty or invalid -> NaN, so the service reports it as an error.
double _parseNumber(String text) {
  final cleaned = text.trim().replaceAll(',', '');
  if (cleaned.isEmpty) return double.nan;
  final value = double.tryParse(cleaned);
  return value == null ? double.nan : Money.round2(value);
}

/// Empty discount means 0.
double _parsePercent(String text) {
  final cleaned = text.trim().replaceAll('%', '');
  if (cleaned.isEmpty) return 0;
  return double.tryParse(cleaned) ?? double.nan;
}
