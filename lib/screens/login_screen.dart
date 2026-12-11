import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../app_services.dart';
import '../theme.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _business = TextEditingController();

  bool _signUp = false;
  bool _busy = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _business.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });

    try {
      if (_signUp) {
        final signedIn = await widget.services.auth.signUp(
          email: _email.text.trim(),
          password: _password.text,
          businessName: _business.text.trim(),
        );
        if (!signedIn && mounted) {
          setState(() {
            _info = 'Account created. Check your email to confirm it, then log in.';
            _signUp = false;
          });
        }
      } else {
        await widget.services.auth.signIn(
          email: _email.text.trim(),
          password: _password.text,
        );
        // AuthGate switches to the invoice list on success.
      }
    } on AuthException catch (e) {
      if (mounted) {
        setState(() => _error = e.statusCode == null ? _offline : e.message);
      }
    } catch (_) {
      if (mounted) setState(() => _error = _offline);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _offline = 'Cannot reach the server. Check your internet connection.';

  bool _showPassword = false;

  InputDecoration _dec(String label, IconData icon, {String? helper}) => InputDecoration(
        labelText: label,
        helperText: helper,
        prefixIcon: Icon(icon, size: 20),
      );

  void _toggleMode() => setState(() {
        _signUp = !_signUp;
        _error = null;
        _info = null;
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Form(
                key: _formKey,
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x402F5DB8),
                                blurRadius: 18,
                                offset: Offset(0, 8),
                              ),
                            ],
                          ),
                          child: Image.asset(
                            'assets/images/logo.png',
                            width: 60,
                            height: 60,
                          ),
                        ),
                      ),
                      const SizedBox(height: 28),
                      Text(
                        _signUp ? 'Create your account' : 'Welcome back',
                        style: theme.textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _signUp
                            ? 'Start sending invoices in a minute.'
                            : 'Log in to manage your invoices.',
                        style: theme.textTheme.bodyLarge?.copyWith(color: AppColors.muted),
                      ),
                      const SizedBox(height: 32),
                      if (_signUp) ...[
                        TextFormField(
                          controller: _business,
                          textCapitalization: TextCapitalization.words,
                          decoration: _dec(
                            'Business name',
                            Icons.storefront_outlined,
                            helper: 'Shown on your invoices and receipts',
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Enter your business name'
                              : null,
                        ),
                        const SizedBox(height: 14),
                      ],
                      TextFormField(
                        controller: _email,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        decoration: _dec('Email', Icons.mail_outline),
                        validator: (v) => (v == null || !v.contains('@'))
                            ? 'Enter a valid email'
                            : null,
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _password,
                        obscureText: !_showPassword,
                        autofillHints: const [AutofillHints.password],
                        decoration: _dec('Password', Icons.lock_outline).copyWith(
                          suffixIcon: IconButton(
                            tooltip: _showPassword ? 'Hide password' : 'Show password',
                            icon: Icon(
                              _showPassword
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              size: 20,
                            ),
                            onPressed: () =>
                                setState(() => _showPassword = !_showPassword),
                          ),
                        ),
                        validator: (v) => (v == null || v.length < 6)
                            ? 'Use at least 6 characters'
                            : null,
                        onFieldSubmitted: (_) => _submit(),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 16),
                        _Banner(
                          text: _error!,
                          icon: Icons.error_outline,
                          color: theme.colorScheme.error,
                          background: theme.colorScheme.errorContainer,
                        ),
                      ],
                      if (_info != null) ...[
                        const SizedBox(height: 16),
                        _Banner(
                          text: _info!,
                          icon: Icons.mark_email_read_outlined,
                          color: AppColors.paid,
                          background: AppColors.paidBg,
                        ),
                      ],
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: _busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : Text(_signUp ? 'Create account' : 'Log in'),
                      ),
                      const SizedBox(height: 16),
                      // Wrap instead of Row: on narrow screens or with large
                      // font settings the button moves to the next line
                      // instead of overflowing.
                      Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            _signUp ? 'Already have an account?' : 'New here?',
                            style: const TextStyle(color: AppColors.muted),
                          ),
                          TextButton(
                            onPressed: _busy ? null : _toggleMode,
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            child: Text(_signUp ? 'Log in' : 'Create an account'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.text,
    required this.icon,
    required this.color,
    required this.background,
  });

  final String text;
  final IconData icon;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: color))),
        ],
      ),
    );
  }
}
