import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_services.dart';
import '../data/invoice_repository.dart';
import '../models/credit_memo.dart';
import '../models/invoice.dart';
import '../services/invoice_service.dart';
import '../theme.dart';
import '../utils/money.dart';

/// Issues a credit memo against a locked invoice (e.g. returned items or a
/// price correction). Returns the saved [CreditMemo], or null.
class CreditMemoScreen extends StatefulWidget {
  const CreditMemoScreen({super.key, required this.services, required this.invoice});

  final AppServices services;
  final Invoice invoice;

  @override
  State<CreditMemoScreen> createState() => _CreditMemoScreenState();
}

class _CreditMemoScreenState extends State<CreditMemoScreen> {
  static final DateFormat _longDate = DateFormat('EEE, MMM d, yyyy');

  final _reason = TextEditingController();
  final _amount = TextEditingController();
  late DateTime _date;

  Map<String, String> _errors = const {};
  String? _saveError;
  bool _saving = false;

  Invoice get _invoice => widget.invoice;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    _date = today.isBefore(_invoice.issueDate) ? _invoice.issueDate : today;
  }

  @override
  void dispose() {
    _reason.dispose();
    _amount.dispose();
    super.dispose();
  }

  double get _amountValue {
    final cleaned = _amount.text.trim().replaceAll(',', '');
    if (cleaned.isEmpty) return double.nan;
    return double.tryParse(cleaned) ?? double.nan;
  }

  CreditMemoDraft _draft() => CreditMemoDraft(
        issueDate: _date,
        reason: _reason.text,
        amount: _amountValue,
      );

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      helpText: 'Credit memo date',
      initialDate: _date,
      firstDate: _invoice.issueDate,
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final controller = widget.services.invoices;
    final draft = _draft();

    Map<String, String> errors;
    try {
      errors = controller.validateCreditMemo(_invoice, draft);
    } on InvoiceRuleException catch (e) {
      setState(() => _saveError = e.message);
      return;
    }
    if (errors.isNotEmpty) {
      setState(() {
        _errors = errors;
        _saveError = 'Please fix the highlighted fields.';
      });
      return;
    }

    setState(() {
      _saving = true;
      _errors = const {};
      _saveError = null;
    });
    try {
      final memo = await controller.createCreditMemo(_invoice, draft);
      if (!mounted) return;
      Navigator.of(context).pop(memo);
    } on ValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errors = e.errors;
        _saveError = 'Please fix the highlighted fields.';
      });
    } on InvoiceRuleException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = e.message;
      });
    } on RepositoryException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final amount = _amountValue;
    final vatPart = amount.isNaN || amount <= 0
        ? 0.0
        : widget.services.invoices.creditMemoVat(_invoice, Money.round2(amount));

    return Scaffold(
      appBar: AppBar(title: Text('Credit memo for ${_invoice.displayNumber}')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.brandSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              'A credit memo lowers what ${_invoice.customerName} owes on '
              '${_invoice.displayNumber}, for example after a return or a price '
              'correction. Credit memos can\'t be changed once saved.',
              style: const TextStyle(color: AppColors.ink),
            ),
          ),
          const SizedBox(height: 14),
          SurfaceCard(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                _line('Amount due', Money.format(_invoice.totals.amountDue)),
                if (_invoice.creditedAmount > 0)
                  _line('Already credited', '- ${Money.format(_invoice.creditedAmount)}'),
                const Divider(height: 18),
                _line('Left to credit', Money.format(_invoice.balanceDue), strong: true),
              ],
            ),
          ),
          const SectionLabel('Credit memo'),
          InkWell(
            onTap: _pickDate,
            borderRadius: BorderRadius.circular(14),
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: 'Date',
                errorText: _errors['issueDate'],
                prefixIcon: const Icon(Icons.event_outlined, size: 20),
                suffixIcon: const Icon(Icons.expand_more_rounded, size: 20),
              ),
              child: Text(
                _longDate.format(_date),
                style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Amount to credit',
              prefixText: '₱ ',
              errorText: _errors['amount'],
              errorMaxLines: 2,
              helperText: vatPart > 0
                  ? 'Includes ${Money.format(vatPart)} VAT'
                  : 'Up to ${Money.format(_invoice.balanceDue)}',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _reason,
            maxLines: 2,
            maxLength: InvoiceService.maxReasonLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: 'Reason',
              hintText: 'e.g. Returned 1 item',
              errorText: _errors['reason'],
            ),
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
            label: Text(_saving ? 'Saving...' : 'Save credit memo'),
          ),
        ],
      ),
    );
  }

  Widget _line(String label, String value, {bool strong = false}) {
    final style = TextStyle(
      fontWeight: strong ? FontWeight.w800 : FontWeight.w500,
      color: strong ? AppColors.ink : AppColors.muted,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style.copyWith(color: AppColors.ink)),
        ],
      ),
    );
  }
}
