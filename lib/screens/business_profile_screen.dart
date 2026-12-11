import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_services.dart';
import '../data/invoice_repository.dart';
import '../models/business_profile.dart';
import '../services/invoice_service.dart';
import '../theme.dart';
import '../utils/tin.dart';

/// Seller details printed on every document: registered name, trade name,
/// TIN and branch code, VAT status and registered address.
class BusinessProfileScreen extends StatefulWidget {
  const BusinessProfileScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<BusinessProfileScreen> createState() => _BusinessProfileScreenState();
}

class _BusinessProfileScreenState extends State<BusinessProfileScreen> {
  final _registeredName = TextEditingController();
  final _tradeName = TextEditingController();
  final _tin = TextEditingController();
  final _branch = TextEditingController(text: '00000');
  final _address = TextEditingController();
  bool _vatRegistered = false;

  bool _loading = true;
  bool _saving = false;
  String? _loadError;
  String? _saveError;
  Map<String, String> _errors = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _registeredName.dispose();
    _tradeName.dispose();
    _tin.dispose();
    _branch.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final profile = await widget.services.invoices.loadProfile(refresh: true);
      if (!mounted) return;
      setState(() {
        if (profile != null) {
          _registeredName.text = profile.registeredName;
          _tradeName.text = profile.tradeName;
          _tin.text = Tin.format(profile.tin);
          _branch.text = profile.branchCode;
          _address.text = profile.address;
          _vatRegistered = profile.vatRegistered;
        } else {
          // Start from the business name given at sign-up.
          _registeredName.text = widget.services.auth.businessName;
        }
        _loading = false;
        _loadError = null;
      });
    } on RepositoryException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e.message;
      });
    }
  }

  BusinessProfile _fromFields() => BusinessProfile(
        registeredName: _registeredName.text,
        tradeName: _tradeName.text,
        tin: _tin.text,
        branchCode: _branch.text,
        vatRegistered: _vatRegistered,
        address: _address.text,
      );

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final profile = _fromFields();
    final errors = widget.services.invoices.validateProfile(profile);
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
      await widget.services.invoices.saveProfile(profile);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Business profile saved')),
      );
      Navigator.of(context).pop();
    } on ValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errors = e.errors;
        _saveError = 'Please fix the highlighted fields.';
      });
    } on RepositoryException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = e.message;
      });
    }
  }

  InputDecoration _dec(String label, {String? error, String? hint, String? helper}) =>
      InputDecoration(
        labelText: label,
        errorText: error,
        errorMaxLines: 2,
        hintText: hint,
        helperText: helper,
        helperMaxLines: 2,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Business profile')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_loadError!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          style: FilledButton.styleFrom(minimumSize: const Size(160, 48)),
                          onPressed: () {
                            setState(() => _loading = true);
                            _load();
                          },
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.brandSoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.info_outline_rounded, color: AppColors.brand, size: 20),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'These details appear on your billing statements, receipts '
                              'and credit memos. Copy them from your BIR Certificate of '
                              'Registration (Form 2303).',
                              style: TextStyle(color: AppColors.ink),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SectionLabel('Business'),
                    TextField(
                      controller: _registeredName,
                      textCapitalization: TextCapitalization.words,
                      decoration: _dec(
                        'Registered name',
                        error: _errors['registeredName'],
                        helper: 'Exactly as on your BIR registration',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _tradeName,
                      textCapitalization: TextCapitalization.words,
                      decoration: _dec(
                        'Trade name (optional)',
                        error: _errors['tradeName'],
                        helper: 'Your shop or brand name, if different',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _address,
                      maxLines: 2,
                      textCapitalization: TextCapitalization.words,
                      decoration: _dec(
                        'Registered business address',
                        error: _errors['address'],
                      ),
                    ),
                    const SectionLabel('Tax registration'),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: _tin,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(RegExp(r'[0-9-]')),
                              LengthLimitingTextInputFormatter(11),
                            ],
                            decoration: _dec(
                              'TIN',
                              hint: '123-456-789',
                              error: _errors['tin'],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _branch,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(5),
                            ],
                            decoration: _dec(
                              'Branch code',
                              error: _errors['branchCode'],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Card(
                      margin: EdgeInsets.zero,
                      child: SwitchListTile(
                        value: _vatRegistered,
                        onChanged: (value) => setState(() => _vatRegistered = value),
                        title: const Text(
                          'VAT-registered',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          _vatRegistered
                              ? 'Adds 12% VAT to VATable items and prints "VAT REG TIN".'
                              : 'No VAT is added. Documents print "NON-VAT REG TIN".',
                        ),
                      ),
                    ),
                    if (_saveError != null) ...[
                      const SizedBox(height: 12),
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
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_rounded),
                      label: Text(_saving ? 'Saving...' : 'Save profile'),
                    ),
                  ],
                ),
    );
  }
}
