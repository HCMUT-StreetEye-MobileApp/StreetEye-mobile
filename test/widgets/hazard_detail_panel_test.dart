import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streeteye_test/components/report/hazard_detail_panel.dart';
import 'package:streeteye_test/models/p1_hazard_models.dart';
import 'package:streeteye_test/models/p1_route_models.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import 'package:streeteye_test/ui/theme/app_theme.dart';
import 'package:streeteye_test/ui/widgets/app_button.dart';
import 'package:streeteye_test/ui/widgets/hazard_marker.dart' as ui;

import '../helpers/temp_database.dart';

class _Session implements SessionProvider {
  @override
  Future<ApiSession?> current({bool refresh = false}) async =>
      const ApiSession(userId: 'u1', accessToken: 'tok');
}

ContributionRepository _repo(MockClient client, {bool autoDispose = true}) {
  final repo = ContributionRepository(
    api: StreetEyeApi(baseUrl: 'https://api.test', client: client),
    db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
    connectivity: const Stream.empty(),
    sessions: _Session(),
  );
  if (autoDispose) addTearDown(repo.dispose);
  return repo;
}

MockClient _acceptingClient([void Function(http.Request)? onRequest]) => MockClient((req) async {
      onRequest?.call(req);
      final id = (jsonDecode(req.body) as Map)['client_event_id'];
      return http.Response(
        jsonEncode({
          'verification_id': 'v-$id',
          'client_event_id': id,
          'accepted': true,
          'eligibility': 'eligible',
          'eligible_for_score': true,
          'reason_codes': <String>[],
        }),
        201,
      );
    });

MockClient _busyClient() => MockClient((_) async => http.Response(
      jsonEncode({
        'error': {'code': 'SERVICE_UNAVAILABLE', 'message': 'busy'},
      }),
      503,
    ));

MockClient _rejectedClient() => MockClient((_) async => http.Response(
      jsonEncode({
        'error': {'code': 'INVALID_REQUEST', 'message': 'bad request'},
      }),
      400,
    ));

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

final _now = DateTime.utc(2026, 12, 25, 10, 0);

EnrichedHazard _makeHazard({
  String id = 'hz-1',
  HazardCategory category = HazardCategory.pothole,
  String severity = 'high',
  String status = 'active',
  String? warningLabel,
  String? roadRef = 'Lý Thường Kiệt, Q.10',
  double? confidenceScore,
  bool isDisputed = false,
  DateTime? lastObservedAt,
  DateTime? expiresAt,
  List<HazardEvidencePhoto> photos = const [],
}) {
  return EnrichedHazard(
    id: id,
    category: category,
    severity: severity,
    location: const GeoPoint(latitude: 10.7702, longitude: 106.6590),
    alertEligible: status == 'active',
    status: status,
    warningLabel: warningLabel,
    roadRef: roadRef,
    confidenceScore: confidenceScore,
    isDisputed: isDisputed,
    lastObservedAt: lastObservedAt,
    expiresAt: expiresAt,
    photos: photos,
  );
}

Future<void> _pumpPanel(
  WidgetTester tester, {
  required EnrichedHazard hazard,
  required ContributionRepository repo,
  GeoPoint? userLocation = const GeoPoint(latitude: 10.7691, longitude: 106.6590),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: HazardDetailPanel(
            hazard: hazard,
            contributions: repo,
            dataMode: 'demo',
            userLocation: userLocation,
            now: () => _now,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('Hazard detail variants by type and status', () {
    testWidgets('active pothole shows stats, approved photo, and fits 360x800', (tester) async {
      _viewport(tester, const Size(360, 800));
      final repo = _repo(_acceptingClient());
      final hazard = _makeHazard(
        confidenceScore: 84,
        lastObservedAt: _now.subtract(const Duration(minutes: 12)),
        photos: const [
          HazardEvidencePhoto(
            reportId: 'r1',
            photoNo: 1,
            url: 'asset://assets/images/hazard_pothole_hcmc.png',
          ),
        ],
      );

      await _pumpPanel(tester, hazard: hazard, repo: repo);

      expect(find.text('Ổ gà lớn'), findsOneWidget);
      expect(find.text('Đang cảnh báo'), findsOneWidget);
      expect(find.text('Độ tin cậy'), findsOneWidget);
      expect(find.text('Cao'), findsOneWidget);
      expect(find.text('12 phút'), findsOneWidget);
      expect(find.text('trước'), findsOneWidget);
      expect(find.text('Ảnh chứng cứ đã duyệt (1)'), findsOneWidget);
      expect(find.text('Bạn vừa đi qua? Điểm này còn không?'), findsOneWidget);
      expect(find.text('Tự hết hạn sau 7 ngày nếu không ai xác nhận lại.'), findsOneWidget);
      expect(find.byType(ui.HazardMarker), findsNothing);
    });

    testWidgets('active roadwork shows verified marker and 3-day window', (tester) async {
      _viewport(tester);
      final repo = _repo(_acceptingClient());
      final hazard = _makeHazard(
        id: 'hz-rw',
        category: HazardCategory.roadwork,
        severity: 'medium',
        status: 'active',
      );

      await _pumpPanel(tester, hazard: hazard, repo: repo);

      expect(find.text('Công trình trên đường'), findsOneWidget);
      expect(find.text('Đang cảnh báo'), findsOneWidget);
      expect(find.text('Chưa có ảnh đã duyệt'), findsOneWidget);
      expect(find.text('Bạn vừa đi qua? Công trình này còn không?'), findsOneWidget);
      expect(find.text('Hạn bằng chứng: 3 ngày từ lần ghi nhận.'), findsOneWidget);
      expect(find.text('Độ tin cậy'), findsNothing);
      expect(find.byType(ui.HazardMarker), findsOneWidget);
    });

    testWidgets('pending pothole shows dashed marker and pending badge', (tester) async {
      _viewport(tester);
      final repo = _repo(_acceptingClient());
      final hazard = _makeHazard(
        id: 'hz-p-pending',
        category: HazardCategory.pothole,
        status: 'pending',
        warningLabel: 'unverified',
      );

      await _pumpPanel(tester, hazard: hazard, repo: repo);

      expect(find.text('Ổ gà vừa được báo'), findsOneWidget);
      expect(find.text('Chờ xác thực'), findsOneWidget);
      expect(find.text('Hạn bằng chứng: 7 ngày từ lần ghi nhận.'), findsOneWidget);
      expect(tester.widget<ui.HazardMarker>(find.byType(ui.HazardMarker)).verified, isFalse);
    });

    testWidgets('pending unknown hazard shows unknown copy and 1-day window', (tester) async {
      _viewport(tester);
      final repo = _repo(_acceptingClient());
      final hazard = _makeHazard(
        id: 'hz-unk',
        category: HazardCategory.unknown,
        status: 'pending',
        warningLabel: 'unverified',
      );

      await _pumpPanel(tester, hazard: hazard, repo: repo);

      expect(find.text('Sự cố chưa rõ loại'), findsOneWidget);
      expect(find.text('Chờ xác thực'), findsOneWidget);
      expect(find.text('Bạn vừa đi qua? Sự cố này còn không?'), findsOneWidget);
      expect(find.text('Hạn bằng chứng: 1 ngày từ lần ghi nhận.'), findsOneWidget);
    });

    testWidgets('active flood shows flood copy and 6-hour window', (tester) async {
      _viewport(tester);
      final repo = _repo(_acceptingClient());
      final hazard = _makeHazard(
        id: 'hz-flood',
        category: HazardCategory.flood,
        status: 'active',
      );

      await _pumpPanel(tester, hazard: hazard, repo: repo);

      expect(find.text('Đoạn đường ngập'), findsOneWidget);
      expect(find.text('Đang cảnh báo'), findsOneWidget);
      expect(find.text('Bạn vừa đi qua? Đoạn này còn ngập không?'), findsOneWidget);
      expect(find.text('Hạn bằng chứng: 6 giờ từ lần ghi nhận.'), findsOneWidget);
    });

    testWidgets('pending roadwork shows barrier title and unverified marker', (tester) async {
      _viewport(tester);
      final repo = _repo(_acceptingClient());
      final hazard = _makeHazard(
        id: 'hz-rw-pending',
        category: HazardCategory.roadwork,
        status: 'pending',
        warningLabel: 'unverified',
      );

      await _pumpPanel(tester, hazard: hazard, repo: repo);

      expect(find.text('Rào chắn thi công'), findsOneWidget);
      expect(find.text('Chờ xác thực'), findsOneWidget);
      expect(find.text('Hạn bằng chứng: 3 ngày từ lần ghi nhận.'), findsOneWidget);
      expect(tester.widget<ui.HazardMarker>(find.byType(ui.HazardMarker)).verified, isFalse);
    });

    testWidgets('expired photos are omitted and disputed badge is shown', (tester) async {
      _viewport(tester);
      final repo = _repo(_acceptingClient());
      final hazard = _makeHazard(
        isDisputed: true,
        photos: [
          HazardEvidencePhoto(
            reportId: 'r1',
            photoNo: 1,
            url: 'asset://assets/images/hazard_pothole_hcmc.png',
            urlExpiresAt: _now.subtract(const Duration(minutes: 1)),
          ),
        ],
      );

      await _pumpPanel(tester, hazard: hazard, repo: repo);

      expect(find.text('Đang tranh chấp'), findsOneWidget);
      expect(find.text('Chưa có ảnh đã duyệt'), findsOneWidget);
    });
  });

  group('Hazard detail vote states and persistence', () {
    testWidgets('sent vote records once, shows toast, and persists when reopened', (tester) async {
      _viewport(tester);
      var requests = 0;
      final repo = _repo(_acceptingClient((_) => requests++));
      final hazard = _makeHazard(id: 'hz-vote-ok');

      await _pumpPanel(tester, hazard: hazard, repo: repo);
      await tester.tap(find.text('Vẫn còn'));
      await _waitUntil(
        tester,
        () => find.text('Đã ghi nhận phiếu của bạn').evaluate().isNotEmpty,
      );

      expect(requests, 1);
      expect(find.text('Đã ghi nhận phiếu của bạn'), findsOneWidget);
      expect(find.text('Bạn đã bỏ phiếu cho điểm này hôm nay'), findsOneWidget);
      expect(find.text('Vẫn còn'), findsNothing);

      // Reopen a fresh panel instance backed by the same repository.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
      await _pumpPanel(tester, hazard: hazard, repo: repo);

      expect(find.text('Bạn đã bỏ phiếu cho điểm này hôm nay'), findsOneWidget);
      expect(find.text('Vẫn còn'), findsNothing);
    });

    testWidgets('offline vote queues locally and updates live to sent when back online',
        (tester) async {
      _viewport(tester);
      var online = false;
      final repo = _repo(
        MockClient((req) async {
          if (!online) throw const SocketException('offline');
          final id = (jsonDecode(req.body) as Map)['client_event_id'];
          return http.Response(
            jsonEncode({
              'verification_id': 'v-$id',
              'client_event_id': id,
              'accepted': true,
              'eligibility': 'eligible',
              'eligible_for_score': true,
              'reason_codes': <String>[],
            }),
            201,
          );
        }),
        autoDispose: false,
      );
      final hazard = _makeHazard(id: 'hz-vote-offline');

      await _pumpPanel(tester, hazard: hazard, repo: repo);
      await tester.tap(find.text('Đã hết'));
      await _waitUntil(
        tester,
        () => find.text('Đã lưu phiếu trên máy').evaluate().isNotEmpty,
      );

      expect(find.text('Đã lưu phiếu trên máy'), findsOneWidget);
      expect(find.text('Đang offline · sẽ tự gửi khi có mạng'), findsOneWidget);
      expect(find.text('Bạn đã bỏ phiếu · chờ gửi khi có mạng'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      online = true;
      repo.flush();
      await _waitUntil(
        tester,
        () => repo.items.single.status == OutboxStatus.sent,
      );
      await tester.pump();

      expect(find.text('Bạn đã bỏ phiếu cho điểm này hôm nay'), findsOneWidget);
      repo.dispose();
    });

    testWidgets('server 503 says server busy instead of waiting for network', (tester) async {
      _viewport(tester);
      final repo = _repo(_busyClient(), autoDispose: false);
      final hazard = _makeHazard(id: 'hz-vote-503');

      await _pumpPanel(tester, hazard: hazard, repo: repo);
      await tester.tap(find.text('Vẫn còn'));
      await _waitUntil(
        tester,
        () => find.text('Máy chủ đang bận · sẽ tự gửi lại sau.').evaluate().isNotEmpty,
      );

      expect(find.text('Máy chủ đang bận · sẽ tự gửi lại sau.'), findsOneWidget);
      expect(find.text('Bạn đã bỏ phiếu · máy chủ đang bận, sẽ tự gửi lại'), findsOneWidget);
      expect(find.textContaining('khi có mạng'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      repo.dispose();
    });

    testWidgets('rejected vote keeps retry buttons enabled and shows error after reopen',
        (tester) async {
      _viewport(tester);
      final repo = _repo(_rejectedClient());
      final hazard = _makeHazard(id: 'hz-vote-err');

      await _pumpPanel(tester, hazard: hazard, repo: repo);
      await tester.tap(find.text('Vẫn còn'));
      await _waitUntil(
        tester,
        () => find.text('Chưa gửi được phiếu').evaluate().isNotEmpty,
      );

      expect(find.text('Chưa gửi được phiếu'), findsOneWidget);
      expect(find.text('Bấm lại Vẫn còn / Đã hết để thử lại'), findsOneWidget);
      expect(find.text('Vẫn còn'), findsOneWidget);
      expect(find.text('Đã hết'), findsOneWidget);

      final stillThere = tester.widget<AppButton>(
        find.ancestor(of: find.text('Vẫn còn'), matching: find.byType(AppButton)),
      );
      expect(stillThere.onPressed, isNotNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
      await _pumpPanel(tester, hazard: hazard, repo: repo);

      expect(find.textContaining('Chưa gửi được phiếu'), findsOneWidget);
      expect(find.text('Vẫn còn'), findsOneWidget);
    });

    testWidgets('uncounted TOO_FAR verification receipt explains reason instead of saying recorded',
        (tester) async {
      _viewport(tester);
      final tooFarClient = MockClient((req) async {
        final id = (jsonDecode(req.body) as Map)['client_event_id'];
        return http.Response(
          jsonEncode({
            'verification_id': 'v-$id',
            'client_event_id': id,
            'accepted': true,
            'eligibility': 'ineligible',
            'eligible_for_score': false,
            'reason_codes': ['TOO_FAR'],
          }),
          201,
        );
      });
      final repo = _repo(tooFarClient);
      final hazard = _makeHazard(id: 'hz-vote-far');

      await _pumpPanel(tester, hazard: hazard, repo: repo);
      await tester.tap(find.text('Vẫn còn'));
      await _waitUntil(
        tester,
        () => find.text('Phiếu không được tính').evaluate().isNotEmpty,
      );

      expect(find.text('Đã ghi nhận phiếu của bạn'), findsNothing);
      expect(find.text('Lý do: đang ở quá xa điểm này.'), findsOneWidget);
      expect(find.text('Phiếu trước không được tính: đang ở quá xa điểm này.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
