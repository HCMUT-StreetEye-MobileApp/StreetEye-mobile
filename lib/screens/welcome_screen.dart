import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../services/preferences/app_preferences.dart';
import '../ui/theme/app_colors.dart';
import '../ui/theme/app_spacing.dart';
import '../ui/theme/app_text.dart';
import '../ui/widgets/app_button.dart';
import '../ui/widgets/app_icon.dart';
import '../ui/widgets/hazard_marker.dart';

/// Shows [WelcomeScreen] once before [child] on the very first app launch.
///
/// Tapping "Bắt đầu" saves `hasSeenWelcome = true` in [AppPreferences] and
/// hands control to [child] (typically `LocationGate`).
class WelcomeGate extends StatefulWidget {
  const WelcomeGate({
    super.key,
    required this.child,
    this.preferences,
    this.preferencesLoader,
  });

  final Widget child;
  final AppPreferences? preferences;
  final Future<AppPreferences> Function()? preferencesLoader;

  @override
  State<WelcomeGate> createState() => _WelcomeGateState();
}

class _WelcomeGateState extends State<WelcomeGate> {
  AppPreferences? _prefs;
  bool _resolved = false;
  bool _seen = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final provided = widget.preferences;
    if (provided != null) {
      _prefs = provided;
      _seen = provided.hasSeenWelcome;
      _resolved = true;
    } else {
      _loadPreferences();
    }
  }

  Future<void> _loadPreferences() async {
    final loader = widget.preferencesLoader ?? AppPreferences.load;
    try {
      final prefs = await loader();
      if (!mounted) return;
      setState(() {
        _prefs = prefs;
        _seen = prefs.hasSeenWelcome;
        _resolved = true;
      });
    } on Object {
      // Never trap the rider on a loading screen if local storage fails.
      if (!mounted) return;
      setState(() {
        _seen = true;
        _resolved = true;
      });
    }
  }

  Future<void> _completeWelcome() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _prefs?.setHasSeenWelcome(true);
    } on Object {
      // Proceed even if persisting the flag fails.
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _seen = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_seen) return widget.child;
    if (!_resolved) {
      return const Scaffold(
        backgroundColor: AppColors.bgSurface,
        body: Center(child: AppSpinner(size: 28, color: AppColors.brandPrimary)),
      );
    }
    return WelcomeScreen(busy: _saving, onStart: _completeWelcome);
  }
}

/// First-launch welcome screen introducing voice alerts, 1-tap reporting,
/// and community verification before requesting location permission.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({
    super.key,
    required this.onStart,
    this.busy = false,
  });

  final VoidCallback onStart;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgSurface,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.screenMargin),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: AppSpace.s8, bottom: AppSpace.s16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _WelcomeIllustration(),
                      const SizedBox(height: AppSpace.s16),
                      const _BrandLogo(),
                      const SizedBox(height: AppSpace.s16),
                      Text(
                        'Biết trước ổ gà, ngập nước trên đường bạn sắp đi',
                        style: AppText.titleL.copyWith(color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: AppSpace.s16),
                      const _BenefitRow(
                        icon: AppIcons.alert,
                        color: AppColors.hazardPothole,
                        text: 'Cảnh báo bằng giọng nói trước khi tới điểm nguy hiểm',
                      ),
                      const SizedBox(height: AppSpace.s16),
                      const _BenefitRow(
                        icon: AppIcons.flag,
                        color: AppColors.statusActive,
                        text: 'Báo nhanh 1 chạm ngay khi đang chạy xe',
                      ),
                      const SizedBox(height: AppSpace.s16),
                      const _BenefitRow(
                        icon: AppIcons.users,
                        color: AppColors.brandPrimary,
                        text: 'Cộng đồng cùng xác thực – càng nhiều người càng chính xác',
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: AppSpace.s12, bottom: AppSpace.s16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: AppButton(
                        label: 'Bắt đầu',
                        loading: busy,
                        onPressed: onStart,
                      ),
                    ),
                    const SizedBox(height: AppSpace.s8),
                    Text(
                      'Bản thử nghiệm · dữ liệu demo tại ĐHQG TP.HCM và Quận\u00A010',
                      textAlign: TextAlign.center,
                      style: AppText.caption.copyWith(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrandLogo extends StatelessWidget {
  const _BrandLogo();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 44,
          height: 44,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.brandPrimary,
            borderRadius: BorderRadius.circular(18),
          ),
          child: SvgPicture.asset(
            'assets/images/brand_logo_mark.svg',
            width: 44,
            height: 44,
            excludeFromSemantics: true,
          ),
        ),
        const SizedBox(width: AppSpace.s12),
        Text.rich(
          TextSpan(
            style: AppText.display,
            children: const [
              TextSpan(text: 'Street', style: TextStyle(color: AppColors.textPrimary)),
              TextSpan(text: 'Eye', style: TextStyle(color: AppColors.brandPrimary)),
            ],
          ),
        ),
      ],
    );
  }
}

class _BenefitRow extends StatelessWidget {
  const _BenefitRow({
    required this.icon,
    required this.color,
    required this.text,
  });

  final AppIcons icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: AppIcon(icon, size: 18, color: AppColors.textOnColor),
        ),
        const SizedBox(width: AppSpace.s12),
        Expanded(
          child: Text(
            text,
            style: AppText.body.copyWith(color: AppColors.textPrimary),
          ),
        ),
      ],
    );
  }
}

class _WelcomeIllustration extends StatelessWidget {
  const _WelcomeIllustration();

  static const double _artWidth = 390;
  static const double _artHeight = 844;
  static const double _cardHeight = 260;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: SizedBox(
          width: double.infinity,
          height: _cardHeight,
          child: ColoredBox(
            color: AppColors.mapLand,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final centerX = constraints.maxWidth / 2;
                final artLeft = centerX - _artWidth / 2;
                return Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    Positioned(
                      left: artLeft,
                      top: -200,
                      width: _artWidth,
                      height: _artHeight,
                      child: SvgPicture.asset(
                        'assets/images/welcome_map_bg.svg',
                        width: _artWidth,
                        height: _artHeight,
                        excludeFromSemantics: true,
                      ),
                    ),
                    Positioned(
                      left: artLeft,
                      top: -200,
                      width: _artWidth,
                      height: _artHeight,
                      child: SvgPicture.asset(
                        'assets/images/welcome_route.svg',
                        width: _artWidth,
                        height: _artHeight,
                        excludeFromSemantics: true,
                      ),
                    ),
                    Positioned(
                      left: centerX - 59 - 24,
                      top: 138,
                      child: const IgnorePointer(
                        child: HazardMarker(type: HazardType.pothole, verified: true),
                      ),
                    ),
                    Positioned(
                      left: centerX + 53 - 24,
                      top: 208,
                      child: const IgnorePointer(
                        child: HazardMarker(type: HazardType.flood, verified: true),
                      ),
                    ),
                    Positioned(
                      left: centerX + 93 - 24,
                      top: 208,
                      child: const IgnorePointer(
                        child: HazardMarker(type: HazardType.construction, verified: false),
                      ),
                    ),
                    Positioned(
                      left: centerX - 59 - 28,
                      top: 200,
                      width: 56,
                      height: 56,
                      child: SvgPicture.asset(
                        'assets/images/map_user_location.svg',
                        width: 56,
                        height: 56,
                        excludeFromSemantics: true,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
