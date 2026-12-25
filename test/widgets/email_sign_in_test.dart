import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streeteye_test/components/report/email_sign_in_controller.dart';
import 'package:streeteye_test/components/report/report_hooks.dart';
import 'package:streeteye_test/config/streeteye_env.dart';
import 'package:streeteye_test/screens/email_sign_in_screen.dart';
import 'package:streeteye_test/services/adapters/route_planner_service.dart';
import 'package:streeteye_test/services/adapters/streeteye_catalog_adapter.dart';
import 'package:streeteye_test/services/adapters/supabase_anon_session_provider.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/offline/hazard_cache_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/route_sync_service.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import 'package:streeteye_test/services/radar/audio_radar_service.dart';
import 'package:streeteye_test/services/radar/geofence_engine.dart';
import 'package:streeteye_test/services/radar/location_service.dart';
import 'package:streeteye_test/services/sensors/trip_sensor_service.dart';
import 'package:streeteye_test/state/landmark_card_controller.dart';
import 'package:streeteye_test/state/location_permission_controller.dart';
import 'package:streeteye_test/state/navigation_controller.dart';
import 'package:streeteye_test/ui/theme/app_theme.dart';
import 'package:streeteye_test/ui/widgets/app_button.dart';

import '../helpers/temp_database.dart';

class _FakeEmailAuth implements EmailOtpAuthClient {
  @override
  String? currentUserId = 'anon-1';
  @override
  String? currentEmail;
  @override
  bool isAnonymous = true;

  Future<OtpSendResult> Function(String email, OtpFlowMode? preferredMode)? onSend;
  Future<OtpVerifyResult> Function(String email, String code, OtpFlowMode mode)? onVerify;

  @override
  Future<OtpSendResult> sendEmailCode(String email, {OtpFlowMode? preferredMode}) async {
    return await (onSend?.call(email, preferredMode) ??
        Future.value(OtpSent(email: email.trim().toLowerCase(), mode: OtpFlowMode.linkAnonymous)));
  }

  @override
  Future<OtpVerifyResult> verifyEmailCode({
    required String email,
    required String code,
    required OtpFlowMode mode,
  }) async {
    return await (onVerify?.call(email, code, mode) ??
        Future.value(OtpVerified(
          session: ApiSession(userId: currentUserId ?? 'anon-1', accessToken: 'fresh'),
          email: email,
          isAnonymous: false,
          accountSwitched: false,
        )));
  }
}

class _FakeGoogleAuth extends _FakeEmailAuth implements GoogleAuthClient {
  _FakeGoogleAuth(this.results);

  final List<GoogleAuthResult> results;
  final switchCalls = <bool>[];

  @override
  bool get googleAvailable => true;

  @override
  Future<GoogleAuthResult> continueWithGoogle({bool switchAccount = false}) async {
    switchCalls.add(switchAccount);
    return results.removeAt(0);
  }
}

class _SwitchableSession implements SessionProvider, EmailOtpAuthClient {
  ApiSession? session = const ApiSession(userId: 'user-a', accessToken: 'expired-tok');
  @override
  String? currentEmail = 'rider@example.com';
  @override
  bool isAnonymous = false;
  @override
  String? get currentUserId => session?.userId;

  @override
  Future<ApiSession?> current({bool refresh = false}) async {
    if (refresh) return null;
    return session;
  }

  @override
  Future<OtpSendResult> sendEmailCode(String email, {OtpFlowMode? preferredMode}) async =>
      OtpSent(email: email.trim().toLowerCase(), mode: preferredMode ?? OtpFlowMode.existingAccount);

  @override
  Future<OtpVerifyResult> verifyEmailCode({
    required String email,
    required String code,
    required OtpFlowMode mode,
  }) async {
    session = const ApiSession(userId: 'user-a', accessToken: 'fresh-tok');
    return OtpVerified(
      session: session!,
      email: email,
      isAnonymous: false,
      accountSwitched: false,
    );
  }
}

void _viewport(WidgetTester tester, [Size size = const Size(390, 844)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _waitUntil(WidgetTester tester, bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue, reason: 'condition not reached in time');
}

void main() {
  testWidgets('email entry shows queued note, loading state, network error, and retry',
      (tester) async {
    _viewport(tester, const Size(360, 800));
    final completer = Completer<OtpSendResult>();
    var calls = 0;
    final auth = _FakeEmailAuth()
      ..onSend = (email, _) async {
        calls++;
        if (calls == 1) return completer.future;
        return OtpSent(email: email, mode: OtpFlowMode.linkAnonymous);
      };
    final controller = EmailSignInController(auth: auth);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: EmailSignInView(controller: controller, queuedCount: 1),
      ),
    );
    await tester.pump();

    expect(find.text('Đăng nhập để gửi báo cáo'), findsOneWidget);
    expect(find.text('Tiếp tục với Google'), findsNothing);
    expect(
      find.text('Lần báo bạn vừa bấm đã được giữ lại, sẽ gửi ngay sau khi đăng nhập.'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), 'rider@example.com');
    await tester.tap(find.text('Gửi mã'));
    await tester.pump();

    expect(find.text('Đang gửi mã tới email này…'), findsOneWidget);
    expect(find.text('Đang gửi mã…'), findsOneWidget);

    completer.complete(const OtpSendError(OtpSendErrorKind.network));
    await tester.pump();

    expect(find.text('Không gửi được mã · kiểm tra kết nối rồi thử lại'), findsOneWidget);
    expect(find.text('Thử lại'), findsOneWidget);

    await tester.tap(find.text('Thử lại'));
    await tester.pump();

    expect(find.text('Nhập mã xác nhận'), findsOneWidget);
    expect(find.text('Đã gửi mã 6 số tới rider@example.com'), findsOneWidget);
  });

  testWidgets('wrong code disables confirm until edited, and resend failure enables retry',
      (tester) async {
    _viewport(tester);
    var failResend = true;
    final auth = _FakeEmailAuth()
      ..onSend = (email, mode) async {
        if (controllerRef.step == EmailSignInStep.codeEntry && failResend) {
          return const OtpSendError(OtpSendErrorKind.network);
        }
        return OtpSent(email: email, mode: mode ?? OtpFlowMode.linkAnonymous);
      }
      ..onVerify = (_, _, _) async => const OtpVerifyError(OtpVerifyErrorKind.invalidCode);

    final controller = EmailSignInController(
      auth: auth,
      initialEmail: 'rider@example.com',
      resendCooldown: const Duration(seconds: 2),
    );
    controllerRef = controller;
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: EmailSignInView(controller: controller),
      ),
    );

    await tester.tap(find.text('Gửi mã'));
    await tester.pump();

    expect(find.text('Gửi lại mã sau 0:02'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '481207');
    await tester.pump();

    // The sixth digit confirms on its own.
    expect(find.text('Mã chưa đúng. Kiểm tra lại email, bạn còn 2 lần thử.'), findsOneWidget);
    final confirmAfterErr = tester.widget<AppButton>(
      find.ancestor(of: find.text('Xác nhận'), matching: find.byType(AppButton)),
    );
    expect(confirmAfterErr.onPressed, isNull);

    await tester.enterText(find.byType(TextField), '48120');
    await tester.pump();
    expect(controller.remainingAttempts, 2, reason: 'five digits are not a try');

    // Without a connection the same code can be tried again with the button.
    auth.onVerify = (_, _, _) async => const OtpVerifyError(OtpVerifyErrorKind.network);
    await tester.enterText(find.byType(TextField), '481208');
    await tester.pump();
    expect(find.text('Không xác nhận được mã. Kiểm tra kết nối rồi thử lại.'), findsOneWidget);
    final confirmAfterOffline = tester.widget<AppButton>(
      find.ancestor(of: find.text('Xác nhận'), matching: find.byType(AppButton)),
    );
    expect(confirmAfterOffline.onPressed, isNotNull);
    expect(controller.remainingAttempts, 2);

    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text('Gửi lại mã'));
    await tester.pump();

    expect(find.text('Không gửi lại được mã. Kiểm tra kết nối rồi thử lại.'), findsOneWidget);
    expect(find.text('Thử gửi lại mã'), findsOneWidget);

    failResend = false;
    await tester.tap(find.text('Thử gửi lại mã'));
    await tester.pump();
    expect(find.text('Gửi lại mã sau 0:02'), findsOneWidget);
  });

  testWidgets('existing-account fallback warns before switching accounts', (tester) async {
    _viewport(tester);
    final auth = _FakeEmailAuth()
      ..onSend = (email, _) async =>
          OtpSent(email: email, mode: OtpFlowMode.existingAccount);
    final controller = EmailSignInController(auth: auth, initialEmail: 'taken@example.com');
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: EmailSignInView(
          controller: controller,
          queuedCount: 2,
          expectedUserId: 'anon-1',
        ),
      ),
    );

    await tester.tap(find.text('Gửi mã'));
    await tester.pump();

    expect(
      find.textContaining('2 báo cáo đang chờ của phiên cũ sẽ không được gửi bằng tài khoản mới'),
      findsOneWidget,
    );
  });

  Future<List<OtpVerified?>> openFlow(
    WidgetTester tester,
    EmailOtpAuthClient auth, {
    int queuedCount = 0,
  }) async {
    _viewport(tester, const Size(360, 800));
    final closed = <OtpVerified?>[];
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async =>
              closed.add(await EmailSignInFlow.show(context, auth: auth, queuedCount: queuedCount)),
          child: const Text('mở'),
        ),
      ),
    ));
    await tester.tap(find.text('mở'));
    await tester.pumpAndSettle();
    return closed;
  }

  GoogleSignedIn signedIn({required bool switched}) => GoogleSignedIn(OtpVerified(
        session: const ApiSession(userId: 'u', accessToken: 't'),
        email: 'rider@gmail.com',
        isAnonymous: false,
        accountSwitched: switched,
      ));

  testWidgets('one tap on Google signs in and closes the sheet', (tester) async {
    final auth = _FakeGoogleAuth([
      const GoogleAuthCancelled(),
      const GoogleAuthError(GoogleAuthErrorKind.network),
      signedIn(switched: false),
    ]);
    final closed = await openFlow(tester, auth);

    // Closing Google's picker is not an error.
    await tester.tap(find.text('Tiếp tục với Google'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mất kết nối'), findsNothing);
    expect(find.text('Gửi mã'), findsOneWidget);

    await tester.tap(find.text('Tiếp tục với Google'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mất kết nối'), findsOneWidget);

    await tester.tap(find.text('Tiếp tục với Google'));
    await tester.pumpAndSettle();
    expect(closed.single?.email, 'rider@gmail.com');
    expect(auth.switchCalls, [false, false, false]);
  });

  testWidgets('Google warns before a switch strands waiting reports', (tester) async {
    final auth = _FakeGoogleAuth([
      const GoogleNeedsSwitch('rider@gmail.com'),
      const GoogleNeedsSwitch('rider@gmail.com'),
      signedIn(switched: true),
    ]);
    final closed = await openFlow(tester, auth, queuedCount: 2);

    await tester.tap(find.text('Tiếp tục với Google'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 báo cáo đang chờ của phiên này sẽ không được gửi'), findsOneWidget);
    await tester.tap(find.text('Giữ tài khoản hiện tại'));
    await tester.pumpAndSettle();
    expect(closed, isEmpty);

    await tester.tap(find.text('Tiếp tục với Google'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chuyển tài khoản'));
    await tester.pumpAndSettle();
    expect(closed.single?.accountSwitched, isTrue);
    expect(auth.switchCalls, [false, false, true]);
  });

  testWidgets('Google switches straight away when nothing is waiting', (tester) async {
    final auth = _FakeGoogleAuth([
      const GoogleNeedsSwitch('rider@gmail.com'),
      signedIn(switched: true),
    ]);
    final closed = await openFlow(tester, auth);
    await tester.tap(find.text('Tiếp tục với Google'));
    await tester.pumpAndSettle();
    expect(closed.single?.accountSwitched, isTrue);
    expect(auth.switchCalls, [false, true]);
  });

  testWidgets('session expired dialog saves report, signs back into same account, and sends it',
      (tester) async {
    _viewport(tester);
    final auth = _SwitchableSession();
    final api = StreetEyeApi(
      baseUrl: 'https://api.test',
      client: MockClient((req) async {
        if (req.headers['Authorization'] != 'Bearer fresh-tok') {
          return http.Response(
            jsonEncode({'error': {'code': 'UNAUTHORIZED', 'message': 'expired'}}),
            401,
          );
        }
        final id = (jsonDecode(req.body) as Map)['client_event_id'];
        return http.Response(
          jsonEncode({
            'report_id': 'r-$id',
            'client_event_id': id,
            'accepted': true,
            'eligibility': 'needs_review',
            'reason_codes': ['NEEDS_REVIEW'],
            'eligible_for_alert': false,
          }),
          201,
        );
      }),
    );
    final localDb = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final contributions = ContributionRepository(
      api: api,
      db: localDb,
      sessions: auth,
      connectivity: const Stream.empty(),
    );
    final offlineRoutes = RouteSyncService(api: StreetEyeApi(), cache: HazardCacheRepository(db: localDb));
    final bumps = TripSensorService(db: localDb, openSensor: () => const Stream.empty());
    final permissions = LocationPermissionController();
    final landmarkCard = LandmarkCardController();
    const env = StreetEyeEnv(useMockData: true, devSimulationEnabled: true);
    final nav = NavigationController(
      env: env,
      routePlanner: OsrmRoutePlannerService(osrmBaseUrl: env.osrmBaseUrl, useMockOnly: true),
      catalogAdapter: MockStreetEyeCatalogAdapter(simulatedDelay: Duration.zero),
      offlineRoutes: offlineRoutes,
      geofenceEngine: GeofenceEngine(),
      locationService: LocationService(),
      audioService: AudioRadarService(),
      tripSensors: bumps,
      contributions: contributions,
      permissionController: permissions,
      landmarkCardController: landmarkCard,
    );
    addTearDown(() {
      nav.dispose();
      landmarkCard.dispose();
      permissions.dispose();
      offlineRoutes.dispose();
      contributions.dispose();
    });

    final hooks = buildReportHooks(nav, emailAuth: auth);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => hooks.onQuickFlagPressed?.call(context, null, 'demo'),
                child: const Text('Báo'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Báo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Ổ gà'));
    await _waitUntil(tester, () => find.text('Phiên đăng nhập đã hết hạn').evaluate().isNotEmpty);

    expect(contributions.items.single.status, OutboxStatus.queued);

    await tester.tap(find.text('Đăng nhập lại'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Đăng nhập lại để gửi báo cáo'), findsOneWidget);
    await tester.tap(find.text('Gửi mã'));
    await tester.pump();

    await tester.enterText(find.byType(TextField), '123456');
    await tester.pump();
    await _waitUntil(
      tester,
      () => find.text('Báo cáo bạn bấm lúc nãy đã được gửi').evaluate().isNotEmpty,
    );

    expect(find.text('Đã đăng nhập'), findsOneWidget);
    expect(contributions.items.single.status, OutboxStatus.sent);
    await tester.pump(const Duration(seconds: 4));
  });
}

late EmailSignInController controllerRef;
