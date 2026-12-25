import 'dart:convert';

/// The signed-in Supabase user, as needed to call write endpoints.
class ApiSession {
  const ApiSession({required this.userId, required this.accessToken});

  final String userId;
  final String accessToken;
}

/// Supplies the current session.
abstract interface class SessionProvider {
  /// Null only when the rider has to sign in. With [refresh], get a new access
  /// token because the server rejected the current one.
  ///
  /// Throws [SessionUnavailableException] when the sign-in server gave no
  /// usable answer. The saved session is still good then, so callers try again
  /// later instead of asking the rider to sign in.
  Future<ApiSession?> current({bool refresh = false});
}

/// The sign-in server could not be reached, or was too busy to answer.
class SessionUnavailableException implements Exception {
  const SessionUnavailableException({this.serverBusy = false});

  /// True when the server answered with an error, false without a connection.
  final bool serverBusy;

  @override
  String toString() => 'SessionUnavailableException(serverBusy: $serverBusy)';
}

class NoSessionProvider implements SessionProvider {
  const NoSessionProvider();

  @override
  Future<ApiSession?> current({bool refresh = false}) async => null;
}

/// Debug only: a token pasted at build time with
/// --dart-define=STREETEYE_ACCESS_TOKEN=... It expires and is never refreshed.
class FixedTokenSessionProvider implements SessionProvider {
  const FixedTokenSessionProvider(this._session);

  final ApiSession _session;

  /// Reads the user id from the token's `sub` claim. Null if it is not a JWT.
  static FixedTokenSessionProvider? fromJwt(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final claims = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final sub = claims is Map ? claims['sub'] : null;
      if (sub is! String || sub.isEmpty) return null;
      return FixedTokenSessionProvider(ApiSession(userId: sub, accessToken: token));
    } on FormatException {
      return null;
    }
  }

  @override
  Future<ApiSession?> current({bool refresh = false}) async => _session;
}
