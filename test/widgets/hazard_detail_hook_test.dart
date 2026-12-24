import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/components/map/hazard_detail_sheet.dart';
import 'package:streeteye_test/components/map/hazard_pin_widget.dart';
import 'package:streeteye_test/components/map/streeteye_map_view.dart';
import 'package:streeteye_test/models/p1_hazard_models.dart';
import 'package:streeteye_test/models/p1_route_models.dart';

EnrichedHazard _hazard(String id, HazardCategory category,
    {double lat = 10.772, double lng = 106.657, String? roadRef}) {
  return EnrichedHazard(
    id: id,
    category: category,
    severity: 'high',
    location: GeoPoint(latitude: lat, longitude: lng),
    alertEligible: true,
    status: 'active',
    roadRef: roadRef,
  );
}

void main() {
  const center = GeoPoint(latitude: 10.772, longitude: 106.657);

  testWidgets('map falls back to default detail sheet when onHazardTap is null',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StreetEyeMapView(
            tileUrlTemplate: 'https://unused/{z}/{x}/{y}.png',
            initialCenter: center,
            initialZoom: 17,
            hazards: [
              _hazard('hz-1', HazardCategory.pothole, roadRef: 'Lý Thường Kiệt'),
            ],
            disableNetworkTiles: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(HazardMapPin));
    await tester.pumpAndSettle();

    expect(find.byType(HazardDetailSheet), findsOneWidget);
    expect(find.text('Lý Thường Kiệt'), findsOneWidget);
    expect(find.text('Đóng'), findsOneWidget);
  });

  testWidgets('map calls onHazardTap instead of default sheet for a single hazard',
      (tester) async {
    EnrichedHazard? tapped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StreetEyeMapView(
            tileUrlTemplate: 'https://unused/{z}/{x}/{y}.png',
            initialCenter: center,
            initialZoom: 17,
            hazards: [
              _hazard('hz-2', HazardCategory.flood, roadRef: '3 Tháng 2'),
            ],
            onHazardTap: (_, hazard) => tapped = hazard,
            disableNetworkTiles: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(HazardMapPin));
    await tester.pumpAndSettle();

    expect(tapped?.id, 'hz-2');
    expect(find.byType(HazardDetailSheet), findsNothing);
  });

  testWidgets('cluster sheet forwards tapped hazard to onHazardTap with live context',
      (tester) async {
    BuildContext? receivedContext;
    EnrichedHazard? tapped;
    final h1 = _hazard('hz-a', HazardCategory.pothole, roadRef: 'Tô Hiến Thành');
    final h2 = _hazard('hz-b', HazardCategory.roadwork,
        lat: 10.77201, lng: 106.65701, roadRef: 'Thành Thái');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StreetEyeMapView(
            tileUrlTemplate: 'https://unused/{z}/{x}/{y}.png',
            initialCenter: center,
            initialZoom: 14,
            hazards: [h1, h2],
            onHazardTap: (ctx, hazard) {
              receivedContext = ctx;
              tapped = hazard;
            },
            disableNetworkTiles: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(HazardMapPin));
    await tester.pumpAndSettle();
    expect(find.text('2 điểm nguy hiểm gần nhau'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('hz-b')));
    await tester.pumpAndSettle();

    expect(tapped?.id, 'hz-b');
    expect(receivedContext?.mounted, isTrue);
    expect(find.byType(HazardDetailSheet), findsNothing);
  });
}
