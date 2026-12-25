import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streeteye_test/services/adapters/supabase_anon_session_provider.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/auth/google_token_source.dart';

class _MemoryTokenStore implements SessionTokenStore, SessionEmailStore {
  String? value;
  String? lastEmail;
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

  @override
  Future<String?> readLastEmail() async => lastEmail;

  @override
  Future<void> writeLastEmail(String email) async {
    lastEmail = email;
  }

  @override
  Future<void> deleteLastEmail() async {
    lastEmail = null;
  }
}

class _FakeGoogle implements GoogleTokenSource {
  _FakeGoogle(this.email);

  String? email;
  int picks = 0;
  int signOuts = 0;

  @override
  Future<GoogleIdentity?> pick() async {
    picks++;
    final picked = email;
    return picked == null ? null : GoogleIdentity(email: picked, idToken: 'google-$picked');
  }

  @override
  Future<void> signOut() async => signOuts++;
}

Matcher _unavailable({required bool serverBusy}) => throwsA(
    isA<SessionUnavailableException>().having((e) => e.serverBusy, 'serverBusy', serverBusy));

String _fakeJwt(String userId, {String? email, bool isAnonymous = true}) {
  String part(Object json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part({
        'sub': userId,
        'is_anonymous': isAnonymous,
        'email': ?email,
      })}.sig';
}

http.Response _authResponse({
  required String userId,
  required String refreshToken,
  String? email,
  bool isAnonymous = true,
}) {
  return http.Response(
    jsonEncode({
      'access_token': _fakeJwt(userId, email: email, isAnonymous: isAnonymous),
      'refresh_token': refreshToken,
      'user': {
        'id': userId,
        'is_anonymous': isAnonymous,
        'email': ?email,
      },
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

    await expectLater(provider.current(), _unavailable(serverBusy: false));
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

    await expectLater(provider.current(), _unavailable(serverBusy: true));
    // Not JSON: usually a Wi-Fi login page, not Supabase.
    await expectLater(provider.current(refresh: true), _unavailable(serverBusy: false));
    expect(signupCalls, 0);
    expect(store.deleteCount, 0);
    expect(store.value, 'rt-keep');
  });

  test('a first launch without a connection is not a refused sign-in', () async {
    http.Response? reply;
    final provider = SupabaseAnonSessionProvider(
      supabaseUrl: supabaseUrl,
      anonKey: anonKey,
      client: MockClient((_) async => reply ?? (throw http.ClientException('offline'))),
      tokenStore: _MemoryTokenStore(),
    );

    await expectLater(provider.current(), _unavailable(serverBusy: false));
    reply = http.Response('{}', 429);
    await expectLater(provider.current(), _unavailable(serverBusy: true));
    reply = http.Response('{"error_code":"anonymous_provider_disabled"}', 422);
    expect(await provider.current(), isNull);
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

  group('Email OTP linking and sign-in', () {
    test('links email to anonymous session and keeps the same userId', () async {
      final store = _MemoryTokenStore();
      final requests = <http.Request>[];

      final client = MockClient((req) async {
        requests.add(req);
        if (req.url.path == '/auth/v1/signup') {
          return _authResponse(userId: 'anon-1', refreshToken: 'rt-1');
        }
        if (req.url.path == '/auth/v1/user' && req.method == 'PUT') {
          expect(req.headers['Authorization'], startsWith('Bearer '));
          expect(jsonDecode(req.body), {'email': 'rider@example.com'});
          return http.Response(jsonEncode({'id': 'anon-1'}), 200);
        }
        if (req.url.path == '/auth/v1/verify' && req.method == 'POST') {
          expect(jsonDecode(req.body), {
            'type': 'email_change',
            'email': 'rider@example.com',
            'token': '123456',
          });
          return _authResponse(
            userId: 'anon-1',
            refreshToken: 'rt-linked',
            email: 'rider@example.com',
            isAnonymous: false,
          );
        }
        fail('Unexpected request: ${req.method} ${req.url}');
      });

      final provider = SupabaseAnonSessionProvider(
        supabaseUrl: supabaseUrl,
        anonKey: anonKey,
        client: client,
        tokenStore: store,
      );

      final sendResult = await provider.sendEmailCode('  Rider@Example.com ');
      expect(sendResult, isA<OtpSent>());
      final sent = sendResult as OtpSent;
      expect(sent.email, 'rider@example.com');
      expect(sent.mode, OtpFlowMode.linkAnonymous);

      final verifyResult = await provider.verifyEmailCode(
        email: sent.email,
        code: '123456',
        mode: sent.mode,
      );
      expect(verifyResult, isA<OtpVerified>());
      final verified = verifyResult as OtpVerified;
      expect(verified.session.userId, 'anon-1');
      expect(verified.email, 'rider@example.com');
      expect(verified.isAnonymous, isFalse);
      expect(verified.accountSwitched, isFalse);
      expect(provider.isAnonymous, isFalse);
      expect(provider.currentEmail, 'rider@example.com');
      expect(store.value, 'rt-linked');
    });

    test('falls back to existing-account OTP when email is already registered',
        () async {
      final store = _MemoryTokenStore();
      final client = MockClient((req) async {
        if (req.url.path == '/auth/v1/signup') {
          return _authResponse(userId: 'anon-1', refreshToken: 'rt-1');
        }
        if (req.url.path == '/auth/v1/user' && req.method == 'PUT') {
          return http.Response(
            jsonEncode({
              'error_code': 'email_exists',
              'msg': 'A user with this email address has already been registered',
            }),
            422,
          );
        }
        if (req.url.path == '/auth/v1/otp' && req.method == 'POST') {
          expect(jsonDecode(req.body), {
            'email': 'taken@example.com',
            'create_user': false,
          });
          return http.Response('{}', 200);
        }
        if (req.url.path == '/auth/v1/verify' && req.method == 'POST') {
          expect(jsonDecode(req.body), {
            'type': 'email',
            'email': 'taken@example.com',
            'token': '654321',
          });
          return _authResponse(
            userId: 'existing-99',
            refreshToken: 'rt-existing',
            email: 'taken@example.com',
            isAnonymous: false,
          );
        }
        fail('Unexpected request: ${req.method} ${req.url}');
      });

      final provider = SupabaseAnonSessionProvider(
        supabaseUrl: supabaseUrl,
        anonKey: anonKey,
        client: client,
        tokenStore: store,
      );

      final sendResult = await provider.sendEmailCode('taken@example.com');
      expect(sendResult, isA<OtpSent>());
      final sent = sendResult as OtpSent;
      expect(sent.mode, OtpFlowMode.existingAccount);

      final verifyResult = await provider.verifyEmailCode(
        email: sent.email,
        code: '654321',
        mode: sent.mode,
      );
      expect(verifyResult, isA<OtpVerified>());
      final verified = verifyResult as OtpVerified;
      expect(verified.session.userId, 'existing-99');
      expect(verified.accountSwitched, isTrue);
      expect(store.value, 'rt-existing');
    });

    test('maps invalid email, network, rate-limit, server, and OTP errors cleanly',
        () async {
      final store = _MemoryTokenStore();
      var step = 0;

      final client = MockClient((req) async {
        if (req.url.path == '/auth/v1/signup') {
          return _authResponse(userId: 'anon-1', refreshToken: 'rt-1');
        }
        step++;
        if (req.url.path == '/auth/v1/user') {
          return switch (step) {
            1 => throw http.ClientException('offline'),
            2 => http.Response(jsonEncode({'msg': 'too many'}), 429),
            _ => http.Response('err', 503),
          };
        }
        if (req.url.path == '/auth/v1/verify') {
          return switch (step) {
            4 => http.Response(
                jsonEncode({'error_code': 'otp_invalid', 'msg': 'Token invalid'}),
                403,
              ),
            _ => http.Response(
                jsonEncode({'error_code': 'otp_expired', 'msg': 'Token has expired'}),
                403,
              ),
          };
        }
        fail('Unexpected request: ${req.url}');
      });

      final provider = SupabaseAnonSessionProvider(
        supabaseUrl: supabaseUrl,
        anonKey: anonKey,
        client: client,
        tokenStore: store,
      );

      final badEmail = await provider.sendEmailCode('not-an-email');
      expect((badEmail as OtpSendError).kind, OtpSendErrorKind.invalidEmail);
      expect(step, 0);

      final netErr = await provider.sendEmailCode('a@b.co');
      expect((netErr as OtpSendError).kind, OtpSendErrorKind.network);

      final rateErr = await provider.sendEmailCode('a@b.co');
      expect((rateErr as OtpSendError).kind, OtpSendErrorKind.rateLimited);

      final srvErr = await provider.sendEmailCode('a@b.co');
      expect((srvErr as OtpSendError).kind, OtpSendErrorKind.server);

      final wrongCode = await provider.verifyEmailCode(
        email: 'a@b.co',
        code: '111111',
        mode: OtpFlowMode.linkAnonymous,
      );
      expect((wrongCode as OtpVerifyError).kind, OtpVerifyErrorKind.invalidCode);

      final expiredCode = await provider.verifyEmailCode(
        email: 'a@b.co',
        code: '222222',
        mode: OtpFlowMode.linkAnonymous,
      );
      expect((expiredCode as OtpVerifyError).kind, OtpVerifyErrorKind.expiredCode);
    });

    for (final (name, rejection) in [
      ('401', http.Response('unauthorized', 401)),
      // What Supabase really answers for an expired access token.
      ('403 bad_jwt', http.Response('{"code":403,"error_code":"bad_jwt","msg":"invalid JWT"}', 403)),
    ]) {
      test('refreshes expired anonymous token once when linking email returns $name',
          () async {
        final store = _MemoryTokenStore()..value = 'rt-old';
        var putAttempts = 0;

        final client = MockClient((req) async {
          if (req.url.path == '/auth/v1/token') {
            return _authResponse(userId: 'anon-1', refreshToken: 'rt-fresh');
          }
          if (req.url.path == '/auth/v1/user') {
            putAttempts++;
            if (putAttempts == 1) return rejection;
            return http.Response('{}', 200);
          }
          fail('Unexpected request: ${req.url}');
        });

        final provider = SupabaseAnonSessionProvider(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          client: client,
          tokenStore: store,
        );

        final result = await provider.sendEmailCode('rider@example.com');
        expect(result, isA<OtpSent>());
        expect(putAttempts, 2);
        expect(store.value, 'rt-fresh');
      });
    }

    test('invalid refresh token for an email account returns null instead of signing up anonymously',
        () async {
      final store = _MemoryTokenStore()
        ..value = 'rt-expired-email'
        ..lastEmail = 'rider@hcmut.edu.vn';
      var signupCalls = 0;

      final client = MockClient((req) async {
        if (req.url.path == '/auth/v1/token') {
          return http.Response('{"error":"invalid_grant"}', 400);
        }
        if (req.url.path == '/auth/v1/signup') {
          signupCalls++;
          return _authResponse(userId: 'new-anon', refreshToken: 'rt-anon');
        }
        fail('Unexpected request: ${req.url}');
      });

      final provider = SupabaseAnonSessionProvider(
        supabaseUrl: supabaseUrl,
        anonKey: anonKey,
        client: client,
        tokenStore: store,
      );

      final session = await provider.current();
      expect(session, isNull);
      expect(signupCalls, 0);
      expect(store.value, isNull);
      expect(store.lastEmail, 'rider@hcmut.edu.vn');
      expect(provider.currentEmail, 'rider@hcmut.edu.vn');
      expect(provider.isAnonymous, isFalse);

      // Explicit sign-out clears remembered email so guest browsing can work again.
      await provider.signOut();
      expect(store.lastEmail, isNull);
      expect(provider.isAnonymous, isTrue);
    });
  });

  group('Google sign-in', () {
    late _MemoryTokenStore store;
    late _FakeGoogle google;
    late List<({String? token, Map<String, dynamic> body})> grants;

    /// Answers the id_token grants with [replies] in order, and refreshes
    /// `rt-guest` to the guest and `rt-dead` to nothing.
    SupabaseAnonSessionProvider open(List<http.Response> replies) => SupabaseAnonSessionProvider(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          tokenStore: store,
          google: google,
          client: MockClient((req) async {
            if (req.url.queryParameters['grant_type'] == 'id_token') {
              grants.add((
                token: req.headers['Authorization'],
                body: jsonDecode(req.body) as Map<String, dynamic>,
              ));
              return replies.removeAt(0);
            }
            if (req.url.queryParameters['grant_type'] == 'refresh_token') {
              return store.value == 'rt-dead'
                  ? http.Response('{"error_code":"refresh_token_not_found"}', 400)
                  : _authResponse(userId: 'guest-1', refreshToken: 'rt-guest');
            }
            fail('Unexpected request: ${req.url}');
          }),
        );

    http.Response account(String userId, String email) => _authResponse(
        userId: userId, refreshToken: 'rt-$userId', email: email, isAnonymous: false);

    setUp(() {
      store = _MemoryTokenStore()..value = 'rt-guest';
      google = _FakeGoogle('rider@gmail.com');
      grants = [];
    });

    test('adds the Google account to the guest, who keeps the same user', () async {
      final provider = open([account('guest-1', 'rider@gmail.com')]);

      final result = await provider.continueWithGoogle();

      final verified = (result as GoogleSignedIn).verified;
      expect(verified.session.userId, 'guest-1');
      expect(verified.accountSwitched, isFalse);
      expect(grants.single.token, startsWith('Bearer '));
      expect(grants.single.body, {
        'provider': 'google',
        'id_token': 'google-rider@gmail.com',
        'link_identity': true,
      });
      expect(provider.isAnonymous, isFalse);
      expect(provider.currentEmail, 'rider@gmail.com');
      expect(store.lastEmail, 'rider@gmail.com');
    });

    for (final (code, status) in [('identity_already_exists', 422), ('email_exists', 400)]) {
      test('asks before leaving the guest for an existing account ($code)', () async {
        final provider = open([
          http.Response('{"error_code":"$code","msg":"taken"}', status),
          account('owner-9', 'rider@gmail.com'),
        ]);

        final first = await provider.continueWithGoogle();
        expect((first as GoogleNeedsSwitch).email, 'rider@gmail.com');
        expect(provider.currentUserId, 'guest-1');
        expect(store.value, 'rt-guest');

        final second = await provider.continueWithGoogle(switchAccount: true);
        final verified = (second as GoogleSignedIn).verified;
        expect(verified.session.userId, 'owner-9');
        expect(verified.accountSwitched, isTrue);
        expect(google.picks, 1, reason: 'the picked account is reused');
        expect(grants.last.token, isNull);
        expect(grants.last.body, isNot(contains('link_identity')));
      });
    }

    test('an expired account signs back in with its own Google account', () async {
      store
        ..value = 'rt-dead'
        ..lastEmail = 'rider@gmail.com';
      google.email = 'Rider@gmail.com';
      final provider = open([account('owner-9', 'rider@gmail.com')]);

      final result = await provider.continueWithGoogle();

      expect((result as GoogleSignedIn).verified.accountSwitched, isFalse);
      expect(grants.single.body, isNot(contains('link_identity')));
    });

    test('an expired account asks before another Google account replaces it', () async {
      store
        ..value = 'rt-dead'
        ..lastEmail = 'someone.else@gmail.com';
      final provider = open([account('owner-9', 'rider@gmail.com')]);

      expect(await provider.continueWithGoogle(), isA<GoogleNeedsSwitch>());
      expect(grants, isEmpty);

      final result = await provider.continueWithGoogle(switchAccount: true);
      expect((result as GoogleSignedIn).verified.accountSwitched, isTrue);
    });

    test('closing the picker changes nothing', () async {
      google.email = null;
      final provider = open([]);
      expect(await provider.continueWithGoogle(), isA<GoogleAuthCancelled>());
      expect(grants, isEmpty);
      expect(store.value, 'rt-guest');
    });

    test('reports a refused token and a busy server apart', () async {
      final provider = open([
        http.Response('{"error":"invalid request","error_description":"Unacceptable audience"}', 400),
        http.Response('{}', 503),
      ]);
      expect((await provider.continueWithGoogle() as GoogleAuthError).kind,
          GoogleAuthErrorKind.rejected);
      expect((await provider.continueWithGoogle() as GoogleAuthError).kind,
          GoogleAuthErrorKind.server);
      expect(provider.isAnonymous, isTrue);
    });

    test('signing out also forgets the Google account', () async {
      final provider = open([]);
      await provider.signOut();
      expect(google.signOuts, 1);
    });
  });
}
