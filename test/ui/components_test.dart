import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streeteye_test/ui/theme/app_theme.dart';
import 'package:streeteye_test/ui/widgets/app_bottom_nav.dart';
import 'package:streeteye_test/ui/widgets/app_list_row.dart';
import 'package:streeteye_test/ui/widgets/app_icon.dart';
import 'package:streeteye_test/ui/widgets/app_toast.dart';
import 'package:streeteye_test/ui/widgets/bump_card.dart';
import 'package:streeteye_test/ui/widgets/hazard_marker.dart';
import 'package:streeteye_test/ui/widgets/trip_card.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
      MaterialApp(theme: buildAppTheme(), home: Scaffold(body: Center(child: child))),
    );

void main() {
  testWidgets('a pending bump card offers skip and confirm', (tester) async {
    final taps = <String>[];
    await _pump(
      tester,
      BumpCard(
        state: BumpCardState.pending,
        title: '09:57 · Lý Thường Kiệt',
        subtitle: 'Xóc mạnh · GPS ±6 m',
        onSkip: () => taps.add('skip'),
        onConfirm: () => taps.add('confirm'),
      ),
    );

    await tester.tap(find.text('Bỏ qua'));
    await tester.tap(find.text('Là ổ gà'));
    expect(taps, ['skip', 'confirm']);
  });

  testWidgets('sent and skipped bump cards have no actions', (tester) async {
    for (final state in [BumpCardState.sent, BumpCardState.skipped]) {
      await _pump(tester, BumpCard(state: state, title: 't', subtitle: 's'));
      expect(find.text('Bỏ qua'), findsNothing);
    }
    expect(find.text('Đã bỏ qua'), findsOneWidget);
  });

  testWidgets('a trip card shows how many bumps wait for review', (tester) async {
    await _pump(tester, const TripCard(title: 'Hôm nay', subtitle: '5,1 km', bumpsToReview: 3));
    expect(find.text('3 lần xóc chờ xem lại'), findsOneWidget);

    await _pump(tester, const TripCard(title: 'Hôm qua', subtitle: '7,1 km', bumpsToReview: 0));
    expect(find.text('Đã xem lại'), findsOneWidget);
  });

  testWidgets('hazard markers have a 48 px touch area and say their state', (tester) async {
    var taps = 0;
    await _pump(tester, HazardMarker(type: HazardType.flood, verified: false, onTap: () => taps++));

    expect(tester.getSize(find.byType(HazardMarker)), const Size(48, 48));
    expect(find.bySemanticsLabel('Ngập, chờ xác thực'), findsOneWidget);
    await tester.tap(find.byType(HazardMarker));
    expect(taps, 1);
  });

  testWidgets('tapping a toggle row flips the setting', (tester) async {
    bool? changed;
    await _pump(
      tester,
      AppListRow.toggle(icon: AppIcons.volume, title: 'Giọng nói', toggled: true, onToggle: (v) => changed = v),
    );

    await tester.tap(find.text('Giọng nói'));
    expect(changed, isFalse);
  });

  testWidgets('the bottom nav reports the tapped tab', (tester) async {
    AppTab? tapped;
    await _pump(tester, AppBottomNav(current: AppTab.map, onSelect: (t) => tapped = t));

    await tester.tap(find.text('Đóng góp'));
    expect(tapped, AppTab.contributions);
  });

  testWidgets('a toast hides itself after 3 seconds', (tester) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showAppToast(context, type: AppToastType.success, title: 'Đã gửi'),
          child: const Text('go'),
        ),
      ),
    );

    await tester.tap(find.text('go'));
    await tester.pump();
    expect(find.text('Đã gửi'), findsOneWidget);
    // Overlay entries sit outside the Scaffold; without a Material the text
    // falls back to the yellow-underlined debug style.
    expect(
      DefaultTextStyle.of(tester.element(find.text('Đã gửi'))).style.decoration,
      isNot(TextDecoration.underline),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Đã gửi'), findsNothing);
  });
}
