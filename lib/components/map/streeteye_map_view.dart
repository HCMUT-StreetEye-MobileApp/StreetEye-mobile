import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../../models/p1_hazard_models.dart';
import '../../models/p1_route_models.dart';
import '../../services/adapters/hazard_clusterer.dart';
import '../../theme/streeteye_tokens.dart';
import 'hazard_detail_sheet.dart';
import 'hazard_pin_widget.dart';

/// Reusable 2D Map SDK wrapper built on `flutter_map` (OSM / CartoDB Voyager).
///
/// Key mobile-first design decisions:
/// - Fits camera bounds with explicit top/bottom padding so polylines are never
///   obscured by floating search headers, dark navigation banners, or bottom sheets.
/// - Clusters dense hazard pins below zoom 16.5 (Assignment 2 v0.3 U02 fix).
/// - Supports `disableNetworkTiles` for fast, deterministic offline widget tests.
class StreetEyeMapView extends StatefulWidget {
  const StreetEyeMapView({
    super.key,
    required this.tileUrlTemplate,
    required this.initialCenter,
    this.initialZoom = 15.5,
    this.userLocation,
    this.primaryRoute,
    this.alternativeRoute,
    this.destination,
    this.selectedMapPin,
    this.focusedPoint,
    this.focusVersion = 0,
    this.focusedLabel,
    this.hazards = const [],
    this.followUser = false,
    this.autoFitRouteBounds = true,
    this.attributionBottomPadding = 4.0,
    this.fitBoundsPadding = const EdgeInsets.fromLTRB(36, 110, 36, 260),
    this.cameraResetVersion = 0,
    this.onUserPan,
    this.onMapTap,
    this.onAlternativeRouteTap,
    this.onViewportChanged,
    this.onHazardTap,
    this.disableNetworkTiles = false,
  });

  final String tileUrlTemplate;
  final GeoPoint initialCenter;
  final double initialZoom;
  final GeoPoint? userLocation;
  final PlannedRouteOption? primaryRoute;
  final PlannedRouteOption? alternativeRoute;
  final DestinationPlace? destination;
  final GeoPoint? selectedMapPin;
  final GeoPoint? focusedPoint;
  final int focusVersion;
  final String? focusedLabel;
  final List<EnrichedHazard> hazards;
  final bool followUser;

  /// When `false` (e.g. during Active Navigation), the map never auto-zooms out
  /// to fit the entire route on rebuild or user interaction.
  final bool autoFitRouteBounds;
  final double attributionBottomPadding;
  final EdgeInsets fitBoundsPadding;

  /// Incrementing this counter triggers camera re-fit or recenter smoothly.
  final int cameraResetVersion;
  final VoidCallback? onUserPan;
  final ValueChanged<GeoPoint>? onMapTap;
  final VoidCallback? onAlternativeRouteTap;
  final ValueChanged<GeoBounds>? onViewportChanged;
  final void Function(BuildContext context, EnrichedHazard hazard)? onHazardTap;
  final bool disableNetworkTiles;

  @override
  State<StreetEyeMapView> createState() => _StreetEyeMapViewState();
}

class _StreetEyeMapViewState extends State<StreetEyeMapView> {
  final MapController _mapController = MapController();
  double _currentZoom = 15.5;
  bool _mapReady = false;
  String? _lastFittedRouteRevision;

  @override
  void initState() {
    super.initState();
    _currentZoom = widget.initialZoom;
  }

  @override
  void didUpdateWidget(covariant StreetEyeMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_mapReady) return;

    final routeRev = widget.primaryRoute?.routeRevision;
    final routeChanged = routeRev != null && routeRev != _lastFittedRouteRevision;

    if (widget.focusVersion != oldWidget.focusVersion &&
        widget.focusedPoint != null) {
      final p = widget.focusedPoint!;
      _mapController.move(LatLng(p.latitude, p.longitude), 17.0);
      return;
    }

    if (widget.autoFitRouteBounds && !widget.followUser && routeChanged) {
      _fitPrimaryRoute();
      return;
    }

    if (widget.cameraResetVersion != oldWidget.cameraResetVersion) {
      if (widget.followUser && widget.userLocation != null) {
        _moveToUser(zoom: 17.0);
      } else if (widget.autoFitRouteBounds && widget.primaryRoute != null) {
        _fitPrimaryRoute();
      } else if (widget.userLocation != null) {
        _moveToUser(zoom: 16.0);
      }
      return;
    }

    if (widget.followUser &&
        widget.userLocation != null &&
        widget.userLocation != oldWidget.userLocation) {
      final prev = oldWidget.userLocation;
      if (prev == null ||
          const Distance().as(
                LengthUnit.Meter,
                LatLng(prev.latitude, prev.longitude),
                LatLng(
                  widget.userLocation!.latitude,
                  widget.userLocation!.longitude,
                ),
              ) >=
              3.0) {
        _moveToUser(zoom: _currentZoom.clamp(16.2, 18.0));
      }
    }
  }

  void _onMapReady() {
    _mapReady = true;
    _lastFittedRouteRevision = widget.primaryRoute?.routeRevision;
    if (widget.autoFitRouteBounds &&
        widget.primaryRoute != null &&
        !widget.followUser) {
      _fitPrimaryRoute();
    } else if (widget.followUser && widget.userLocation != null) {
      _moveToUser(zoom: 17.0);
    }
  }

  void _fitPrimaryRoute() {
    final route = widget.primaryRoute;
    if (route == null || route.geometry.length < 2) return;
    _lastFittedRouteRevision = route.routeRevision;
    final points = [
      for (final p in route.geometry) LatLng(p.latitude, p.longitude),
      if (widget.alternativeRoute != null)
        for (final p in widget.alternativeRoute!.geometry)
          LatLng(p.latitude, p.longitude),
    ];
    final bounds = LatLngBounds.fromPoints(points);
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: bounds,
        padding: widget.fitBoundsPadding,
        maxZoom: 17.2,
      ),
    );
  }

  void _moveToUser({required double zoom}) {
    final loc = widget.userLocation;
    if (loc == null) return;
    _mapController.move(LatLng(loc.latitude, loc.longitude), zoom);
  }

  void _handleClusterTap(HazardCluster cluster) {
    final onHazardTap = widget.onHazardTap;
    if (!cluster.isCluster && onHazardTap != null) {
      onHazardTap(context, cluster.primaryHazard);
      return;
    }
    HazardDetailSheet.show(
      context,
      cluster: cluster,
      onHazardTap: onHazardTap == null
          ? null
          : (hazard) => onHazardTap(context, hazard),
      onZoomToCluster: cluster.isCluster
          ? () {
              final nextZoom = (_currentZoom + 2.0).clamp(15.0, 17.8);
              _mapController.move(
                LatLng(cluster.center.latitude, cluster.center.longitude),
                nextZoom,
              );
            }
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final clusters = HazardClusterer.cluster(
      widget.hazards,
      zoom: _currentZoom,
    );

    final polylines = <Polyline>[
      if (widget.alternativeRoute != null &&
          widget.alternativeRoute!.geometry.length >= 2)
        Polyline(
          points: [
            for (final p in widget.alternativeRoute!.geometry)
              LatLng(p.latitude, p.longitude),
          ],
          color: StreetEyeColors.routeAlternativePolyline.withValues(alpha: 0.75),
          strokeWidth: 5,
          borderColor: StreetEyeColors.surfaceWhite,
          borderStrokeWidth: 1.5,
        ),
      if (widget.primaryRoute != null &&
          widget.primaryRoute!.geometry.length >= 2)
        Polyline(
          points: [
            for (final p in widget.primaryRoute!.geometry)
              LatLng(p.latitude, p.longitude),
          ],
          color: StreetEyeColors.routePolyline,
          strokeWidth: 6.5,
          borderColor: StreetEyeColors.surfaceWhite,
          borderStrokeWidth: 2,
        ),
    ];

    final markers = <Marker>[
      for (final cluster in clusters)
        Marker(
          point: LatLng(cluster.center.latitude, cluster.center.longitude),
          width: StreetEyeSpacing.minTouchTarget,
          height: StreetEyeSpacing.minTouchTarget,
          child: HazardMapPin(
            cluster: cluster,
            onTap: () => _handleClusterTap(cluster),
          ),
        ),
      if (widget.destination != null)
        Marker(
          point: LatLng(
            widget.destination!.location.latitude,
            widget.destination!.location.longitude,
          ),
          width: 44,
          height: 44,
          child: const _DestinationFlagPin(),
        ),
      if (widget.selectedMapPin != null)
        Marker(
          point: LatLng(
            widget.selectedMapPin!.latitude,
            widget.selectedMapPin!.longitude,
          ),
          width: 48,
          height: 48,
          alignment: Alignment.topCenter,
          child: const _SelectedMapPin(),
        ),
      if (widget.focusedPoint != null)
        Marker(
          point: LatLng(
            widget.focusedPoint!.latitude,
            widget.focusedPoint!.longitude,
          ),
          width: 140,
          height: 64,
          alignment: Alignment.center,
          child: _FocusedPreviewPin(label: widget.focusedLabel),
        ),
      if (widget.userLocation != null)
        Marker(
          point: LatLng(
            widget.userLocation!.latitude,
            widget.userLocation!.longitude,
          ),
          width: 44,
          height: 44,
          child: const _UserLocationPuck(),
        ),
    ];

    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: LatLng(
          widget.initialCenter.latitude,
          widget.initialCenter.longitude,
        ),
        initialZoom: widget.initialZoom,
        minZoom: 11,
        maxZoom: 18.5,
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
        onMapReady: _onMapReady,
        onTap: (_, latLng) {
          widget.onMapTap?.call(
            GeoPoint(latitude: latLng.latitude, longitude: latLng.longitude),
          );
        },
        onPositionChanged: (camera, hasGesture) {
          if (hasGesture) widget.onUserPan?.call();
          final zoomDelta = (camera.zoom - _currentZoom).abs();
          _currentZoom = camera.zoom;
          if (zoomDelta >= 0.5 && widget.hazards.isNotEmpty) {
            setState(() {});
          }
          if (hasGesture && widget.onViewportChanged != null) {
            final b = camera.visibleBounds;
            widget.onViewportChanged!(GeoBounds(
              minLat: b.south,
              minLng: b.west,
              maxLat: b.north,
              maxLng: b.east,
            ));
          }
        },
      ),
      children: [
        if (!widget.disableNetworkTiles)
          TileLayer(
            urlTemplate: widget.tileUrlTemplate,
            userAgentPackageName: 'vn.hcmut.streeteye',
            maxNativeZoom: 19,
            retinaMode: false,
            errorTileCallback: (_, _, _) {},
          )
        else
          const ColoredBox(
            color: Color(0xFFEFF3F8),
            child: SizedBox.expand(),
          ),
        if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
        if (markers.isNotEmpty) MarkerLayer(markers: markers),
        if (!widget.disableNetworkTiles)
          Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: EdgeInsets.only(
                left: 6,
                bottom: widget.attributionBottomPadding,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: StreetEyeColors.surfaceWhite.withValues(alpha: 0.85),
                  borderRadius: const BorderRadius.all(Radius.circular(4)),
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  child: Text(
                    '© OpenStreetMap',
                    style: TextStyle(
                      fontSize: 12,
                      color: StreetEyeColors.inkSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }
}

class _UserLocationPuck extends StatelessWidget {
  const _UserLocationPuck();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: StreetEyeColors.primaryBlue.withValues(alpha: 0.2),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: StreetEyeColors.primaryBlue,
            shape: BoxShape.circle,
            border: Border.all(color: StreetEyeColors.surfaceWhite, width: 3),
            boxShadow: StreetEyeShadows.mapPin,
          ),
        ),
      ),
    );
  }
}

class _DestinationFlagPin extends StatelessWidget {
  const _DestinationFlagPin();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: StreetEyeColors.inkPrimary,
          shape: BoxShape.circle,
          border: Border.all(color: StreetEyeColors.surfaceWhite, width: 2.5),
          boxShadow: StreetEyeShadows.mapPin,
        ),
        child: const Icon(
          Icons.flag_rounded,
          color: StreetEyeColors.surfaceWhite,
          size: 19,
        ),
      ),
    );
  }
}

class _SelectedMapPin extends StatelessWidget {
  const _SelectedMapPin();

  @override
  Widget build(BuildContext context) {
    return const Icon(
      Icons.location_on_rounded,
      color: StreetEyeColors.quickFlagRed,
      size: 42,
      shadows: [
        Shadow(
          color: Color(0x550F172A),
          blurRadius: 8,
          offset: Offset(0, 3),
        ),
      ],
    );
  }
}

class _FocusedPreviewPin extends StatelessWidget {
  const _FocusedPreviewPin({this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null && label!.trim().isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: StreetEyeColors.navDarkSurface,
              borderRadius: StreetEyeRadii.pillRadius,
              boxShadow: StreetEyeShadows.mapPin,
            ),
            child: Text(
              label!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: StreetEyeColors.inkOnDark,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: StreetEyeColors.primaryBlue.withValues(alpha: 0.25),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: StreetEyeColors.navDarkSurface,
              shape: BoxShape.circle,
              border: Border.all(color: StreetEyeColors.surfaceWhite, width: 2.5),
            ),
          ),
        ),
      ],
    );
  }
}
