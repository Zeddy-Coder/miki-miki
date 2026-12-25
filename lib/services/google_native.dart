// Android's own Google sign-in: the system account picker (Credential Manager) gives a Google ID token meant for the
// backend's web client; the server checks it with Google (`account` → `google.idToken`). No browser.
// Windows has no such picker: there the browser sign-in stays (`MikiAccount.signInWithGoogle`).

import 'package:google_sign_in/google_sign_in.dart';

import 'app_log.dart';

/// Why the system picker gave no token
enum GoogleNativeFailure {
  /// The person closed the picker: not an error
  cancelled,

  /// The picker is not usable here (no Google services, no Android OAuth client for this build): use the browser
  unavailable,
}

class GoogleNativeException implements Exception {
  final GoogleNativeFailure failure;
  final String message;

  const GoogleNativeException(this.failure, this.message);

  @override
  String toString() => 'GoogleNativeException($failure, $message)';
}

/// A Google ID token for [clientId] (the backend's web client) from the system account picker
abstract final class GoogleNative {
  static Future<void>? _init;
  static String? _initFor;

  static Future<String> idToken(String clientId) async {
    final signIn = GoogleSignIn.instance;
    try {
      if (_init == null || _initFor != clientId) {
        _initFor = clientId;
        _init = signIn.initialize(serverClientId: clientId);
      }
      await _init;
      // A fresh choice every time: the last account is not reused silently
      try {
        await signIn.signOut();
      } catch (_) {}
      final account = await signIn.authenticate(scopeHint: const ['email']);
      final token = account.authentication.idToken;
      if (token == null || token.isEmpty) throw const GoogleNativeException(GoogleNativeFailure.unavailable, 'no id token');
      return token;
    } on GoogleSignInException catch (e) {
      final cancelled = e.code == GoogleSignInExceptionCode.canceled || e.code == GoogleSignInExceptionCode.interrupted;
      AppLog.w('акаунт', 'Google на пристрої: ${e.code.name} ${e.description ?? ''}');
      throw GoogleNativeException(cancelled ? GoogleNativeFailure.cancelled : GoogleNativeFailure.unavailable, '${e.code.name}: ${e.description ?? ''}');
    } on GoogleNativeException {
      rethrow;
    } catch (e) {
      AppLog.w('акаунт', 'Google на пристрої: $e');
      throw GoogleNativeException(GoogleNativeFailure.unavailable, '$e');
    }
  }
}
