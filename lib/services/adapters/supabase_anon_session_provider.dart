import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../auth/api_session.dart';

/// Optional Supabase Anonymous Auth adapter for P2/P4 write endpoints.
///
/// Activated only when both `STREETEYE_SUPABASE_URL` and
/// `STREETEYE_SUPABASE_ANON_KEY` are supplied at build time via `--dart-define`.
/// Uses `package:http` directly so no extra native SDK is required.
class SupabaseAnonSessionProvider implements SessionProvider {
  SupabaseAnonSessionProvider({
    required String supabaseUrl,
    required this.anonKey,
    http.Client? client,
    this.timeout = const Duration(seconds: 12),
  })  : _baseUri = Uri.parse(supabaseUrl.endsWith('/')
            ? supabaseUrl.substring(0, supabaseUrl.length - 1)
            : supabaseUrl),
        _client = client ?? http.Client();

  final Uri _baseUri;
  final String anonKey;
  final http.Client _client;
  final Duration timeout;

  ApiSession? _session;
  String? _refreshToken;
  Future<ApiSession?>? _inFlight;

  @override
  Future<ApiSession?> current({bool refresh = false}) {
    if (!refresh && _session != null) return Future.value(_session);
    final running = _inFlight;
    if (running != null) return running;
    final future = _obtainSession(forceRefresh: refresh);
    _inFlight = future;
    return future.whenComplete(() => _inFlight = null);
  }

  Future<ApiSession?> _obtainSession({required bool forceRefresh}) async {
    if (forceRefresh && _refreshToken != null) {
      final refreshed = await _refresh(_refreshToken!);
      if (refreshed != null) return refreshed;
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
      return _storeFromAuthJson(jsonDecode(utf8.decode(response.bodyBytes)));
    } on Object {
      return null;
    }
  }

  Future<ApiSession?> _refresh(String token) async {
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
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      return _storeFromAuthJson(jsonDecode(utf8.decode(response.bodyBytes)));
    } on Object {
      return null;
    }
  }

  ApiSession? _storeFromAuthJson(Object? raw) {
    if (raw is! Map) return null;
    final accessToken = raw['access_token']?.toString();
    if (accessToken == null || accessToken.isEmpty) return null;
    final parsed = FixedTokenSessionProvider.fromJwt(accessToken);
    if (parsed == null) return null;
    final userMap = raw['user'];
    final userIdFromBody =
        userMap is Map ? userMap['id']?.toString() : null;
    final refreshToken = raw['refresh_token']?.toString();
    if (refreshToken != null && refreshToken.isNotEmpty) {
      _refreshToken = refreshToken;
    }
    final claims = _extractSub(accessToken);
    final userId = (userIdFromBody != null && userIdFromBody.isNotEmpty)
        ? userIdFromBody
        : claims;
    if (userId == null || userId.isEmpty) return null;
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
