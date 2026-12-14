import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/models/models.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/widgets.dart';
import 'package:pinput/pinput.dart';
import 'auth_repository.dart';
import 'email_otp_service.dart';
import 'email_verification.dart';
import 'profile_sync.dart';

final emailServiceProvider = Provider((ref) => EmailVerificationService());

/// Arguments for `/verify-email`. [next] is where Skip / Continue goes
/// after registration; from Profile it is null and the screen just pops.
class VerifyEmailArgs {
  const VerifyEmailArgs({
    this.email,
    this.verified = false,
    this.justSent = false,
    this.errorCode,
    this.next,
    this.signupData,
  });
  final String? email;
  final bool verified;

  /// Registration just finished with this e-mail: mail the 6-digit
  /// OTP code automatically when the screen opens.
  final bool justSent;

  /// Recording the e-mail failed during registration; show the reason
  /// and the change-e-mail form. Registration itself already succeeded.
  final String? errorCode;
  final String? next;

  /// Set on the e-mail-first registration path: the Firestore profile
  /// is created from this data only after the OTP code is verified,
  /// and there is no Skip into the app before that.
  final SignupData? signupData;
}

enum _Phase { addForm, otpEntry, verified }

/// E-mail verification by 6-digit OTP code only (v5.1.12): the code is
/// mailed by the OTP backend and typed here. There is no other e-mail
/// verification method in the app. Never blocks app use for optional
/// e-mail: Skip / Later is always available and the mobile number
/// stays a full login on its own.
class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key, this.args = const VerifyEmailArgs()});
  final VerifyEmailArgs args;
  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailState();
}

class _VerifyEmailState extends ConsumerState<VerifyEmailScreen> {
  final _email = TextEditingController();
  final _otpCode = TextEditingController();
  int _otpCooldownLeft = 0;
  DateTime? _otpDeadline;
  bool _verifiedByCode = false;
  bool _waking = false;
  _Phase _phase = _Phase.addForm;
  String? _pendingEmail;
  String? _error;
  String? _notice;
  bool _busy = false;
  Timer? _otpTimer;

  EmailVerificationService get _service => ref.read(emailServiceProvider);
  EmailOtpService get _otpService => ref.read(emailOtpServiceProvider);
  bool get _registration => widget.args.signupData != null;
  bool _profileCreated = false;

  @override
  void initState() {
    super.initState();
    final a = widget.args;
    final known = a.email ?? _service.realAccountEmail;
    if (known != null) _email.text = known;
    if (a.verified ||
        (_service.realAccountEmail != null && _service.accountEmailVerified)) {
      _phase = _Phase.verified;
      _pendingEmail = known;
    } else if (a.errorCode != null) {
      _phase = _Phase.addForm;
      _error = mapEmailError(a.errorCode);
    } else if (known != null) {
      _pendingEmail = known;
      _phase = _Phase.addForm;
      if (a.justSent) {
        // Registration path: mail the code straight away so the user
        // lands on the code-entry step, not on another button.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _sendOtp();
        });
      }
    }
  }

  @override
  void dispose() {
    _otpTimer?.cancel();
    _email.dispose();
    _otpCode.dispose();
    super.dispose();
  }

  /// Deadline-based cooldown: the remaining seconds are computed from
  /// the wall clock on every tick, so a throttled background tab or a
  /// missed tick can never leave the countdown stuck.
  void _startOtpCooldown() {
    _otpDeadline = DateTime.now().add(const Duration(seconds: 60));
    _otpCooldownLeft = 60;
    _otpTimer?.cancel();
    _otpTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      final left = _otpDeadline!.difference(DateTime.now()).inSeconds;
      if (!mounted) {
        t.cancel();
        return;
      }
      final next = left <= 0 ? 0 : left;
      if (next != _otpCooldownLeft) {
        setState(() => _otpCooldownLeft = next);
      }
      if (next == 0) t.cancel();
    });
  }

  void _leave() {
    final next = widget.args.next;
    if (next != null) {
      context.go(next);
    } else if (context.canPop()) {
      context.pop();
    } else {
      context.go('/profile');
    }
  }

  /// Mails a 6-digit code via the OTP backend. On any failure the
  /// specific error is shown honestly; success is never faked.
  Future<void> _sendOtp() async {
    final email = Emails.normalize(_pendingEmail ?? _email.text);
    if (!Emails.isValid(email)) {
      setState(() => _error =
          Emails.optionalValidator(email) ?? 'Enter a valid e-mail address.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _waking = false;
    });
    try {
      // Record the address as pending on the profile (best-effort);
      // it is only marked verified after the code checks out.
      await _service.addOrChangeEmail(email);
      await _otpService.sendEmailOtp(email, onWaking: () {
        if (mounted) setState(() => _waking = true);
      });
      if (!mounted) return;
      setState(() {
        _pendingEmail = email;
        _email.text = email;
        _phase = _Phase.otpEntry;
        _otpCode.clear();
        _notice = 'We sent a 6-digit code to ${Emails.masked(email)}.';
      });
      _startOtpCooldown();
    } on EmailOtpException catch (e) {
      if (mounted) setState(() => _error = '${e.message}\nCode: ${e.code}');
    } catch (e) {
      if (mounted) setState(() => _error = describeProfileError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _waking = false;
        });
      }
    }
  }

  Future<void> _verifyOtp() async {
    final email = _pendingEmail;
    if (email == null || _otpCode.text.trim().length != 6) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _otpService.verifyEmailOtp(email, _otpCode.text);
      if (!mounted) return;
      // Code confirmed by the backend. Record it on the profile when
      // one exists; on the registration path the profile is created
      // on Continue with the code verification recorded in it.
      String? syncCode;
      final uid = _service.uid;
      if (uid != null && !_registration) {
        try {
          await ref
              .read(emailOtpProfileWriterProvider)
              .markEmailOtpVerified(uid);
        } catch (e) {
          syncCode = errorCodeOf(e);
        }
      }
      if (!mounted) return;
      _otpTimer?.cancel();
      setState(() {
        _verifiedByCode = true;
        _otpCooldownLeft = 0;
        _phase = _Phase.verified;
        _notice = syncCode == null
            ? null
            : 'Email verified by code. Profile sync is still pending; '
                'tap Continue to enter the app.\nCode: $syncCode';
      });
    } on EmailOtpException catch (e) {
      if (mounted) setState(() => _error = '${e.message}\nCode: ${e.code}');
    } catch (e) {
      if (mounted) setState(() => _error = describeProfileError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/profile'),
            title: const Text('Verify your email',
                style: TextStyle(fontWeight: FontWeight.w700))),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const CircleAvatar(
                radius: 40,
                backgroundColor: AppColors.tint,
                child: Icon(Icons.mark_email_read_outlined,
                    size: 36, color: AppColors.primary)),
            const SizedBox(height: 14),
            const Text('Verify your email',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryPressed)),
            const Text('Confirm your e-mail address with a 6-digit code',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, color: AppColors.textSecondary)),
            const SizedBox(height: 16),
            if (_error != null) ...[
              _Banner(text: _error!, error: true),
              const SizedBox(height: 12),
            ],
            if (_notice != null) ...[
              _Banner(text: _notice!),
              const SizedBox(height: 12),
            ],
            if (_waking) ...[
              const _Banner(
                  text: 'Server is waking up, please wait a moment...'),
              const SizedBox(height: 12),
            ],
            switch (_phase) {
              _Phase.addForm => _addForm(),
              _Phase.otpEntry => _otpEntry(),
              _Phase.verified => _verified(),
            },
            const SizedBox(height: 18),
            Text(
                _registration
                    ? 'Verify your e-mail to finish creating your '
                        'account. You can also add your mobile number '
                        'later from Profile.'
                    : 'You can verify by e-mail code or by mobile '
                        'number — both can be linked to this account '
                        'from Profile.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 12.5, color: AppColors.textSecondary)),
          ]),
        ),
      );

  Widget _addForm() =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Email',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        const SizedBox(height: 6),
        AppField(
            controller: _email,
            hint: 'you@example.com',
            icon: Icons.email_outlined,
            keyboard: TextInputType.emailAddress),
        const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
                'We will mail you a 6-digit code to enter here. '
                'After verification you can also log in with this '
                'e-mail + your password.',
                style:
                    TextStyle(fontSize: 12, color: AppColors.textSecondary))),
        const SizedBox(height: 16),
        PrimaryButton(
            label: 'Send OTP code',
            trailing: Icons.pin_outlined,
            loading: _busy,
            onPressed: _sendOtp),
        const SizedBox(height: 8),
        if (_registration)
          TextButton(
              onPressed: _busy ? null : _verifyLater,
              child: const Text('Verify later — go to login'))
        else
          TextButton(
              onPressed: _busy ? null : _leave,
              child: const Text('Skip for now')),
      ]);

  Widget _otpEntry() {
    final left = _otpCooldownLeft;
    final box = PinTheme(
        width: 42,
        height: 56,
        textStyle: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
        decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFD1D5DB), width: 1.5)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Enter the 6-digit code sent to',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textSecondary)),
      const SizedBox(height: 4),
      Text(Emails.masked(_pendingEmail ?? ''),
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      const SizedBox(height: 16),
      Pinput(
          length: 6,
          controller: _otpCode,
          defaultPinTheme: box,
          focusedPinTheme: box.copyWith(
              decoration: box.decoration!.copyWith(
                  border: Border.all(color: AppColors.primary, width: 2),
                  color: Colors.white)),
          onChanged: (_) => setState(() {}),
          onCompleted: (_) => _verifyOtp()),
      const SizedBox(height: 18),
      PrimaryButton(
          label: 'Verify code',
          trailing: Icons.check_circle_outline,
          loading: _busy,
          onPressed: _otpCode.text.trim().length == 6 ? _verifyOtp : null),
      const SizedBox(height: 10),
      OutlineButtonX(
          label: left > 0
              ? 'Resend code in 00:${left.toString().padLeft(2, '0')}'
              : 'Resend code',
          icon: Icons.refresh,
          onPressed: (_busy || left > 0) ? null : _sendOtp),
      const SizedBox(height: 4),
      TextButton(
          onPressed: _busy
              ? null
              : () => setState(() {
                    _phase = _Phase.addForm;
                    _notice = null;
                    _error = null;
                  }),
          child: const Text('Use a different e-mail')),
      if (_registration)
        TextButton(
            onPressed: _busy ? null : _verifyLater,
            child: const Text('Verify later — go to login')),
      if (!_registration)
        TextButton(
            onPressed: _busy ? null : _leave, child: const Text('Later')),
    ]);
  }

  Future<void> _continueVerified() async {
    final data = widget.args.signupData;
    // Empty name means name/role are collected on the next screen
    // (Complete Profile) instead of creating the profile here.
    if (data == null || _profileCreated || data.name.trim().length < 3) {
      _leave();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repo = ref.read(authRepoProvider);
      final outcome = await repo.createOrQueueProfile(
          name: data.name,
          role: data.role,
          trade: data.trade,
          emailOtpVerified: _verifiedByCode);
      _profileCreated = true;
      if (!mounted) return;
      if (outcome == ProfileCreateOutcome.queued) {
        // Verified user enters the app; banner retries the sync.
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Email verified by code. Profile sync pending'
                '${repo.lastProfileErrorCode == null ? '' : ' (Code: ${repo.lastProfileErrorCode})'}'
                '')));
      }
      _leave();
    } catch (e) {
      if (mounted) setState(() => _error = describeProfileError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyLater() async {
    await _service.signOut();
    if (mounted) context.go('/login');
  }

  Widget _verified() =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Icon(Icons.verified, size: 44, color: AppColors.primary),
        const SizedBox(height: 8),
        Text(_verifiedByCode ? 'Email verified by code' : 'E-mail verified',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
        Text(
            _verifiedByCode
                ? 'Your email is verified by code'
                : 'Your e-mail is verified',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary)),
        if (_pendingEmail != null) ...[
          const SizedBox(height: 6),
          Text(_pendingEmail!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
        const SizedBox(height: 16),
        PrimaryButton(
            label: 'Continue',
            trailing: Icons.arrow_forward,
            loading: _busy,
            onPressed: _continueVerified),
        const SizedBox(height: 4),
        TextButton(
            onPressed: () => setState(() {
                  _phase = _Phase.addForm;
                  _notice = null;
                  _error = null;
                }),
            child: const Text('Change e-mail')),
      ]);
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, this.error = false});
  final String text;
  final bool error;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: error ? const Color(0xFFFDECEC) : AppColors.tint,
            borderRadius: BorderRadius.circular(12)),
        child: Text(text,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5)),
      );
}
