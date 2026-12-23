import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streeteye_test/models/p1_hazard_models.dart';
import 'package:streeteye_test/models/p1_landmark_models.dart';
import 'package:streeteye_test/models/p1_route_models.dart';
import 'package:streeteye_test/services/adapters/hazard_clusterer.dart';
import 'package:streeteye_test/services/adapters/route_planner_service.dart';
import 'package:streeteye_test/services/adapters/snapshot_enrichment_adapter.dart';
import 'package:streeteye_test/services/adapters/streeteye_catalog_adapter.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';

void main() {
  group('SnapshotEnrichmentAdapter defensive parsing', () {
    test('Parses valid P5 snapshot with hazards, unverified labels, landmark images, and cue fallbacks', () {
      final planned = [
        const RouteManeuver(
          maneuverId: 'turn-1',
          location: GeoPoint(latitude: 10.7700, longitude: 106.6600),
          instructionVi: 'Rẽ phải vào Tô Hiến Thành',
          roadName: 'Tô Hiến Thành',
          approachBearing: 0,
          exitBearing: 90,
        ),
        const RouteManeuver(
          maneuverId: 'turn-2',
          location: GeoPoint(latitude: 10.7720, longitude: 106.6600),
          instructionVi: 'Rẽ trái vào Lý Thường Kiệt',
          roadName: 'Lý Thường Kiệt',
          approachBearing: 90,
          exitBearing: 0,
        ),
      ];

      final payload = {
        'snapshot_id': 'snap-1',
        'complete': true,
        'hazards': [
          {
            'hazard_id': 'h-active',
            'hazard_type': 'pothole',
            'severity': 'high',
            'location': {'latitude': 10.7702, 'longitude': 106.6590},
            'status': 'active',
            'confidence_score': 82,
            'alert_eligible': true,
            'warning_label': null,
            'photos': [
              {
                'report_id': 'r1',
                'photo_no': 1,
                'url': '/api/v1/evidence/r1/1?expires=999&key=abc',
                'url_expires_at': '2030-01-01T00:00:00.000Z',
              },
            ],
          },
          {
            'hazard_id': 'h-pending',
            'hazard_type': 'roadwork',
            'severity': 'medium',
            'location': {'latitude': 10.7710, 'longitude': 106.6600},
            'status': 'pending',
            'alert_eligible': true,
            'warning_label': 'unverified',
          },
        ],
        'turn_cues': [
          {
            'maneuver_id': 'turn-1',
            'cue': {
              'cue_id': 'cue-1',
              'landmark_id': 'lm-1',
              'landmark_name_vi': 'Cây xăng Petrolimex',
              'turn_location': {'latitude': 10.7700, 'longitude': 106.6600},
              'approach_bearing': 0,
              'exit_bearing': 90,
              'bearing_tolerance_deg': 30,
              'instruction_vi': 'Rẽ ngay sau cây xăng bên phải',
              'images': [
                {
                  'image_id': 'img-1',
                  'image_source': 'mapillary',
                  'display_order': 1,
                  'url': 'https://images.example.com/turn-1.jpg',
                  'url_expires_at': '2030-01-01T00:00:00.000Z',
                  'attribution': '© Mapillary',
                  'offline_allowed': false,
                },
              ],
            },
          },
        ],
        'cue_fallbacks': [
          {'maneuver_id': 'turn-2', 'reason': 'NO_ELIGIBLE_CUE'},
        ],
        'warnings': ['LANDMARK_IMAGES_UNAVAILABLE'],
      };

      final parsed = SnapshotEnrichmentAdapter.parseSnapshotJson(
        payload,
        plannedManeuvers: planned,
        apiBaseUrl: 'https://streeteye-api.onrender.com',
      );

      expect(parsed.hazards.length, 2);
      expect(parsed.hazards[0].category, HazardCategory.pothole);
      expect(parsed.hazards[0].isUnverified, isFalse);
      expect(
        parsed.hazards[0].photos.single.url,
        'https://streeteye-api.onrender.com/api/v1/evidence/r1/1?expires=999&key=abc',
      );
      expect(parsed.hazards[1].isUnverified, isTrue);

      expect(parsed.turnCues.length, 2);
      expect(parsed.turnCues[0].images.single.attribution, '© Mapillary');
      expect(parsed.turnCues[1].maneuverId, 'turn-2');
      expect(parsed.turnCues[1].images, isEmpty);
      expect(
        parsed.turnCues[1].serverFallbackReason,
        LandmarkFallbackReason.noEligibleCue,
      );
      expect(parsed.hasOfflineImageWarning, isTrue);
    });

    test('Skips malformed hazards/cues with missing or out-of-range coordinates without crashing', () {
      final malformedPayload = {
        'hazards': [
          {'hazard_id': 'missing-loc'},
          {
            'hazard_id': 'out-of-range',
            'location': {'latitude': 190.0, 'longitude': 106.66},
          },
          {
            'hazard_id': 'valid-minimal',
            'location': {'latitude': 10.77, 'longitude': 106.66},
            // intentionally missing hazard_type, severity, photos, status
          },
        ],
        'turn_cues': [
          {'maneuver_id': 'bad-cue', 'cue': 'not-a-map'},
          {
            'maneuver_id': 'ok-minimal',
            'cue': {
              'turn_location': {'latitude': 10.77, 'longitude': 106.66},
              'approach_bearing': 90,
            },
          },
        ],
      };

      final parsed = SnapshotEnrichmentAdapter.parseSnapshotJson(malformedPayload);
      expect(parsed.skippedMalformedHazards, 2);
      expect(parsed.hazards.length, 1);
      expect(parsed.hazards.single.id, 'valid-minimal');
      expect(parsed.hazards.single.category, HazardCategory.unknown);
      expect(parsed.hazards.single.severity, 'unknown');

      expect(parsed.skippedMalformedCues, 1);
      expect(parsed.turnCues.length, 1);
      expect(parsed.turnCues.single.images, isEmpty);
      expect(parsed.turnCues.single.instructionVi, isNotEmpty);
    });

    test('LiveStreetEyeCatalogAdapter surfaces HTTP 500 error cleanly', () async {
      final adapter = LiveStreetEyeCatalogAdapter(
        baseUrl: 'https://api.test',
        client: MockClient((_) async => http.Response('{"error":"down"}', 500)),
      );
      addTearDown(adapter.close);

      final demoRoute = StreetEyePilotData.fallbackRoutesFor(
        destination: StreetEyePilotData.presets.first,
        originLabel: 'Origin',
        dataMode: 'demo',
      ).first;

      await expectLater(
        adapter.fetchRoutePreviewData(demoRoute),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 500)),
      );

      await expectLater(
        adapter.fetchViewportHazards(
          const GeoBounds(minLat: 10.76, minLng: 106.65, maxLat: 10.78, maxLng: 106.67),
          dataMode: 'demo',
        ),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 500)),
      );
    });

    test('LiveStreetEyeCatalogAdapter sends offline=false when online preview images requested', () async {
      Map<String, dynamic>? sentBody;
      final adapter = LiveStreetEyeCatalogAdapter(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          sentBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'complete': true,
              'hazards': [],
              'turn_cues': [],
              'cue_fallbacks': [],
              'warnings': [],
            }),
            200,
          );
        }),
      );
      addTearDown(adapter.close);

      final demoRoute = StreetEyePilotData.fallbackRoutesFor(
        destination: StreetEyePilotData.presets.first,
        originLabel: 'Origin',
        dataMode: 'demo',
      ).first;

      await adapter.fetchRoutePreviewData(demoRoute, requestOnlineImages: true);
      expect(sentBody?['offline'], isFalse);
    });
  });

  group('HazardClusterer (Assignment 2 v0.3 U02 clustering)', () {
    final nearbyHazards = [
      const EnrichedHazard(
        id: 'h1',
        category: HazardCategory.pothole,
        severity: 'high',
        location: GeoPoint(latitude: 10.7700, longitude: 106.6600),
        alertEligible: true,
      ),
      const EnrichedHazard(
        id: 'h2',
        category: HazardCategory.flood,
        severity: 'medium',
        location: GeoPoint(latitude: 10.7703, longitude: 106.6602),
        alertEligible: true,
      ),
    ];

    test('Clusters nearby hazards when zoomed out and separates them when zoomed in', () {
      final zoomedOut = HazardClusterer.cluster(nearbyHazards, zoom: 14.0);
      expect(zoomedOut.length, 1);
      expect(zoomedOut.single.isCluster, isTrue);
      expect(zoomedOut.single.hazards.length, 2);

      final zoomedIn = HazardClusterer.cluster(nearbyHazards, zoom: 17.0);
      expect(zoomedIn.length, 2);
      expect(zoomedIn.every((c) => !c.isCluster), isTrue);
    });
  });

  group('OsrmRoutePlannerService Photon geocoding & reverse', () {
    test('Parses Photon search and reverse responses into Vietnamese DestinationPlace', () async {
      final planner = OsrmRoutePlannerService(
        osrmBaseUrl: 'https://osrm.test',
        client: MockClient((request) async {
          if (request.url.path.contains('/reverse')) {
            return http.Response(
              jsonEncode({
                'type': 'FeatureCollection',
                'features': [
                  {
                    'properties': {
                      'osm_id': 317474249,
                      'name': 'Nhà A1',
                      'street': 'Tô Hiến Thành',
                      'city': 'Thành phố Hồ Chí Minh',
                    },
                    'geometry': {
                      'type': 'Point',
                      'coordinates': [106.66016, 10.77269],
                    },
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response(
            jsonEncode({
              'type': 'FeatureCollection',
              'features': [
                {
                  'properties': {
                    'osm_id': 39514795,
                    'name': 'Chợ Bến Thành',
                    'street': 'Công trường Quách Thị Trang',
                    'district': 'Bến Thành',
                    'city': 'Thành phố Hồ Chí Minh',
                  },
                  'geometry': {
                    'type': 'Point',
                    'coordinates': [106.69803, 10.77253],
                  },
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(planner.close);

      final found = await planner.searchDestinations('Chợ Bến Thành');
      expect(found.any((p) => p.name == 'Chợ Bến Thành'), isTrue);

      final reversed = await planner.reverseGeocode(
        const GeoPoint(latitude: 10.7726, longitude: 106.6602),
      );
      expect(reversed.name, 'Nhà A1');
      expect(reversed.address, contains('Tô Hiến Thành'));
    });
  });
}
