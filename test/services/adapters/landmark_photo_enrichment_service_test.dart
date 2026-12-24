import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streeteye_test/models/p1_landmark_models.dart';
import 'package:streeteye_test/models/p1_route_models.dart';
import 'package:streeteye_test/services/adapters/landmark_photo_enrichment_service.dart';
import 'package:streeteye_test/services/adapters/route_planner_service.dart';

void main() {
  group('LandmarkPhotoEnrichmentService (KartaView 2.0)', () {
    PlannedRouteOption buildSampleRoute(List<RouteManeuver> maneuvers) =>
        PlannedRouteOption(
          id: 'r-test',
          routeRevision: 'r-test-1',
          label: 'Primary',
          summaryNote: 'Via Le Loi',
          distanceMeters: 1500,
          durationSeconds: 240,
          geometry: const [
            GeoPoint(latitude: 10.7720, longitude: 106.6970),
            GeoPoint(latitude: 10.7730, longitude: 106.6990),
          ],
          maneuvers: maneuvers,
          originLabel: 'A',
          destination: StreetEyePilotData.presets.first,
        );

    test('buildCdnUrl base64url-encodes raw storage URL without padding', () {
      const raw =
          'https://storage13.openstreetcam.org/files/photo/2025/3/28/lth/10733065_bdfb5_67e6d5aee36d8.jpg';
      final cdn = LandmarkPhotoEnrichmentService.buildCdnUrl(raw);
      expect(cdn.startsWith('https://cdn.kartaview.org/pr:sharp/'), isTrue);
      expect(cdn.contains('='), isFalse);
      expect(LandmarkPhotoEnrichmentService.buildCdnUrl(cdn), cdn);
    });

    test('Prefers 360° panorama over dashcam photos regardless of heading', () async {
      final client = MockClient((req) async {
        expect(req.url.host, 'api.kartaview.org');
        return http.Response(
          jsonEncode({
            'result': {
              'data': [
                {
                  'id': 'dash-1',
                  'lat': '10.77250',
                  'lng': '106.69800',
                  'fieldOfView': '0',
                  'heading': '90',
                  'fileurlLTh': 'https://storage13.openstreetcam.org/dash.jpg',
                  'fileurlProc': 'https://storage13.openstreetcam.org/dash_proc.jpg',
                  'shotDate': '2025-05-01 10:00:00.000',
                },
                {
                  'id': 'pano-360',
                  'lat': '10.77252',
                  'lng': '106.69802',
                  'fieldOfView': '360',
                  'heading': '270',
                  'fileurlLTh': 'https://storage13.openstreetcam.org/pano_lth.jpg',
                  'fileurlProc': 'https://storage13.openstreetcam.org/pano_proc.jpg',
                  'shotDate': '2024-06-01 10:00:00.000',
                },
              ],
            },
          }),
          200,
          headers: const {'content-type': 'application/json'},
        );
      });

      final service = LandmarkPhotoEnrichmentService(client: client);
      addTearDown(service.close);

      const m = RouteManeuver(
        maneuverId: 'm1',
        location: GeoPoint(latitude: 10.7725, longitude: 106.6980),
        instructionVi: 'Rẽ phải vào Lê Lợi',
        roadName: 'Lê Lợi',
        approachBearing: 90,
      );

      final enriched = await service.enrichRouteCues(
        route: buildSampleRoute([m]),
        existingCues: const [],
      );

      expect(enriched.single.landmarkNameVi, 'Lê Lợi');
      final img = enriched.single.images.single;
      expect(img.source, LandmarkImageSource.kartaview);
      expect(img.imageId, 'kartaview::pano-360');
      expect(img.isPanorama360, isTrue);
      expect(img.offlineAllowed, isFalse);
      expect(img.fullResUrl, startsWith('https://cdn.kartaview.org/pr:sharp/'));
      expect(img.attribution, contains('360°'));
    });

    test('Filters out wrong-direction dashcam photos and keeps forward-aligned ones', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'result': {
              'data': [
                {
                  'id': 'wrong-way',
                  'lat': '10.7725',
                  'lng': '106.6980',
                  'fieldOfView': '0',
                  'heading': '270', // Opposite of 90°
                  'fileurlLTh': 'https://storage13.openstreetcam.org/wrong.jpg',
                },
              ],
            },
          }),
          200,
          headers: const {'content-type': 'application/json'},
        );
      });

      final service = LandmarkPhotoEnrichmentService(client: client);
      addTearDown(service.close);

      const mOpposite = RouteManeuver(
        maneuverId: 'm-opp',
        location: GeoPoint(latitude: 10.7725, longitude: 106.6980),
        instructionVi: 'Đi thẳng',
        approachBearing: 90,
      );
      final noneResult = await service.enrichRouteCues(
        route: buildSampleRoute([mOpposite]),
        existingCues: const [],
      );
      expect(noneResult, isEmpty);

      // Same cached photo matches when approachBearing aligns (285° vs 270° = 15°)
      const mAligned = RouteManeuver(
        maneuverId: 'm-ok',
        location: GeoPoint(latitude: 10.7725, longitude: 106.6980),
        instructionVi: 'Đi thẳng',
        roadName: 'Tô Hiến Thành',
        approachBearing: 285,
      );
      final alignedResult = await service.enrichRouteCues(
        route: buildSampleRoute([mAligned]),
        existingCues: const [],
      );
      expect(alignedResult.single.images.single.imageId, 'kartaview::wrong-way');
      expect(alignedResult.single.images.single.isPanorama360, isFalse);
    });

    test('Never overwrites P5 backend images and makes 0 HTTP calls offline', () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('{"result":{"data":[]}}', 200);
      });
      final service = LandmarkPhotoEnrichmentService(client: client);
      addTearDown(service.close);

      const m = RouteManeuver(
        maneuverId: 'm-p5',
        location: GeoPoint(latitude: 10.7725, longitude: 106.6980),
        instructionVi: 'Rẽ trái',
      );
      final p5Cue = EnrichedTurnCue(
        maneuverId: 'm-p5',
        landmarkNameVi: 'Mốc P5',
        instructionVi: 'Rẽ trái',
        location: m.location,
        approachBearing: 0,
        images: [
          LandmarkImageInfo(
            imageId: 'p5-img-1',
            source: LandmarkImageSource.mapillary,
            url: 'https://images.example.com/p5.jpg',
            attribution: '© Mapillary',
            urlExpiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
          ),
        ],
      );

      final kept = await service.enrichRouteCues(
        route: buildSampleRoute([m]),
        existingCues: [p5Cue],
      );
      expect(calls, 0);
      expect(kept.single.images.single.imageId, 'p5-img-1');

      await service.enrichRouteCues(
        route: buildSampleRoute([m]),
        existingCues: const [],
        isOffline: true,
      );
      expect(calls, 0);
    });
  });
}
