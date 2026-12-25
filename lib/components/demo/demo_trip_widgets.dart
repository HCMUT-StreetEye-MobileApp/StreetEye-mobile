import 'package:material_ui/material_ui.dart';
import '../../services/demo/demo_trip.dart';
import '../../theme/streeteye_tokens.dart';
import '../../ui/widgets/app_toast.dart';

/// Opens a demo trip from the search panel.
class DemoTripTile extends StatelessWidget {
  const DemoTripTile({super.key, required this.trip, required this.onTap});

  final DemoTrip trip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final route = trip.route;
    final km = route.distanceKm.toStringAsFixed(1).replaceAll('.', ',');
    return ListTile(
      minVerticalPadding: 12,
      leading: Container(
        width: 40,
        height: 40,
        decoration: const BoxDecoration(
          color: StreetEyeColors.warningBg,
          borderRadius: StreetEyeRadii.control,
        ),
        child: const Icon(Icons.play_arrow_rounded, color: StreetEyeColors.warningInk),
      ),
      title: Text(route.destination.name, style: StreetEyeTypography.titleMedium),
      subtitle: Text(
        trip.weakGps == null
            ? 'Xe tự chạy $km km, khoảng ${route.durationMinutes} phút. Không cần GPS.'
            : 'Xe dừng đèn đỏ rồi qua đoạn GPS yếu, khoảng ${route.durationMinutes} phút.',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: StreetEyeTypography.caption,
      ),
      onTap: onTap,
    );
  }
}

/// Tells the rider that the position on the map is simulated.
class DemoTripLabel extends StatelessWidget {
  const DemoTripLabel({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: StreetEyeColors.warningBg,
        borderRadius: StreetEyeRadii.pillRadius,
        border: Border.all(color: StreetEyeColors.warningBorder),
      ),
      child: Text(
        'Chuyến demo · xe tự chạy',
        style: StreetEyeTypography.caption.copyWith(
          color: StreetEyeColors.warningInk,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Shown instead of sending a vote on a hazard that exists only in the app.
void showSampleHazardVoteToast(BuildContext context) => showAppToast(
      context,
      type: AppToastType.info,
      title: 'Đây là điểm mẫu của chuyến demo',
      message: 'Phiếu của bạn không được gửi đi.',
    );
