import '../../models/p1_hazard_models.dart';
import '../../models/p1_route_models.dart';
import '../radar/geofence_engine.dart';

/// Groups nearby hazards into clusters when zoomed out (Assignment 2 v0.3 U02 fix).
///
/// Pure Dart O(n^2) clustering — safe for up to 500 route hazards at 60fps
/// without requiring native map cluster plugins.
abstract final class HazardClusterer {
  /// Returns the cluster distance threshold in meters for the current map zoom.
  /// Above zoom 16.5, markers are shown individually.
  static double clusterRadiusMeters(double zoom) {
    if (zoom >= 16.5) return 0;
    if (zoom >= 15.5) return 45;
    if (zoom >= 14.5) return 90;
    if (zoom >= 13.5) return 180;
    return 350;
  }

  static List<HazardCluster> cluster(
    List<EnrichedHazard> hazards, {
    required double zoom,
  }) {
    if (hazards.isEmpty) return const [];
    final radiusM = clusterRadiusMeters(zoom);
    if (radiusM <= 0) {
      return [
        for (final h in hazards)
          HazardCluster(id: h.id, center: h.location, hazards: [h]),
      ];
    }

    final visited = List<bool>.filled(hazards.length, false);
    final clusters = <HazardCluster>[];

    for (var i = 0; i < hazards.length; i++) {
      if (visited[i]) continue;
      visited[i] = true;
      final seed = hazards[i];
      final group = <EnrichedHazard>[seed];
      var sumLat = seed.location.latitude;
      var sumLng = seed.location.longitude;

      for (var j = i + 1; j < hazards.length; j++) {
        if (visited[j]) continue;
        final candidate = hazards[j];
        final dist = GeofenceEngine.haversineMeters(
          seed.location.latitude,
          seed.location.longitude,
          candidate.location.latitude,
          candidate.location.longitude,
        );
        if (dist <= radiusM) {
          visited[j] = true;
          group.add(candidate);
          sumLat += candidate.location.latitude;
          sumLng += candidate.location.longitude;
        }
      }

      final center = GeoPoint(
        latitude: sumLat / group.length,
        longitude: sumLng / group.length,
      );
      clusters.add(HazardCluster(
        id: group.length == 1
            ? seed.id
            : 'cluster-${group.map((h) => h.id).join("_")}',
        center: center,
        hazards: group,
      ));
    }

    return clusters;
  }
}
