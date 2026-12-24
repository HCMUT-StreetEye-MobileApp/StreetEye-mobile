import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

/// Location permission state tailored for Android 13 (API 33) UX flows.
enum LocationPermissionPhase {
  unknown,
  checking,
  granted,
  deniedTemporarily,
  permanentlyDenied,
  serviceDisabled,
}

/// Gateway abstraction so Android 13 permission logic is 100% unit-testable.
abstract interface class LocationPermissionGateway {
  Future<PermissionStatus> checkLocationWhenInUse();
  Future<PermissionStatus> requestLocationWhenInUse();
  Future<PermissionStatus> requestNotificationIfNeeded();
  Future<bool> isLocationServiceEnabled();
  Future<bool> openSystemAppSettings();
}

/// Real implementation backed by `permission_handler`.
/// On Flutter Web preview, returns granted so reviewers can inspect all flows.
class DeviceLocationPermissionGateway implements LocationPermissionGateway {
  const DeviceLocationPermissionGateway();

  @override
  Future<PermissionStatus> checkLocationWhenInUse() async =>
      kIsWeb ? PermissionStatus.granted : Permission.locationWhenInUse.status;

  @override
  Future<PermissionStatus> requestLocationWhenInUse() async =>
      kIsWeb ? PermissionStatus.granted : Permission.locationWhenInUse.request();

  @override
  Future<PermissionStatus> requestNotificationIfNeeded() async {
    if (kIsWeb) return PermissionStatus.granted;
    // Android 13 (API 33) requires POST_NOTIFICATIONS for GPS foreground service notification.
    final status = await Permission.notification.status;
    if (status.isGranted) return status;
    return Permission.notification.request();
  }

  @override
  Future<bool> isLocationServiceEnabled() async => kIsWeb
      ? true
      : (await Permission.locationWhenInUse.serviceStatus) ==
          ServiceStatus.enabled;

  @override
  Future<bool> openSystemAppSettings() async =>
      kIsWeb ? false : openAppSettings();
}

/// Manages Android 13 location + notification permissions with clean denial handling.
class LocationPermissionController extends ChangeNotifier {
  LocationPermissionController({LocationPermissionGateway? gateway})
      : _gateway = gateway ?? const DeviceLocationPermissionGateway();

  final LocationPermissionGateway _gateway;

  LocationPermissionPhase _phase = LocationPermissionPhase.unknown;
  bool _notificationsGranted = true;
  bool _disposed = false;

  LocationPermissionPhase get phase => _phase;
  bool get isGranted => _phase == LocationPermissionPhase.granted;
  bool get isPermanentlyDenied =>
      _phase == LocationPermissionPhase.permanentlyDenied;
  bool get isDeniedTemporarily =>
      _phase == LocationPermissionPhase.deniedTemporarily;
  bool get isServiceDisabled =>
      _phase == LocationPermissionPhase.serviceDisabled;
  bool get notificationsGranted => _notificationsGranted;

  Future<LocationPermissionPhase> checkStatus() async {
    _setPhase(LocationPermissionPhase.checking);
    final serviceEnabled = await _gateway.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return _setPhase(LocationPermissionPhase.serviceDisabled);
    }
    final status = await _gateway.checkLocationWhenInUse();
    return _setPhase(_mapStatus(status));
  }

  /// Requests location permission (and Android 13 notification permission for foreground GPS).
  Future<LocationPermissionPhase> requestForNavigation() async {
    _setPhase(LocationPermissionPhase.checking);
    final serviceEnabled = await _gateway.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return _setPhase(LocationPermissionPhase.serviceDisabled);
    }

    final status = await _gateway.requestLocationWhenInUse();
    final mapped = _mapStatus(status);
    if (mapped == LocationPermissionPhase.granted) {
      final notif = await _gateway.requestNotificationIfNeeded();
      _notificationsGranted = notif.isGranted;
    }
    return _setPhase(mapped);
  }

  Future<bool> openSettings() => _gateway.openSystemAppSettings();

  LocationPermissionPhase _mapStatus(PermissionStatus status) {
    if (status.isGranted || status.isLimited) {
      return LocationPermissionPhase.granted;
    }
    if (status.isPermanentlyDenied || status.isRestricted) {
      return LocationPermissionPhase.permanentlyDenied;
    }
    return LocationPermissionPhase.deniedTemporarily;
  }

  LocationPermissionPhase _setPhase(LocationPermissionPhase next) {
    _phase = next;
    if (!_disposed) notifyListeners();
    return next;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
