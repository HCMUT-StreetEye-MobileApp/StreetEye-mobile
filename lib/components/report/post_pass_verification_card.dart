import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/contributions/contribution.dart';
import '../../services/radar/radar_models.dart';
import '../../ui/theme/app_colors.dart';
import '../../ui/theme/app_shadows.dart';
import '../../ui/theme/app_spacing.dart';
import '../../ui/theme/app_text.dart';
import '../../ui/widgets/app_button.dart';
import '../../ui/widgets/app_icon.dart';
import '../../ui/widgets/hazard_marker.dart' as ui;

/// Post-pass verification card shown only when speed is below 10 km/h or stopped.
///
/// Auto-dismisses after [autoCloseDuration] without sending any vote.
class PostPassVerificationCard extends StatefulWidget {
  const PostPassVerificationCard({
    super.key,
    required this.hazard,
    required this.onVote,
    required this.onDismiss,
    this.autoCloseDuration = const Duration(seconds: 5),
  });

  final HazardPoint hazard;
  final ValueChanged<VerificationResult> onVote;
  final VoidCallback onDismiss;
  final Duration autoCloseDuration;

  /// Narrower button rows drop the icons so "Vẫn còn" / "Đã hết" are not cut.
  static const double minWidthForButtonIcons = 300;

  @override
  State<PostPassVerificationCard> createState() => _PostPassVerificationCardState();
}

class _PostPassVerificationCardState extends State<PostPassVerificationCard> {
  Timer? _tickTimer;
  Timer? _closeTimer;
  late DateTime _deadline;
  double _progress = 1.0;
  bool _voted = false;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  @override
  void didUpdateWidget(PostPassVerificationCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hazard.id != widget.hazard.id) {
      _cancelTimers();
      _progress = 1.0;
      _voted = false;
      _startTimer();
    }
  }

  void _submitVote(VerificationResult result) {
    if (_voted) return;
    _cancelTimers();
    setState(() => _voted = true);
    widget.onVote(result);
  }

  void _startTimer() {
    final totalMs = widget.autoCloseDuration.inMilliseconds.clamp(500, 30000);
    _deadline = DateTime.now().add(widget.autoCloseDuration);
    _tickTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      final leftMs = _deadline.difference(DateTime.now()).inMilliseconds;
      setState(() => _progress = (leftMs / totalMs).clamp(0.0, 1.0));
    });
    _closeTimer = Timer(widget.autoCloseDuration, () {
      if (mounted) widget.onDismiss();
    });
  }

  void _cancelTimers() {
    _tickTimer?.cancel();
    _tickTimer = null;
    _closeTimer?.cancel();
    _closeTimer = null;
  }

  @override
  void dispose() {
    _cancelTimers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (uiType, question) = switch (widget.hazard.type) {
      'flood' => (ui.HazardType.flood, 'Đoạn vừa qua còn ngập?'),
      'pothole' => (ui.HazardType.pothole, 'Ổ gà vừa qua còn không?'),
      'roadwork' => (ui.HazardType.construction, 'Công trình vừa qua còn không?'),
      _ => (ui.HazardType.unknown, 'Điểm vừa qua còn không?'),
    };
    final subtitle = widget.hazard.alertEligible
        ? 'Đang cảnh báo · bạn vừa đi qua'
        : 'Chờ xác thực · bạn vừa đi qua';
    final seconds = widget.autoCloseDuration.inSeconds.clamp(1, 30);

    return Container(
      padding: const EdgeInsets.all(AppSpace.s16),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: AppShadows.floating,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: uiType.color, shape: BoxShape.circle),
                child: AppIcon(uiType.icon, size: 24, color: AppColors.textOnColor),
              ),
              const SizedBox(width: AppSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(question, style: AppText.titleM.copyWith(color: AppColors.textPrimary)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: AppText.bodySmall.copyWith(color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.s12),
          LayoutBuilder(
            builder: (context, constraints) {
              // Navigation leaves room for the "Báo" button beside this card,
              // so the buttons can be too narrow for icon and label together.
              // The label matters more; the colour still tells them apart.
              final showIcons =
                  constraints.maxWidth >= PostPassVerificationCard.minWidthForButtonIcons;
              return Row(
                children: [
                  Expanded(
                    child: AppButton(
                      label: 'Vẫn còn',
                      icon: showIcons ? AppIcons.alert : null,
                      variant: AppButtonVariant.danger,
                      onPressed: _voted ? null : () => _submitVote(VerificationResult.stillPresent),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppButton(
                      label: 'Đã hết',
                      icon: showIcons ? AppIcons.check : null,
                      variant: AppButtonVariant.success,
                      onPressed: _voted ? null : () => _submitVote(VerificationResult.cleared),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: AppSpace.s12),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: _progress,
              minHeight: 4,
              color: AppColors.brandPrimary,
              backgroundColor: AppColors.borderDefault,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Tự đóng sau $seconds giây, không gửi phiếu',
            style: AppText.caption.copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}
