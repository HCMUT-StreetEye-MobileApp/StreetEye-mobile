import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:streeteye_test/screens/evidence_photo_screen.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import 'package:streeteye_test/services/photos/photo_upload_service.dart';
import '../helpers/temp_database.dart';

class _Session implements SessionProvider {
  @override
  Future<ApiSession?> current({bool refresh = false}) async =>
      const ApiSession(userId: 'u1', accessToken: 'tok');
}

class _FakeCameraPerm implements CameraPermissionGateway {
  PermissionStatus status = PermissionStatus.denied;
  int settingsOpened = 0;

  @override
  Future<PermissionStatus> checkCamera() async => status;

  @override
  Future<PermissionStatus> requestCamera() async => status;

  @override
  Future<bool> openSettings() async {
    settingsOpened++;
    return true;
  }
}

class _FakePicker implements PhotoPickerGateway {
  _FakePicker(this.path);
  final String? path;

  @override
  Future<String?> pickFromCamera() async => path;

  @override
  Future<String?> pickFromGallery() async => path;
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _waitUntil(WidgetTester tester, bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(done(), isTrue, reason: 'condition not reached in time');
}

void main() {
  late Directory tempDir;
  late File sampleFile;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('streeteye_photo_ui_');
    sampleFile = File('${tempDir.path}/sample.jpg');
    await sampleFile.writeAsBytes(
      Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]),
      flush: true,
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('renders pending review and failed retry photo states and add tile', (tester) async {
    _viewport(tester);
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final api = StreetEyeApi(
      baseUrl: 'https://api.test',
      client: MockClient((_) async => http.Response('{"report_id":"rep-1","photo_no":1,"moderation_status":"pending"}', 201)),
    );
    final repo = ContributionRepository(
      api: api,
      db: db,
      sessions: _Session(),
      connectivity: const Stream.empty(),
    );
    final photos = PhotoUploadService(
      api: api,
      sessions: _Session(),
      contributions: repo,
      db: db,
      connectivity: const Stream.empty(),
      storageDir: () async => '${tempDir.path}/stored',
    );
    addTearDown(() async {
      photos.dispose();
      repo.dispose();
      await db.close();
    });

    await tester.runAsync(() async {
      await repo.start();
      await photos.start();
      final d = await db.database;
      final now = DateTime.utc(2026, 12, 25, 3).millisecondsSinceEpoch;
      await d.insert('evidence_photos', {
        'id': 'p1',
        'report_event_id': 'ev-1',
        'report_id': 'rep-1',
        'local_path': sampleFile.path,
        'mime_type': 'image/jpeg',
        'idempotency_key': 'k1',
        'status': 'pending_review',
        'photo_no': 1,
        'error_message': null,
        'created_at': now,
        'updated_at': now,
      });
      await d.insert('evidence_photos', {
        'id': 'p2',
        'report_event_id': 'ev-1',
        'report_id': 'rep-1',
        'local_path': sampleFile.path,
        'mime_type': 'image/jpeg',
        'idempotency_key': 'k2',
        'status': 'failed',
        'photo_no': null,
        'error_message': 'NETWORK_ERROR',
        'created_at': now + 1,
        'updated_at': now + 1,
      });
      await photos.refresh();
    });

    await tester.pumpWidget(MaterialApp(
      home: EvidencePhotoScreen(
        reportEventId: 'ev-1',
        reportId: 'rep-1',
        hazardType: HazardType.pothole,
        submittedAt: DateTime.utc(2026, 12, 25, 3),
        photoService: photos,
        pickerGateway: _FakePicker(sampleFile.path),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Ảnh (2/5)'), findsOneWidget);
    expect(find.text('Chờ duyệt'), findsOneWidget);
    expect(find.text('Lỗi · Thử lại'), findsOneWidget);
    expect(find.text('Chụp thêm'), findsOneWidget);
    expect(find.text('Chỉ chụp khi đã dừng xe an toàn.'), findsOneWidget);

    await tester.tap(find.text('Lỗi · Thử lại'));
    await _waitUntil(
      tester,
      () => photos.allPhotos.length == 2 && photos.allPhotos.every((p) => p.status == EvidencePhotoStatus.pendingReview),
    );
    await tester.pumpAndSettle();
    expect(find.text('Chờ duyệt'), findsNWidgets(2));
  });

  testWidgets('camera denied view opens settings or picks from gallery', (tester) async {
    _viewport(tester);
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final api = StreetEyeApi(
      baseUrl: 'https://api.test',
      client: MockClient((_) async => http.Response('{"report_id":"rep-1","photo_no":1,"moderation_status":"pending"}', 201)),
    );
    final repo = ContributionRepository(
      api: api,
      db: db,
      sessions: _Session(),
      connectivity: const Stream.empty(),
    );
    final photos = PhotoUploadService(
      api: api,
      sessions: _Session(),
      contributions: repo,
      db: db,
      connectivity: const Stream.empty(),
      storageDir: () async => '${tempDir.path}/stored',
    );
    final perm = _FakeCameraPerm();
    addTearDown(() async {
      photos.dispose();
      repo.dispose();
      await db.close();
    });

    await tester.runAsync(() async {
      await repo.start();
      await photos.start();
    });

    await tester.pumpWidget(MaterialApp(
      home: EvidencePhotoScreen(
        reportEventId: 'ev-1',
        reportId: 'rep-1',
        hazardType: HazardType.pothole,
        submittedAt: DateTime.utc(2026, 12, 25, 3),
        photoService: photos,
        permissionGateway: perm,
        pickerGateway: _FakePicker(sampleFile.path),
        initialCameraDenied: true,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Chưa có quyền dùng camera'), findsOneWidget);
    expect(find.text('Bỏ qua, không thêm ảnh'), findsOneWidget);

    await tester.tap(find.text('Mở Cài đặt'));
    await tester.pump();
    expect(perm.settingsOpened, 1);

    await tester.tap(find.text('Chọn ảnh từ thư viện'));
    await _waitUntil(tester, () => photos.allPhotos.length == 1);
    await tester.pumpAndSettle();

    expect(find.text('Chưa có quyền dùng camera'), findsNothing);
    expect(find.text('Ảnh (1/5)'), findsOneWidget);
  });
}
