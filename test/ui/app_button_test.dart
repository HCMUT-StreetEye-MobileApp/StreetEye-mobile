import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streeteye_test/ui/theme/app_colors.dart';
import 'package:streeteye_test/ui/theme/app_theme.dart';
import 'package:streeteye_test/ui/widgets/app_button.dart';
import 'package:streeteye_test/ui/widgets/app_icon.dart';

Future<void> _pump(WidgetTester tester, Widget button) =>
    tester.pumpWidget(MaterialApp(theme: buildAppTheme(), home: Scaffold(body: Center(child: button))));

Color? _fill(WidgetTester tester) {
  final material = tester.widget<Material>(
    find.descendant(of: find.byType(FilledButton), matching: find.byType(Material)),
  );
  return material.color;
}

void main() {
  testWidgets('is 56 px tall and calls onPressed', (tester) async {
    var taps = 0;
    await _pump(tester, AppButton(label: 'Gửi', icon: AppIcons.check, onPressed: () => taps++));

    expect(tester.getSize(find.byType(AppButton)).height, 56);
    expect(_fill(tester), AppColors.brandPrimary);
    await tester.tap(find.text('Gửi'));
    expect(taps, 1);
  });

  testWidgets('darkens while pressed', (tester) async {
    await _pump(tester, AppButton(label: 'Vẫn còn', variant: AppButtonVariant.danger, onPressed: () {}));

    final gesture = await tester.startGesture(tester.getCenter(find.byType(AppButton)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(_fill(tester), AppColors.statusActivePressed);
    await gesture.up();
  });

  testWidgets('without onPressed it is disabled and grey', (tester) async {
    await _pump(tester, const AppButton(label: 'Gửi', onPressed: null));

    expect(_fill(tester), AppColors.bgDisabled);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).enabled, isFalse);
  });

  testWidgets('while loading it shows a spinner, keeps its color and ignores taps', (tester) async {
    var taps = 0;
    await _pump(
      tester,
      AppButton(label: 'Đang gửi', variant: AppButtonVariant.success, loading: true, onPressed: () => taps++),
    );

    expect(find.byType(AppSpinner), findsOneWidget);
    expect(_fill(tester), AppColors.statusResolved);
    await tester.tap(find.text('Đang gửi'), warnIfMissed: false);
    expect(taps, 0);
  });
}
