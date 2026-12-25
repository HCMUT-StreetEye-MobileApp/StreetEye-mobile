import 'dart:async';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../auth/api_session.dart';
import '../auth/google_token_source.dart';

/// How the email OTP flow authenticates the rider.
enum OtpFlowMode {
  /// Links the email to the current anonymous session so contributor ID stays the same.
  linkAnonymous,

  /// Signs into an existing account that already owns the email (may switch user ID).
  existingAccount,
}

enum OtpSendErrorKind { invalidEmail, rateLimited, network, server, rejected }

sealed class OtpSendResult {
  const OtpSendResult();
}

class OtpSent extends OtpSendResult {
  const OtpSent({required this.email, required this.mode});

  final String email;
  final OtpFlowMode mode;
}

class OtpSendError extends OtpSendResult {
  const OtpSendError(this.kind, {this.message});

  final OtpSendErrorKind kind;
  final String? message;
}

enum OtpVerifyErrorKind { invalidCode, expiredCode, rateLimited, network, server }

sealed class OtpVerifyResult {
  const OtpVerifyResult();
}

class OtpVerified extends OtpVerifyResult {
  const OtpVerified({
    required this.session,
    required this.email,
    required this.isAnonymous,
    required this.accountSwitched,
  });

  final ApiSession session;
  final String email;
  final bool isAnonymous;
  final bool accountSwitched;
}

class OtpVerifyError extends OtpVerifyResult {
  const OtpVerifyError(this.kind, {this.message});

  final OtpVerifyErrorKind kind;
  final String? message;
}

/// Optional interface implemented by session providers that support email OTP sign-in.
abstract interface class EmailOtpAuthClient {
  String? get currentEmail;
  String? get currentUserId;
  bool get isAnonymous;

  Future<OtpSendResult> sendEmailCode(
    String email, {
    OtpFlowMode? preferredMode,
  });

  Future<OtpVerifyResult> verifyEmailCode({
    required String email,
    required String code,
    required OtpFlowMode mode,
  });
}

enum GoogleAuthErrorKind { network, server, rejected }

sealed class GoogleAuthResult {
  const GoogleAuthResult();
}

class GoogleSignedIn extends GoogleAuthResult {
  const GoogleSignedIn(this.verified);

  final OtpVerified verified;
}

/// The rider closed Google's account picker.
class GoogleAuthCancelled extends GoogleAuthResult {
  const GoogleAuthCancelled();
}

/// [email] belongs to another StreetEye account than the current one.
class GoogleNeedsSwitch extends GoogleAuthResult {
  const GoogleNeedsSwitch(this.email);

  final String email;
}

class GoogleAuthError extends GoogleAuthResult {
  const GoogleAuthError(this.kind);

  final GoogleAuthErrorKind kind;
}

/// Optional interface implemented by session providers that support Google sign-in.
abstract interface class GoogleAuthClient {
  /// False when this build has no Google client ID, or runs on a platform
  /// where Google sign-in is not set up.
  bool get googleAvailable;

  /// Signs in with a Google account. A guest keeps the same user ID, and so
  /// the same contributions. Leaving the current account for another one needs
  /// [switchAccount]; without it the result is [GoogleNeedsSwitch].
  Future<GoogleAuthResult> continueWithGoogle({bool switchAccount = false});
}

/// Persistence slot for the Supabase refresh token across app restarts.
abstract interface class SessionTokenStore {
  Future<String?> read();
  Future<void> write(String refreshToken);
  Future<void> delete();
}

/// Optional companion store persisting the last signed-in non-anonymous email
/// so an expired/corrupted email session prompts re-login instead of silently
/// creating a fresh anonymous account.
abstract interface class SessionEmailStore {
  Future<String?> readLastEmail();
  Future<void> writeLastEmail(String email);
  Future<void> deleteLastEmail();
}

/// Default [SessionTokenStore] backed by `flutter_secure_storage`.
class SecureSessionTokenStore implements SessionTokenStore, SessionEmailStore {
  SecureSessionTokenStore({
    FlutterSecureStorage? storage,
    this.key = defaultKey,
    this.emailKey = defaultEmailKey,
  }) : _storage = storage ?? const FlutterSecureStorage();

  static const defaultKey = 'streeteye_supabase_refresh_token';
  static const defaultEmailKey = 'streeteye_supabase_last_email';

  final FlutterSecureStorage _storage;
  final String key;
  final String emailKey;

  @override
  Future<String?> read() async {
    try {
      final value = await _storage.read(key: key);
      return (value != null && value.isNotEmpty) ? value : null;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(String refreshToken) async {
    try {
      await _storage.write(key: key, value: refreshToken);
    } on Object {
      // Keep the session usable in memory if platform storage fails.
    }
  }

  @override
  Future<void> delete() async {
    try {
      await _storage.delete(key: key);
    } on Object {
      // Best-effort cleanup.
    }
  }

  @override
  Future<String?> readLastEmail() async {
    try {
      final value = await _storage.read(key: emailKey);
      return (value != null && value.isNotEmpty) ? value : null;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> writeLastEmail(String email) async {
    try {
      await _storage.write(key: emailKey, value: email);
    } on Object {
      // Best-effort persistence.
    }
  }

  @override
  Future<void> deleteLastEmail() async {
    try {
      await _storage.delete(key: emailKey);
    } on Object {
      // Best-effort cleanup.
    }
  }
}

sealed class _RefreshResult {
  const _RefreshResult();
}

class _RefreshOk extends _RefreshResult {
  const _RefreshOk(this.session);
  final ApiSession session;
}

class _RefreshInvalidToken extends _RefreshResult {
  const _RefreshInvalidToken();
}

class _RefreshTransientFailure extends _RefreshResult {
  const _RefreshTransientFailure({required this.serverBusy});
  final bool serverBusy;
}

/// Optional Supabase Anonymous + Email OTP + Google Auth adapter for write endpoints.
///
/// Activated only when both `STREETEYE_SUPABASE_URL` and
/// `STREETEYE_SUPABASE_ANON_KEY` are supplied at build time via `--dart-define`.
/// Uses `package:http` directly so no extra native SDK is required.
/// Persists the refresh token via [SessionTokenStore] so the same contributor
/// is kept across app restarts.
class SupabaseAnonSessionProvider
    implements SessionProvider, EmailOtpAuthClient, GoogleAuthClient {
  SupabaseAnonSessionProvider({
    required String supabaseUrl,
    required this.anonKey,
    http.Client? client,
    SessionTokenStore? tokenStore,
    this._google,
    this.timeout = const Duration(seconds: 12),
  })  : _baseUri = Uri.parse(supabaseUrl.endsWith('/')
            ? supabaseUrl.substring(0, supabaseUrl.length - 1)
            : supabaseUrl),
        _client = client ?? http.Client(),
        _tokenStore = tokenStore ?? SecureSessionTokenStore();

  static final RegExp _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  final Uri _baseUri;
  final String anonKey;
  final http.Client _client;
  final SessionTokenStore _tokenStore;
  final GoogleTokenSource? _google;
  final Duration timeout;

  ApiSession? _session;
  String? _refreshToken;
  String? _email;
  String? _lastKnownEmail;
  bool _isAnonymous = true;
  bool _tokenLoaded = false;
  bool _emailLoaded = false;
  Future<ApiSession?>? _inFlight;

  /// Picked account waiting for the rider to confirm the switch.
  GoogleIdentity? _pickedGoogle;

  @override
  String? get currentEmail => _email;

  @override
  String? get currentUserId => _session?.userId;

  @override
  bool get isAnonymous => _isAnonymous;

  @override
  Future<ApiSession?> current({bool refresh = false}) {
    if (!refresh && _session != null) return Future.value(_session);
    final running = _inFlight;
    if (running != null) return running;
    final future = _obtainSession();
    _inFlight = future;
    return future.whenComplete(() => _inFlight = null);
  }

  @override
  Future<OtpSendResult> sendEmailCode(
    String rawEmail, {
    OtpFlowMode? preferredMode,
  }) async {
    final email = rawEmail.trim().toLowerCase();
    if (!_emailPattern.hasMatch(email)) {
      return const OtpSendError(OtpSendErrorKind.invalidEmail);
    }

    if (preferredMode == OtpFlowMode.existingAccount) {
      return _sendExistingAccountOtp(email);
    }

    final http.Response? response;
    try {
      final session = await current();
      if (session == null) {
        return const OtpSendError(OtpSendErrorKind.network);
      }
      if (!_isAnonymous && preferredMode == null) {
        return await _sendExistingAccountOtp(email);
      }
      response = await _withFreshToken(session, (token) => _putUserEmail(email, token));
    } on SessionUnavailableException catch (e) {
      return OtpSendError(e.serverBusy ? OtpSendErrorKind.server : OtpSendErrorKind.network);
    }
    if (response == null) {
      return const OtpSendError(OtpSendErrorKind.network);
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return OtpSent(email: email, mode: OtpFlowMode.linkAnonymous);
    }

    final errorInfo = _parseAuthError(response.bodyBytes);
    if (_isEmailAlreadyRegistered(response.statusCode, errorInfo)) {
      return _sendExistingAccountOtp(email);
    }
    if (response.statusCode == 429) {
      return OtpSendError(OtpSendErrorKind.rateLimited, message: errorInfo.message);
    }
    if (response.statusCode >= 500 || response.statusCode == 408) {
      return OtpSendError(OtpSendErrorKind.server, message: errorInfo.message);
    }
    return OtpSendError(OtpSendErrorKind.rejected, message: errorInfo.message);
  }

  @override
  Future<OtpVerifyResult> verifyEmailCode({
    required String email,
    required String code,
    required OtpFlowMode mode,
  }) async {
    final normalizedEmail = email.trim().toLowerCase();
    final trimmedCode = code.trim();
    if (trimmedCode.length != 6) {
      return const OtpVerifyError(OtpVerifyErrorKind.invalidCode);
    }

    final previousUserId = _session?.userId;
    final headers = <String, String>{
      'apikey': anonKey,
      'Content-Type': 'application/json',
      if (mode == OtpFlowMode.linkAnonymous && _session != null)
        'Authorization': 'Bearer ${_session!.accessToken}',
    };

    final http.Response response;
    try {
      response = await _client
          .post(
            _baseUri.resolve('/auth/v1/verify'),
            headers: headers,
            body: jsonEncode({
              'type': mode == OtpFlowMode.linkAnonymous ? 'email_change' : 'email',
              'email': normalizedEmail,
              'token': trimmedCode,
            }),
          )
          .timeout(timeout);
    } on Object {
      return const OtpVerifyError(OtpVerifyErrorKind.network);
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(response.bodyBytes));
      } on FormatException {
        return const OtpVerifyError(OtpVerifyErrorKind.server);
      }
      final session = await _storeFromAuthJson(decoded);
      if (session == null) {
        return const OtpVerifyError(OtpVerifyErrorKind.server);
      }
      final switched = previousUserId != null && previousUserId != session.userId;
      return OtpVerified(
        session: session,
        email: _email ?? normalizedEmail,
        isAnonymous: _isAnonymous,
        accountSwitched: switched,
      );
    }

    final errorInfo = _parseAuthError(response.bodyBytes);
    if (response.statusCode == 429) {
      return OtpVerifyError(OtpVerifyErrorKind.rateLimited, message: errorInfo.message);
    }
    if (response.statusCode >= 500 || response.statusCode == 408) {
      return OtpVerifyError(OtpVerifyErrorKind.server, message: errorInfo.message);
    }
    final combined = '${errorInfo.code ?? ''} ${errorInfo.message ?? ''}'.toLowerCase();
    if (combined.contains('expired')) {
      return OtpVerifyError(OtpVerifyErrorKind.expiredCode, message: errorInfo.message);
    }
    return OtpVerifyError(OtpVerifyErrorKind.invalidCode, message: errorInfo.message);
  }

  @override
  bool get googleAvailable => _google != null;

  @override
  Future<GoogleAuthResult> continueWithGoogle({bool switchAccount = false}) async {
    final google = _google;
    if (google == null) return const GoogleAuthError(GoogleAuthErrorKind.rejected);

    var identity = switchAccount ? _pickedGoogle : null;
    _pickedGoogle = null;
    try {
      identity ??= await google.pick();
    } on Object {
      return const GoogleAuthError(GoogleAuthErrorKind.rejected);
    }
    if (identity == null) return const GoogleAuthCancelled();

    if (!switchAccount) {
      final ApiSession? session;
      final http.Response? linked;
      try {
        session = await current();
        linked = _isAnonymous && session != null
            ? await _withFreshToken(session, (token) => _postGoogleToken(identity!, linkTo: token))
            : null;
      } on SessionUnavailableException catch (e) {
        return GoogleAuthError(
            e.serverBusy ? GoogleAuthErrorKind.server : GoogleAuthErrorKind.network);
      }
      if (_isAnonymous && session != null) {
        if (linked != null && _belongsToAnotherAccount(linked)) {
          _pickedGoogle = identity;
          return GoogleNeedsSwitch(identity.email);
        }
        return _finishGoogle(linked, identity.email, switched: false);
      }
      final signedInAs = _lastKnownEmail ?? _email;
      if (signedInAs != null && signedInAs != identity.email.toLowerCase()) {
        _pickedGoogle = identity;
        return GoogleNeedsSwitch(identity.email);
      }
    }
    return _finishGoogle(await _postGoogleToken(identity), identity.email, switched: switchAccount);
  }

  Future<GoogleAuthResult> _finishGoogle(
    http.Response? response,
    String email, {
    required bool switched,
  }) async {
    if (response == null) return const GoogleAuthError(GoogleAuthErrorKind.network);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final ApiSession? session;
      try {
        session = await _storeFromAuthJson(jsonDecode(utf8.decode(response.bodyBytes)));
      } on FormatException {
        return const GoogleAuthError(GoogleAuthErrorKind.server);
      }
      if (session == null) return const GoogleAuthError(GoogleAuthErrorKind.server);
      return GoogleSignedIn(OtpVerified(
        session: session,
        email: _email ?? email,
        isAnonymous: _isAnonymous,
        accountSwitched: switched,
      ));
    }
    return GoogleAuthError(_isServerBusy(response.statusCode)
        ? GoogleAuthErrorKind.server
        : GoogleAuthErrorKind.rejected);
  }

  /// With [linkTo], adds the Google account to that user instead of signing in
  /// as whoever owns it.
  Future<http.Response?> _postGoogleToken(GoogleIdentity identity, {String? linkTo}) async {
    try {
      return await _client
          .post(
            _baseUri
                .resolve('/auth/v1/token')
                .replace(queryParameters: const {'grant_type': 'id_token'}),
            headers: {
              'apikey': anonKey,
              'Content-Type': 'application/json',
              if (linkTo != null) 'Authorization': 'Bearer $linkTo',
            },
            body: jsonEncode({
              'provider': 'google',
              'id_token': identity.idToken,
              if (linkTo != null) 'link_identity': true,
            }),
          )
          .timeout(timeout);
    } on Object {
      return null;
    }
  }

  /// Runs [send], and once more with a new access token if the server says the
  /// current one is no longer valid.
  Future<http.Response?> _withFreshToken(
    ApiSession session,
    Future<http.Response?> Function(String accessToken) send,
  ) async {
    final response = await send(session.accessToken);
    if (response == null || !_isTokenRejected(response)) return response;
    final fresh = await current(refresh: true);
    return fresh == null ? response : send(fresh.accessToken);
  }

  /// Supabase answers 403 `bad_jwt` for an expired access token, not 401.
  static bool _isTokenRejected(http.Response response) =>
      response.statusCode == 401 ||
      (response.statusCode == 403 && _parseAuthError(response.bodyBytes).code == 'bad_jwt');

  static bool _isServerBusy(int statusCode) =>
      statusCode >= 500 || statusCode == 408 || statusCode == 429;

  static bool _belongsToAnotherAccount(http.Response response) {
    final info = _parseAuthError(response.bodyBytes);
    return info.code == 'identity_already_exists' ||
        _isEmailAlreadyRegistered(response.statusCode, info);
  }

  Future<http.Response?> _putUserEmail(String email, String accessToken) async {
    try {
      return await _client
          .put(
            _baseUri.resolve('/auth/v1/user'),
            headers: {
              'apikey': anonKey,
              'Authorization': 'Bearer $accessToken',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'email': email}),
          )
          .timeout(timeout);
    } on Object {
      return null;
    }
  }

  Future<OtpSendResult> _sendExistingAccountOtp(String email) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            _baseUri.resolve('/auth/v1/otp'),
            headers: {
              'apikey': anonKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'email': email,
              'create_user': false,
            }),
          )
          .timeout(timeout);
    } on Object {
      return const OtpSendError(OtpSendErrorKind.network);
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return OtpSent(email: email, mode: OtpFlowMode.existingAccount);
    }
    final errorInfo = _parseAuthError(response.bodyBytes);
    if (response.statusCode == 429) {
      return OtpSendError(OtpSendErrorKind.rateLimited, message: errorInfo.message);
    }
    if (response.statusCode >= 500 || response.statusCode == 408) {
      return OtpSendError(OtpSendErrorKind.server, message: errorInfo.message);
    }
    return OtpSendError(OtpSendErrorKind.rejected, message: errorInfo.message);
  }

  Future<ApiSession?> _obtainSession() async {
    final store = _tokenStore;
    if (!_emailLoaded && store is SessionEmailStore) {
      final storedEmail = await (store as SessionEmailStore).readLastEmail();
      _emailLoaded = true;
      if (storedEmail != null && storedEmail.isNotEmpty) {
        _lastKnownEmail = storedEmail;
        _email ??= storedEmail;
        _isAnonymous = false;
      }
    }

    if (!_tokenLoaded && _refreshToken == null) {
      final stored = await _tokenStore.read();
      _tokenLoaded = true;
      if (stored != null && stored.isNotEmpty) {
        _refreshToken = stored;
      }
    }

    final token = _refreshToken;
    if (token != null) {
      final result = await _refresh(token);
      switch (result) {
        case _RefreshOk(:final session):
          return session;
        case _RefreshTransientFailure(:final serverBusy):
          // Keep the stored token and avoid creating a new anonymous account
          // while offline or when the auth server is temporarily unavailable.
          throw SessionUnavailableException(serverBusy: serverBusy);
        case _RefreshInvalidToken():
          _refreshToken = null;
          await _tokenStore.delete();
          if (_lastKnownEmail != null || !_isAnonymous) {
            // Never silently replace a broken email account with an anonymous one.
            _session = null;
            _email = _lastKnownEmail ?? _email;
            _isAnonymous = false;
            return null;
          }
      }
    } else if (_lastKnownEmail != null) {
      _session = null;
      _email = _lastKnownEmail;
      _isAnonymous = false;
      return null;
    }
    return _signUpAnonymous();
  }

  Future<ApiSession?> _signUpAnonymous() async {
    final http.Response response;
    try {
      response = await _client
          .post(
            _baseUri.resolve('/auth/v1/signup'),
            headers: {
              'apikey': anonKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode(const <String, Object?>{}),
          )
          .timeout(timeout);
    } on Object {
      throw const SessionUnavailableException();
    }
    if (_isServerBusy(response.statusCode)) {
      throw const SessionUnavailableException(serverBusy: true);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    try {
      return await _storeFromAuthJson(jsonDecode(utf8.decode(response.bodyBytes)));
    } on FormatException {
      return null;
    }
  }

  Future<_RefreshResult> _refresh(String token) async {
    try {
      final response = await _client
          .post(
            _baseUri
                .resolve('/auth/v1/token')
                .replace(queryParameters: const {'grant_type': 'refresh_token'}),
            headers: {
              'apikey': anonKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'refresh_token': token}),
          )
          .timeout(timeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final session =
            await _storeFromAuthJson(jsonDecode(utf8.decode(response.bodyBytes)));
        return session != null
            ? _RefreshOk(session)
            : const _RefreshTransientFailure(serverBusy: true);
      }
      if (response.statusCode == 400 ||
          response.statusCode == 401 ||
          response.statusCode == 403 ||
          response.statusCode == 422) {
        return const _RefreshInvalidToken();
      }
      return const _RefreshTransientFailure(serverBusy: true);
    } on Object {
      return const _RefreshTransientFailure(serverBusy: false);
    }
  }

  Future<ApiSession?> _storeFromAuthJson(Object? raw) async {
    if (raw is! Map) return null;
    final accessToken = raw['access_token']?.toString();
    if (accessToken == null || accessToken.isEmpty) return null;
    final parsed = FixedTokenSessionProvider.fromJwt(accessToken);
    if (parsed == null) return null;
    final claims = _extractClaims(accessToken);
    final userMap = raw['user'];
    final userIdFromBody =
        userMap is Map ? userMap['id']?.toString() : null;
    final sub = claims?['sub'] is String ? claims!['sub'] as String : null;
    final userId = (userIdFromBody != null && userIdFromBody.isNotEmpty)
        ? userIdFromBody
        : sub;
    if (userId == null || userId.isEmpty) return null;

    final emailFromBody = userMap is Map ? userMap['email']?.toString() : null;
    final emailFromJwt = claims?['email'] is String ? claims!['email'] as String : null;
    final resolvedEmail = (emailFromBody != null && emailFromBody.isNotEmpty)
        ? emailFromBody
        : (emailFromJwt != null && emailFromJwt.isNotEmpty ? emailFromJwt : null);

    final anonFromBody = userMap is Map ? userMap['is_anonymous'] : null;
    final anonFromJwt = claims?['is_anonymous'];
    final bool resolvedAnon;
    if (anonFromBody is bool) {
      resolvedAnon = anonFromBody;
    } else if (anonFromJwt is bool) {
      resolvedAnon = anonFromJwt;
    } else {
      resolvedAnon = resolvedEmail == null;
    }

    final refreshToken = raw['refresh_token']?.toString();
    if (refreshToken != null && refreshToken.isNotEmpty) {
      _refreshToken = refreshToken;
      _tokenLoaded = true;
      await _tokenStore.write(refreshToken);
    }
    _email = resolvedEmail;
    _isAnonymous = resolvedAnon;
    if (!resolvedAnon && resolvedEmail != null) {
      _lastKnownEmail = resolvedEmail;
      _emailLoaded = true;
      final store = _tokenStore;
      if (store is SessionEmailStore) {
        await (store as SessionEmailStore).writeLastEmail(resolvedEmail);
      }
    }
    _session = ApiSession(userId: userId, accessToken: accessToken);
    return _session;
  }

  static bool _isEmailAlreadyRegistered(int statusCode, _AuthErrorInfo info) {
    if (statusCode != 400 && statusCode != 409 && statusCode != 422) return false;
    final code = (info.code ?? '').toLowerCase();
    if (code == 'email_exists' || code == 'user_already_exists') return true;
    final message = (info.message ?? '').toLowerCase();
    return message.contains('already registered') ||
        message.contains('already been registered') ||
        message.contains('email_exists') ||
        message.contains('already exists');
  }

  static _AuthErrorInfo _parseAuthError(List<int> bodyBytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bodyBytes));
      if (decoded is! Map) return const _AuthErrorInfo();
      final code = (decoded['error_code'] ?? decoded['code'] ?? decoded['error'])?.toString();
      final msg = (decoded['msg'] ?? decoded['message'] ?? decoded['error_description'])?.toString();
      return _AuthErrorInfo(code: code, message: msg);
    } on FormatException {
      return const _AuthErrorInfo();
    }
  }

  static Map<String, Object?>? _extractClaims(String jwt) {
    final parts = jwt.split('.');
    if (parts.length != 3) return null;
    try {
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      return claims is Map ? Map<String, Object?>.from(claims) : null;
    } on FormatException {
      return null;
    }
  }

  void close() => _client.close();

  /// Clears the current session and persisted refresh token locally.
  Future<void> signOut() async {
    _session = null;
    _refreshToken = null;
    _email = null;
    _lastKnownEmail = null;
    _isAnonymous = true;
    _tokenLoaded = true;
    _emailLoaded = true;
    await _tokenStore.delete();
    final store = _tokenStore;
    if (store is SessionEmailStore) {
      await (store as SessionEmailStore).deleteLastEmail();
    }
    _pickedGoogle = null;
    try {
      await _google?.signOut();
    } on Object {
      // The rider is signed out of StreetEye either way.
    }
  }
}

class _AuthErrorInfo {
  const _AuthErrorInfo({this.code, this.message});
  final String? code;
  final String? message;
}
