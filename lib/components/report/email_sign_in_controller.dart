import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../services/adapters/supabase_anon_session_provider.dart';

enum EmailSignInStep { emailEntry, codeEntry }

/// State machine for email OTP sign-in and linking an email to the anonymous
/// session. Keeps all error handling, resend countdown, and attempt tracking
/// separate from the widgets.
class EmailSignInController extends ChangeNotifier {
  EmailSignInController({
    required this.auth,
    String? initialEmail,
    this.preferredMode,
    this.resendCooldown = const Duration(seconds: 60),
    this.maxVerifyAttempts = 3,
  })  : _email = (initialEmail ?? '').trim(),
        _remainingAttempts = maxVerifyAttempts;

  final EmailOtpAuthClient auth;
  final OtpFlowMode? preferredMode;
  final Duration resendCooldown;
  final int maxVerifyAttempts;

  EmailSignInStep _step = EmailSignInStep.emailEntry;
  String _email;
  String _code = '';
  OtpFlowMode _mode = OtpFlowMode.linkAnonymous;
  bool _sending = false;
  bool _verifying = false;
  bool _resending = false;
  bool _codeDirtySinceError = false;
  bool _resendFailed = false;
  bool _hadSendError = false;
  String? _emailError;
  String? _codeError;
  int _remainingAttempts;
  int _resendSecondsLeft = 0;
  bool _googleBusy = false;
  String? _googleError;
  String? _googleSwitchEmail;
  Timer? _resendTimer;
  OtpVerified? _verified;
  bool _disposed = false;

  EmailSignInStep get step => _step;
  String get email => _email;
  String get code => _code;
  OtpFlowMode get mode => _mode;
  bool get sending => _sending;
  bool get verifying => _verifying;
  bool get resending => _resending;
  bool get resendFailed => _resendFailed;
  bool get hadSendError => _hadSendError;
  String? get emailError => _emailError;
  String? get codeError => _codeError;
  int get remainingAttempts => _remainingAttempts;
  int get resendSecondsLeft => _resendSecondsLeft;
  OtpVerified? get verified => _verified;
  bool get isSwitchingAccount => _mode == OtpFlowMode.existingAccount;

  bool get googleAvailable => switch (auth) {
        GoogleAuthClient(:final googleAvailable) => googleAvailable,
        _ => false,
      };
  bool get googleBusy => _googleBusy;
  String? get googleError => _googleError;

  /// Google account that would replace the current one, until the rider decides.
  String? get googleSwitchEmail => _googleSwitchEmail;

  bool get canVerify =>
      !_verifying &&
      !_resending &&
      _code.length == 6 &&
      _remainingAttempts > 0 &&
      (_codeError == null || _codeDirtySinceError);

  bool get canResend => !_verifying && !_resending && _resendSecondsLeft == 0;

  void updateEmail(String value) {
    _email = value;
    if (_emailError != null) {
      _emailError = null;
    }
    _notify();
  }

  void updateCode(String value) {
    final digitsOnly = value.replaceAll(RegExp(r'\D'), '');
    final clamped = digitsOnly.length > 6 ? digitsOnly.substring(0, 6) : digitsOnly;
    if (clamped == _code) return;
    _code = clamped;
    if (_codeError != null) {
      _codeDirtySinceError = true;
    }
    _notify();
  }

  /// With [warnBeforeSwitch], stops at [googleSwitchEmail] when the picked
  /// account is not the current one; call again with [switchAccount] to go on.
  Future<OtpVerified?> continueWithGoogle({
    bool switchAccount = false,
    required bool warnBeforeSwitch,
  }) async {
    final google = auth;
    if (google is! GoogleAuthClient || _googleBusy || _sending) return null;
    _googleBusy = true;
    _googleError = null;
    _googleSwitchEmail = null;
    _emailError = null;
    _notify();

    final client = google as GoogleAuthClient;
    var result = await client.continueWithGoogle(switchAccount: switchAccount);
    if (result is GoogleNeedsSwitch && !warnBeforeSwitch && !_disposed) {
      result = await client.continueWithGoogle(switchAccount: true);
    }
    if (_disposed) return null;

    _googleBusy = false;
    switch (result) {
      case GoogleSignedIn(:final verified):
        _verified = verified;
      case GoogleAuthCancelled():
        break;
      case GoogleNeedsSwitch(:final email):
        _googleSwitchEmail = email;
      case GoogleAuthError(:final kind):
        _googleError = switch (kind) {
          GoogleAuthErrorKind.network => 'Mất kết nối. Kiểm tra mạng rồi thử lại.',
          GoogleAuthErrorKind.server => 'Máy chủ đang bận. Thử lại sau ít phút.',
          GoogleAuthErrorKind.rejected =>
            'Chưa đăng nhập được bằng Google. Thử lại hoặc dùng mã email.',
        };
    }
    _notify();
    return result is GoogleSignedIn ? result.verified : null;
  }

  void cancelGoogleSwitch() {
    if (_googleBusy) return;
    _googleSwitchEmail = null;
    _notify();
  }

  Future<bool> sendCode() async {
    if (_sending || _googleBusy) return false;
    _sending = true;
    _emailError = null;
    _googleError = null;
    _notify();

    final result = await auth.sendEmailCode(_email, preferredMode: preferredMode);
    if (_disposed) return false;

    _sending = false;
    switch (result) {
      case OtpSent(:final email, :final mode):
        _email = email;
        _mode = mode;
        _step = EmailSignInStep.codeEntry;
        _code = '';
        _codeError = null;
        _resendFailed = false;
        _hadSendError = false;
        _remainingAttempts = maxVerifyAttempts;
        _codeDirtySinceError = false;
        _startResendCooldown();
        _notify();
        return true;
      case OtpSendError(:final kind):
        _hadSendError = true;
        _emailError = _sendErrorText(kind);
        _notify();
        return false;
    }
  }

  Future<bool> resendCode() async {
    if (!canResend) return false;
    _resending = true;
    _codeError = null;
    _resendFailed = false;
    _notify();

    final result = await auth.sendEmailCode(_email, preferredMode: _mode);
    if (_disposed) return false;

    _resending = false;
    switch (result) {
      case OtpSent(:final email, :final mode):
        _email = email;
        _mode = mode;
        _code = '';
        _remainingAttempts = maxVerifyAttempts;
        _codeDirtySinceError = false;
        _startResendCooldown();
        _notify();
        return true;
      case OtpSendError(:final kind):
        _resendFailed = true;
        _codeError = kind == OtpSendErrorKind.rateLimited
            ? 'Gửi quá nhanh. Chờ một lát rồi thử lại.'
            : kind == OtpSendErrorKind.server
                ? 'Máy chủ đang bận. Thử gửi lại sau ít phút.'
                : 'Không gửi lại được mã. Kiểm tra kết nối rồi thử lại.';
        _notify();
        return false;
    }
  }

  Future<OtpVerified?> verifyCode() async {
    if (!canVerify) return null;
    _verifying = true;
    _codeError = null;
    _resendFailed = false;
    _codeDirtySinceError = false;
    _notify();

    final result = await auth.verifyEmailCode(
      email: _email,
      code: _code,
      mode: _mode,
    );
    if (_disposed) return null;

    _verifying = false;
    switch (result) {
      case OtpVerified():
        _verified = result;
        _cancelResendTimer();
        _notify();
        return result;
      case OtpVerifyError(:final kind):
        switch (kind) {
          case OtpVerifyErrorKind.invalidCode:
            if (_remainingAttempts > 0) _remainingAttempts--;
            _codeError = _remainingAttempts > 0
                ? 'Mã chưa đúng. Kiểm tra lại email, bạn còn $_remainingAttempts lần thử.'
                : 'Bạn đã nhập sai quá số lần. Hãy gửi lại mã mới.';
          case OtpVerifyErrorKind.expiredCode:
            _codeError = 'Mã đã hết hạn. Hãy bấm gửi lại mã mới.';
            _cancelResendTimer();
          case OtpVerifyErrorKind.rateLimited:
            _codeError = 'Thử xác nhận quá nhanh. Chờ một lát rồi thử lại.';
          case OtpVerifyErrorKind.network:
            _codeError = 'Không xác nhận được mã. Kiểm tra kết nối rồi thử lại.';
            _codeDirtySinceError = true;
          case OtpVerifyErrorKind.server:
            _codeError = 'Máy chủ đang bận. Thử lại sau ít phút.';
            _codeDirtySinceError = true;
        }
        _notify();
        return null;
    }
  }

  void backToEmail() {
    if (_verifying || _resending) return;
    _cancelResendTimer();
    _step = EmailSignInStep.emailEntry;
    _code = '';
    _codeError = null;
    _resendFailed = false;
    _codeDirtySinceError = false;
    _notify();
  }

  String formatResendCountdown() {
    final minutes = (_resendSecondsLeft ~/ 60).toString();
    final seconds = (_resendSecondsLeft % 60).toString().padLeft(2, '0');
    return 'Gửi lại mã sau $minutes:$seconds';
  }

  void _startResendCooldown() {
    _cancelResendTimer();
    _resendSecondsLeft = resendCooldown.inSeconds;
    if (_resendSecondsLeft <= 0) return;
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed) return;
      if (_resendSecondsLeft <= 1) {
        _resendSecondsLeft = 0;
        _cancelResendTimer();
      } else {
        _resendSecondsLeft--;
      }
      _notify();
    });
  }

  void _cancelResendTimer() {
    _resendTimer?.cancel();
    _resendTimer = null;
    _resendSecondsLeft = 0;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  static String _sendErrorText(OtpSendErrorKind kind) => switch (kind) {
        OtpSendErrorKind.invalidEmail =>
          'Email chưa đúng định dạng. Kiểm tra lại địa chỉ email.',
        OtpSendErrorKind.rateLimited =>
          'Bạn gửi mã quá nhanh. Chờ một lát rồi thử lại.',
        OtpSendErrorKind.server =>
          'Máy chủ đang bận · thử lại sau ít phút.',
        OtpSendErrorKind.rejected =>
          'Không gửi được mã tới email này. Thử lại hoặc dùng email khác.',
        OtpSendErrorKind.network =>
          'Không gửi được mã · kiểm tra kết nối rồi thử lại',
      };

  @override
  void dispose() {
    _disposed = true;
    _cancelResendTimer();
    super.dispose();
  }
}
