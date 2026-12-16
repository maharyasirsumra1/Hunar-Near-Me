import '../../core/validation.dart';
import 'dart:async';
import '../../core/branding.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pinput/pinput.dart';
import '../../core/data/categories.dart';
import '../../core/data/journey_logic.dart' show profileNeedsRepair;
import '../../core/data/providers.dart';
import '../../core/models/models.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/widgets.dart';
import '../../core/app_config.dart';
import '../../core/build_flags.dart';
import 'auth_repository.dart';
import 'google_sign_in.dart';
import 'email_verification.dart';
import 'phone_auth.dart';
import 'profile_sync.dart';
import 'verify_email_screen.dart';
import '../profile/local_profile.dart';

export 'auth_repository.dart' show authRepoProvider;

/// Reference-visible trades (same-to-same landing/registration surface).
/// Extra backend categories stay available elsewhere in the app.
const referenceTradeNames = <String>{
  'Electrician',
  'Plumber',
  'AC Repair',
  'Mechanic',
  'Painter',
  'Carpenter',
  'Cleaning',
  'Tailor',
  'Cook',
  'Gardener',
};

/// SCR-001 Welcome and roles
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            child: Column(children: [
              Container(
                margin: const EdgeInsets.all(16),
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                decoration: BoxDecoration(
                    color: const Color(0xFF0E6B3D),
                    borderRadius: BorderRadius.circular(20)),
                child: const Column(children: [
                  BrandingLogo(size: 88),
                  SizedBox(height: 8),
                  BrandingAppName(
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          fontWeight: FontWeight.w700)),
                  SizedBox(height: 6),
                  Text('Find trusted skilled professionals near you',
                      style: TextStyle(color: Colors.white, fontSize: 13)),
                  Divider(color: Colors.white24, height: 28),
                  Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Icon(Icons.place_outlined,
                            color: Colors.white, size: 18),
                        SizedBox(width: 6),
                        Text('Local Experts',
                            style:
                                TextStyle(color: Colors.white, fontSize: 13)),
                        SizedBox(width: 22),
                        Icon(Icons.check_circle_outline,
                            color: Colors.white, size: 18),
                        SizedBox(width: 6),
                        Text('Trusted Reviews',
                            style:
                                TextStyle(color: Colors.white, fontSize: 13)),
                      ]),
                ]),
              ),
              Image.asset('assets/images/hero_workers.png',
                  width: double.infinity, fit: BoxFit.fitWidth),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(children: [
                  const Text('Let’s Get Started',
                      style:
                          TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                  const Text('Choose how you want to join',
                      style: TextStyle(color: AppColors.textSecondary)),
                  const SizedBox(height: 16),
                  PrimaryButton(
                      label: 'Register as Customer',
                      trailing: Icons.arrow_forward,
                      onPressed: () => context.push('/choose-service')),
                  const SizedBox(height: 12),
                  OutlineButtonX(
                      label: 'Register as Worker',
                      icon: Icons.engineering_outlined,
                      onPressed: () => context.push('/signup/worker')),
                  const SizedBox(height: 14),
                  TextButton(
                      onPressed: () => context.push('/login'),
                      child: const Text.rich(TextSpan(
                          text: 'Already have an account? ',
                          style: TextStyle(color: AppColors.textSecondary),
                          children: [
                            TextSpan(
                                text: 'Login',
                                style: TextStyle(
                                    color: AppColors.primary,
                                    fontWeight: FontWeight.w700))
                          ]))),
                  const SizedBox(height: 6),
                  const Text(AppConfig.versionLabel,
                      style: TextStyle(
                          color: AppColors.textSecondary, fontSize: 11)),
                  // Private Admin build only: const-false in the public
                  // build, so this entry tree-shakes out (v5.1.2).
                  if (kAdminBuild) ...[
                    const SizedBox(height: 10),
                    TextButton.icon(
                        onPressed: () => context.push('/admin-login'),
                        icon: const Icon(Icons.admin_panel_settings_outlined,
                            size: 18),
                        label: const Text('Admin login')),
                  ],
                  if (!AppConfig.firebaseReady) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                          color: const Color(0xFFFFF3D6),
                          borderRadius: BorderRadius.circular(12)),
                      child: const Text(
                          'Phone verification is not set up yet. You can look around, but sign-up codes cannot be sent until setup is complete.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12.5)),
                    ),
                  ],
                ]),
              ),
            ]),
          ),
        ),
      );
}

/// SCR-002 Choose Service Type (loaded from the admin category list in production)
class ChooseServiceScreen extends ConsumerStatefulWidget {
  const ChooseServiceScreen({super.key});
  @override
  ConsumerState<ChooseServiceScreen> createState() => _ChooseServiceState();
}

class _ChooseServiceState extends ConsumerState<ChooseServiceScreen> {
  final _picked = <String>{};

  Widget _categoryCard(Category category) {
    final selected = _picked.contains(category.name);
    final radius = BorderRadius.circular(16);
    return Semantics(
      button: true,
      selected: selected,
      label: category.name,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('service-category-${category.name}'),
          borderRadius: radius,
          onTap: () => setState(() => selected
              ? _picked.remove(category.name)
              : _picked.add(category.name)),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
                color: selected ? AppColors.tint : Colors.white,
                borderRadius: radius,
                border: Border.all(
                    color: selected ? AppColors.primary : AppColors.border,
                    width: selected ? 2 : 1)),
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Stack(children: [
                Image.asset(category.asset, width: 60, height: 60),
                if (selected)
                  const Positioned(
                    top: 0,
                    right: 0,
                    child: Icon(Icons.check_circle_rounded,
                        size: 20, color: AppColors.primary),
                  ),
              ]),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(category.name,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected
                            ? AppColors.primaryPressed
                            : AppColors.text)),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/'),
            title: const Row(mainAxisSize: MainAxisSize.min, children: [
              BrandingLogo(size: 28),
              SizedBox(width: 8),
              Flexible(
                  child: BrandingAppName(
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700))),
            ]),
            centerTitle: true),
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Choose Service Type',
                        style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryPressed)),
                    Text('Select the service you need',
                        style: TextStyle(color: AppColors.textSecondary)),
                  ])),
              if (_picked.isNotEmpty)
                Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                        color: AppColors.tint,
                        borderRadius: BorderRadius.circular(999)),
                    child: Text('${_picked.length} selected',
                        style: const TextStyle(
                            color: AppColors.primaryPressed,
                            fontSize: 12,
                            fontWeight: FontWeight.w700))),
            ]),
            const SizedBox(height: 12),
            Expanded(
              child: GridView.count(
                crossAxisCount: 3,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.92,
                children: [
                  for (final category in fallbackCategories
                      .where((c) => referenceTradeNames.contains(c.name)))
                    _categoryCard(category),
                ],
              ),
            ),
          ]),
        ),
        bottomNavigationBar: BottomBarButton(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            PrimaryButton(
                label: 'Continue',
                trailing: Icons.arrow_forward,
                onPressed: () {
                  if (_picked.isNotEmpty) {
                    ref.read(selectedCategoryProvider.notifier).state =
                        _picked.first;
                  }
                  context.push('/signup/customer');
                }),
            TextButton(
                onPressed: () => context.push('/signup/customer'),
                child: const Text('Skip for now')),
          ]),
        ),
      );
}

/// SCR-003 Customer sign-up and SCR-006 Worker sign-up (step 1: Basic Info)
class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key, required this.role});
  final String role;
  @override
  State<SignupScreen> createState() => _SignupState();
}

class _SignupState extends State<SignupScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(),
      _phone = TextEditingController(),
      _email = TextEditingController(),
      _pass = TextEditingController(),
      _confirm = TextEditingController();

  /// 0 = verify by e-mail OTP code, 1 = verify by mobile SMS code.
  /// Both are first-class; the user chooses.
  int _method = 0;
  String? _trade;
  bool _loading = false;
  bool get _worker => widget.role == 'worker';
  bool get _byEmail => _method == 0;
  String get _dest => _worker ? '/worker/profile' : '/location-picker';

  void _afterMobileSignup(SignupOutcome outcome, SignupData data) {
    if (outcome.result == SignupResult.alreadyRegistered) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('This number already has an account. Please log in.')));
      context.go('/login', extra: data.phone);
      return;
    }
    final email = (data.email ?? '').trim();
    if (email.isNotEmpty) {
      context.go('/verify-email',
          extra: VerifyEmailArgs(
              email: email,
              justSent: outcome.emailSent,
              errorCode: outcome.emailErrorCode,
              next: _dest));
    } else {
      context.go(_dest);
    }
  }

  Future<void> _next(WidgetRef ref) async {
    if (!_form.currentState!.validate()) return;
    setState(() => _loading = true);
    final data = SignupData(
        role: widget.role,
        name: _name.text.trim(),
        phone: _phone.text,
        password: _pass.text,
        trade: _trade,
        email: _email.text.trim().isEmpty ? null : _email.text.trim());
    if (_byEmail) {
      // E-mail-first: create the account; the verify screen mails a
      // 6-digit OTP code and the profile is created only after that
      // code is verified.
      try {
        await ref.read(authRepoProvider).registerWithEmail(data);
        if (!mounted) return;
        setState(() => _loading = false);
        context.go('/verify-email',
            extra: VerifyEmailArgs(
                email: data.email,
                justSent: true,
                next: _dest,
                signupData: data));
      } on FirebaseAuthException catch (e) {
        if (!mounted) return;
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(mapEmailError(e.code, e.message))));
        if (e.code == 'email-already-in-use') {
          context.go('/login', extra: data.email);
        }
      } catch (e) {
        if (!mounted) return;
        setState(() => _loading = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(describeProfileError(e))));
      }
      return;
    }
    await ref.read(authRepoProvider).sendOtp(_phone.text, onSent: () {
      if (!mounted) return;
      setState(() => _loading = false);
      context.push('/otp', extra: data);
    }, onError: (m) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }, onAutoVerified: () async {
      // Android verified the number automatically; finish sign-up directly.
      try {
        final outcome = await ref
            .read(authRepoProvider)
            .completeSignupAfterAutoVerify(data);
        if (!mounted) return;
        setState(() => _loading = false);
        _afterMobileSignup(outcome, data);
      } catch (e) {
        if (!mounted) return;
        setState(() => _loading = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(describeProfileError(e))));
      }
    });
  }

  @override
  Widget build(BuildContext context) => Consumer(
      builder: (context, ref, _) => Scaffold(
            appBar: AppBar(
                leading: const AppBackButton(fallback: '/'),
                title: Text(
                    _worker ? 'Register as Worker' : 'Register as Customer',
                    style: const TextStyle(fontWeight: FontWeight.w700))),
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _form,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                            color: AppColors.tint,
                            borderRadius: BorderRadius.circular(20)),
                        child: Row(children: [
                          Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                Text(
                                    _worker
                                        ? 'Register as Worker'
                                        : 'Register as Customer',
                                    style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.primaryPressed)),
                                const SizedBox(height: 4),
                                Text(
                                    _worker
                                        ? 'Showcase your skills and get hired by customers near you.'
                                        : 'Find trusted skilled professionals near you',
                                    style: const TextStyle(
                                        color: AppColors.textSecondary,
                                        fontSize: 13)),
                              ])),
                          Image.asset(
                              _worker
                                  ? 'assets/images/hero_worker.png'
                                  : 'assets/images/hero_customer.png',
                              height: 100),
                        ]),
                      ),
                      const SizedBox(height: 14),
                      StepBar(current: 1, total: _worker ? 5 : 3),
                      const SizedBox(height: 4),
                      Text(
                          _worker
                              ? 'Basic Info · Skills · Location · Documents · Done'
                              : 'Basic Info · Location · Done',
                          style: const TextStyle(
                              fontSize: 11, color: AppColors.textSecondary)),
                      const SizedBox(height: 16),
                      const Text('How do you want to verify?',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(height: 8),
                      MethodChoice(
                        selected: _method,
                        onChanged: (i) => setState(() => _method = i),
                        options: const [
                          (
                            Icons.email_outlined,
                            'Verify with Email',
                            '6-digit code by e-mail'
                          ),
                          (
                            Icons.phone_android,
                            'Verify with Mobile',
                            'SMS code to your mobile'
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                          _byEmail
                              ? 'We will mail you a 6-digit code. '
                                  'You can add your mobile number later.'
                              : 'We will send a 6-digit code by SMS. '
                                  'You can add your e-mail later.',
                          style: const TextStyle(
                              fontSize: 12, color: AppColors.textSecondary)),
                      const SizedBox(height: 16),
                      const Text('Full Name',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(height: 6),
                      AppField(
                          controller: _name,
                          hint: 'Enter your full name',
                          icon: Icons.person_outline,
                          validator: (v) => Validate.nameError(v)),
                      const SizedBox(height: 12),
                      if (_byEmail) ...[
                        const Text('Email',
                            style: TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(height: 6),
                        AppField(
                            controller: _email,
                            hint: 'name@gmail.com',
                            icon: Icons.email_outlined,
                            keyboard: TextInputType.emailAddress,
                            validator: Emails.errorFor),
                        const SizedBox(height: 12),
                        Text(
                            _worker
                                ? 'Mobile Number'
                                : 'Mobile Number (optional)',
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(height: 6),
                        AppField(
                            controller: _phone,
                            hint: '3XX XXXXXXX',
                            phone: true,
                            validator: (v) => _worker ||
                                    (v ?? '').trim().isNotEmpty
                                ? (PhoneNumbers.isValid(v ?? '')
                                    ? null
                                    : 'Enter a valid Pakistani mobile number')
                                : null),
                      ] else ...[
                        const Text('Mobile Number',
                            style: TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(height: 6),
                        AppField(
                            controller: _phone,
                            hint: '3XX XXXXXXX',
                            phone: true,
                            validator: (v) => PhoneNumbers.isValid(v ?? '')
                                ? null
                                : 'Enter a valid Pakistani mobile number'),
                        const SizedBox(height: 12),
                        const Text('Email (optional)',
                            style: TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(height: 6),
                        AppField(
                            controller: _email,
                            hint: 'name@gmail.com',
                            icon: Icons.email_outlined,
                            keyboard: TextInputType.emailAddress,
                            validator: Emails.optionalValidator),
                        const Padding(
                            padding: EdgeInsets.only(top: 4),
                            child: Text(
                                'Optional: verify by e-mail code too, for '
                                'password reset by mail.',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary))),
                      ],
                      const SizedBox(height: 12),
                      const Text('Password',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(height: 6),
                      AppField(
                          controller: _pass,
                          hint: 'Create a password',
                          icon: Icons.lock_outline,
                          password: true,
                          validator: Validate.passwordError),
                      ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _pass,
                          builder: (_, v, __) {
                            final s = v.text;
                            Widget rule(bool ok, String label) =>
                                Row(children: [
                                  Icon(
                                      ok
                                          ? Icons.check_circle
                                          : Icons.circle_outlined,
                                      size: 15,
                                      color: ok
                                          ? AppColors.primary
                                          : AppColors.textSecondary),
                                  const SizedBox(width: 6),
                                  Text(label,
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.textSecondary)),
                                ]);
                            return Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      rule(s.length >= 8,
                                          'At least 8 characters'),
                                      rule(RegExp(r'[A-Za-z]').hasMatch(s),
                                          'One letter'),
                                      rule(RegExp(r'\d').hasMatch(s),
                                          'One number'),
                                    ]));
                          }),
                      const SizedBox(height: 12),
                      const Text('Confirm Password',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(height: 6),
                      AppField(
                          controller: _confirm,
                          hint: 'Repeat your password',
                          icon: Icons.lock_outline,
                          password: true,
                          validator: (v) => v == _pass.text
                              ? null
                              : 'Passwords do not match'),
                      if (_worker) ...[
                        const SizedBox(height: 12),
                        const Text('Select Your Professions',
                            style: TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(height: 6),
                        FormField<String>(
                          initialValue: _trade,
                          validator: (v) => v == null
                              ? 'Choose at least one profession to continue.'
                              : null,
                          builder: (field) => Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final c in fallbackCategories.where(
                                      (c) =>
                                          referenceTradeNames.contains(c.name)))
                                    ChoiceChip(
                                      label: Text(c.name),
                                      selected: _trade == c.name,
                                      onSelected: (_) {
                                        setState(() => _trade = c.name);
                                        field.didChange(c.name);
                                      },
                                    ),
                                ],
                              ),
                              if (field.hasError) ...[
                                const SizedBox(height: 6),
                                Text(field.errorText!,
                                    style: TextStyle(
                                        color:
                                            Theme.of(context).colorScheme.error,
                                        fontSize: 12)),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ]),
              ),
            ),
            bottomNavigationBar: BottomBarButton(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                PrimaryButton(
                    label: 'Continue',
                    trailing: Icons.arrow_forward,
                    loading: _loading,
                    onPressed: () => _next(ref)),
                const SizedBox(height: 10),
                GoogleSignInButton(
                    loading: _loading,
                    onPressed: () => handleGoogleSignIn(context, ref,
                            role: widget.role,
                            name: _name.text,
                            trade: _trade, setBusy: (b) {
                          if (mounted) setState(() => _loading = b);
                        })),
                const SizedBox(height: 6),
                const Text(
                    'By continuing, you agree to our Terms & Privacy Policy',
                    style: TextStyle(
                        fontSize: 11, color: AppColors.textSecondary)),
              ]),
            ),
          ));
}

/// SCR-011 OTP verification (6 digits, 5 min expiry, 60 s resend)
class OtpScreen extends ConsumerStatefulWidget {
  const OtpScreen({super.key, required this.data});
  final SignupData data;
  @override
  ConsumerState<OtpScreen> createState() => _OtpState();
}

class _OtpState extends ConsumerState<OtpScreen> {
  final _code = TextEditingController();
  int _left = 60;
  DateTime? _deadline;
  Timer? _t;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _start();
  }

  /// Deadline-based countdown: remaining seconds come from the wall
  /// clock each tick, so a throttled background tab or missed tick
  /// can never leave the timer stuck.
  void _start() {
    _deadline = DateTime.now().add(const Duration(seconds: 60));
    _left = 60;
    _t?.cancel();
    _t = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final secs = _deadline!.difference(DateTime.now()).inSeconds;
      final next = secs <= 0 ? 0 : secs;
      if (next != _left) setState(() => _left = next);
      if (next == 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _verify() async {
    setState(() => _busy = true);
    try {
      final outcome = await ref
          .read(authRepoProvider)
          .verifyAndCreate(_code.text, widget.data);
      if (!mounted) return;
      if (outcome.result == SignupResult.alreadyRegistered) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('This number already has an account. Please log in.')));
        context.go('/login', extra: widget.data.phone);
        return;
      }
      final dest =
          widget.data.role == 'worker' ? '/worker/profile' : '/location-picker';
      final email = (widget.data.email ?? '').trim();
      if (email.isNotEmpty) {
        context.go('/verify-email',
            extra: VerifyEmailArgs(
                email: email,
                justSent: outcome.emailSent,
                errorCode: outcome.emailErrorCode,
                next: dest));
      } else {
        context.go(dest);
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(mapAuthError(e.code, e.message))));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(describeProfileError(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final box = PinTheme(
        width: 44,
        height: 58,
        textStyle: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
        decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFD1D5DB), width: 1.5)));
    return Scaffold(
      appBar: AppBar(
        leading: const AppBackButton(fallback: '/'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(children: [
          const CircleAvatar(
              radius: 48,
              backgroundColor: AppColors.tint,
              child: Icon(Icons.phone_android,
                  size: 40, color: AppColors.primary)),
          const SizedBox(height: 16),
          const Text('Verify your number',
              style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryPressed)),
          const SizedBox(height: 6),
          const Text('We sent a 6-digit code by SMS to',
              style: TextStyle(color: AppColors.textSecondary)),
          Text(PhoneNumbers.masked(widget.data.phone),
              style:
                  const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 22),
          Pinput(
              length: 6,
              controller: _code,
              defaultPinTheme: box,
              focusedPinTheme: box.copyWith(
                  decoration: box.decoration!.copyWith(
                      border: Border.all(color: AppColors.primary, width: 2),
                      color: Colors.white)),
              onChanged: (_) => setState(() {}),
              onCompleted: (_) => _verify()),
          const SizedBox(height: 16),
          Text(
              _left > 0
                  ? 'Resend in 00:${_left.toString().padLeft(2, '0')}'
                  : 'Did not get the code?',
              style: const TextStyle(color: AppColors.textSecondary)),
          if (_left == 0)
            TextButton(
                onPressed: () async {
                  await ref.read(authRepoProvider).sendOtp(
                        widget.data.phone,
                        onSent: _start,
                        onError: (m) => ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(m))),
                      );
                },
                child: const Text('Resend code')),
          const SizedBox(height: 24),
          PrimaryButton(
              label: 'Verify',
              loading: _busy,
              onPressed: _code.text.length == 6 ? _verify : null),
        ]),
      ),
    );
  }
}

/// SCR-012 Login — both options: e-mail + password OR mobile + password.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.initialPhone = ''});

  /// Prefilled identifier (mobile number or e-mail) from other flows.
  final String initialPhone;
  @override
  ConsumerState<LoginScreen> createState() => _LoginState();
}

class _LoginState extends ConsumerState<LoginScreen> {
  final _id = TextEditingController(), _pass = TextEditingController();

  /// 0 = e-mail + password, 1 = mobile number + password.
  int _method = 0;
  bool _busy = false;
  bool get _byEmail => _method == 0;

  @override
  void initState() {
    super.initState();
    _id.text = widget.initialPhone;
    if (widget.initialPhone.isNotEmpty && !widget.initialPhone.contains('@')) {
      _method = 1;
    }
  }

  Future<void> _login() async {
    if (_byEmail && !Emails.isValid(_id.text)) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a valid e-mail address')));
      return;
    }
    if (!_byEmail && !PhoneNumbers.isValid(_id.text)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Enter a valid Pakistani mobile number')));
      return;
    }
    setState(() => _busy = true);
    try {
      final repo = ref.read(authRepoProvider);
      if (_byEmail) {
        await repo.loginWithEmail(_id.text, _pass.text);
      } else {
        await repo.loginWithMobile(_id.text, _pass.text);
      }
      if (!mounted) return;
      // Resumable registration (v5.1.3): refresh the token (claims
      // may be stale after a provider change) and retry any queued
      // profile before deciding where to route.
      try {
        await repo.emailService.refreshIdToken();
        await repo.retryPendingProfile();
      } catch (_) {
        // Banner on Home offers Retry sync; never block login.
      }
      if (!mounted) return;
      // Registration may be unfinished: no profile yet means the
      // e-mail still needs verifying, or the profile step is pending.
      Map<String, dynamic>? profile;
      var fetchFailed = false;
      try {
        // Repair an incomplete profile document in place when the
        // missing pieces need no user input (v5.1.8).
        profile = await repo.ensureProfileRepaired();
      } catch (_) {
        fetchFailed = true;
      }
      if (!mounted) return;
      if (profile != null && profileNeedsRepair(profile)) {
        // Name/role still missing: finish registration instead of
        // landing in the app half-registered.
        context.go('/complete-profile');
        return;
      }
      if (profile == null && !fetchFailed) {
        final service = ref.read(emailServiceProvider);
        if (service.realAccountEmail != null && !service.accountEmailVerified) {
          context.go('/verify-email',
              extra: VerifyEmailArgs(
                  email: service.realAccountEmail,
                  next: '/complete-profile',
                  signupData: const SignupData(
                      role: 'customer', name: '', phone: '', password: '')));
          // Name/role are collected on Complete Profile instead.
        } else {
          context.go('/complete-profile');
        }
        return;
      }
      // Workers land on their dashboard; everyone else on customer home.
      final roles = (profile?['roles'] as List?) ?? const [];
      final asWorker = roles.contains('worker') && !roles.contains('customer');
      await LocalProfile.instance
          .setActiveMode(asWorker ? 'worker' : 'customer');
      if (!mounted) return;
      context.go(asWorker ? '/worker' : '/home');
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(_byEmail
                ? mapEmailError(e.code, e.message)
                : mapAuthError(e.code, e.message))));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(describeProfileError(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          leading: const AppBackButton(fallback: '/'),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: SizedBox(
                    height: 132,
                    width: double.infinity,
                    child: Image.asset('assets/images/hero_workers.png',
                        fit: BoxFit.cover,
                        alignment: const Alignment(0, -0.5)))),
            const SizedBox(height: 16),
            const Row(children: [
              BrandingLogo(size: 56),
              SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Welcome back',
                        style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryPressed)),
                    BrandingAppName(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary)),
                    Text('Login to your Hunar account',
                        style: TextStyle(color: AppColors.textSecondary)),
                  ])),
            ]),
            const SizedBox(height: 18),
            MethodChoice(
              selected: _method,
              onChanged: (i) => setState(() => _method = i),
              options: const [
                (Icons.email_outlined, 'Email', 'E-mail + password'),
                (Icons.phone_android, 'Mobile Number', 'Mobile + password'),
              ],
            ),
            const SizedBox(height: 16),
            Text(_byEmail ? 'Email' : 'Mobile Number',
                style:
                    const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            if (_byEmail)
              AppField(
                  controller: _id,
                  hint: 'name@gmail.com',
                  icon: Icons.email_outlined,
                  keyboard: TextInputType.emailAddress)
            else
              AppField(controller: _id, hint: '3XX XXXXXXX', phone: true),
            const SizedBox(height: 12),
            const Text('Password',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            AppField(
                controller: _pass,
                hint: 'Enter your password',
                icon: Icons.lock_outline,
                password: true),
            Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                    onPressed: () => context.push('/forgot-password'),
                    child: const Text('Forgot password?'))),
            PrimaryButton(
                label: 'Login',
                trailing: Icons.arrow_forward,
                loading: _busy,
                onPressed: _login),
            const SizedBox(height: 12),
            GoogleSignInButton(
                loading: _busy,
                onPressed: () => handleGoogleSignIn(context, ref, setBusy: (b) {
                      if (mounted) setState(() => _busy = b);
                    })),
            const SizedBox(height: 16),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('New to Hunar?',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 3),
                  const Text('Create an account to find or offer services.',
                      style: TextStyle(
                          fontSize: 12.5, color: AppColors.textSecondary)),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                        child: OutlineButtonX(
                            label: 'Customer',
                            icon: Icons.person_outline,
                            onPressed: () => context.push('/choose-service'))),
                    const SizedBox(width: 10),
                    Expanded(
                        child: OutlineButtonX(
                            label: 'Worker',
                            icon: Icons.engineering_outlined,
                            onPressed: () => context.push('/signup/worker'))),
                  ]),
                ],
              ),
            ),
            // Private Admin build only (const-guarded, v5.1.2).
            if (kAdminBuild) ...[
              const SizedBox(height: 18),
              const Divider(),
              Center(
                child: TextButton.icon(
                    onPressed: () => context.push('/admin-login'),
                    icon: const Icon(Icons.admin_panel_settings_outlined,
                        size: 18),
                    label: const Text('Admin login')),
              ),
            ],
          ]),
        ),
      );
}

/// SCR-013/014 Forgot password — both options: reset link by e-mail, or
/// SMS code to the mobile number, then a new password.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});
  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotState();
}

class _ForgotState extends ConsumerState<ForgotPasswordScreen> {
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _code = TextEditingController();

  /// 0 = reset link by e-mail, 1 = SMS code to mobile number.
  int _method = 0;
  bool _emailSent = false;
  bool _sent = false;
  bool _auto = false;
  bool _busy = false;
  int _left = 0;
  DateTime? _deadline;
  Timer? _t;

  /// Deadline-based countdown (wall clock each tick; never sticks).
  void _startTimer() {
    _deadline = DateTime.now().add(const Duration(seconds: 60));
    _left = 60;
    _t?.cancel();
    _t = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final secs = _deadline!.difference(DateTime.now()).inSeconds;
      final next = secs <= 0 ? 0 : secs;
      if (next != _left) setState(() => _left = next);
      if (next == 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _sendEmailReset() async {
    if (!Emails.isValid(_email.text)) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a valid e-mail address')));
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(emailServiceProvider).sendPasswordReset(_email.text);
    } on FirebaseAuthException catch (e) {
      // Never reveal whether the e-mail is registered: only setup /
      // network / rate-limit problems are reported as themselves.
      if (!mounted) return;
      if (e.code == 'too-many-requests' ||
          e.code == 'network-request-failed' ||
          e.code == 'operation-not-allowed') {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(mapEmailError(e.code, e.message))));
        return;
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _busy = false;
        _emailSent = true;
      });
    }
  }

  Future<void> _send() async {
    if (!PhoneNumbers.isValid(_phone.text)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Enter a valid Pakistani mobile number')));
      return;
    }
    setState(() => _busy = true);
    await ref.read(authRepoProvider).sendOtp(_phone.text, onSent: () {
      if (!mounted) return;
      setState(() {
        _sent = true;
        _busy = false;
      });
      _startTimer();
    }, onError: (m) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }, onAutoVerified: () {
      if (!mounted) return;
      setState(() {
        _sent = true;
        _auto = true;
        _busy = false;
      });
    });
  }

  Future<void> _reset() async {
    if (!RegExp(r'^(?=.*[A-Za-z])(?=.*\d).{8,}$').hasMatch(_pass.text)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Password: at least 8 characters, one letter and one number')));
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(authRepoProvider)
          .resetPasswordWithCode(_code.text, _pass.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Password changed. Please log in.')));
      context.go('/login', extra: _phone.text);
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(mapAuthError(e.code, e.message))));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(describeProfileError(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/'),
            title: const Text('Forgot password')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            MethodChoice(
              selected: _method,
              onChanged: (i) => setState(() => _method = i),
              options: const [
                (
                  Icons.email_outlined,
                  'Reset by Email',
                  'Reset link by e-mail'
                ),
                (Icons.sms_outlined, 'Reset by SMS Code', 'Code by SMS'),
              ],
            ),
            const SizedBox(height: 16),
            if (_method == 0) ...[
              const Text(
                  'We will mail a password reset link. This works if this '
                  'e-mail was added to your account and verified.',
                  style: TextStyle(color: AppColors.textSecondary)),
              const SizedBox(height: 16),
              const Text('Email',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              const SizedBox(height: 6),
              AppField(
                  controller: _email,
                  hint: 'name@gmail.com',
                  icon: Icons.email_outlined,
                  keyboard: TextInputType.emailAddress),
              const SizedBox(height: 14),
              if (!_emailSent)
                PrimaryButton(
                    label: 'Send reset link',
                    trailing: Icons.send_outlined,
                    loading: _busy,
                    onPressed: _sendEmailReset)
              else
                const Text(
                    'If this e-mail is registered, a reset link has been '
                    'sent. Open the mail and tap the link to set a new '
                    'password.',
                    style: TextStyle(fontWeight: FontWeight.w600)),
            ] else ...[
              const Text(
                  'We will send a 6-digit code by SMS to your mobile number.',
                  style: TextStyle(color: AppColors.textSecondary)),
              const SizedBox(height: 16),
              const Text('Mobile Number',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              const SizedBox(height: 6),
              AppField(controller: _phone, hint: '3XX XXXXXXX', phone: true),
              const SizedBox(height: 14),
              if (!_sent)
                PrimaryButton(
                    label: 'Send code', loading: _busy, onPressed: _send)
              else ...[
                Text(
                    _auto
                        ? 'Number verified automatically.'
                        : 'Code sent to ${PhoneNumbers.masked(_phone.text)}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 12),
                if (!_auto) ...[
                  AppField(
                      controller: _code,
                      hint: '6-digit code',
                      keyboard: TextInputType.number),
                  const SizedBox(height: 8),
                  if (_left > 0)
                    Text('Resend in 00:${_left.toString().padLeft(2, '0')}',
                        style: const TextStyle(color: AppColors.textSecondary))
                  else
                    TextButton(
                        onPressed: _send, child: const Text('Resend code')),
                ],
                const SizedBox(height: 8),
                const Text('New Password',
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                const SizedBox(height: 6),
                AppField(
                    controller: _pass,
                    hint: 'Create a new password',
                    icon: Icons.lock_outline,
                    password: true),
                const SizedBox(height: 14),
                PrimaryButton(
                    label: 'Change password',
                    loading: _busy,
                    onPressed: _reset),
              ],
            ],
          ]),
        ),
      );
}
