import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/data/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import 'admin_core.dart';

/// Admin sign-in flow (v5.1.2, private Admin build only):
///
/// AdminLoginScreen → (no admin claim) Owner setup option + denial
///                  → (claim, no TOTP) TotpEnrollScreen
///                  → (claim + TOTP) code entry → dashboard
///
/// The admin account is a separate e-mail + password account. The
/// first SuperAdmin is claimed once with an owner setup code checked
/// on the server (`claimSuperAdmin`); no setup code or demo
/// credential is ever hardcoded or shown in the UI.

/// Seam so tests can drive the flow with a fake (no Firebase).
abstract class AdminAuthGateway {
  /// Signs in and returns the fresh ID-token claims.
  Future<Map<String, dynamic>?> signIn(String email, String password);

  /// Creates the account, or signs in when it already exists.
  Future<Map<String, dynamic>?> createOrSignIn(String email, String password);

  Future<Map<String, dynamic>?> refreshClaims();

  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> data);
}

class FirebaseAdminAuthGateway implements AdminAuthGateway {
  @override
  Future<Map<String, dynamic>?> signIn(String email, String password) async {
    final cred = await FirebaseAuth.instance
        .signInWithEmailAndPassword(email: email.trim(), password: password)
        .timeout(const Duration(seconds: 30));
    final user = cred.user;
    if (user == null) return null;
    // Force-refresh so a just-granted admin claim is visible; on web
    // the first token can occasionally come back without claims, so
    // retry once before declaring "no admin role".
    var claims = (await user.getIdTokenResult(true)).claims;
    if (claims?['adminRole'] == null) {
      claims = (await user.getIdTokenResult(true)).claims;
    }
    return claims;
  }

  @override
  Future<Map<String, dynamic>?> createOrSignIn(
      String email, String password) async {
    try {
      final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: email.trim(), password: password);
      return cred.user?.getIdTokenResult(true).then((t) => t.claims);
    } on FirebaseAuthException catch (e) {
      if (e.code == 'email-already-in-use') {
        // Account exists: the password typed here must be its password.
        return signIn(email, password);
      }
      rethrow;
    }
  }

  @override
  Future<Map<String, dynamic>?> refreshClaims() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    final token = await user.getIdTokenResult(true);
    return token.claims;
  }

  @override
  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> data) =>
      adminCallable(name, data);
}

String plainAdminAuthError(Object e) {
  if (e is AdminCallException) {
    // Cloud Functions are not deployed on the Spark plan; on web the
    // undeployed callable surfaces as a bare "internal" instead of
    // Android's not-found/unavailable. Name the real cause.
    if (e.code == 'internal' || e.code == 'unknown') {
      return 'The Admin server function could not be reached. It is '
          'not deployed yet (Cloud Functions need the Blaze plan), so '
          'this step cannot run.\nCode: ${e.code}';
    }
    return e.message;
  }
  if (e is FirebaseAuthException) {
    switch (e.code) {
      case 'invalid-email':
        return 'Please enter a valid admin email.\nCode: invalid-email';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'Wrong admin email or password.\nCode: invalid-credential';
      case 'user-disabled':
        return 'This account has been disabled.\nCode: user-disabled';
      case 'weak-password':
        return 'Password is too weak. Use at least 8 characters.\nCode: weak-password';
      case 'email-already-in-use':
        return 'An account already exists for this email. Enter its password, '
            'or sign in from Admin login.\nCode: email-already-in-use';
      case 'too-many-requests':
        return 'Too many attempts. Please wait a while and try again.\nCode: too-many-requests';
      case 'network-request-failed':
        return 'No internet connection. Check your connection and try again.\nCode: network-request-failed';
      case 'operation-not-allowed':
        return 'Email sign-in is switched off for this app in the '
            'Firebase console. Switch on Email/Password sign-in and '
            'try again.\nCode: operation-not-allowed';
      case 'unauthorized-domain':
        return 'This website address is not in the Firebase authorized '
            'domains list yet, so Admin login cannot run here. Add '
            'this domain in Firebase console > Authentication > '
            'Settings.\nCode: unauthorized-domain';
      case 'invalid-api-key':
      case 'app-not-authorized':
        return 'The Firebase web configuration in this build is not '
            'valid (check the web app registration / appId in the '
            'Firebase console).\nCode: ${e.code}';
      case 'internal-error':
        return 'Firebase returned an internal error during Admin '
            'sign-in. This is usually the web app configuration '
            '(appId) or an undeployed server function. Try again; if '
            'it repeats, check the Firebase console web app '
            'setup.\nCode: internal-error';
      default:
        return '${e.message ?? 'Could not sign in. Please try again.'}\nCode: ${e.code}';
    }
  }
  if (e is FirebaseException) {
    return 'Admin sign-in could not reach Firebase. Please try '
        'again.\nCode: ${e.code}';
  }
  return 'Something went wrong during Admin sign-in. Please try '
      'again.\nCode: internal';
}

void _cacheClaims(Map<String, dynamic>? claims, String email) {
  AdminSession.role = claims?['adminRole'] as String?;
  final mods = claims?['adminModules'];
  AdminSession.modules =
      mods is List ? mods.map((e) => '$e').toList() : const [];
  AdminSession.email = email;
}

Widget _adminAuthHeader(String title, String subtitle) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
              color: AppColors.tint, borderRadius: BorderRadius.circular(16)),
          child: const Icon(Icons.admin_panel_settings_outlined,
              size: 30, color: AppColors.primary),
        ),
        const SizedBox(height: 16),
        Text(title,
            style: const TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryPressed)),
        const SizedBox(height: 6),
        Text(subtitle, style: const TextStyle(color: AppColors.textSecondary)),
        const SizedBox(height: 20),
      ],
    );

Widget _fieldLabel(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
    );

/// SCR-122 Admin sign-in (email + separate admin password, then TOTP).
class AdminLoginScreen extends ConsumerStatefulWidget {
  const AdminLoginScreen({super.key, this.gateway});
  final AdminAuthGateway? gateway;
  @override
  ConsumerState<AdminLoginScreen> createState() => _AdminLoginState();
}

enum _LoginStep { form, denied, totpCode }

class _AdminLoginState extends ConsumerState<AdminLoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;
  _LoginStep _step = _LoginStep.form;

  AdminAuthGateway get _gw => widget.gateway ?? FirebaseAdminAuthGateway();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final email = _email.text.trim();
    if (!email.contains('@') || _password.text.isEmpty) {
      setState(() => _error = 'Enter your admin email and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final claims = await _gw.signIn(email, _password.text);
      _cacheClaims(claims, email);
      ref.invalidate(adminClaimsProvider);
      if (!mounted) return;
      if (claims?['adminRole'] == null) {
        setState(() => _step = _LoginStep.denied);
        return;
      }
      await _afterClaim();
    } catch (e) {
      if (mounted) setState(() => _error = plainAdminAuthError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _afterClaim() async {
    try {
      final status = await _gw.call('adminTotpStatus', const {});
      AdminSession.totpEnrolled = status['enrolled'] == true;
      AdminSession.backupCodesRemaining =
          (status['backupCodesRemaining'] as num?)?.toInt();
      if (!mounted) return;
      if (AdminSession.totpEnrolled == true) {
        setState(() => _step = _LoginStep.totpCode);
      } else {
        context.go('/admin-totp-enroll');
      }
    } on AdminCallException catch (e) {
      if (!mounted) return;
      // Functions not deployed (Spark plan): Android reports
      // not-found/unavailable, web reports a bare internal. Never
      // lock the owner out for that: re-check the admin role claim
      // directly (fresh ID token) plus a rules-gated Firestore read,
      // exactly like the Spark direct-write path, and open with
      // password + role only. A permission/step-up refusal from a
      // deployed function is never bypassed this way.
      final undeployed = e.code == 'not-found' ||
          e.code == 'unavailable' ||
          e.code == 'deadline-exceeded' ||
          (kIsWeb && (e.code == 'internal' || e.code == 'unknown'));
      if (!undeployed) {
        setState(() => _error = plainAdminAuthError(e));
        return;
      }
      final claims = await _gw.refreshClaims();
      if (!mounted) return;
      if (claims?['adminRole'] == null) {
        setState(() => _step = _LoginStep.denied);
        return;
      }
      _cacheClaims(claims, _email.text.trim());
      ref.invalidate(adminClaimsProvider);
      // Direct Firestore check: the rules only let an admin-claim
      // account read the users collection. A refusal here does not
      // override the claim (the claim is what the rules enforce),
      // but a successful read proves the web Firestore path works.
      try {
        await FirebaseFirestore.instance
            .collection('users')
            .limit(1)
            .get()
            .timeout(const Duration(seconds: 10));
      } catch (_) {
        // Claim check above already passed; dashboard reads will
        // surface any real Firestore problem with their own codes.
      }
      if (!mounted) return;
      AdminSession.totpEnrolled = false;
      adminSnack(
          context,
          'The authenticator server is not deployed yet (Code: ${e.code}), '
          'so the dashboard is opening with your password and admin '
          'role check only.');
      AdminSession.markUnlocked();
      context.go('/admin');
    } catch (e) {
      if (mounted) setState(() => _error = plainAdminAuthError(e));
    }
  }

  Future<void> _verifyCode() async {
    final code = _code.text.trim().replaceAll(' ', '');
    if (code.isEmpty) {
      setState(() => _error = 'Enter the authenticator code.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await _gw.call('adminTotpVerify', {'code': code});
      if (!mounted) return;
      if (res['ok'] == true) {
        AdminSession.storeStepUp(
            res['stepUpToken'] as String?, res['expiresAt']);
        AdminSession.markUnlocked();
        await auditAdmin('admin_mode_open');
        if (mounted) context.go('/admin');
      } else {
        setState(() =>
            _error = 'Incorrect code. Wait for a new code and try again.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = plainAdminAuthError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/admin-login'),
            title: const Text('Hunar Admin')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_step == _LoginStep.form) ...[
              _adminAuthHeader('Admin login',
                  'For the owner only. Sign in with your separate admin email and password.'),
              if (!adminBackendReady) ...[
                const DemoBanner(),
                const SizedBox(height: 14),
              ],
              _fieldLabel('Admin email'),
              AppField(
                  controller: _email,
                  hint: 'admin@example.com',
                  icon: Icons.email_outlined,
                  keyboard: TextInputType.emailAddress),
              const SizedBox(height: 14),
              _fieldLabel('Admin password'),
              AppField(
                  controller: _password,
                  hint: 'Your admin password',
                  icon: Icons.lock_outline,
                  password: true),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: AppColors.danger)),
              ],
              const SizedBox(height: 18),
              PrimaryButton(
                  label: 'Admin login',
                  trailing: Icons.arrow_forward,
                  loading: _busy,
                  onPressed: _busy ? null : _login),
              const SizedBox(height: 14),
              const Divider(),
              const Text('Setting up Admin for the first time?',
                  style: TextStyle(color: AppColors.textSecondary)),
              const SizedBox(height: 8),
              OutlineButtonX(
                  label: 'Owner setup (first time)',
                  icon: Icons.key_outlined,
                  onPressed: () => context.push('/admin-setup')),
            ] else if (_step == _LoginStep.denied) ...[
              _adminAuthHeader('No Admin access',
                  'This account has no admin role, so the dashboard will not open.'),
              const Text(
                  'If you are the owner and are setting up for the first time, '
                  'claim your SuperAdmin account through Owner setup. '
                  'Only the owner has the setup code.',
                  style: TextStyle(color: AppColors.textSecondary)),
              const SizedBox(height: 18),
              PrimaryButton(
                  label: 'Run Owner setup',
                  trailing: Icons.arrow_forward,
                  onPressed: () => context.push('/admin-setup')),
              const SizedBox(height: 10),
              OutlineButtonX(
                  label: 'Sign in with a different email',
                  icon: Icons.swap_horiz,
                  onPressed: () => setState(() {
                        _step = _LoginStep.form;
                        _password.clear();
                      })),
              const SizedBox(height: 10),
              TextButton(
                  onPressed: () => context.go('/'),
                  child: const Text('Back to app')),
            ] else ...[
              _adminAuthHeader('Authenticator code',
                  'Password accepted. Now enter the 6-digit code from your authenticator app.'),
              _fieldLabel('6-digit code'),
              AppField(
                  controller: _code,
                  hint: '123456',
                  icon: Icons.pin_outlined,
                  keyboard: TextInputType.number),
              if (AdminSession.backupCodesRemaining != null) ...[
                const SizedBox(height: 8),
                Text(
                    'A backup code also works. Backup codes remaining: '
                    '${AdminSession.backupCodesRemaining}',
                    style: const TextStyle(
                        fontSize: 12.5, color: AppColors.textSecondary)),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: AppColors.danger)),
              ],
              const SizedBox(height: 18),
              PrimaryButton(
                  label: 'Verify and open dashboard',
                  trailing: Icons.lock_open_outlined,
                  loading: _busy,
                  onPressed: _busy ? null : _verifyCode),
            ],
          ]),
        ),
      );
}

/// First-time SuperAdmin claim. One-time: the server closes setup
/// after the first successful claim.
class OwnerSetupScreen extends ConsumerStatefulWidget {
  const OwnerSetupScreen({super.key, this.gateway});
  final AdminAuthGateway? gateway;
  @override
  ConsumerState<OwnerSetupScreen> createState() => _OwnerSetupState();
}

class _OwnerSetupState extends ConsumerState<OwnerSetupScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _setupCode = TextEditingController();
  bool _busy = false;
  String? _error;

  AdminAuthGateway get _gw => widget.gateway ?? FirebaseAdminAuthGateway();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    _setupCode.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _email.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = 'Enter a valid admin email.');
      return;
    }
    if (_password.text.length < 8) {
      setState(
          () => _error = 'Use an admin password of at least 8 characters.');
      return;
    }
    if (_password.text != _confirm.text) {
      setState(() => _error = 'The two passwords do not match.');
      return;
    }
    if (_setupCode.text.trim().isEmpty) {
      setState(() => _error = 'Enter the owner setup code.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _gw.createOrSignIn(email, _password.text);
      await _gw.call('claimSuperAdmin', {'setupCode': _setupCode.text.trim()});
      final claims = await _gw.refreshClaims();
      _cacheClaims(claims, email);
      ref.invalidate(adminClaimsProvider);
      if (!mounted) return;
      if (claims?['adminRole'] == null) {
        setState(() => _error =
            'The claim seems to have gone through, but the role is not visible yet. '
                'Close the app and sign in to Admin again.');
        return;
      }
      adminSnack(context, 'SuperAdmin claimed. Now set up your authenticator.');
      context.go('/admin-totp-enroll');
    } on AdminCallException catch (e) {
      if (!mounted) return;
      setState(() => _error = switch (e.code) {
            'permission-denied' =>
              'Wrong setup code, or setup is already closed.\nCode: permission-denied',
            'already-exists' ||
            'failed-precondition' =>
              'SuperAdmin has already been claimed and setup is closed. '
                  'Sign in from Admin login.\nCode: already-exists',
            'resource-exhausted' =>
              'Too many attempts. Please wait a while and try again.\nCode: resource-exhausted',
            _ => e.message,
          });
    } catch (e) {
      if (mounted) setState(() => _error = plainAdminAuthError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/admin-login'),
            title: const Text('Owner setup')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _adminAuthHeader(
                'Owner setup (one-time)',
                'This happens only once. Enter your admin email, a new separate '
                    'admin password, and the owner setup code. After this, '
                    'setup is closed permanently.'),
            if (!adminBackendReady) ...[
              const DemoBanner(),
              const SizedBox(height: 14),
            ],
            _fieldLabel('Admin email'),
            AppField(
                controller: _email,
                hint: 'admin@example.com',
                icon: Icons.email_outlined,
                keyboard: TextInputType.emailAddress),
            const SizedBox(height: 14),
            _fieldLabel('New admin password'),
            AppField(
                controller: _password,
                hint: 'At least 8 characters',
                icon: Icons.lock_outline,
                password: true),
            const SizedBox(height: 14),
            _fieldLabel('Re-enter password'),
            AppField(
                controller: _confirm,
                hint: 'Enter the same password again',
                icon: Icons.lock_outline,
                password: true),
            const SizedBox(height: 14),
            _fieldLabel('Owner setup code'),
            AppField(
                controller: _setupCode,
                hint: 'Enter the setup code here',
                icon: Icons.key_outlined,
                password: true),
            const SizedBox(height: 8),
            const Text(
                'The setup code is not written anywhere in the app. Only the owner '
                'receives it during server setup.',
                style:
                    TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: AppColors.danger)),
            ],
            const SizedBox(height: 18),
            PrimaryButton(
                label: 'Claim SuperAdmin',
                trailing: Icons.arrow_forward,
                loading: _busy,
                onPressed: _busy ? null : _submit),
            const SizedBox(height: 10),
            TextButton(
                onPressed: () => context.go('/admin-login'),
                child: const Text('Back to Admin login')),
          ]),
        ),
      );
}

/// Authenticator (TOTP) enrollment: manual key + otpauth URI, code
/// confirm, one-time backup codes.
class TotpEnrollScreen extends ConsumerStatefulWidget {
  const TotpEnrollScreen({super.key, this.gateway});
  final AdminAuthGateway? gateway;
  @override
  ConsumerState<TotpEnrollScreen> createState() => _TotpEnrollState();
}

class _TotpEnrollState extends ConsumerState<TotpEnrollScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  bool _loading = true;
  String? _error;
  String? _secret;
  String? _otpauthUri;
  List<String>? _backupCodes;
  bool _savedCodes = false;
  Timer? _ticker;
  int _secondsToNextCode = 0;

  AdminAuthGateway get _gw => widget.gateway ?? FirebaseAdminAuthGateway();
  bool get _demo => !adminBackendReady && widget.gateway == null;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_demo) {
      setState(() {
        _loading = false;
        _secret = 'DEMOKEYDEMOKEYDEMOKEYDEMOKEYDEMO';
        _otpauthUri = 'otpauth://totp/Hunar%20Admin:demo?secret=DEMO';
      });
      return;
    }
    try {
      final res = await _gw.call('adminTotpEnrollStart', const {});
      if (!mounted) return;
      setState(() {
        _secret = res['secret'] as String?;
        _otpauthUri = res['otpauthUri'] as String?;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = plainAdminAuthError(e);
      });
    }
  }

  String get _groupedSecret {
    final s = (_secret ?? '').replaceAll(' ', '');
    final parts = <String>[];
    for (var i = 0; i < s.length; i += 4) {
      parts.add(s.substring(i, i + 4 > s.length ? s.length : i + 4));
    }
    return parts.join(' ');
  }

  Future<void> _confirm() async {
    final code = _code.text.trim().replaceAll(' ', '');
    if (code.isEmpty) {
      setState(() => _error = 'Enter the authenticator code.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await _gw.call('adminTotpEnrollConfirm', {'code': code});
      if (!mounted) return;
      if (res['ok'] == true) {
        AdminSession.totpEnrolled = true;
        final codes = res['backupCodes'];
        setState(() {
          _backupCodes =
              codes is List ? codes.map((e) => '$e').toList() : const [];
          AdminSession.backupCodesRemaining = _backupCodes!.length;
        });
        _startNextCodeCountdown();
      } else {
        setState(() => _error =
            'Incorrect code. Try again when a new authenticator code appears.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = plainAdminAuthError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The code used to confirm enrollment is consumed by replay
  /// protection, so the first dashboard verify must use the NEXT
  /// authenticator code. Count down to the next 30-second window and
  /// only then enable Continue.
  void _startNextCodeCountdown() {
    // Wall-clock based: seconds left in the current 30-second TOTP
    // window, recomputed every tick. At a window boundary the next
    // code is already available (0), and a throttled background tab
    // can never leave the countdown stuck on a stale number.
    int remaining() {
      final intoWindow = DateTime.now().second % 30;
      return intoWindow == 0 ? 0 : 30 - intoWindow;
    }

    _ticker?.cancel();
    if (mounted) setState(() => _secondsToNextCode = remaining());
    if (_secondsToNextCode == 0) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final left = remaining();
      if (left != _secondsToNextCode) {
        setState(() => _secondsToNextCode = left);
      }
      if (left == 0) t.cancel();
    });
  }

  Future<void> _copy(String label, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) adminSnack(context, '$label copied.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/admin-login'),
            title: const Text('Authenticator setup')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_backupCodes == null) ...[
                        _adminAuthHeader(
                            'Set up your authenticator',
                            'In Google Authenticator (or any authenticator app), '
                                'use "Enter a setup key" to enter this key, then '
                                'confirm the app 6-digit code here.'),
                        if (_demo) ...[
                          const DemoBanner(),
                          const SizedBox(height: 14),
                        ],
                        Row(children: [
                          const Text('Setup key',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 13)),
                          if (_demo) ...[
                            const SizedBox(width: 8),
                            const DemoBadge(),
                          ],
                        ]),
                        const SizedBox(height: 6),
                        Card(
                          child: ListTile(
                            title: SelectableText(_groupedSecret,
                                style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.2)),
                            trailing: IconButton(
                              icon: const Icon(Icons.copy_outlined),
                              onPressed: _secret == null
                                  ? null
                                  : () => _copy('Setup key', _secret!),
                            ),
                          ),
                        ),
                        if (_otpauthUri != null) ...[
                          const SizedBox(height: 12),
                          _fieldLabel('otpauth link (advanced)'),
                          Card(
                            child: ListTile(
                              title: SelectableText(_otpauthUri!,
                                  style: const TextStyle(
                                      fontSize: 11.5, fontFamily: 'monospace')),
                              trailing: IconButton(
                                icon: const Icon(Icons.copy_outlined),
                                onPressed: () =>
                                    _copy('otpauth link', _otpauthUri!),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        _fieldLabel('Authenticator 6-digit code'),
                        AppField(
                            controller: _code,
                            hint: '123456',
                            icon: Icons.pin_outlined,
                            keyboard: TextInputType.number),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(_error!,
                              style: const TextStyle(color: AppColors.danger)),
                        ],
                        const SizedBox(height: 18),
                        PrimaryButton(
                            label: _demo
                                ? 'Confirmation will work after server setup'
                                : 'Confirm authenticator',
                            trailing: Icons.check,
                            loading: _busy,
                            onPressed: (_busy || _demo) ? null : _confirm),
                      ] else ...[
                        _adminAuthHeader(
                            'Save your backup codes',
                            'These codes are shown only once. If you lose your phone, '
                                'they are how you open the dashboard. Write them down somewhere safe; '
                                'screenshots are not possible on Admin screens.'),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Wrap(
                              spacing: 18,
                              runSpacing: 12,
                              children: [
                                for (final c in _backupCodes!)
                                  SelectableText(c,
                                      style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700)),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        OutlineButtonX(
                            label: 'Copy backup codes',
                            icon: Icons.copy_outlined,
                            onPressed: () => _copy(
                                'Backup codes', _backupCodes!.join('\n'))),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _savedCodes,
                          onChanged: (v) =>
                              setState(() => _savedCodes = v ?? false),
                          title: const Text('I have saved my backup codes'),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                              color: const Color(0xFFFFF3D6),
                              borderRadius: BorderRadius.circular(12)),
                          child: Text(
                            _secondsToNextCode > 0
                                ? 'Important: the code just used to confirm '
                                    'cannot be used again. '
                                    'Wait for the NEXT authenticator code — '
                                    '$_secondsToNextCode seconds remaining.'
                                : 'A new authenticator code is now available. '
                                    'Enter that new code on the next screen.',
                            style: const TextStyle(fontSize: 13, height: 1.4),
                          ),
                        ),
                        const SizedBox(height: 16),
                        PrimaryButton(
                            label: _secondsToNextCode > 0
                                ? 'Wait for the next code ($_secondsToNextCode s)'
                                : 'Enter the code for the dashboard',
                            trailing: Icons.arrow_forward,
                            onPressed: (_savedCodes && _secondsToNextCode == 0)
                                ? () => context.go('/admin-totp', extra: true)
                                : null),
                      ],
                    ]),
              ),
      );
}

/// Standalone TOTP verify (after enrollment, or direct entry).
class TotpVerifyScreen extends ConsumerStatefulWidget {
  const TotpVerifyScreen({super.key, this.gateway, this.justEnrolled = false});
  final AdminAuthGateway? gateway;

  /// True right after enrollment: the confirm code is consumed, so
  /// the user must type the NEXT authenticator code here.
  final bool justEnrolled;
  @override
  ConsumerState<TotpVerifyScreen> createState() => _TotpVerifyState();
}

class _TotpVerifyState extends ConsumerState<TotpVerifyScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  AdminAuthGateway get _gw => widget.gateway ?? FirebaseAdminAuthGateway();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    final code = _code.text.trim().replaceAll(' ', '');
    if (code.isEmpty) {
      setState(() => _error = 'Enter the authenticator code.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await _gw.call('adminTotpVerify', {'code': code});
      if (!mounted) return;
      if (res['ok'] == true) {
        AdminSession.storeStepUp(
            res['stepUpToken'] as String?, res['expiresAt']);
        AdminSession.totpEnrolled = true;
        AdminSession.markUnlocked();
        await auditAdmin('admin_mode_open');
        if (mounted) context.go('/admin');
      } else {
        setState(() =>
            _error = 'Incorrect code, or this code has already been used. '
                'Try again when a new authenticator code appears.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = plainAdminAuthError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/admin-login'),
            title: const Text('Authenticator code')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _adminAuthHeader(
                'Enter code',
                widget.justEnrolled
                    ? 'Your authenticator is set up. Now enter the NEW 6-digit '
                        'code from the app — the confirmation code cannot be used again.'
                    : 'Enter the 6-digit code from your authenticator app. '
                        'A backup code also works.'),
            _fieldLabel('6-digit code'),
            AppField(
                controller: _code,
                hint: '123456',
                icon: Icons.pin_outlined,
                keyboard: TextInputType.number),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: AppColors.danger)),
            ],
            const SizedBox(height: 18),
            PrimaryButton(
                label: 'Verify and open dashboard',
                trailing: Icons.lock_open_outlined,
                loading: _busy,
                onPressed: _busy ? null : _verify),
          ]),
        ),
      );
}
