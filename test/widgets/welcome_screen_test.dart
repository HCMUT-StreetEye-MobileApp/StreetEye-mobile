import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:streeteye_test/screens/welcome_screen.dart';
import 'package:streeteye_test/services/preferences/app_preferences.dart';
import 'package:streeteye_test/ui/theme/app_theme.dart';

void _phoneViewport(WidgetTester tester, [Size size = const Size(360, 800)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('first launch shows welcome screen, tapping start saves flag and opens map',
      (tester) async {
    _phoneViewport(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await AppPreferences.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: WelcomeGate(
          preferences: prefs,
          child: const Scaffold(body: Text('MAP')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Biết trước ổ gà, ngập nước trên đường bạn sắp đi'), findsOneWidget);
    expect(find.text('Cảnh báo bằng giọng nói trước khi tới điểm nguy hiểm'), findsOneWidget);
    expect(find.text('Báo nhanh 1 chạm ngay khi đang chạy xe'), findsOneWidget);
    expect(find.text('Cộng đồng cùng xác thực – càng nhiều người càng chính xác'), findsOneWidget);
    expect(find.text('Bản thử nghiệm · dữ liệu demo tại ĐHQG TP.HCM và Quận\u00A010'), findsOneWidget);
    expect(find.text('MAP'), findsNothing);

    await tester.tap(find.text('Bắt đầu'));
    await tester.pumpAndSettle();

    expect(prefs.hasSeenWelcome, isTrue);
    expect(find.text('MAP'), findsOneWidget);
  });

  testWidgets('second launch skips welcome screen and goes straight to map',
      (tester) async {
    _phoneViewport(tester, const Size(390, 844));
    SharedPreferences.setMockInitialValues({
      AppPreferences.hasSeenWelcomeKey: true,
    });
    final prefs = await AppPreferences.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: WelcomeGate(
          preferences: prefs,
          child: const Scaffold(body: Text('MAP')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('MAP'), findsOneWidget);
    expect(find.text('Bắt đầu'), findsNothing);
  });

  testWidgets('async preferences load shows welcome only when unseen',
      (tester) async {
    _phoneViewport(tester);
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: const WelcomeGate(
          preferencesLoader: AppPreferences.load,
          child: Scaffold(body: Text('MAP')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bắt đầu'), findsOneWidget);
    expect(find.text('MAP'), findsNothing);
  });
}
