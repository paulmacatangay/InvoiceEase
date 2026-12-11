import 'controllers/invoice_controller.dart';
import 'services/auth_service.dart';
import 'services/draft_store.dart';

/// The objects every screen needs, created once in main.dart.
class AppServices {
  const AppServices({
    required this.auth,
    required this.invoices,
    required this.drafts,
  });

  final AuthService auth;
  final InvoiceController invoices;

  /// Unsaved invoice forms kept on the phone.
  final DraftStore drafts;
}
