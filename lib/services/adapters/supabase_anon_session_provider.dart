import 'dart:async';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../auth/api_session.dart';

/// Persistence slot for the Supabase refresh token across app restarts.
abstract interface class SessionTokenStore {
  Future<String?> read();
  Future<void> write(String refreshToken);
  Future<void> delete();
}

/// Default [SessionTokenStore] backed by `flutter_secure_storage`.
class SecureSessionTokenStore implements SessionTokenStore {
  SecureSessionTokenStore({
    FlutterSecureStorage? storage,
    this.key = defaultKey,
  }) : _storage = storage ?? const FlutterSecureStorage();

  static const defaultKey = 'streeteye_supabase_refresh_token';

  final FlutterSecureStorage _storage;
  final String key;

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
  const _RefreshTransientFailure();
}

/// Optional Supabase Anonymous Auth adapter for write endpoints.
///
/// Activated only when both `STREETEYE_SUPABASE_URL` and
/// `STREETEYE_SUPABASE_ANON_KEY` are supplied at build time via `--dart-define`.
/// Uses `package:http` directly so no extra native SDK is required.
/// Persists the refresh token via [SessionTokenStore] so the same anonymous
/// contributor is kept across app restarts.
class SupabaseAnonSessionProvider implements SessionProvider {
  SupabaseAnonSessionProvider({
    required String supabaseUrl,
    required this.anonKey,
    http.Client? client,
    SessionTokenStore? tokenStore,
    this.timeout = const Duration(seconds: 12),
  })  : _baseUri = Uri.parse(supabaseUrl.endsWith('/')
            ? supabaseUrl.substring(0, supabaseUrl.length - 1)
            : supabaseUrl),
        _client = client ?? http.Client(),
        _tokenStore = tokenStore ?? SecureSessionTokenStore();

  final Uri _baseUri;
  final String anonKey;
  final http.Client _client;
  final SessionTokenStore _tokenStore;
  final Duration timeout;

  ApiSession? _session;
  String? _refreshToken;
  bool _tokenLoaded = false;
  Future<ApiSession?>? _inFlight;

  @override
  Future<ApiSession?> current({bool refresh = false}) {
    if (!refresh && _session != null) return Future.value(_session);
    final running = _inFlight;
    if (running != null) return running;
    final future = _obtainSession();
    _inFlight = future;
    return future.whenComplete(() => _inFlight = null);
  }

  Future<ApiSession?> _obtainSession() async {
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
        case _RefreshTransientFailure():
          // Keep the stored token and avoid creating a new anonymous account
          // while offline or when the auth server is temporarily unavailable.
          return null;
        case _RefreshInvalidToken():
          _refreshToken = null;
          await _tokenStore.delete();
      }
    }
    return _signUpAnonymous();
  }

  Future<ApiSession?> _signUpAnonymous() async {
    try {
      final response = await _client
          .post(
            _baseUri.resolve('/auth/v1/signup'),
            headers: {
              'apikey': anonKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode(const <String, Object?>{}),
          )
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      return await _storeFromAuthJson(jsonDecode(utf8.decode(response.bodyBytes)));
    } on Object {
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
            : const _RefreshTransientFailure();
      }
      if (response.statusCode == 400 ||
          response.statusCode == 401 ||
          response.statusCode == 403 ||
          response.statusCode == 422) {
        return const _RefreshInvalidToken();
      }
      return const _RefreshTransientFailure();
    } on Object {
      return const _RefreshTransientFailure();
    }
  }

  Future<ApiSession?> _storeFromAuthJson(Object? raw) async {
    if (raw is! Map) return null;
    final accessToken = raw['access_token']?.toString();
    if (accessToken == null || accessToken.isEmpty) return null;
    final parsed = FixedTokenSessionProvider.fromJwt(accessToken);
    if (parsed == null) return null;
    final userMap = raw['user'];
    final userIdFromBody =
        userMap is Map ? userMap['id']?.toString() : null;
    final claims = _extractSub(accessToken);
    final userId = (userIdFromBody != null && userIdFromBody.isNotEmpty)
        ? userIdFromBody
        : claims;
    if (userId == null || userId.isEmpty) return null;
    final refreshToken = raw['refresh_token']?.toString();
    if (refreshToken != null && refreshToken.isNotEmpty) {
      _refreshToken = refreshToken;
      _tokenLoaded = true;
      await _tokenStore.write(refreshToken);
    }
    _session = ApiSession(userId: userId, accessToken: accessToken);
    return _session;
  }

  static String? _extractSub(String jwt) {
    final parts = jwt.split('.');
    if (parts.length != 3) return null;
    try {
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final sub = claims is Map ? claims['sub'] : null;
      return sub is String && sub.isNotEmpty ? sub : null;
    } on FormatException {
      return null;
    }
  }

  void close() => _client.close();
}
