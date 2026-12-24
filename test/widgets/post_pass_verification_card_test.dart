import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streeteye_test/components/report/post_pass_verification_card.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/radar/radar_models.dart';
import 'package:streeteye_test/ui/theme/app_theme.dart';
import 'package:streeteye_test/ui/widgets/app_button.dart';

void main() {
  testWidgets('voting disables buttons and cancels auto-dismiss so only one vote fires',
      (tester) async {
    final votes = <VerificationResult>[];
    var dismissed = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: PostPassVerificationCard(
            hazard: HazardPoint(
              id: 'hz-pass-1',
              type: 'flood',
              severity: 'high',
              lat: 10.77,
              lng: 106.66,
              alertEligible: true,
            ),
            onVote: votes.add,
            onDismiss: () => dismissed++,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Đã hết'));
    await tester.pump();
    await tester.tap(find.text('Vẫn còn'));
    await tester.pump(const Duration(seconds: 6));

    expect(votes, [VerificationResult.cleared]);
    expect(dismissed, 0);

    final buttons = tester.widgetList<AppButton>(find.byType(AppButton));
    expect(buttons.every((b) => b.onPressed == null), isTrue);
  });
}
