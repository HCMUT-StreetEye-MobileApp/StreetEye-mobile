import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// The Google account the rider picked, with the token Supabase verifies.
class GoogleIdentity {
  const GoogleIdentity({required this.email, required this.idToken});

  final String email;
  final String idToken;
}

/// Where the Google account comes from. Separate from the session code so
/// tests need no Google Play services.
abstract interface class GoogleTokenSource {
  /// Opens Google's account picker. Null when the rider closes it.
  Future<GoogleIdentity?> pick();

  /// Forgets the picked account, so the next sign-in asks again.
  Future<void> signOut();
}

class GoogleSignInTokenSource implements GoogleTokenSource {
  GoogleSignInTokenSource(this.webClientId);

  /// The *web* OAuth client ID. Google puts it in the token as the audience,
  /// and Supabase only accepts tokens made for a client ID it knows.
  final String webClientId;

  bool _initialized = false;

  Future<void> _initialize() async {
    if (_initialized) return;
    await GoogleSignIn.instance.initialize(serverClientId: webClientId);
    _initialized = true;
  }

  @override
  Future<GoogleIdentity?> pick() async {
    try {
      await _initialize();
      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null) throw StateError('Google returned no ID token');
      return GoogleIdentity(email: account.email, idToken: idToken);
    } on GoogleSignInException catch (e) {
      // Google also reports a wrong SHA-1 or package name as "canceled", so
      // keep a trace of it in the log.
      debugPrint('Google sign-in: ${e.code.name} ${e.description ?? ''}');
      if (e.code == GoogleSignInExceptionCode.canceled ||
          e.code == GoogleSignInExceptionCode.interrupted) {
        return null;
      }
      rethrow;
    }
  }

  @override
  Future<void> signOut() async {
    await _initialize();
    await GoogleSignIn.instance.signOut();
  }
}
