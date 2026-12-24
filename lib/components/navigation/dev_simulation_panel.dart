import 'package:material_ui/material_ui.dart';
import '../../models/p1_hazard_models.dart';
import '../../state/navigation_controller.dart';
import '../../theme/streeteye_tokens.dart';

/// Developer simulation panel strictly guarded by `env.devSimulationEnabled`.
///
/// Enables standalone QA of every TASK-01 & TASK-06 scenario without riding outdoors:
/// select route, start nav, approaching turn (with photo / missing photo / broken URL),
/// passed turn auto-hide, hazard proximity 80m/20m, offline mode, and GPS weak state.
class DevSimulationPanel extends StatefulWidget {
  const DevSimulationPanel({super.key, required this.controller});

  final NavigationController controller;

  @override
  State<DevSimulationPanel> createState() => _DevSimulationPanelState();
}

class _DevSimulationPanelState extends State<DevSimulationPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.controller.env.devSimulationEnabled) {
      return const SizedBox.shrink();
    }

    if (!_expanded) {
      return Material(
        color: StreetEyeColors.navDarkSurface.withValues(alpha: 0.92),
        borderRadius: StreetEyeRadii.pillRadius,
        elevation: 4,
        child: InkWell(
          borderRadius: StreetEyeRadii.pillRadius,
          onTap: () => setState(() => _expanded = true),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.science_rounded, size: 16, color: Colors.amberAccent),
                SizedBox(width: 6),
                Text(
                  'Thử cảnh báo',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final c = widget.controller;
    return Material(
      color: StreetEyeColors.navDarkSurface.withValues(alpha: 0.96),
      borderRadius: StreetEyeRadii.card,
      elevation: 8,
      child: Container(
        width: 300,
        padding: const EdgeInsets.all(StreetEyeSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.science_rounded, size: 18, color: Colors.amberAccent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Kiểm thử cảnh báo (${c.env.useMockData ? 'MOCK' : 'LIVE API'})',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() => _expanded = false),
                  icon: const Icon(Icons.close, color: Colors.white70, size: 18),
                  constraints: const BoxConstraints(
                    minWidth: StreetEyeSpacing.minTouchTarget,
                    minHeight: StreetEyeSpacing.minTouchTarget,
                  ),
                ),
              ],
            ),
            const SizedBox(height: StreetEyeSpacing.xs),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _SimChip(
                  label: 'Ghim nguy hiểm trên tuyến',
                  onTap: c.devInjectSampleHazardsOnRoute,
                ),
                _SimChip(
                  label: 'Mốc có ảnh (90m)',
                  onTap: () => c.devSimulateApproachingTurn(withPhoto: true),
                ),
                _SimChip(
                  label: 'Mốc thiếu ảnh',
                  onTap: () => c.devSimulateApproachingTurn(withPhoto: false),
                ),
                _SimChip(
                  label: 'Ảnh lỗi 404',
                  onTap: () => c.devSimulateApproachingTurn(
                    withPhoto: true,
                    brokenImageUrl: true,
                  ),
                ),
                _SimChip(
                  label: 'Đã qua rẽ (tự ẩn)',
                  onTap: c.devSimulatePassedTurn,
                ),
                _SimChip(
                  label: 'Ổ gà 80m',
                  onTap: () => c.devSimulateApproachingHazard(
                    distanceMeters: 80,
                    category: HazardCategory.pothole,
                  ),
                ),
                _SimChip(
                  label: 'Ổ gà 20m',
                  onTap: () => c.devSimulateApproachingHazard(
                    distanceMeters: 20,
                    category: HazardCategory.pothole,
                  ),
                ),
                _SimChip(
                  label: 'Ngập nước 50m',
                  onTap: () => c.devSimulateApproachingHazard(
                    distanceMeters: 50,
                    category: HazardCategory.flood,
                  ),
                ),
                _SimChip(
                  label: 'Ẩn pill cảnh báo',
                  onTap: c.devClearApproachingHazard,
                ),
                _SimChip(
                  label: c.isSimulatedOffline ? 'Bật lại mạng' : 'Giả lập mất mạng',
                  active: c.isSimulatedOffline,
                  onTap: c.devToggleSimulatedOffline,
                ),
                _SimChip(
                  label: c.isGpsWeak ? 'Tắt GPS yếu' : 'Giả lập GPS yếu',
                  active: c.isGpsWeak,
                  onTap: c.devToggleSimulatedGpsWeak,
                ),
                _SimChip(
                  label: 'Xác thực Vẫn còn/Đã hết (5s)',
                  onTap: c.devSimulatePassedHazardForVerification,
                ),
                _SimChip(
                  label: '+1 cú xóc (Sau chuyến)',
                  onTap: () => c.devSimulateBumpForPostRide(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SimChip extends StatelessWidget {
  const _SimChip({
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: StreetEyeRadii.sm == 8
          ? const BorderRadius.all(Radius.circular(8))
          : StreetEyeRadii.control,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: active ? StreetEyeColors.accentOrange : const Color(0xFF1E293B),
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          border: Border.all(
            color: active ? StreetEyeColors.accentOrange : const Color(0xFF334155),
          ),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
