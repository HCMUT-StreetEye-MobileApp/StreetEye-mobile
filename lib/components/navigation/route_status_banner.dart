import 'package:material_ui/material_ui.dart';
import '../../services/offline/route_sync_service.dart';
import '../../theme/streeteye_tokens.dart';

/// Offline / Cache expiry / GPS weak status strip.
///
/// Per Assignment 2 v0.3 Usability Test (U02): offline messaging communicates
/// whether cached route data is STILL USABLE or EXPIRED, not disconnect timestamps.
class RouteStatusBanner extends StatelessWidget {
  const RouteStatusBanner({
    super.key,
    required this.routeDataStatus,
    required this.isGpsWeak,
    required this.isRefreshing,
    this.remainingCacheMinutes,
    this.onRetryRefresh,
    this.hasSavedDraft = false,
  });

  final RouteDataStatus routeDataStatus;
  final bool isGpsWeak;
  final bool isRefreshing;
  final int? remainingCacheMinutes;
  final VoidCallback? onRetryRefresh;

  /// True when a weak-GPS report draft was saved locally during this trip.
  final bool hasSavedDraft;

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];

    if (routeDataStatus == RouteDataStatus.expired && isGpsWeak) {
      items.add(_BannerPill(
        icon: Icons.wifi_off_rounded,
        bgColor: StreetEyeColors.warningBg,
        inkColor: StreetEyeColors.warningInk,
        title: 'Mất mạng',
        text: 'Dữ liệu tuyến đã hết hạn. Chờ có mạng để cập nhật.',
        actionLabel: onRetryRefresh != null ? 'Tải lại' : null,
        onAction: onRetryRefresh,
      ));
    } else if (routeDataStatus == RouteDataStatus.expired && hasSavedDraft) {
      items.add(const _BannerPill(
        icon: Icons.schedule_rounded,
        bgColor: StreetEyeColors.primaryBlueSoft,
        inkColor: StreetEyeColors.primaryBlue,
        title: 'Đã lưu trên máy · Chưa gửi',
        text: 'Kết thúc chuyến đi để xem lại và xác nhận vị trí.',
      ));
    } else {
      if (routeDataStatus == RouteDataStatus.expired) {
        items.add(_BannerPill(
          icon: Icons.warning_rounded,
          bgColor: StreetEyeColors.quickFlagRedSoft,
          inkColor: StreetEyeColors.quickFlagRedPressed,
          text: 'Dữ liệu tuyến đã hết hạn · tạm ngừng cảnh báo tự động',
          actionLabel: onRetryRefresh != null ? 'Tải lại' : null,
          onAction: onRetryRefresh,
        ));
      } else if (routeDataStatus == RouteDataStatus.offline) {
        final mins = remainingCacheMinutes;
        final suffix = mins != null && mins > 0 ? ' (còn $mins phút)' : '';
        items.add(_BannerPill(
          icon: Icons.cloud_off_rounded,
          bgColor: StreetEyeColors.offlineBg,
          inkColor: StreetEyeColors.offlineInk,
          text: 'Ngoại tuyến · dữ liệu đã tải vẫn dùng được$suffix',
        ));
      }

      if (isGpsWeak) {
        items.add(const _BannerPill(
          icon: Icons.gps_off_rounded,
          bgColor: StreetEyeColors.warningBg,
          inkColor: StreetEyeColors.warningInk,
          text: 'Tín hiệu GPS yếu · đang chờ định vị chính xác hơn',
        ));
      }
    }

    if (isRefreshing) {
      items.add(const _BannerPill(
        icon: Icons.sync_rounded,
        bgColor: StreetEyeColors.primaryBlueSoft,
        inkColor: StreetEyeColors.primaryBlue,
        text: 'Đang cập nhật dữ liệu tuyến từ máy chủ...',
      ));
    }

    if (items.isEmpty) return const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: StreetEyeSpacing.xs),
          items[i],
        ],
      ],
    );
  }
}

class _BannerPill extends StatelessWidget {
  const _BannerPill({
    required this.icon,
    required this.bgColor,
    required this.inkColor,
    required this.text,
    this.title,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final Color bgColor;
  final Color inkColor;
  final String text;
  final String? title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: title != null ? 10 : 8,
        ),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: StreetEyeRadii.control,
          boxShadow: StreetEyeShadows.floatingCard,
        ),
        child: Row(
          crossAxisAlignment:
              title != null ? CrossAxisAlignment.start : CrossAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: inkColor),
            const SizedBox(width: StreetEyeSpacing.sm),
            Expanded(
              child: title != null
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title!,
                          style: StreetEyeTypography.labelBold.copyWith(
                            color: StreetEyeColors.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          text,
                          style: StreetEyeTypography.caption.copyWith(
                            color: StreetEyeColors.inkPrimary,
                          ),
                        ),
                      ],
                    )
                  : Text(
                      text,
                      style: StreetEyeTypography.caption.copyWith(
                        color: inkColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
            if (actionLabel != null && onAction != null)
              TextButton(
                onPressed: onAction,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(
                    StreetEyeSpacing.minTouchTarget,
                    StreetEyeSpacing.minTouchTarget,
                  ),
                  foregroundColor: inkColor,
                ),
                child: Text(actionLabel!),
              ),
          ],
        ),
      ),
    );
  }
}
