import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../services/adapters/p2_hooks.dart';
import '../state/navigation_controller.dart';
import '../theme/streeteye_tokens.dart';
import '../ui/widgets/app_bottom_nav.dart';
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

  void _openMapTab() {
    setState(() => _tabIndex = 0);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final hasFourTabs = widget.p2Hooks.hasPrimaryTabs;
    return ListenableBuilder(
      listenable: Listenable.merge([c, c.contributions]),
      builder: (context, _) {
        final isNavigating = c.phase == P1NavigationPhase.navigating;
        final pendingBumpsCount = c.contributions.pendingBumps.length;
        final maxIndex = hasFourTabs ? 3 : 1;
        final safeTabIndex = _tabIndex.clamp(0, maxIndex);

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

        final List<Widget> tabChildren = hasFourTabs
            ? [
                findRouteBody,
                widget.p2Hooks.tripsTabBuilder!(context, _openMapTab),
                widget.p2Hooks.contributionsTabBuilder!(context, c.contributions),
                widget.p2Hooks.profileTabBuilder!(context),
              ]
            : [
                findRouteBody,
                widget.p2Hooks.postRideTabBuilder?.call(
                      context,
                      c.contributions,
                    ) ??
                    PostRideBridgeScreen(contributions: c.contributions),
              ];

        return PopScope(
          canPop: safeTabIndex == 0 && c.phase == P1NavigationPhase.explore,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (safeTabIndex != 0) {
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
                    index: safeTabIndex,
                    children: tabChildren,
                  ),
            bottomNavigationBar: isNavigating
                ? null
                : hasFourTabs
                    ? AppBottomNav(
                        current: AppTab.values[safeTabIndex],
                        onSelect: (tab) => setState(() => _tabIndex = tab.index),
                      )
                    : Container(
                        decoration: const BoxDecoration(
                          border: Border(
                            top: BorderSide(color: StreetEyeColors.borderLight),
                          ),
                        ),
                        child: NavigationBar(
                          selectedIndex: safeTabIndex,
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
