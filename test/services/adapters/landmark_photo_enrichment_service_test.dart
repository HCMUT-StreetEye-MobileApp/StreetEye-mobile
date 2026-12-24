import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streeteye_test/models/p1_landmark_models.dart';
import 'package:streeteye_test/models/p1_route_models.dart';
import 'package:streeteye_test/services/adapters/landmark_photo_enrichment_service.dart';
import 'package:streeteye_test/services/adapters/route_planner_service.dart';

void main() {
  group('LandmarkPhotoEnrichmentService', () {
    PlannedRouteOption buildSampleRoute(List<RouteManeuver> maneuvers) =>
        PlannedRouteOption(
          id: 'r-test',
          routeRevision: 'r-test-1',
          label: 'Primary',
          summaryNote: 'Via Le Loi',
          distanceMeters: 2500,
          durationSeconds: 360,
          geometry: const [
            GeoPoint(latitude: 10.7700, longitude: 106.6600),
            GeoPoint(latitude: 10.7725, longitude: 106.6980),
          ],
          maneuvers: maneuvers,
          originLabel: 'A',
          destination: StreetEyePilotData.presets.first,
        );

    test('Uses exact Wikipedia thumburl verbatim, skips logos/SVGs, and caches grid cells', () async {
      var wikiCalls = 0;
      const exactThumbUrl =
          'https://thumb.wikimedia.org/wikipedia/commons/thumb/9/91/Ben_Thanh_market_2.jpg/960px-Ben_Thanh_market_2.jpg?utm_source=vi.wikipedia.org';

      final client = MockClient((req) async {
        if (req.url.host == 'vi.wikipedia.org') {
          wikiCalls++;
          return http.Response(
            jsonEncode({
              'query': {
                'pages': {
                  '1': {
                    'index': 1,
                    'title': 'Biểu trưng HCM',
                    'thumbnail': {
                      'source': 'https://upload.wikimedia.org/wikipedia/commons/f/f0/HCMCUT.svg.png',
                    },
                  },
                  '2': {
                    'index': 2,
                    'title': 'Chợ Bến Thành',
                    'thumbnail': {'source': exactThumbUrl},
                  },
                },
              },
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      });

      final service = LandmarkPhotoEnrichmentService(
        client: client,
        enableBundledCatalog: false,
      );
      addTearDown(service.close);

      final m1 = const RouteManeuver(
        maneuverId: 'm1',
        location: GeoPoint(latitude: 10.7725, longitude: 106.6980),
        instructionVi: 'Đến Chợ Bến Thành',
      );
      final m2 = const RouteManeuver(
        maneuverId: 'm2',
        location: GeoPoint(latitude: 10.77251, longitude: 106.69801),
        instructionVi: 'Rẽ phải gần Chợ Bến Thành',
      );

      final enriched = await service.enrichRouteCues(
        route: buildSampleRoute([m1, m2]),
        existingCues: [
          EnrichedTurnCue(
            maneuverId: 'm1',
            landmarkNameVi: 'm1',
            instructionVi: 'Đến Chợ Bến Thành',
            location: m1.location,
            approachBearing: 0,
          ),
          EnrichedTurnCue(
            maneuverId: 'm2',
            landmarkNameVi: 'm2',
            instructionVi: 'Rẽ phải gần Chợ Bến Thành',
            location: m2.location,
            approachBearing: 90,
          ),
        ],
      );

      expect(wikiCalls, 1); // Grid cache deduplicated m1 & m2
      expect(enriched[0].landmarkNameVi, 'Chợ Bến Thành');
      expect(enriched[0].images.single.url, exactThumbUrl);
      expect(enriched[1].images.single.url, exactThumbUrl);
    });

    test('Falls back to Wikimedia Commons JPEG and never overwrites P5 backend images', () async {
      const commonsUrl =
          'https://thumb.wikimedia.org/wikipedia/commons/thumb/b/bd/To_Hien_Thanh.jpg/960px-To_Hien_Thanh.jpg?utm_source=commons.wikimedia.org';

      final client = MockClient((req) async {
        if (req.url.host == 'vi.wikipedia.org') {
          return http.Response(jsonEncode({'query': {'pages': {}}}), 200);
        }
        return http.Response(
          jsonEncode({
            'query': {
              'pages': {
                '10': {
                  'index': 1,
                  'title': 'File:Tô Hiến Thành q10-hcmvn - panoramio.jpg',
                  'imageinfo': [
                    {'mime': 'image/jpeg', 'thumburl': commonsUrl},
                  ],
                },
              },
            },
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = LandmarkPhotoEnrichmentService(
        client: client,
        enableBundledCatalog: false,
      );
      addTearDown(service.close);

      final mBackend = const RouteManeuver(
        maneuverId: 'm-backend',
        location: GeoPoint(latitude: 10.7726, longitude: 106.6602),
        instructionVi: 'Rẽ phải',
      );
      final mEmpty = const RouteManeuver(
        maneuverId: 'm-empty',
        location: GeoPoint(latitude: 10.7726, longitude: 106.6602),
        instructionVi: 'Đi tiếp',
      );

      final existingBackendCue = EnrichedTurnCue(
        maneuverId: 'm-backend',
        landmarkNameVi: 'Mốc từ P5',
        instructionVi: 'Rẽ phải',
        location: mBackend.location,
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

      final enriched = await service.enrichRouteCues(
        route: buildSampleRoute([mBackend, mEmpty]),
        existingCues: [
          existingBackendCue,
          EnrichedTurnCue(
            maneuverId: 'm-empty',
            landmarkNameVi: 'Đi tiếp',
            instructionVi: 'Đi tiếp',
            location: mEmpty.location,
            approachBearing: 0,
          ),
        ],
      );

      expect(enriched[0].images.single.imageId, 'p5-img-1');
      expect(enriched[1].images.single.url, commonsUrl);
      expect(enriched[1].landmarkNameVi, 'Tô Hiến Thành q10-hcmvn');
    });

    test('Matches bundled HCMC landmark assets offline with zero HTTP calls', () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      });
      final service = LandmarkPhotoEnrichmentService(client: client);
      addTearDown(service.close);

      const mBenThanh = RouteManeuver(
        maneuverId: 'm-bt',
        location: GeoPoint(latitude: 10.7725, longitude: 106.6980),
        instructionVi: 'Đến Chợ Bến Thành',
      );
      const mFarAway = RouteManeuver(
        maneuverId: 'm-far',
        location: GeoPoint(latitude: 10.9500, longitude: 106.9000),
        instructionVi: 'Rẽ trái',
      );
      final enriched = await service.enrichRouteCues(
        route: buildSampleRoute([mBenThanh, mFarAway]),
        existingCues: const [],
        isOffline: true,
      );
      expect(calls, 0);
      expect(enriched.length, 1);
      expect(enriched.first.landmarkNameVi, 'Chợ Bến Thành');
      expect(
        enriched.first.images.single.url,
        'asset://assets/images/landmarks/ben_thanh_market.jpg',
      );
      expect(enriched.first.images.single.offlineAllowed, isTrue);
    });
  });
}
