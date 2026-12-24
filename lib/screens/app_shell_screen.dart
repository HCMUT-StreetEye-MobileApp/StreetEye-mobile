import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../services/adapters/p2_hooks.dart';
import '../state/navigation_controller.dart';
import '../theme/streeteye_tokens.dart';
import 'active_navigation_screen.dart';
import 'find_route_screen.dart';
import 'post_ride_placeholder_screen.dart';
import 'route_preview_screen.dart';

/// Top-level navigation shell with two clear primary flows:
/// - Tab 0: "Tìm đường" (Explore -> Route Preview -> Active Navigation)
/// - Tab 1: "Sau chuyến" (Post-Ride Review bridge for P2/P4)
///
/// Automatically hides the bottom navigation bar during Active Navigation to
/// maximize map clarity and prevent accidental tab taps while riding.
class StreetEyeAppShell extends StatefulWidget {
  const StreetEyeAppShell({
    super.key,
    required this.controller,
    this.p2Hooks = const P2IntegrationHooks(),
    this.disableNetworkTiles = false,
  });

  final NavigationController controller;
  final P2IntegrationHooks p2Hooks;
  final bool disableNetworkTiles;

  @override
  State<StreetEyeAppShell> createState() => _StreetEyeAppShellState();
}

class _StreetEyeAppShellState extends State<StreetEyeAppShell> {
  int _tabIndex = 0;
  AppLifecycleListener? _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onStateChange: (state) {
        unawaited(
          widget.controller.onAppLifecycleChanged(
            state == AppLifecycleState.resumed,
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    super.dispose();
  }

  void _openPostRideTab() {
    setState(() => _tabIndex = 1);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([c, c.contributions]),
      builder: (context, _) {
        final isNavigating = c.phase == P1NavigationPhase.navigating;
        final pendingBumpsCount = c.contributions.pendingBumps.length;

        final findRouteBody = switch (c.phase) {
          P1NavigationPhase.explore => FindRouteScreen(
              controller: c,
              onHazardTap: widget.p2Hooks.onHazardTap,
              disableNetworkTiles: widget.disableNetworkTiles,
            ),
          P1NavigationPhase.routePreview => RoutePreviewScreen(
              controller: c,
              onHazardTap: widget.p2Hooks.onHazardTap,
              disableNetworkTiles: widget.disableNetworkTiles,
            ),
          P1NavigationPhase.navigating => ActiveNavigationScreen(
              controller: c,
              p2Hooks: widget.p2Hooks,
              onNavigateToPostRide: _openPostRideTab,
              disableNetworkTiles: widget.disableNetworkTiles,
            ),
        };

        final postRideBody = widget.p2Hooks.postRideTabBuilder?.call(
              context,
              c.contributions,
            ) ??
            PostRideBridgeScreen(contributions: c.contributions);

        return PopScope(
          canPop: _tabIndex == 0 && c.phase == P1NavigationPhase.explore,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_tabIndex != 0) {
              setState(() => _tabIndex = 0);
              return;
            }
            if (c.phase == P1NavigationPhase.navigating) {
              unawaited(c.exitNavigation(keepPreview: true));
            } else if (c.phase == P1NavigationPhase.routePreview) {
              c.backToExplore();
            }
          },
          child: Scaffold(
            resizeToAvoidBottomInset: !isNavigating,
            body: isNavigating
                ? findRouteBody
                : IndexedStack(
                    index: _tabIndex,
                    children: [findRouteBody, postRideBody],
                  ),
            bottomNavigationBar: isNavigating
                ? null
                : Container(
                    decoration: const BoxDecoration(
                      border: Border(
                        top: BorderSide(color: StreetEyeColors.borderLight),
                      ),
                    ),
                    child: NavigationBar(
                      selectedIndex: _tabIndex,
                      onDestinationSelected: (idx) =>
                          setState(() => _tabIndex = idx),
                      destinations: [
                        const NavigationDestination(
                          icon: Icon(Icons.map_outlined),
                          selectedIcon: Icon(Icons.map_rounded),
                          label: 'Tìm đường',
                        ),
                        NavigationDestination(
                          icon: Badge(
                            isLabelVisible: pendingBumpsCount > 0,
                            label: Text('$pendingBumpsCount'),
                            child: const Icon(Icons.history_outlined),
                          ),
                          selectedIcon: Badge(
                            isLabelVisible: pendingBumpsCount > 0,
                            label: Text('$pendingBumpsCount'),
                            child: const Icon(Icons.history_rounded),
                          ),
                          label: 'Sau chuyến',
                        ),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }
}
