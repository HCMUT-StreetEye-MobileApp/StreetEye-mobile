import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import 'package:streeteye_test/services/photos/photo_upload_service.dart';
import '../../helpers/temp_database.dart';

class _FixedSession implements SessionProvider {
  _FixedSession([this.session = const ApiSession(userId: 'u1', accessToken: 'tok')]);

  ApiSession? session;
  bool offline = false;

  @override
  Future<ApiSession?> current({bool refresh = false}) async =>
      offline ? throw const SessionUnavailableException() : session;
}

/// Minimal valid JPEG bytes (magic header FF D8 FF E0).
Uint8List _jpegBytes() => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46]);

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('streeteye_photo_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<File> writeFile(String name, Uint8List bytes) async {
    final file = File('${tempDir.path}/$name');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  test('waits for parent receipt, uploads once online, and reuses Idempotency-Key on retry', () async {
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final connController = StreamController<List<ConnectivityResult>>.broadcast();
    var reportOnline = false;
    var photoAttempts = 0;
    final seenPhotoKeys = <String>[];
    final seenContentTypes = <String>[];
    final seenPhotoPaths = <String>[];

    final reportClient = MockClient((req) async {
      if (!reportOnline) throw const SocketException('offline');
      final body = jsonDecode(req.body) as Map;
      final id = body['client_event_id'] as String;
      return http.Response(
        jsonEncode({
          'report_id': 'rep-123',
          'client_event_id': id,
          'accepted': true,
          'eligibility': 'needs_review',
          'reason_codes': ['NEEDS_REVIEW'],
          'eligible_for_alert': false,
        }),
        201,
      );
    });

    final photoClient = MockClient((req) async {
      photoAttempts++;
      seenPhotoKeys.add(req.headers['idempotency-key'] ?? req.headers['Idempotency-Key'] ?? '');
      seenContentTypes.add(req.headers['content-type'] ?? req.headers['Content-Type'] ?? '');
      seenPhotoPaths.add(req.url.path);
      if (photoAttempts == 1) {
        throw const SocketException('offline during photo upload');
      }
      return http.Response(
        jsonEncode({
          'report_id': 'rep-123',
          'photo_no': 1,
          'moderation_status': 'pending',
        }),
        201,
      );
    });

    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: reportClient),
      db: db,
      sessions: _FixedSession(),
      connectivity: const Stream.empty(),
    );
    final photos = PhotoUploadService(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: photoClient),
      sessions: _FixedSession(),
      contributions: repo,
      db: db,
      connectivity: connController.stream,
      storageDir: () async => '${tempDir.path}/stored',
    );
    addTearDown(() async {
      photos.dispose();
      repo.dispose();
      await connController.close();
      await db.close();
    });

    await repo.start();
    await photos.start();

    final reportItem = Contribution.quickFlag(
      id: 'ev-report-1',
      dataMode: 'demo',
      latitude: 10.77,
      longitude: 106.66,
      accuracyM: 6,
      headingDeg: null,
      observedAt: DateTime.utc(2026, 12, 25, 3),
      hazardType: HazardType.pothole,
    );
    await repo.enqueue(reportItem);

    final sampleFile = await writeFile('sample.jpg', _jpegBytes());
    final added = await photos.addPhotoFile(
      reportEventId: 'ev-report-1',
      sourcePath: sampleFile.path,
    );
    expect(added.isSuccess, isTrue);
    await photos.idle;
    // Parent report has no receipt yet so no upload request was made.
    expect(photoAttempts, 0);
    expect(photos.allPhotos.single.status, EvidencePhotoStatus.queued);
    expect(photos.holdOf(photos.allPhotos.single), PhotoHold.reportNotSent);

    // Report comes online and gets receipt -> photo attempts upload and hits offline failure.
    reportOnline = true;
    await repo.flush();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await photos.idle;
    expect(photoAttempts, 1);
    expect(photos.allPhotos.single.status, EvidencePhotoStatus.failed);
    expect(photos.allPhotos.single.reportId, 'rep-123');
    expect(seenPhotoPaths.single, '/api/v1/reports/rep-123/photos');
    expect(seenContentTypes.single, 'image/jpeg');

    // Connectivity returns -> automatically retries with the exact same Idempotency-Key.
    connController.add([ConnectivityResult.wifi]);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await photos.idle;

    expect(photoAttempts, 2);
    expect(seenPhotoKeys[0], isNotEmpty);
    expect(seenPhotoKeys[1], seenPhotoKeys[0]);
    expect(photos.allPhotos.single.status, EvidencePhotoStatus.pendingReview);
    expect(photos.allPhotos.single.photoNo, 1);
  });

  test('validates file size, type, and 5-photo limit', () async {
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 500))),
      db: db,
      sessions: _FixedSession(),
      connectivity: const Stream.empty(),
    );
    final photos = PhotoUploadService(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 500))),
      sessions: _FixedSession(),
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

    await repo.start();
    await photos.start();

    final big = await writeFile('big.jpg', Uint8List(PhotoUploadService.maxPhotoBytes + 1));
    final bigRes = await photos.addPhotoFile(reportEventId: 'r1', sourcePath: big.path);
    expect(bigRes.failure, PhotoAddFailure.fileTooLarge);

    final bad = await writeFile('notes.txt', Uint8List.fromList(utf8.encode('hello')));
    final badRes = await photos.addPhotoFile(reportEventId: 'r1', sourcePath: bad.path);
    expect(badRes.failure, PhotoAddFailure.unsupportedType);

    final ok = await writeFile('ok.jpg', _jpegBytes());
    for (var i = 0; i < 5; i++) {
      final res = await photos.addPhotoFile(reportEventId: 'r1', sourcePath: ok.path);
      expect(res.isSuccess, isTrue);
    }
    final sixth = await photos.addPhotoFile(reportEventId: 'r1', sourcePath: ok.path);
    expect(sixth.failure, PhotoAddFailure.limitReached);
  });

  test('does not upload account A photo under account B after switching accounts', () async {
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final connController = StreamController<List<ConnectivityResult>>.broadcast();
    final session = _FixedSession(const ApiSession(userId: 'user-a', accessToken: 'tok-a'));
    final seenAuthHeaders = <String>[];
    final seenKeys = <String>[];
    var failFirst = true;

    final photoClient = MockClient((req) async {
      seenAuthHeaders.add(req.headers['authorization'] ?? req.headers['Authorization'] ?? '');
      seenKeys.add(req.headers['idempotency-key'] ?? req.headers['Idempotency-Key'] ?? '');
      if (failFirst) {
        failFirst = false;
        throw const SocketException('offline');
      }
      return http.Response(
        jsonEncode({'report_id': 'rep-a', 'photo_no': 1, 'moderation_status': 'pending'}),
        201,
      );
    });

    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 500))),
      db: db,
      sessions: session,
      connectivity: const Stream.empty(),
    );
    final photos = PhotoUploadService(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: photoClient),
      sessions: session,
      contributions: repo,
      db: db,
      connectivity: connController.stream,
      storageDir: () async => '${tempDir.path}/stored',
    );
    addTearDown(() async {
      photos.dispose();
      repo.dispose();
      await connController.close();
      await db.close();
    });

    await repo.start();
    await photos.start();

    final sampleFile = await writeFile('owner.jpg', _jpegBytes());
    final added = await photos.addPhotoFile(
      reportEventId: 'ev-a',
      reportId: 'rep-a',
      sourcePath: sampleFile.path,
    );
    expect(added.record?.owner, 'user-a');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await photos.idle;
    expect(seenAuthHeaders, ['Bearer tok-a']);
    expect(photos.allPhotos.single.status, EvidencePhotoStatus.failed);

    // Switch to account B: neither flush, connectivity recovery, nor retryPhoto may send with tok-b.
    session.session = const ApiSession(userId: 'user-b', accessToken: 'tok-b');
    await photos.flush();
    connController.add([ConnectivityResult.wifi]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await photos.idle;
    await photos.retryPhoto(added.record!.id);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await photos.idle;

    expect(seenAuthHeaders, ['Bearer tok-a']);
    expect(photos.allPhotos.single.status, EvidencePhotoStatus.queued);
    expect(photos.holdOf(photos.allPhotos.single, currentUserId: 'user-b'), PhotoHold.otherAccount);
    expect(photos.holdOf(photos.allPhotos.single, currentUserId: 'user-a'), isNull);

    // Switching back to account A uploads with the exact same Idempotency-Key.
    session.session = const ApiSession(userId: 'user-a', accessToken: 'tok-a');
    await photos.flush();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await photos.idle;

    expect(seenAuthHeaders, ['Bearer tok-a', 'Bearer tok-a']);
    expect(seenKeys[1], seenKeys[0]);
    expect(photos.allPhotos.single.status, EvidencePhotoStatus.pendingReview);
  });

  test('keeps photos queued while the sign-in server is out of reach', () async {
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final session = _FixedSession()..offline = true;
    var uploads = 0;
    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 422))),
      db: db,
      sessions: _FixedSession(),
      connectivity: const Stream.empty(),
    );
    final photos = PhotoUploadService(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async {
        uploads++;
        return http.Response(
            jsonEncode({'report_id': 'rep-1', 'photo_no': 1, 'moderation_status': 'pending'}), 201);
      })),
      sessions: session,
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
    await repo.start();
    await photos.start();

    final file = await writeFile('offline.jpg', _jpegBytes());
    await photos.addPhotoFile(reportEventId: 'ev-1', reportId: 'rep-1', sourcePath: file.path);
    await photos.idle;
    expect(photos.allPhotos.single.status, EvidencePhotoStatus.queued);
    expect(photos.nextRetryAt, isNotNull);

    session.offline = false;
    await photos.flush();
    expect(uploads, 1);
    expect(photos.allPhotos.single.status, EvidencePhotoStatus.pendingReview);

    // A refused report leaves its photo with nowhere to go.
    await repo.enqueue(Contribution.quickFlag(
      id: 'ev-refused',
      dataMode: 'demo',
      latitude: 10.77,
      longitude: 106.66,
      accuracyM: 6,
      headingDeg: null,
      observedAt: DateTime.utc(2026, 12, 25, 3),
      hazardType: HazardType.flood,
    ));
    await photos.addPhotoFile(reportEventId: 'ev-refused', sourcePath: file.path);
    await photos.idle;
    expect(photos.holdOf(photos.allPhotos.last), PhotoHold.reportNotAccepted);
    expect(uploads, 1);
  });

  test('automatically schedules retry after HTTP 503 without connectivity change', () async {
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    var attempts = 0;

    final photoClient = MockClient((req) async {
      attempts++;
      if (attempts == 1) {
        return http.Response(
          jsonEncode({'error': {'code': 'SERVICE_UNAVAILABLE'}}),
          503,
        );
      }
      return http.Response(
        jsonEncode({'report_id': 'rep-503', 'photo_no': 1, 'moderation_status': 'pending'}),
        201,
      );
    });

    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 500))),
      db: db,
      sessions: _FixedSession(),
      connectivity: const Stream.empty(),
    );
    final photos = PhotoUploadService(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: photoClient),
      sessions: _FixedSession(),
      contributions: repo,
      db: db,
      connectivity: const Stream.empty(),
      storageDir: () async => '${tempDir.path}/stored',
      retryDelays: const [Duration(milliseconds: 40)],
    );
    addTearDown(() async {
      photos.dispose();
      repo.dispose();
      await db.close();
    });

    await repo.start();
    await photos.start();

    final sampleFile = await writeFile('retry503.jpg', _jpegBytes());
    await photos.addPhotoFile(
      reportEventId: 'ev-503',
      reportId: 'rep-503',
      sourcePath: sampleFile.path,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await photos.idle;
    expect(attempts, 1);
    expect(photos.allPhotos.single.status, EvidencePhotoStatus.failed);
    expect(photos.allPhotos.single.errorMessage, PhotoUploadService.serverBusyCode);
    expect(photos.nextRetryAt, isNotNull);

    // Wait for automatic retry timer (no connectivity event, no manual retryPhoto).
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await photos.idle;
    expect(attempts, 2);
    expect(photos.allPhotos.single.status, EvidencePhotoStatus.pendingReview);
    expect(photos.allPhotos.single.photoNo, 1);
  });
}
