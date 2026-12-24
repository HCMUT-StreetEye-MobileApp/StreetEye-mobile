import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streeteye_test/services/adapters/supabase_anon_session_provider.dart';

class _MemoryTokenStore implements SessionTokenStore {
  String? value;
  int deleteCount = 0;
  int writeCount = 0;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String refreshToken) async {
    writeCount++;
    value = refreshToken;
  }

  @override
  Future<void> delete() async {
    deleteCount++;
    value = null;
  }
}

String _fakeJwt(String userId) {
  String part(Object json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part({'sub': userId})}.sig';
}

http.Response _authResponse({
  required String userId,
  required String refreshToken,
}) {
  return http.Response(
    jsonEncode({
      'access_token': _fakeJwt(userId),
      'refresh_token': refreshToken,
      'user': {'id': userId},
    }),
    200,
    headers: {'content-type': 'application/json'},
  );
}

void main() {
  const supabaseUrl = 'https://example.supabase.co';
  const anonKey = 'test-anon-key';

  test('reopening with a saved refresh token preserves userId and updates token',
      () async {
    final store = _MemoryTokenStore();
    final paths = <String>[];

    final firstClient = MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/auth/v1/signup') {
        return _authResponse(userId: 'user-original', refreshToken: 'rt-1');
      }
      fail('Unexpected request: ${request.url}');
    });

    final firstProvider = SupabaseAnonSessionProvider(
      supabaseUrl: supabaseUrl,
      anonKey: anonKey,
      client: firstClient,
      tokenStore: store,
    );
    final firstSession = await firstProvider.current();
    expect(firstSession?.userId, 'user-original');
    expect(store.value, 'rt-1');

    final secondClient = MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/auth/v1/token' &&
          request.url.queryParameters['grant_type'] == 'refresh_token') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['refresh_token'], 'rt-1');
        return _authResponse(userId: 'user-original', refreshToken: 'rt-2');
      }
      fail('Should not sign up again: ${request.url}');
    });

    final secondProvider = SupabaseAnonSessionProvider(
      supabaseUrl: supabaseUrl,
      anonKey: anonKey,
      client: secondClient,
      tokenStore: store,
    );
    final secondSession = await secondProvider.current();
    expect(secondSession?.userId, 'user-original');
    expect(store.value, 'rt-2');
    expect(paths, ['/auth/v1/signup', '/auth/v1/token']);
  });

  test('invalid saved refresh token deletes token and creates a new account',
      () async {
    final store = _MemoryTokenStore()..value = 'rt-expired';
    final paths = <String>[];

    final client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/auth/v1/token') {
        return http.Response(
          jsonEncode({'error': 'invalid_grant'}),
          400,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/auth/v1/signup') {
        return _authResponse(userId: 'user-new', refreshToken: 'rt-new');
      }
      fail('Unexpected request: ${request.url}');
    });

    final provider = SupabaseAnonSessionProvider(
      supabaseUrl: supabaseUrl,
      anonKey: anonKey,
      client: client,
      tokenStore: store,
    );
    final session = await provider.current();
    expect(session?.userId, 'user-new');
    expect(store.deleteCount, 1);
    expect(store.value, 'rt-new');
    expect(paths, ['/auth/v1/token', '/auth/v1/signup']);
  });

  test('network error during refresh keeps token and does not create new account',
      () async {
    final store = _MemoryTokenStore()..value = 'rt-keep';
    var signupCalls = 0;
    var failNetwork = true;

    final client = MockClient((request) async {
      if (request.url.path == '/auth/v1/signup') {
        signupCalls++;
        return _authResponse(userId: 'user-wrong', refreshToken: 'rt-wrong');
      }
      if (request.url.path == '/auth/v1/token') {
        if (failNetwork) throw http.ClientException('offline');
        return _authResponse(userId: 'user-original', refreshToken: 'rt-keep-2');
      }
      fail('Unexpected request: ${request.url}');
    });

    final provider = SupabaseAnonSessionProvider(
      supabaseUrl: supabaseUrl,
      anonKey: anonKey,
      client: client,
      tokenStore: store,
    );

    expect(await provider.current(), isNull);
    expect(signupCalls, 0);
    expect(store.deleteCount, 0);
    expect(store.value, 'rt-keep');

    failNetwork = false;
    final recovered = await provider.current();
    expect(recovered?.userId, 'user-original');
    expect(signupCalls, 0);
    expect(store.value, 'rt-keep-2');
  });

  test('server 5xx and malformed 2xx on refresh do not wipe token or sign up',
      () async {
    final store = _MemoryTokenStore()..value = 'rt-keep';
    var attempt = 0;
    var signupCalls = 0;

    final client = MockClient((request) async {
      if (request.url.path == '/auth/v1/signup') {
        signupCalls++;
        return _authResponse(userId: 'user-wrong', refreshToken: 'rt-wrong');
      }
      attempt++;
      if (attempt == 1) {
        return http.Response('Internal Server Error', 503);
      }
      return http.Response('{not-valid-json', 200);
    });

    final provider = SupabaseAnonSessionProvider(
      supabaseUrl: supabaseUrl,
      anonKey: anonKey,
      client: client,
      tokenStore: store,
    );

    expect(await provider.current(), isNull);
    expect(await provider.current(refresh: true), isNull);
    expect(signupCalls, 0);
    expect(store.deleteCount, 0);
    expect(store.value, 'rt-keep');
  });

  test('concurrent current calls share one network request', () async {
    final store = _MemoryTokenStore();
    var calls = 0;

    final client = MockClient((request) async {
      calls++;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return _authResponse(userId: 'user-shared', refreshToken: 'rt-shared');
    });

    final provider = SupabaseAnonSessionProvider(
      supabaseUrl: supabaseUrl,
      anonKey: anonKey,
      client: client,
      tokenStore: store,
    );

    final results = await Future.wait([provider.current(), provider.current()]);
    expect(calls, 1);
    expect(results[0]?.userId, 'user-shared');
    expect(results[1]?.userId, 'user-shared');
  });
}
