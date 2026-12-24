import 'dart:async';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../services/contributions/contribution.dart';
import '../../services/radar/radar_models.dart';
import '../../theme/streeteye_tokens.dart';

/// Default P2 5-second Verification Bar ("Vẫn còn / Đã hết") shown right after
/// passing a known hazard (TASK-07).
///
/// Auto-dismisses silently after [countdownDuration] without sending a request.
class HazardVerificationBar extends StatefulWidget {
  const HazardVerificationBar({
    super.key,
    required this.hazard,
    required this.onRespond,
    required this.onDismiss,
    this.countdownDuration = const Duration(seconds: 5),
  });

  final HazardPoint hazard;
  final ValueChanged<VerificationResult> onRespond;
  final VoidCallback onDismiss;
  final Duration countdownDuration;

  static String hazardLabelVi(String type) => switch (type) {
        'pothole' => 'Ổ gà',
        'flood' => 'Ngập nước',
        'roadwork' => 'Công trình',
        _ => 'Điểm nguy hiểm',
      };

  @override
  State<HazardVerificationBar> createState() => _HazardVerificationBarState();
}

class _HazardVerificationBarState extends State<HazardVerificationBar> {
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

  @override
  void didUpdateWidget(covariant HazardVerificationBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hazard.id != widget.hazard.id) {
      _resolved = false;
      _timer?.cancel();
      _remainingMs = widget.countdownDuration.inMilliseconds;
      _timer = Timer.periodic(_tickInterval, _onTick);
    }
  }

  void _onTick(Timer timer) {
    if (!mounted || _resolved) {
      timer.cancel();
      return;
    }
    final next = _remainingMs - _tickInterval.inMilliseconds;
    if (next <= 0) {
      timer.cancel();
      _dismiss();
      return;
    }
    setState(() => _remainingMs = next);
  }

  void _respond(VerificationResult result) {
    if (_resolved) return;
    _resolved = true;
    _timer?.cancel();
    HapticFeedback.selectionClick();
    widget.onRespond(result);
  }

  void _dismiss() {
    if (_resolved) return;
    _resolved = true;
    _timer?.cancel();
    widget.onDismiss();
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
    final typeLabel = HazardVerificationBar.hazardLabelVi(widget.hazard.type);

    return Material(
      color: StreetEyeColors.navDarkSurface.withValues(alpha: 0.96),
      borderRadius: StreetEyeRadii.card,
      elevation: 8,
      child: Padding(
        padding: const EdgeInsets.all(StreetEyeSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.help_outline_rounded,
                  color: Colors.amberAccent,
                  size: 18,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '$typeLabel vừa đi qua?',
                    style: StreetEyeTypography.titleMedium.copyWith(
                      color: StreetEyeColors.inkOnDark,
                      fontSize: 14,
                    ),
                  ),
                ),
                Text(
                  '${secondsLeft}s',
                  style: StreetEyeTypography.caption.copyWith(
                    color: Colors.amberAccent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                IconButton(
                  onPressed: _dismiss,
                  icon: const Icon(
                    Icons.close_rounded,
                    color: StreetEyeColors.inkOnDarkMuted,
                    size: 18,
                  ),
                  constraints: const BoxConstraints(
                    minWidth: StreetEyeSpacing.minTouchTarget,
                    minHeight: StreetEyeSpacing.minTouchTarget,
                  ),
                  tooltip: 'Bỏ qua',
                ),
              ],
            ),
            ClipRRect(
              borderRadius: StreetEyeRadii.pillRadius,
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                backgroundColor: const Color(0xFF334155),
                color: Colors.amberAccent,
              ),
            ),
            const SizedBox(height: StreetEyeSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: () => _respond(VerificationResult.stillPresent),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: StreetEyeColors.accentOrange,
                      foregroundColor: StreetEyeColors.surfaceWhite,
                      minimumSize: const Size(0, 48),
                    ),
                    child: const Text('Vẫn còn'),
                  ),
                ),
                const SizedBox(width: StreetEyeSpacing.sm),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _respond(VerificationResult.cleared),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: StreetEyeColors.inkOnDark,
                      side: const BorderSide(color: Color(0xFF64748B)),
                      minimumSize: const Size(0, 48),
                    ),
                    child: const Text('Đã hết'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
