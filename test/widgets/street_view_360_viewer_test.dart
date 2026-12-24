import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streeteye_test/components/navigation/street_view_360_viewer.dart';
import 'package:streeteye_test/models/p1_landmark_models.dart';
import 'package:streeteye_test/theme/streeteye_theme.dart';

void main() {
  group('StreetView360Viewer', () {
    testWidgets('Shows 360° badge, updates compass heading on drag, resets, and expands fullscreen', (tester) async {
      var expanded = false;
      final panoImage = LandmarkImageInfo(
        imageId: 'kv-360-test',
        source: LandmarkImageSource.kartaview,
        url: 'asset://assets/images/landmark_petrolimex_q10.png',
        attribution: '© KartaView 360°',
        compassAngle: 0,
        isPanorama360: true,
        urlExpiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 220,
              child: StreetView360Viewer(
                image: panoImage,
                targetHeadingDeg: 90,
                height: 200,
                interactive: true,
                onExpandFullScreen: () => expanded = true,
              ),
            ),
          ),
        ),
      );

      // Let AssetImage decode in real async zone so _loading clears cleanly
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pump();

      expect(find.text('360°'), findsOneWidget);
      expect(find.text('Đ 90°'), findsOneWidget);
      expect(find.text('Kéo để xoay 360°'), findsOneWidget);

      // Drag left across the panorama to rotate heading clockwise
      await tester.drag(
        find.descendant(
          of: find.byType(StreetView360Viewer),
          matching: find.byType(GestureDetector),
        ).first,
        const Offset(-120, 0),
      );
      await tester.pumpAndSettle();

      expect(find.text('Đ 90°'), findsNothing);
      expect(find.text('Đặt lại hướng đi'), findsOneWidget);

      // Reset returns to initial approach heading
      await tester.tap(find.text('Đặt lại hướng đi'));
      await tester.pumpAndSettle();
      expect(find.text('Đ 90°'), findsOneWidget);

      // Fullscreen expand button callback
      await tester.tap(find.byIcon(Icons.fullscreen_rounded));
      expect(expanded, isTrue);
    });
  });
}
