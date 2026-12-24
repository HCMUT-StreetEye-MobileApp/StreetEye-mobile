import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streeteye_test/components/p2/hazard_verification_bar.dart';
import 'package:streeteye_test/components/p2/quick_flag_sheet.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/radar/radar_models.dart';
import 'package:streeteye_test/theme/streeteye_theme.dart';

void main() {
  group('QuickFlagSheet (TASK-07 starter)', () {
    testWidgets('Selecting Ngập nước returns chosen flood result and payload matches schema', (tester) async {
      QuickFlagResult? captured;
      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: QuickFlagSheet(
              accuracyM: 8,
              onSubmit: (res) => captured = res,
              onCancel: () {},
            ),
          ),
        ),
      );

      await tester.tap(find.text('Ngập nước'));
      await tester.pump();

      expect(captured, isNotNull);
      expect(captured!.hazardType, HazardType.flood);
      expect(captured!.timedOut, isFalse);

      final item = Contribution.quickFlag(
        dataMode: 'demo',
        latitude: 10.77,
        longitude: 106.66,
        accuracyM: 8,
        headingDeg: 90,
        observedAt: DateTime.utc(2026, 12, 24, 6, 0),
        hazardType: captured!.hazardType,
      );
      final json = jsonDecode(item.payload) as Map<String, dynamic>;
      expect(json['source'], 'manual');
      expect(json['hazard_type'], 'flood');
      expect(json['classification_method'], 'chosen');
    });

    testWidgets('Expiring countdown auto-submits timeout unknown report', (tester) async {
      QuickFlagResult? captured;
      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: QuickFlagSheet(
              countdownDuration: const Duration(milliseconds: 500),
              onSubmit: (res) => captured = res,
              onCancel: () {},
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 600));
      expect(captured, isNotNull);
      expect(captured!.timedOut, isTrue);
      expect(captured!.hazardType, isNull);

      final item = Contribution.quickFlag(
        dataMode: 'demo',
        latitude: 10.77,
        longitude: 106.66,
        accuracyM: 12,
        headingDeg: 0,
        observedAt: DateTime.utc(2026, 12, 24, 6, 0),
        hazardType: captured!.hazardType,
      );
      final json = jsonDecode(item.payload) as Map<String, dynamic>;
      expect(json['source'], 'manual');
      expect(json['hazard_type'], 'unknown');
      expect(json['classification_method'], 'timeout');
    });

    testWidgets('Tapping Hủy cancels without submitting', (tester) async {
      var submitted = false;
      var cancelled = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: QuickFlagSheet(
              onSubmit: (_) => submitted = true,
              onCancel: () => cancelled = true,
            ),
          ),
        ),
      );

      await tester.tap(find.text('Hủy'));
      await tester.pump(const Duration(seconds: 5));
      expect(submitted, isFalse);
      expect(cancelled, isTrue);
    });
  });

  group('HazardVerificationBar (TASK-07 starter)', () {
    final sampleHazard = HazardPoint(
      id: 'haz-1',
      type: 'pothole',
      severity: 'high',
      lat: 10.77,
      lng: 106.66,
      alertEligible: true,
    );

    testWidgets('Tapping Vẫn còn / Đã hết emits matching VerificationResult', (tester) async {
      final results = <VerificationResult>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: HazardVerificationBar(
              hazard: sampleHazard,
              onRespond: results.add,
              onDismiss: () {},
            ),
          ),
        ),
      );

      await tester.tap(find.text('Vẫn còn'));
      await tester.pump();
      expect(results, [VerificationResult.stillPresent]);

      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: HazardVerificationBar(
              hazard: HazardPoint(
                id: 'haz-2',
                type: 'flood',
                severity: 'high',
                lat: 10.77,
                lng: 106.66,
                alertEligible: true,
              ),
              onRespond: results.add,
              onDismiss: () {},
            ),
          ),
        ),
      );

      await tester.tap(find.text('Đã hết'));
      await tester.pump();
      expect(results, [VerificationResult.stillPresent, VerificationResult.cleared]);
    });

    testWidgets('Timeout dismisses silently without calling onRespond', (tester) async {
      var responded = false;
      var dismissed = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: HazardVerificationBar(
              hazard: sampleHazard,
              countdownDuration: const Duration(milliseconds: 500),
              onRespond: (_) => responded = true,
              onDismiss: () => dismissed = true,
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 600));
      expect(responded, isFalse);
      expect(dismissed, isTrue);
    });
  });
}
