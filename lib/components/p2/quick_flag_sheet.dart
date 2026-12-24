import 'dart:async';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../services/contributions/contribution.dart';
import '../../theme/streeteye_tokens.dart';

/// Outcome returned when [QuickFlagSheet] closes.
class QuickFlagResult {
  const QuickFlagResult({
    required this.hazardType,
    required this.timedOut,
  });

  /// Selected hazard type, or `null` if the 4-second countdown expired.
  final HazardType? hazardType;
  final bool timedOut;

  String get labelVi => switch (hazardType) {
        HazardType.pothole => 'Ổ gà',
        HazardType.flood => 'Ngập nước',
        HazardType.roadwork => 'Công trình',
        HazardType.unknown => 'Khác',
        null => 'Chưa phân loại',
      };
}

/// Default P2 1-Tap Quick Flag modal sheet with a 4-second countdown (TASK-07).
///
/// Mirrors the backend contract (`quick_flag_timeout_seconds: 4`):
/// - Tapping one of the 4 hazard types saves `classification_method: 'chosen'`.
/// - Letting the timer expire saves `classification_method: 'timeout'` with
///   `hazard_type: 'unknown'`.
/// - Tapping "Hủy" cancels the timer and records nothing.
class QuickFlagSheet extends StatefulWidget {
  const QuickFlagSheet({
    super.key,
    required this.onSubmit,
    required this.onCancel,
    this.accuracyM,
    this.countdownDuration = const Duration(seconds: 4),
  });

  final ValueChanged<QuickFlagResult> onSubmit;
  final VoidCallback onCancel;
  final double? accuracyM;
  final Duration countdownDuration;

  static Future<QuickFlagResult?> show(
    BuildContext context, {
    double? accuracyM,
    Duration countdownDuration = const Duration(seconds: 4),
  }) {
    return showModalBottomSheet<QuickFlagResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => QuickFlagSheet(
        accuracyM: accuracyM,
        countdownDuration: countdownDuration,
        onSubmit: (result) => Navigator.of(sheetContext).pop(result),
        onCancel: () => Navigator.of(sheetContext).pop(null),
      ),
    );
  }

  @override
  State<QuickFlagSheet> createState() => _QuickFlagSheetState();
}

class _QuickFlagSheetState extends State<QuickFlagSheet> {
  static const _tickInterval = Duration(milliseconds: 100);
  Timer? _timer;
  late int _remainingMs;
  bool _resolved = false;

  @override
  void initState() {
    super.initState();
    _remainingMs = widget.countdownDuration.inMilliseconds;
    _timer = Timer.periodic(_tickInterval, _onTick);
  }

  void _onTick(Timer timer) {
    if (!mounted || _resolved) {
      timer.cancel();
      return;
    }
    final next = _remainingMs - _tickInterval.inMilliseconds;
    if (next <= 0) {
      timer.cancel();
      _resolve(const QuickFlagResult(hazardType: null, timedOut: true));
      return;
    }
    setState(() => _remainingMs = next);
  }

  void _resolve(QuickFlagResult result) {
    if (_resolved) return;
    _resolved = true;
    _timer?.cancel();
    widget.onSubmit(result);
  }

  void _cancel() {
    if (_resolved) return;
    _resolved = true;
    _timer?.cancel();
    widget.onCancel();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = widget.countdownDuration.inMilliseconds.clamp(1, 60000);
    final progress = (_remainingMs / totalMs).clamp(0.0, 1.0);
    final secondsLeft = (_remainingMs / 1000).ceil().clamp(1, 60);
    final isGpsWeak = widget.accuracyM == null || widget.accuracyM! > 30;

    return Container(
      decoration: const BoxDecoration(
        color: StreetEyeColors.surfaceWhite,
        borderRadius: StreetEyeRadii.bottomSheet,
        boxShadow: StreetEyeShadows.bottomSheet,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            StreetEyeSpacing.xl,
            StreetEyeSpacing.md,
            StreetEyeSpacing.xl,
            StreetEyeSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: StreetEyeSpacing.md),
                  decoration: const BoxDecoration(
                    color: StreetEyeColors.borderLight,
                    borderRadius: StreetEyeRadii.pillRadius,
                  ),
                ),
              ),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Bạn đang thấy nguy hiểm gì?',
                      style: StreetEyeTypography.titleLarge,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: StreetEyeColors.quickFlagRedSoft,
                      borderRadius: StreetEyeRadii.pillRadius,
                    ),
                    child: Text(
                      'Tự lưu sau ${secondsLeft}s',
                      style: StreetEyeTypography.caption.copyWith(
                        color: StreetEyeColors.quickFlagRed,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: StreetEyeSpacing.sm),
              ClipRRect(
                borderRadius: StreetEyeRadii.pillRadius,
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 6,
                  backgroundColor: StreetEyeColors.surfaceSubtle,
                  color: StreetEyeColors.quickFlagRed,
                ),
              ),
              const SizedBox(height: StreetEyeSpacing.sm),
              Text(
                isGpsWeak
                    ? widget.accuracyM == null
                        ? 'GPS chưa rõ độ chính xác — báo cáo sẽ lưu kèm vị trí hiện tại.'
                        : 'GPS yếu (±${widget.accuracyM!.round()} m) — vị trí có thể hơi lệch.'
                    : 'Ghi nhận tại vị trí GPS hiện tại (±${widget.accuracyM!.round()} m).',
                style: StreetEyeTypography.caption.copyWith(
                  color: isGpsWeak
                      ? StreetEyeColors.warningInk
                      : StreetEyeColors.inkSecondary,
                  fontWeight: isGpsWeak ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
              const SizedBox(height: StreetEyeSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: _HazardChoiceCard(
                      label: 'Ổ gà',
                      icon: Icons.warning_amber_rounded,
                      color: StreetEyeColors.hazardPothole,
                      bgColor: StreetEyeColors.warningBg,
                      onTap: () {
                        HapticFeedback.mediumImpact();
                        _resolve(const QuickFlagResult(
                          hazardType: HazardType.pothole,
                          timedOut: false,
                        ));
                      },
                    ),
                  ),
                  const SizedBox(width: StreetEyeSpacing.md),
                  Expanded(
                    child: _HazardChoiceCard(
                      label: 'Ngập nước',
                      icon: Icons.water_drop_rounded,
                      color: StreetEyeColors.hazardFlood,
                      bgColor: StreetEyeColors.primaryBlueSoft,
                      onTap: () {
                        HapticFeedback.mediumImpact();
                        _resolve(const QuickFlagResult(
                          hazardType: HazardType.flood,
                          timedOut: false,
                        ));
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: StreetEyeSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: _HazardChoiceCard(
                      label: 'Công trình',
                      icon: Icons.construction_rounded,
                      color: StreetEyeColors.hazardRoadwork,
                      bgColor: const Color(0xFFFFEDD5),
                      onTap: () {
                        HapticFeedback.mediumImpact();
                        _resolve(const QuickFlagResult(
                          hazardType: HazardType.roadwork,
                          timedOut: false,
                        ));
                      },
                    ),
                  ),
                  const SizedBox(width: StreetEyeSpacing.md),
                  Expanded(
                    child: _HazardChoiceCard(
                      label: 'Khác',
                      icon: Icons.more_horiz_rounded,
                      color: StreetEyeColors.inkSecondary,
                      bgColor: StreetEyeColors.surfaceSubtle,
                      onTap: () {
                        HapticFeedback.mediumImpact();
                        _resolve(const QuickFlagResult(
                          hazardType: HazardType.unknown,
                          timedOut: false,
                        ));
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: StreetEyeSpacing.md),
              OutlinedButton(
                onPressed: _cancel,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                ),
                child: const Text('Hủy'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HazardChoiceCard extends StatelessWidget {
  const _HazardChoiceCard({
    required this.label,
    required this.icon,
    required this.color,
    required this.bgColor,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final Color bgColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Báo $label',
      child: Material(
        color: bgColor,
        borderRadius: StreetEyeRadii.card,
        child: InkWell(
          borderRadius: StreetEyeRadii.card,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 72),
            padding: const EdgeInsets.symmetric(
              horizontal: StreetEyeSpacing.md,
              vertical: StreetEyeSpacing.md,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: color, size: 28),
                const SizedBox(height: 6),
                Text(
                  label,
                  style: StreetEyeTypography.labelBold.copyWith(
                    color: StreetEyeColors.inkPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
