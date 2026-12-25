import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../../components/report/report_receipt.dart';
import '../auth/api_session.dart';
import '../contributions/contribution.dart';
import '../contributions/contribution_repository.dart';
import '../offline/local_db.dart';
import '../offline/streeteye_api.dart';

/// Upload lifecycle stored in the `evidence_photos` table.
enum EvidencePhotoStatus {
  queued('queued'),
  uploading('uploading'),
  pendingReview('pending_review'),
  failed('failed');

  const EvidencePhotoStatus(this.dbValue);
  final String dbValue;

  static EvidencePhotoStatus fromDb(String? raw) {
    for (final value in values) {
      if (value.dbValue == raw) return value;
    }
    return EvidencePhotoStatus.queued;
  }
}

/// Persisted evidence photo record tied to a report's `client_event_id`.
class EvidencePhotoRecord {
  const EvidencePhotoRecord({
    required this.id,
    required this.reportEventId,
    required this.localPath,
    required this.mimeType,
    required this.idempotencyKey,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.reportId,
    this.owner,
    this.photoNo,
    this.errorMessage,
  });

  factory EvidencePhotoRecord.fromRow(Map<String, Object?> row) => EvidencePhotoRecord(
        id: row['id'] as String,
        reportEventId: row['report_event_id'] as String,
        reportId: row['report_id'] as String?,
        localPath: row['local_path'] as String,
        mimeType: row['mime_type'] as String,
        idempotencyKey: row['idempotency_key'] as String,
        owner: row['owner'] as String?,
        status: EvidencePhotoStatus.fromDb(row['status'] as String?),
        photoNo: row['photo_no'] as int?,
        errorMessage: row['error_message'] as String?,
        createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int, isUtc: true),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int, isUtc: true),
      );

  final String id;
  final String reportEventId;
  final String? reportId;
  final String localPath;
  final String mimeType;
  final String idempotencyKey;

  /// Account that owns this photo / parent report. Never uploaded under a different user.
  final String? owner;
  final EvidencePhotoStatus status;
  final int? photoNo;
  final String? errorMessage;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isRetryableFailure =>
      status == EvidencePhotoStatus.failed &&
      (errorMessage == PhotoUploadService.networkErrorCode ||
          errorMessage == PhotoUploadService.serverBusyCode ||
          errorMessage == PhotoUploadService.authErrorCode);

  Map<String, Object?> toRow() => {
        'id': id,
        'report_event_id': reportEventId,
        'report_id': reportId,
        'local_path': localPath,
        'mime_type': mimeType,
        'idempotency_key': idempotencyKey,
        'owner': owner,
        'status': status.dbValue,
        'photo_no': photoNo,
        'error_message': errorMessage,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };
}

/// Why a queued photo is not being uploaded, apart from the connection.
enum PhotoHold {
  /// Its report is still in the outbox and goes first.
  reportNotSent,

  /// The server refused its report, so the photo has nowhere to go.
  reportNotAccepted,

  /// It belongs to another account than the one signed in now.
  otherAccount,
}

/// Result of attempting to add a local image file to the upload queue.
enum PhotoAddFailure { limitReached, fileTooLarge, unsupportedType, missingFile }

class PhotoAddResult {
  const PhotoAddResult.ok(this.record) : failure = null;
  const PhotoAddResult.error(this.failure) : record = null;

  final EvidencePhotoRecord? record;
  final PhotoAddFailure? failure;

  bool get isSuccess => record != null;
}

/// Durable queue for evidence photos uploaded via `POST /api/v1/reports/{id}/photos`.
///
/// - Persists each photo with a generated UUID `Idempotency-Key` BEFORE uploading.
/// - Waits until the parent report has a valid server receipt (`report_id`).
/// - Tracks `owner` so a photo belonging to account A is never sent under account B.
/// - Reuses the exact same `Idempotency-Key` on every retry.
/// - Schedules backoff retries (respecting `Retry-After`) on 5xx/408/429 and network errors.
class PhotoUploadService extends ChangeNotifier {
  PhotoUploadService({
    required this.api,
    required this.sessions,
    required this.contributions,
    LocalDb? db,
    this._connectivity,
    this._storageDir,
    this.retryDelays = defaultRetryDelays,
    DateTime Function()? now,
  })  : _db = db ?? LocalDb.instance,
        _now = now ?? DateTime.now;

  static const maxPhotosPerReport = 5;
  static const maxPhotoBytes = 2 * 1024 * 1024;
  static const networkErrorCode = 'NETWORK_ERROR';
  static const serverBusyCode = 'SERVER_BUSY';
  static const authErrorCode = 'AUTH_REQUIRED';

  static const defaultRetryDelays = [
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  final StreetEyeApi api;
  final SessionProvider sessions;
  final ContributionRepository contributions;
  final LocalDb _db;
  final Stream<List<ConnectivityResult>>? _connectivity;
  final Future<String> Function()? _storageDir;
  final List<Duration> retryDelays;
  final DateTime Function() _now;

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _retryTimer;
  DateTime? _nextRetryAt;
  int _failures = 0;
  List<EvidencePhotoRecord> _photos = const [];
  Future<void>? _flushing;
  bool _flushAgain = false;
  bool _started = false;
  bool _disposed = false;

  List<EvidencePhotoRecord> get allPhotos => _photos;

  DateTime? get nextRetryAt => _nextRetryAt;

  int get queuedCount =>
      _photos.where((p) => p.status == EvidencePhotoStatus.queued || p.status == EvidencePhotoStatus.uploading).length;

  int get failedCount => _photos.where((p) => p.status == EvidencePhotoStatus.failed).length;

  List<EvidencePhotoRecord> photosForReport(String reportEventId) =>
      _photos.where((p) => p.reportEventId == reportEventId).toList(growable: false);

  /// Null when nothing but the connection keeps [photo] from being uploaded.
  PhotoHold? holdOf(EvidencePhotoRecord photo, {String? currentUserId}) {
    if (photo.status != EvidencePhotoStatus.queued) return null;
    final report = findOutboxItem(contributions, photo.reportEventId);
    final owner = photo.owner ?? report?.owner;
    if (owner != null && currentUserId != null && owner != currentUserId) {
      return PhotoHold.otherAccount;
    }
    if ((photo.reportId ?? _resolveReportId(photo.reportEventId)) != null) return null;
    return report?.status == OutboxStatus.queued
        ? PhotoHold.reportNotSent
        : PhotoHold.reportNotAccepted;
  }

  /// Loads persisted rows, resets interrupted uploads to `queued`, and listens
  /// for report receipts and connectivity recovery.
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    final db = await _db.database;
    await db.update(
      'evidence_photos',
      {'status': EvidencePhotoStatus.queued.dbValue, 'updated_at': _now().millisecondsSinceEpoch},
      where: 'status = ?',
      whereArgs: [EvidencePhotoStatus.uploading.dbValue],
    );
    contributions.addListener(_onContributionsChanged);
    _connSub = (_connectivity ?? Connectivity().onConnectivityChanged).listen((results) {
      if (!results.contains(ConnectivityResult.none)) {
        unawaited(_retryRecoverableAndFlush());
      }
    });
    await refresh();
    unawaited(flush());
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final db = await _db.database;
    final rows = await db.query('evidence_photos', orderBy: 'created_at ASC, id ASC');
    if (_disposed) return;
    _photos = rows.map(EvidencePhotoRecord.fromRow).toList(growable: false);
    notifyListeners();
  }

  /// Copies [sourcePath] into persistent storage, saves a queued row, and starts upload.
  Future<PhotoAddResult> addPhotoFile({
    required String reportEventId,
    required String sourcePath,
    String? reportId,
  }) async {
    final existing = _photos.where((p) => p.reportEventId == reportEventId).length;
    if (existing >= maxPhotosPerReport) {
      return const PhotoAddResult.error(PhotoAddFailure.limitReached);
    }
    final source = File(sourcePath);
    if (!await source.exists()) {
      return const PhotoAddResult.error(PhotoAddFailure.missingFile);
    }
    final bytes = await source.readAsBytes();
    if (bytes.isEmpty) {
      return const PhotoAddResult.error(PhotoAddFailure.missingFile);
    }
    if (bytes.length > maxPhotoBytes) {
      return const PhotoAddResult.error(PhotoAddFailure.fileTooLarge);
    }
    final mime = detectImageMimeType(bytes, pathHint: sourcePath);
    if (mime == null) {
      return const PhotoAddResult.error(PhotoAddFailure.unsupportedType);
    }

    final id = newEventId();
    final key = newEventId();
    final dirPath = _storageDir != null
        ? await _storageDir()
        : '${await getDatabasesPath()}${Platform.pathSeparator}evidence_photos';
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final targetPath = '$dirPath${Platform.pathSeparator}$id.${_extensionForMime(mime)}';
    await File(targetPath).writeAsBytes(bytes, flush: true);

    final parentItem = findOutboxItem(contributions, reportEventId);
    final owner = parentItem?.owner ?? (await _sessionOrNull())?.userId;
    final now = _now().toUtc();
    final record = EvidencePhotoRecord(
      id: id,
      reportEventId: reportEventId,
      reportId: reportId ?? _resolveReportId(reportEventId),
      localPath: targetPath,
      mimeType: mime,
      idempotencyKey: key,
      owner: owner,
      status: EvidencePhotoStatus.queued,
      createdAt: now,
      updatedAt: now,
    );

    final db = await _db.database;
    await db.insert('evidence_photos', record.toRow(), conflictAlgorithm: ConflictAlgorithm.ignore);
    await refresh();
    unawaited(flush());
    return PhotoAddResult.ok(record);
  }

  /// Marks a failed photo as queued while preserving its original `Idempotency-Key`.
  Future<void> retryPhoto(String photoId) async {
    final db = await _db.database;
    await db.update(
      'evidence_photos',
      {
        'status': EvidencePhotoStatus.queued.dbValue,
        'error_message': null,
        'updated_at': _now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [photoId],
    );
    await refresh();
    unawaited(flush());
  }

  /// Attempts to upload all queued photos whose parent report has a valid receipt.
  Future<void> flush() {
    if (_disposed) return Future.value();
    final running = _flushing;
    if (running != null) {
      _flushAgain = true;
      return running;
    }
    final run = _flushing = _runFlush();
    return run;
  }

  /// Wait for an active flush without triggering a new one.
  Future<void> get idle => _flushing ?? Future.value();

  Future<ApiSession?> _sessionOrNull() async {
    try {
      return await sessions.current();
    } on SessionUnavailableException {
      return null;
    }
  }

  Future<void> _retryRecoverableAndFlush() async {
    if (_disposed) return;
    final session = await _sessionOrNull();
    final db = await _db.database;
    final recoverable = _photos.where((p) {
      if (!p.isRetryableFailure) return false;
      final expectedOwner = p.owner ?? findOutboxItem(contributions, p.reportEventId)?.owner;
      return session == null || expectedOwner == null || expectedOwner == session.userId;
    }).toList(growable: false);
    if (recoverable.isNotEmpty) {
      final nowMs = _now().millisecondsSinceEpoch;
      for (final photo in recoverable) {
        await db.update(
          'evidence_photos',
          {
            'status': EvidencePhotoStatus.queued.dbValue,
            'error_message': null,
            'updated_at': nowMs,
          },
          where: 'id = ?',
          whereArgs: [photo.id],
        );
      }
      await refresh();
    }
    await flush();
  }

  Future<void> _runFlush() async {
    try {
      do {
        _flushAgain = false;
        await _uploadQueued();
      } while (_flushAgain && !_disposed && _retryTimer == null);
    } on SessionUnavailableException {
      // Offline, not signed out: the photos stay queued.
      _scheduleRetry(null);
    } finally {
      _flushing = null;
    }
  }

  Future<void> _uploadQueued() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    _nextRetryAt = null;

    final db = await _db.database;
    final rows = await db.query(
      'evidence_photos',
      where: 'status = ?',
      whereArgs: [EvidencePhotoStatus.queued.dbValue],
      orderBy: 'created_at ASC, id ASC',
    );
    if (rows.isEmpty) return;

    var session = await sessions.current();

    for (final row in rows) {
      if (_disposed) return;
      final photo = EvidencePhotoRecord.fromRow(row);
      final reportId = photo.reportId ?? _resolveReportId(photo.reportEventId);
      if (reportId == null || reportId.isEmpty) {
        // Parent report has not received its server receipt yet.
        continue;
      }

      final parentOwner = findOutboxItem(contributions, photo.reportEventId)?.owner;
      final expectedOwner = photo.owner ?? parentOwner;
      if (session != null && expectedOwner != null && expectedOwner != session.userId) {
        // Never send account A's photo with account B's token.
        continue;
      }

      final file = File(photo.localPath);
      if (!await file.exists()) {
        await _updateStatus(db, photo.id, EvidencePhotoStatus.failed, errorMessage: 'MISSING_FILE');
        await refresh();
        continue;
      }
      final bytes = await file.readAsBytes();
      if (bytes.length > maxPhotoBytes) {
        await _updateStatus(db, photo.id, EvidencePhotoStatus.failed, errorMessage: 'FILE_TOO_LARGE');
        await refresh();
        continue;
      }

      session ??= await sessions.current();
      if (session == null) {
        await _updateStatus(
          db,
          photo.id,
          EvidencePhotoStatus.failed,
          reportId: reportId,
          errorMessage: authErrorCode,
        );
        await refresh();
        continue;
      }

      if (expectedOwner != null && expectedOwner != session.userId) {
        continue;
      }

      final activeOwner = expectedOwner ?? session.userId;
      // Record owner before the first request so switching accounts later cannot resend it.
      await _updateStatus(
        db,
        photo.id,
        EvidencePhotoStatus.uploading,
        reportId: reportId,
        owner: activeOwner,
      );
      await refresh();

      ContributionResponse response;
      try {
        response = await api.uploadReportPhoto(
          reportId: reportId,
          bytes: bytes,
          contentType: photo.mimeType,
          idempotencyKey: photo.idempotencyKey,
          accessToken: session.accessToken,
        );
        if (response.statusCode == 401) {
          final fresh = await sessions.current(refresh: true);
          if (fresh != null && fresh.userId == activeOwner) {
            session = fresh;
            response = await api.uploadReportPhoto(
              reportId: reportId,
              bytes: bytes,
              contentType: photo.mimeType,
              idempotencyKey: photo.idempotencyKey,
              accessToken: session.accessToken,
            );
          } else {
            await _updateStatus(
              db,
              photo.id,
              EvidencePhotoStatus.failed,
              reportId: reportId,
              owner: activeOwner,
              errorMessage: authErrorCode,
            );
            await refresh();
            return;
          }
        }
      } on Object {
        await _updateStatus(
          db,
          photo.id,
          EvidencePhotoStatus.failed,
          reportId: reportId,
          owner: activeOwner,
          errorMessage: networkErrorCode,
        );
        await refresh();
        _scheduleRetry(null);
        return;
      }

      if (response.accepted) {
        final parsed = PhotoUploadResponse.tryParse(response.body);
        if (parsed != null) {
          _failures = 0;
          await _updateStatus(
            db,
            photo.id,
            EvidencePhotoStatus.pendingReview,
            reportId: reportId,
            owner: activeOwner,
            photoNo: parsed.photoNo,
            errorMessage: null,
          );
        } else {
          await _updateStatus(
            db,
            photo.id,
            EvidencePhotoStatus.failed,
            reportId: reportId,
            owner: activeOwner,
            errorMessage: serverBusyCode,
          );
          await refresh();
          _scheduleRetry(response.retryAfter);
          return;
        }
      } else if (response.statusCode == 401) {
        await _updateStatus(
          db,
          photo.id,
          EvidencePhotoStatus.failed,
          reportId: reportId,
          owner: activeOwner,
          errorMessage: authErrorCode,
        );
      } else if (response.canRetry) {
        await _updateStatus(
          db,
          photo.id,
          EvidencePhotoStatus.failed,
          reportId: reportId,
          owner: activeOwner,
          errorMessage: serverBusyCode,
        );
        await refresh();
        _scheduleRetry(response.retryAfter);
        return;
      } else {
        await _updateStatus(
          db,
          photo.id,
          EvidencePhotoStatus.failed,
          reportId: reportId,
          owner: activeOwner,
          errorMessage: response.errorCode ?? 'HTTP ${response.statusCode}',
        );
      }
      await refresh();
    }
  }

  void _scheduleRetry(Duration? serverHint) {
    if (_disposed || retryDelays.isEmpty) return;
    final delay = serverHint ?? retryDelays[math.min(_failures, retryDelays.length - 1)];
    _failures++;
    _nextRetryAt = _now().add(delay);
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      _nextRetryAt = null;
      unawaited(_retryRecoverableAndFlush());
    });
  }

  Future<void> _updateStatus(
    Database db,
    String id,
    EvidencePhotoStatus status, {
    String? reportId,
    String? owner,
    int? photoNo,
    String? errorMessage,
  }) {
    final values = <String, Object?>{
      'status': status.dbValue,
      'updated_at': _now().millisecondsSinceEpoch,
      'error_message': errorMessage,
      'report_id': ?reportId,
      'owner': ?owner,
      'photo_no': ?photoNo,
    };
    return db.update('evidence_photos', values, where: 'id = ?', whereArgs: [id]);
  }

  String? _resolveReportId(String reportEventId) {
    final item = findOutboxItem(contributions, reportEventId);
    if (item == null || item.status != OutboxStatus.sent) return null;
    return ReportReceipt.tryParse(item.result, expectedClientEventId: reportEventId)?.reportId;
  }

  void _onContributionsChanged() {
    if (_disposed) return;
    final hasWaiting = _photos.any(
      (p) => p.status == EvidencePhotoStatus.queued && (p.reportId == null || p.reportId!.isEmpty),
    );
    if (hasWaiting) {
      unawaited(flush());
    }
  }

  /// Detects JPEG, PNG, or WebP from file magic bytes with an extension fallback.
  static String? detectImageMimeType(Uint8List bytes, {String? pathHint}) {
    if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 && // R
        bytes[1] == 0x49 && // I
        bytes[2] == 0x46 && // F
        bytes[3] == 0x46 && // F
        bytes[8] == 0x57 && // W
        bytes[9] == 0x45 && // E
        bytes[10] == 0x42 && // B
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    final lower = pathHint?.toLowerCase() ?? '';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return null;
  }

  static String _extensionForMime(String mime) => switch (mime) {
        'image/png' => 'png',
        'image/webp' => 'webp',
        _ => 'jpg',
      };

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    contributions.removeListener(_onContributionsChanged);
    unawaited(_connSub?.cancel());
    super.dispose();
  }
}
