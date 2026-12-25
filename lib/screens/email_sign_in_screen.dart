import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../components/report/email_sign_in_controller.dart';
import '../services/adapters/supabase_anon_session_provider.dart';
import '../ui/theme/app_colors.dart';
import '../ui/theme/app_spacing.dart';
import '../ui/theme/app_text.dart';
import '../ui/widgets/app_banner.dart';
import '../ui/widgets/app_button.dart';
import '../ui/widgets/app_icon.dart';
import '../ui/widgets/app_text_field.dart';
import '../ui/widgets/app_top_bar.dart';

/// Launches the sign-in flow:
/// - Step 1: bottom sheet with Google sign-in, where this build supports it, and
///   the email field (sending, error, retry states).
/// - Step 2: full-screen 6-digit code entry with resend countdown, wrong-code
///   error, resend-failure state, and account-switch warning when the email
///   already belongs to a different account.
///
/// Resolves to [OtpVerified] on success or `null` if the rider backs out.
abstract final class EmailSignInFlow {
  static Future<OtpVerified?> show(
    BuildContext context, {
    required EmailOtpAuthClient auth,
    int queuedCount = 0,
    String? initialEmail,
    OtpFlowMode? preferredMode,
    String? expectedUserId,
    String title = 'Đăng nhập để gửi báo cáo',
    Duration resendCooldown = const Duration(seconds: 60),
    EmailSignInController? controller,
  }) {
    final owned = controller ??
        EmailSignInController(
          auth: auth,
          initialEmail: initialEmail,
          preferredMode: preferredMode,
          resendCooldown: resendCooldown,
        );
    final shouldDispose = controller == null;

    return Navigator.of(context)
        .push<OtpVerified>(
      PageRouteBuilder<OtpVerified>(
        opaque: false,
        barrierDismissible: true,
        barrierColor: AppColors.bgScrim.withValues(alpha: 0.5),
        pageBuilder: (_, _, _) => EmailSignInView(
          controller: owned,
          queuedCount: queuedCount,
          expectedUserId: expectedUserId,
          title: title,
        ),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: animation,
          child: child,
        ),
      ),
    )
        .whenComplete(() {
      if (shouldDispose) owned.dispose();
    });
  }
}

/// Renders both steps of [EmailSignInController] cleanly without losing input
/// state when stepping back from code entry to email entry.
class EmailSignInView extends StatefulWidget {
  const EmailSignInView({
    super.key,
    required this.controller,
    this.queuedCount = 0,
    this.expectedUserId,
    this.title = 'Đăng nhập để gửi báo cáo',
  });

  final EmailSignInController controller;
  final int queuedCount;
  final String? expectedUserId;
  final String title;

  @override
  State<EmailSignInView> createState() => _EmailSignInViewState();
}

class _EmailSignInViewState extends State<EmailSignInView> {
  late final TextEditingController _emailController;
  late final TextEditingController _codeController;
  final FocusNode _codeFocus = FocusNode();

  EmailSignInController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: _c.email);
    _codeController = TextEditingController(text: _c.code);
    _c.addListener(_syncControllers);
  }

  void _syncControllers() {
    if (!mounted) return;
    if (_emailController.text != _c.email) {
      _emailController.value = TextEditingValue(
        text: _c.email,
        selection: TextSelection.collapsed(offset: _c.email.length),
      );
    }
    if (_codeController.text != _c.code) {
      _codeController.value = TextEditingValue(
        text: _c.code,
        selection: TextSelection.collapsed(offset: _c.code.length),
      );
    }
  }

  @override
  void dispose() {
    _c.removeListener(_syncControllers);
    _emailController.dispose();
    _codeController.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  Future<void> _handleSend() async {
    final sent = await _c.sendCode();
    if (sent && mounted) {
      _codeFocus.requestFocus();
    }
  }

  Future<void> _handleVerify() async {
    final verified = await _c.verifyCode();
    if (verified != null && mounted) {
      Navigator.of(context).pop(verified);
    }
  }

  /// The sixth digit confirms the code. The button stays for trying again
  /// after a lost connection, when the code itself has not changed.
  void _handleCodeChanged(String value) {
    final before = _c.code;
    _c.updateCode(value);
    if (_c.code != before && _c.canVerify) _handleVerify();
  }

  Future<void> _handleGoogle({bool switchAccount = false}) async {
    FocusScope.of(context).unfocus();
    final verified = await _c.continueWithGoogle(
      switchAccount: switchAccount,
      warnBeforeSwitch: widget.queuedCount > 0,
    );
    if (verified != null && mounted) {
      Navigator.of(context).pop(verified);
    }
  }

  void _close() {
    if (_c.sending || _c.verifying || _c.googleBusy) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        if (_c.step == EmailSignInStep.codeEntry) {
          return _buildCodeScreen(context);
        }
        return _buildEmailSheet(context);
      },
    );
  }

  Widget _buildEmailSheet(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final queuedNote = widget.queuedCount > 1
        ? '${widget.queuedCount} báo cáo đang chờ sẽ được gửi sau khi đăng nhập.'
        : 'Lần báo bạn vừa bấm đã được giữ lại, sẽ gửi ngay sau khi đăng nhập.';

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _close,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: AnimatedPadding(
            duration: const Duration(milliseconds: 120),
            padding: EdgeInsets.only(bottom: bottomInset),
            child: Material(
              color: AppColors.bgSurface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  AppSpace.s20,
                  10,
                  AppSpace.s20,
                  (bottomInset > 0 ? AppSpace.s16 : bottomPad + AppSpace.s24),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.borderDefault,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      widget.title,
                      style: AppText.titleL.copyWith(color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Xem bản đồ không cần tài khoản. Đăng nhập giúp chống spam và tính độ tin cậy cho đóng góp của bạn.',
                      style: AppText.bodySmall.copyWith(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 14),
                    if (_c.googleAvailable) ..._buildGoogle(),
                    AppTextField(
                      label: 'Email',
                      controller: _emailController,
                      hint: 'ten@example.com',
                      keyboardType: TextInputType.emailAddress,
                      // The keyboard would cover the Google button.
                      autofocus: !_c.googleAvailable,
                      enabled: !_c.sending && !_c.googleBusy,
                      helper: _c.sending
                          ? 'Đang gửi mã tới email này…'
                          : 'Mình sẽ gửi mã 6 số vào email này',
                      error: _c.emailError,
                      onChanged: _c.updateEmail,
                      onSubmitted: (_) => _handleSend(),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: AppButton(
                        label: _c.sending
                            ? 'Đang gửi mã…'
                            : (_c.hadSendError ? 'Thử lại' : 'Gửi mã'),
                        loading: _c.sending,
                        onPressed: _c.sending || _c.googleBusy ? null : _handleSend,
                      ),
                    ),
                    if (widget.queuedCount > 0) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          const AppIcon(
                            AppIcons.shieldCheck,
                            size: 18,
                            color: AppColors.statusResolved,
                          ),
                          const SizedBox(width: AppSpace.s8),
                          Expanded(
                            child: Text(
                              queuedNote,
                              style: AppText.caption.copyWith(color: AppColors.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildGoogle() {
    final switchEmail = _c.googleSwitchEmail;
    return [
      if (switchEmail != null) ...[
        AppBanner(
          type: AppBannerType.warning,
          message:
              'Bạn sẽ chuyển sang tài khoản $switchEmail. ${widget.queuedCount} báo cáo đang chờ của phiên này sẽ không được gửi bằng tài khoản mới.',
        ),
        const SizedBox(height: AppSpace.s12),
        SizedBox(
          width: double.infinity,
          child: AppButton(
            label: 'Chuyển tài khoản',
            onPressed: () => _handleGoogle(switchAccount: true),
          ),
        ),
        const SizedBox(height: AppSpace.s8),
        SizedBox(
          width: double.infinity,
          child: AppButton(
            label: 'Giữ tài khoản hiện tại',
            variant: AppButtonVariant.secondary,
            onPressed: _c.cancelGoogleSwitch,
          ),
        ),
      ] else
        SizedBox(
          width: double.infinity,
          child: AppButton(
            label: _c.googleBusy ? 'Đang đăng nhập…' : 'Tiếp tục với Google',
            variant: AppButtonVariant.secondary,
            leading: SvgPicture.asset('assets/images/google_logo.svg', width: 20, height: 20),
            loading: _c.googleBusy,
            onPressed: _c.sending ? null : _handleGoogle,
          ),
        ),
      if (_c.googleError != null) ...[
        const SizedBox(height: AppSpace.s8),
        Text(
          _c.googleError!,
          style: AppText.bodySmall.copyWith(color: AppColors.statusActive),
        ),
      ],
      const SizedBox(height: 14),
      Row(
        children: [
          const Expanded(child: Divider(color: AppColors.borderDefault)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.s12),
            child: Text(
              'hoặc nhận mã qua email',
              style: AppText.caption.copyWith(color: AppColors.textSecondary),
            ),
          ),
          const Expanded(child: Divider(color: AppColors.borderDefault)),
        ],
      ),
      const SizedBox(height: 14),
    ];
  }

  Widget _buildCodeScreen(BuildContext context) {
    final switchingFromOtherAccount = _c.isSwitchingAccount &&
        widget.expectedUserId != null &&
        widget.queuedCount > 0;
    final hasError = _c.codeError != null;
    final resendLabel = _c.resending
        ? 'Đang gửi lại mã…'
        : _c.resendSecondsLeft > 0
            ? _c.formatResendCountdown()
            : (_c.resendFailed ? 'Thử gửi lại mã' : 'Gửi lại mã');

    return Scaffold(
      backgroundColor: AppColors.bgSurface,
      appBar: AppTopBar(
        title: 'Nhập mã xác nhận',
        onBack: _c.verifying || _c.resending ? null : _c.backToEmail,
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.screenMargin,
            AppSpace.s8,
            AppSpace.screenMargin,
            AppSpace.s24,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Đã gửi mã 6 số tới ${_c.email}',
                style: AppText.body.copyWith(color: AppColors.textSecondary),
              ),
              if (switchingFromOtherAccount) ...[
                const SizedBox(height: AppSpace.s12),
                AppBanner(
                  type: AppBannerType.warning,
                  message:
                      'Email này đã thuộc tài khoản khác. Đăng nhập sẽ chuyển tài khoản — ${widget.queuedCount} báo cáo đang chờ của phiên cũ sẽ không được gửi bằng tài khoản mới.',
                ),
              ],
              const SizedBox(height: AppSpace.s16),
              _OtpCodeBoxes(
                controller: _codeController,
                focusNode: _codeFocus,
                hasError: hasError && !_c.resendFailed,
                enabled: !_c.verifying && !_c.resending,
                onChanged: _handleCodeChanged,
                onSubmitted: _handleVerify,
              ),
              if (_c.codeError != null) ...[
                const SizedBox(height: AppSpace.s12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 1),
                      child: AppIcon(
                        AppIcons.alert,
                        size: 18,
                        color: AppColors.statusActive,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _c.codeError!,
                        style: AppText.bodySmall.copyWith(color: AppColors.statusActive),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: AppSpace.s16),
              AppButton(
                label: _c.verifying ? 'Đang xác nhận…' : 'Xác nhận',
                loading: _c.verifying,
                onPressed: _c.canVerify ? _handleVerify : null,
              ),
              const SizedBox(height: AppSpace.s12),
              AppButton(
                label: resendLabel,
                icon: _c.resendSecondsLeft > 0 ? AppIcons.clock : null,
                variant: AppButtonVariant.secondary,
                loading: _c.resending,
                onPressed: _c.canResend ? _c.resendCode : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OtpCodeBoxes extends StatelessWidget {
  const _OtpCodeBoxes({
    required this.controller,
    required this.focusNode,
    required this.hasError,
    required this.enabled,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool hasError;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([focusNode, controller]),
      builder: (context, _) {
        final text = controller.text;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? focusNode.requestFocus : null,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Row(
                children: [
                  for (var i = 0; i < 6; i++) ...[
                    if (i > 0) const SizedBox(width: AppSpace.s8),
                    Expanded(
                      child: Container(
                        height: 58,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppColors.bgSurface,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          border: Border.all(
                            width: 2,
                            color: hasError
                                ? AppColors.statusActive
                                : (i == text.length && focusNode.hasFocus)
                                    ? AppColors.brandPrimary
                                    : AppColors.borderDefault,
                          ),
                        ),
                        child: Text(
                          i < text.length ? text[i] : '',
                          style: AppText.titleL.copyWith(color: AppColors.textPrimary),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              Opacity(
                opacity: 0,
                child: SizedBox(
                  height: 58,
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    enabled: enabled,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    onChanged: onChanged,
                    onSubmitted: (_) => onSubmitted(),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      counterText: '',
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
