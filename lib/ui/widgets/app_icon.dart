import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';

/// The icon set from the Figma design system: 2 px strokes on a 24 px grid.
enum AppIcons {
  alert('alert'),
  pothole('pothole'),
  flood('flood'),
  construction('construction'),
  unknown('unknown'),
  camera('camera'),
  check('check'),
  x('x'),
  turnRight('turn_right'),
  turnLeft('turn_left'),
  layers('layers'),
  locate('locate'),
  search('search'),
  user('user'),
  map('map'),
  route('route'),
  clock('clock'),
  wifiOff('wifi_off'),
  volume('volume'),
  chevronLeft('chevron_left'),
  chevronRight('chevron_right'),
  image('image'),
  refresh('refresh'),
  activity('activity'),
  shieldCheck('shield_check'),
  flag('flag'),
  upload('upload'),
  users('users'),
  plus('plus'),
  navigation('navigation'),
  spinner('spinner');

  const AppIcons(this._file);
  final String _file;

  String get asset => 'assets/icons/$_file.svg';
}

/// Draws one of [AppIcons] in a single color.
///
/// Without [color] it takes the color of the surrounding [IconTheme], so an
/// icon inside a button matches the button's label.
class AppIcon extends StatelessWidget {
  const AppIcon(this.icon, {super.key, this.size, this.color, this.semanticLabel});

  final AppIcons icon;
  final double? size;
  final Color? color;

  /// Leave null when a text label next to the icon already says the same.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final side = size ?? theme.size ?? 24;
    return SvgPicture.asset(
      icon.asset,
      width: side,
      height: side,
      colorFilter: ColorFilter.mode(color ?? theme.color ?? AppColors.textPrimary, BlendMode.srcIn),
      semanticsLabel: semanticLabel,
      excludeFromSemantics: semanticLabel == null,
    );
  }
}

/// The spinner icon turning once a second, for loading states.
class AppSpinner extends StatefulWidget {
  const AppSpinner({super.key, this.size, this.color});

  final double? size;
  final Color? color;

  @override
  State<AppSpinner> createState() => _AppSpinnerState();
}

class _AppSpinnerState extends State<AppSpinner> with SingleTickerProviderStateMixin {
  late final _turns = AnimationController(vsync: this, duration: const Duration(seconds: 1))..repeat();

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _turns,
      child: AppIcon(AppIcons.spinner, size: widget.size, color: widget.color),
    );
  }
}
