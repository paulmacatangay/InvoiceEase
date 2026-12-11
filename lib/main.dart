import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_services.dart';
import 'controllers/invoice_controller.dart';
import 'data/supabase_invoice_repository.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'services/auth_service.dart';
import 'services/draft_store.dart';
import 'services/invoice_service.dart';
import 'services/pdf_exporter.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  String? configError;
  try {
    await dotenv.load(fileName: '.env');
    final url = dotenv.maybeGet('SUPABASE_URL') ?? '';
    final key = dotenv.maybeGet('SUPABASE_ANON_KEY') ?? '';
    if (url.isEmpty || key.isEmpty || url.contains('your-project')) {
      configError =
          'SUPABASE_URL or SUPABASE_ANON_KEY is missing in .env.\n'
          'Copy .env.example to .env and fill in your Supabase project values.';
    } else {
      await Supabase.initialize(url: url, publishableKey: key);
    }
  } catch (e) {
    configError = 'Could not start the app: $e';
  }

  if (configError != null) {
    runApp(ConfigErrorApp(message: configError));
    return;
  }

  // Wire the layers together (LA2 architecture):
  // screens -> InvoiceController -> InvoiceService -> InvoiceRepository -> Supabase
  final client = Supabase.instance.client;
  final services = AppServices(
    auth: AuthService(client.auth),
    invoices: InvoiceController(
      service: InvoiceService(SupabaseInvoiceRepository(client)),
      pdfExporter: PdfExporter(),
    ),
    drafts: DraftStore(),
  );

  runApp(InvoiceEaseApp(services: services));
}

final ThemeData _theme = buildAppTheme();

class InvoiceEaseApp extends StatelessWidget {
  const InvoiceEaseApp({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'InvoiceEase',
      debugShowCheckedModeBanner: false,
      theme: _theme,
      home: AuthGate(services: services),
    );
  }
}

/// Shows the login screen or the invoice list depending on the session.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: services.auth.authStateChanges,
      builder: (context, _) {
        if (services.auth.currentSession == null) {
          return LoginScreen(services: services);
        }
        return HomeShell(services: services);
      },
    );
  }
}

/// Shown when .env is missing or Supabase cannot start (LA3 Worksheet C, step 4).
class ConfigErrorApp extends StatelessWidget {
  const ConfigErrorApp({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _theme,
      home: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.settings_outlined, size: 48),
                const SizedBox(height: 16),
                const Text(
                  'Setup needed',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(message, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
