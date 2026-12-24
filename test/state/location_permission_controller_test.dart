import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:streeteye_test/state/location_permission_controller.dart';

class _FakePermissionGateway implements LocationPermissionGateway {
  PermissionStatus checkResult = PermissionStatus.denied;
  PermissionStatus requestResult = PermissionStatus.denied;
  PermissionStatus notificationResult = PermissionStatus.granted;
  bool serviceEnabled = true;
  int notificationRequestCount = 0;
  int openSettingsCount = 0;

  @override
  Future<PermissionStatus> checkLocationWhenInUse() async => checkResult;

  @override
  Future<PermissionStatus> requestLocationWhenInUse() async => requestResult;

  @override
  Future<PermissionStatus> requestNotificationIfNeeded() async {
    notificationRequestCount++;
    return notificationResult;
  }

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<bool> openSystemAppSettings() async {
    openSettingsCount++;
    return true;
  }
}

void main() {
  group('LocationPermissionController (Android 13)', () {
    test('Handles temporary denial cleanly', () async {
      final gateway = _FakePermissionGateway()
        ..requestResult = PermissionStatus.denied;
      final controller = LocationPermissionController(gateway: gateway);
      addTearDown(controller.dispose);

      final phase = await controller.requestForNavigation();
      expect(phase, LocationPermissionPhase.deniedTemporarily);
      expect(controller.isDeniedTemporarily, isTrue);
      expect(controller.isGranted, isFalse);
      expect(gateway.notificationRequestCount, 0);
    });

    test('Handles permanent denial and delegates opening Android system settings', () async {
      final gateway = _FakePermissionGateway()
        ..requestResult = PermissionStatus.permanentlyDenied;
      final controller = LocationPermissionController(gateway: gateway);
      addTearDown(controller.dispose);

      final phase = await controller.requestForNavigation();
      expect(phase, LocationPermissionPhase.permanentlyDenied);
      expect(controller.isPermanentlyDenied, isTrue);

      final opened = await controller.openSettings();
      expect(opened, isTrue);
      expect(gateway.openSettingsCount, 1);
    });

    test('Reports serviceDisabled when Android GPS is turned off', () async {
      final gateway = _FakePermissionGateway()..serviceEnabled = false;
      final controller = LocationPermissionController(gateway: gateway);
      addTearDown(controller.dispose);

      final phase = await controller.checkStatus();
      expect(phase, LocationPermissionPhase.serviceDisabled);
      expect(controller.isServiceDisabled, isTrue);
    });

    test('Grants navigation permission and requests Android 13 notification permission', () async {
      final gateway = _FakePermissionGateway()
        ..requestResult = PermissionStatus.granted
        ..notificationResult = PermissionStatus.denied;
      final controller = LocationPermissionController(gateway: gateway);
      addTearDown(controller.dispose);

      final phase = await controller.requestForNavigation();
      expect(phase, LocationPermissionPhase.granted);
      expect(controller.isGranted, isTrue);
      expect(gateway.notificationRequestCount, 1);
      expect(controller.notificationsGranted, isFalse);
    });
  });
}
