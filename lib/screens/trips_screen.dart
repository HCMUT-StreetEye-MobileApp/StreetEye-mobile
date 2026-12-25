import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../services/adapters/supabase_anon_session_provider.dart';
import '../services/auth/api_session.dart';
import '../config/streeteye_env.dart';
import '../services/contributions/contribution_repository.dart';
import '../services/demo/demo_trip.dart';
import '../services/offline/streeteye_api.dart';
import '../services/photos/photo_upload_service.dart';
import '../services/trips/trip_history_store.dart';
import '../ui/theme/app_colors.dart';
import '../ui/theme/app_spacing.dart';
import '../ui/theme/app_text.dart';
import '../ui/widgets/app_banner.dart';
import '../ui/widgets/app_button.dart';
import '../ui/widgets/app_icon.dart';
import '../ui/widgets/app_pill.dart';
import '../ui/widgets/app_top_bar.dart';
import '../ui/widgets/trip_card.dart';
import 'post_ride_review_screen.dart';

/// Trips tab listing completed local trips and linking to post-ride review.
class TripsScreen extends StatefulWidget {
  const TripsScreen({
    super.key,
    required this.tripHistory,
    required this.contributions,
    this.onStartTrip,
    this.api,
    this.sessions,
    this.emailAuth,
    this.photoService,
    this.tileUrlTemplate = StreetEyeEnv.defaultTileUrlTemplate,
    this.now,
  });

  final TripHistoryStore tripHistory;
  final ContributionRepository contributions;
  final VoidCallback? onStartTrip;
  final StreetEyeApi? api;
  final SessionProvider? sessions;
  final EmailOtpAuthClient? emailAuth;
  final PhotoUploadService? photoService;
  final String tileUrlTemplate;
  final DateTime Function()? now;

  @override
  State<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<TripsScreen> {
  List<TripRecord> _trips = const [];
  Map<String, TripPendingCounts> _pendingByTrip = const {};
  bool _loading = true;

  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    widget.contributions.addListener(_onChanged);
    unawaited(_reload());
  }

  void _onChanged() => unawaited(_reload());

  Future<void> _reload() async {
    final trips = await widget.tripHistory.listTrips();
    final counts = await widget.tripHistory.pendingCountsByTrip();
    if (!mounted) return;
    setState(() {
      _trips = trips;
      _pendingByTrip = counts;
      _loading = false;
    });
  }

  Future<void> _openTripReview(TripRecord trip) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeCtx) => PostRideReviewScreen(
          contributions: widget.contributions,
          tripId: trip.tripId,
          api: widget.api,
          sessions: widget.sessions,
          emailAuth: widget.emailAuth,
          photoService: widget.photoService,
          tileUrlTemplate: widget.tileUrlTemplate,
          onBack: () => Navigator.of(routeCtx).pop(),
          onDone: () => Navigator.of(routeCtx).pop(),
          onBackToMap: widget.onStartTrip == null
              ? null
              : () {
                  Navigator.of(context).popUntil((r) => r.isFirst);
                  widget.onStartTrip!();
                },
        ),
      ),
    );
    final remaining = await widget.tripHistory.pendingReviewCountForTrip(trip.tripId);
    if (remaining == 0) {
      await widget.tripHistory.markReviewed(trip.tripId, _now().toUtc());
    }
    await _reload();
  }

  Future<void> _openUnlinkedReview() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeCtx) => PostRideReviewScreen(
          contributions: widget.contributions,
          api: widget.api,
          sessions: widget.sessions,
          emailAuth: widget.emailAuth,
          photoService: widget.photoService,
          tileUrlTemplate: widget.tileUrlTemplate,
          onBack: () => Navigator.of(routeCtx).pop(),
          onDone: () => Navigator.of(routeCtx).pop(),
          onBackToMap: widget.onStartTrip == null
              ? null
              : () {
                  Navigator.of(context).popUntil((r) => r.isFirst);
                  widget.onStartTrip!();
                },
        ),
      ),
    );
    await _reload();
  }

  @override
  void dispose() {
    widget.contributions.removeListener(_onChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final unlinkedPending = _unlinkedPendingCount();

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      appBar: const AppTopBar(title: 'Chuyến đi'),
      body: _loading
          ? const Center(child: AppSpinner(size: 28, color: AppColors.brandPrimary))
          : _trips.isEmpty && unlinkedPending == 0
              ? _buildEmpty()
              : RefreshIndicator(
                  onRefresh: _reload,
                  child: ListView(
                    padding: const EdgeInsets.all(AppSpace.s16),
                    children: [
                      if (_trips.isNotEmpty) ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: _buildWeeklySummary(),
                        ),
                        const SizedBox(height: AppSpace.s12),
                      ],
                      if (unlinkedPending > 0) ...[
                        AppBanner(
                          type: AppBannerType.warning,
                          message: '$unlinkedPending mục lưu tạm chờ xem lại.',
                          action: 'Xem lại',
                          onAction: _openUnlinkedReview,
                        ),
                        const SizedBox(height: AppSpace.s12),
                      ],
                      for (final trip in _trips) ...[
                        TripCard(
                          title: _formatTripTitle(trip),
                          subtitle: '${trip.isDemo ? DemoTrip.namePrefix : ''}${_formatTripSubtitle(trip)}',
                          itemsToReview: _pendingByTrip[trip.tripId]?.toReview ?? 0,
                          thumbnail: const _RouteThumbnail(),
                          onTap: () => _openTripReview(trip),
                        ),
                        const SizedBox(height: AppSpace.s12),
                      ],
                    ],
                  ),
                ),
    );
  }

  int _unlinkedPendingCount() {
    final tripIds = {for (final t in _trips) t.tripId};
    var total = 0;
    for (final entry in _pendingByTrip.entries) {
      if (!tripIds.contains(entry.key)) {
        total += entry.value.toReview;
      }
    }
    return total;
  }

  Widget _buildWeeklySummary() {
    final cutoff = _now().toUtc().subtract(const Duration(days: 7));
    final weekly = _trips.where((t) => !t.isDemo && !t.endedAt.isBefore(cutoff)).toList();
    final totalKm = weekly.fold<double>(0, (sum, t) => sum + t.distanceM) / 1000.0;
    final kmText = _formatKm(totalKm);
    return AppPill(
      label: 'Tuần này · ${weekly.length} chuyến · $kmText km',
      icon: AppIcons.route,
      color: AppColors.textPrimary,
      background: AppColors.bgSurface,
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpace.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: AppColors.brandPrimarySoft,
                shape: BoxShape.circle,
              ),
              child: const AppIcon(AppIcons.route, size: 32, color: AppColors.brandPrimary),
            ),
            const SizedBox(height: AppSpace.s20),
            Text(
              'Chưa có chuyến đi nào',
              textAlign: TextAlign.center,
              style: AppText.titleL.copyWith(color: AppColors.textPrimary),
            ),
            const SizedBox(height: AppSpace.s8),
            Text(
              'Bắt đầu dẫn đường, StreetEye sẽ ghi lại chuyến đi và gợi ý những chỗ xóc mạnh để bạn báo cáo.',
              textAlign: TextAlign.center,
              style: AppText.bodySmall.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: AppSpace.s24),
            AppButton(
              label: 'Bắt đầu chuyến đầu tiên',
              icon: AppIcons.navigation,
              onPressed: widget.onStartTrip,
            ),
          ],
        ),
      ),
    );
  }

  String _formatTripTitle(TripRecord trip) {
    final startLocal = trip.startedAt.toLocal();
    final endLocal = trip.endedAt.toLocal();
    final today = _now().toLocal();
    final yesterday = today.subtract(const Duration(days: 1));
    final dayLabel = _sameDay(startLocal, today)
        ? 'Hôm nay'
        : _sameDay(startLocal, yesterday)
            ? 'Hôm qua'
            : '${startLocal.day.toString().padLeft(2, '0')}/${startLocal.month.toString().padLeft(2, '0')}';
    final startClock = _clock(startLocal);
    final endClock = _clock(endLocal);
    return startClock == endClock ? '$dayLabel · $startClock' : '$dayLabel · $startClock – $endClock';
  }

  String _formatTripSubtitle(TripRecord trip) {
    final km = _formatKm(trip.distanceM / 1000.0);
    final pending = _pendingByTrip[trip.tripId]?.bumps ?? 0;
    final bumpCount = pending > trip.bumpCount ? pending : trip.bumpCount;
    final bumpPart = bumpCount > 0 ? '$bumpCount lần xóc' : 'không có xóc';
    return '$km km · $bumpPart';
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String _clock(DateTime dt) =>
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

  static String _formatKm(double km) =>
      km.toStringAsFixed(km >= 10 ? 0 : 1).replaceAll('.', ',');
}

class _RouteThumbnail extends StatelessWidget {
  const _RouteThumbnail();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _RouteThumbnailPainter(),
      child: const SizedBox.square(dimension: 64),
    );
  }
}

class _RouteThumbnailPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.mapLand);
    final path = Path()
      ..moveTo(size.width * 0.25, size.height * 0.85)
      ..lineTo(size.width * 0.30, size.height * 0.28)
      ..lineTo(size.width * 0.82, size.height * 0.22);
    final line = Paint()
      ..color = AppColors.brandPrimary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
