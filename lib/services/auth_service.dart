import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Thin wrapper around Supabase Auth (email + password).
class AuthService {
  AuthService(this._auth);

  final GoTrueClient _auth;

  Stream<AuthState> get authStateChanges => _auth.onAuthStateChange;

  Session? get currentSession => _auth.currentSession;

  String? get email => _auth.currentUser?.email;

  /// Business name saved at sign-up; printed on invoices and receipts.
  String get businessName {
    final value = _auth.currentUser?.userMetadata?['business_name'];
    if (value is String && value.trim().isNotEmpty) return value.trim();
    return email ?? 'My Business';
  }

  Future<void> signIn({required String email, required String password}) async {
    final response =
        await _auth.signInWithPassword(email: email, password: password);
    debugPrint('[Auth] signed in, user id: ${response.user?.id}');
  }

  /// Returns true if the user is signed in right away, false if Supabase
  /// wants the email confirmed first.
  Future<bool> signUp({
    required String email,
    required String password,
    required String businessName,
  }) async {
    final response = await _auth.signUp(
      email: email,
      password: password,
      data: {'business_name': businessName},
    );
    return response.session != null;
  }

  Future<void> signOut() => _auth.signOut();
}
