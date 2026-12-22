import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';
import '../contributions/contribution_repository.dart';
import '../radar/radar_models.dart';

/// Clean integration slots provided by P1 so P2 can plug in Quick Flag,
/// Verification Bar, and Post-Ride Review without touching P1 map code.
class P2IntegrationHooks {
  const P2IntegrationHooks({
    this.onQuickFlagPressed,
    this.verificationBarBuilder,
    this.postRideTabBuilder,
  });

  /// Invoked when the rider taps the bottom-right red "Báo" FAB during navigation.
  final void Function(BuildContext context, Position? currentPosition, String dataMode)?
      onQuickFlagPressed;

  /// Optional slot above the bottom navigation bar for P2's 5-second "Vẫn còn / Đã hết" bar.
  final Widget Function(BuildContext context, HazardPoint? recentlyPassedHazard)?
      verificationBarBuilder;

  /// Optional custom screen for the "Sau chuyến" tab (defaults to P1's bridge screen
  /// backed by P4's `ContributionRepository`).
  final Widget Function(BuildContext context, ContributionRepository contributions)?
      postRideTabBuilder;
}
