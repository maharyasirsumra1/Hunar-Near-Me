import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hunar_near_me/core/models/models.dart';
import 'package:hunar_near_me/features/auth/add_mobile_screen.dart';
import 'package:hunar_near_me/features/auth/auth_repository.dart';
import 'package:hunar_near_me/features/auth/auth_screens.dart';
import 'package:hunar_near_me/features/auth/email_verification.dart';
import 'package:hunar_near_me/features/auth/phone_auth.dart';
import 'package:hunar_near_me/features/auth/profile_sync.dart';
import 'package:hunar_near_me/features/auth/verify_email_screen.dart';

/// Fake Firebase Auth / Firestore seam: records every call so tests can
/// prove both verification paths without a real project. No real mail
/// or SMS is sent by these tests.
class FakeEmailGateway implements EmailAuthGateway {
  String? uidValue = 'uid-1';
  String? email;
  bool verified = false;
  String? phone;
  bool passwordProvider = true;
  String? pendingEmail;
  bool verifyOnReload = false;
  bool failRecentLoginOnce = false;
  String? createFailCode;
  String? linkPhoneFailCode;
  String? resetFailCode;
  final List<String> calls = [];
  final List<Map<String, dynamic>> profileEmailWrites = [];
  final List<String> profilePhoneWrites = [];

  @override
  String? get uid => uidValue;
  @override
  String? get accountEmail => email;
  @override
  bool get accountEmailVerified => verified;
  @override
  String? get accountPhone => phone;
  @override
  bool get hasPasswordProvider => passwordProvider;

  @override
  Future<void> createEmailAccount(String e, String password) async {
    calls.add('create:$e');
    if (createFailCode != null) {
      throw FirebaseAuthException(code: createFailCode!);
    }
    email = e;
    verified = false;
    passwordProvider = true;
  }

  @override
  Future<void> signInWithEmailPassword(String e, String password) async {
    calls.add('signIn:$e');
    email = e;
  }

  @override
  Future<void> signOut() async => calls.add('signOut');

  @override
  Future<void> linkPhoneCredential(Object credential) async {
    calls.add('linkPhone:$credential');
    if (linkPhoneFailCode != null) {
      throw FirebaseAuthException(code: linkPhoneFailCode!);
    }
  }

  @override
  Future<void> verifyBeforeUpdateEmail(String e) async {
    calls.add('verifyBeforeUpdate:$e');
    if (failRecentLoginOnce) {
      failRecentLoginOnce = false;
      throw FirebaseAuthException(code: 'requires-recent-login');
    }
    pendingEmail = e;
  }

  @override
  Future<void> linkEmailCredential(String e, String password) async {
    calls.add('linkEmail:$e');
    email = e;
    passwordProvider = true;
  }

  @override
  Future<void> sendEmailVerification() async =>
      calls.add('sendEmailVerification');

  @override
  Future<void> reloadAccount() async {
    calls.add('reload');
    if (verifyOnReload) {
      if (pendingEmail != null) email = pendingEmail;
      verified = true;
    }
  }

  @override
  Future<void> reauthenticate(String password) async =>
      calls.add('reauthenticate');

  @override
  Future<void> sendPasswordResetEmail(String e) async {
    calls.add('reset:$e');
    if (resetFailCode != null) {
      throw FirebaseAuthException(code: resetFailCode!);
    }
  }

  @override
  Future<void> updatePassword(String newPassword) async =>
      calls.add('updatePassword');

  bool profileDocExists = true;
  String? writeEmailFailCode;
  int writeEmailFailuresLeft = 0;

  @override
  Future<void> refreshIdToken() async => calls.add('refreshIdToken');

  @override
  Future<bool> writeProfileEmail(String e, {required bool verified}) async {
    calls.add('writeProfileEmail:$e:$verified');
    if (writeEmailFailuresLeft > 0) {
      writeEmailFailuresLeft--;
      throw FirebaseException(
          plugin: 'cloud_firestore',
          code: writeEmailFailCode ?? 'permission-denied');
    }
    if (!profileDocExists) return false;
    profileEmailWrites.add({'email': e, 'emailVerified': verified});
    return true;
  }

  @override
  Future<bool> writePendingEmail(String e) async {
    calls.add('writePendingEmail:$e');
    if (!profileDocExists) return false;
    profileEmailWrites.add({'pendingEmail': e});
    return true;
  }

  @override
  Future<bool> writeProfilePhone(String e164) async {
    calls.add('writeProfilePhone:$e164');
    if (!profileDocExists) return false;
    profilePhoneWrites.add(e164);
    phone = e164;
    return true;
  }
}

class FakePhoneGateway implements PhoneAuthGateway {
  final List<String> sentTo = [];
  @override
  Future<void> verifyPhoneNumber({
    required String e164,
    int? forceResendingToken,
    required void Function(String, int?) onCodeSent,
    required void Function(Object) onAutoVerified,
    required void Function(String, String?) onFailed,
    required void Function(String) onAutoRetrievalTimeout,
  }) async {
    sentTo.add(e164);
    onCodeSent('verification-id', 7);
  }

  @override
  Future<String> signInWithSmsCode(String id, String code) async => 'uid-1';
  @override
  Future<String> signInWithAutoCredential(Object credential) async => 'uid-1';
  @override
  Object smsCredential(String id, String code) => 'phone-credential:$code';
}

class FakeProfileStore implements ProfileStore {
  Map<String, dynamic>? user;
  Map<String, dynamic>? worker;
  String? failCode;
  int failuresLeft = 0;
  final List<String> calls = [];
  void _maybeFail(String op) {
    calls.add(op);
    if (failuresLeft > 0) {
      failuresLeft--;
      throw FirebaseException(
          plugin: 'cloud_firestore', code: failCode ?? 'permission-denied');
    }
  }

  @override
  Future<Map<String, dynamic>?> fetchUser(String uid) async {
    _maybeFail('fetchUser');
    return user;
  }

  @override
  Future<void> createUser(String uid, Map<String, dynamic> fields) async {
    _maybeFail('createUser');
    user = fields;
  }

  @override
  Future<void> updateUser(String uid, Map<String, dynamic> fields) async {
    _maybeFail('updateUser');
    user = {...?user, ...fields};
  }

  @override
  Future<void> createWorkerIfAbsent(
          String uid, Map<String, dynamic> fields) async =>
      worker ??= fields;
}

class Harness {
  Harness() {
    service = EmailVerificationService(gateway: gateway);
    repo = AuthRepository(
        gateway: phoneGateway,
        emailService: service,
        profileStore: store,
        pendingStore: pending);
  }
  final gateway = FakeEmailGateway();
  final phoneGateway = FakePhoneGateway();
  final store = FakeProfileStore();
  final pending = MemoryPendingProfileStore();
  late final EmailVerificationService service;
  late final AuthRepository repo;

  ProviderScope scope(Widget child) => ProviderScope(overrides: [
        authRepoProvider.overrideWithValue(repo),
        emailServiceProvider.overrideWithValue(service),
      ], child: child);
}

void _phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  group('Emails helper', () {
    test('validates format, rejects synthetic domain, masks', () {
      expect(Emails.isValid('user@example.com'), isTrue);
      expect(Emails.isValid('not-an-email'), isFalse);
      expect(Emails.isValid('923001234567@users.hunarnearme.app'), isFalse);
      expect(Emails.masked('muhammad@example.com'), 'mu•••@example.com');
      expect(Emails.optionalValidator(''), isNull);
      expect(Emails.optionalValidator('bad'), isNotNull);
    });

    test('error mapping is English-only and generic where it must be', () {
      for (final code in [
        'email-already-in-use',
        'invalid-email',
        'weak-password',
        'too-many-requests',
        'operation-not-allowed',
        'network-request-failed',
        'requires-recent-login',
      ]) {
        expect(mapEmailError(code), isNotEmpty, reason: code);
        expect(
            RegExp(r'[\u0600-\u06ff]').hasMatch(mapEmailError(code)), isFalse,
            reason: code);
      }
      // No account-existence leak.
      expect(mapEmailError('user-not-found'), mapEmailError('wrong-password'));
      expect(mapPhoneLinkError('credential-already-in-use'),
          contains('another account'));
    });
  });

  group('E-mail-first registration', () {
    test('creates account and mails verification link', () async {
      final h = Harness();
      await h.repo.registerWithEmail(const SignupData(
          role: 'customer',
          name: 'Test User',
          phone: '',
          password: 'secret123',
          email: 'User@Example.com'));
      expect(h.gateway.calls,
          ['create:user@example.com', 'sendEmailVerification']);
      expect(h.gateway.verified, isFalse);
      // Profile is NOT created before verification.
      expect(h.store.user, isNull);
    });

    test('already-in-use propagates for a plain message', () async {
      final h = Harness()..gateway.createFailCode = 'email-already-in-use';
      expect(
          () => h.service.registerWithEmail('a@example.com', 'secret123'),
          throwsA(isA<FirebaseAuthException>()
              .having((e) => e.code, 'code', 'email-already-in-use')));
    });

    test('profile after verification records email authMethod only', () async {
      final h = Harness();
      h.gateway.email = 'user@example.com';
      h.gateway.verified = true;
      await h.repo.createProfileForCurrentUser(
          name: 'Test User', role: 'worker', trade: 'Plumber');
      expect(h.store.user?['authMethods'], ['email']);
      expect(h.store.user?['email'], 'user@example.com');
      expect(h.store.user?['emailVerified'], isTrue);
      expect(h.store.user?['phoneVerified'], isFalse);
      expect(h.store.user?['mobile'], '');
      expect(h.store.worker?['mainTrade'], 'Plumber');
    });
  });

  group('Mobile-first registration', () {
    test('OTP signup creates phone profile and mails optional e-mail',
        () async {
      final h = Harness();
      h.gateway.phone = '+923001234567';
      var sent = false;
      await h.repo
          .sendOtp('03001234567', onSent: () => sent = true, onError: (_) {});
      expect(sent, isTrue);
      expect(h.phoneGateway.sentTo, ['+923001234567']);
      final outcome = await h.repo.verifyAndCreate(
          '123456',
          const SignupData(
              role: 'customer',
              name: 'Test User',
              phone: '03001234567',
              password: 'secret123',
              email: 'user@example.com'));
      expect(outcome.result, SignupResult.created);
      expect(outcome.emailSent, isTrue);
      expect(h.store.user?['authMethods'], ['phone']);
      expect(h.store.user?['mobile'], '+923001234567');
      expect(h.store.user?['phoneVerified'], isTrue);
      expect(h.store.user?['emailVerified'], isFalse);
      expect(h.gateway.calls,
          contains('linkEmail:923001234567@users.hunarnearme.app'));
      expect(h.gateway.calls, contains('verifyBeforeUpdate:user@example.com'));
      // v5.1.3: pending address stored separately; writing it into
      // `email` would be denied by the rules until verified.
      expect(h.gateway.profileEmailWrites, [
        {'pendingEmail': 'user@example.com'}
      ]);
    });
  });

  group('Linking the second method', () {
    test('add e-mail to phone account uses verifyBeforeUpdateEmail', () async {
      final h = Harness();
      h.gateway.email = '923001234567@users.hunarnearme.app';
      h.gateway.phone = '+923001234567';
      await h.service.addOrChangeEmail('user@example.com');
      expect(h.gateway.calls, [
        'verifyBeforeUpdate:user@example.com',
        'writePendingEmail:user@example.com'
      ]);
      // Synthetic login still in place until the link is tapped.
      expect(h.gateway.email, '923001234567@users.hunarnearme.app');
    });

    test('requires-recent-login asks for password, then retries', () async {
      final h = Harness();
      h.gateway.email = '923001234567@users.hunarnearme.app';
      h.gateway.failRecentLoginOnce = true;
      expect(() => h.service.addOrChangeEmail('user@example.com'),
          throwsA(isA<EmailPasswordNeeded>()));
      h.gateway.failRecentLoginOnce = true;
      await h.service
          .addOrChangeEmail('user@example.com', password: 'secret123');
      expect(h.gateway.calls, contains('reauthenticate'));
      expect(h.gateway.pendingEmail, 'user@example.com');
    });

    test('OTP-only account links e-mail credential and mails link', () async {
      final h = Harness();
      h.gateway.passwordProvider = false;
      expect(
          () => h.service.addOrChangeEmail('user@example.com'),
          throwsA(isA<EmailPasswordNeeded>()
              .having((e) => e.code, 'code', 'password-required')));
      await h.service
          .addOrChangeEmail('user@example.com', password: 'secret123');
      expect(h.gateway.calls, [
        'linkEmail:user@example.com',
        'sendEmailVerification',
        'writePendingEmail:user@example.com'
      ]);
    });

    test('checkVerified: not yet stays, verified writes profile', () async {
      final h = Harness();
      h.gateway.email = '923001234567@users.hunarnearme.app';
      h.gateway.pendingEmail = 'user@example.com';
      expect(await h.service.checkVerified(), EmailCheckResult.notYet);
      expect(h.gateway.profileEmailWrites, isEmpty);
      h.gateway.verifyOnReload = true;
      expect(await h.service.checkVerified(), EmailCheckResult.verified);
      expect(h.gateway.profileEmailWrites, [
        {'email': 'user@example.com', 'emailVerified': true}
      ]);
    });

    test('resend picks plain mail when address is already the account e-mail',
        () async {
      final h = Harness();
      h.gateway.email = 'user@example.com';
      await h.service.resendVerification('user@example.com');
      expect(h.gateway.calls, ['sendEmailVerification']);
    });

    test('add mobile to e-mail account links phone credential', () async {
      final h = Harness();
      h.gateway.email = 'user@example.com';
      h.gateway.verified = true;
      await h.repo.sendOtpForLink('03001234567',
          onSent: () {}, onError: (_) {}, onAutoCredential: (_) {});
      await h.repo.linkPhoneWithCode('123456', '03001234567');
      expect(h.gateway.calls, contains('linkPhone:phone-credential:123456'));
      expect(h.gateway.profilePhoneWrites, ['+923001234567']);
    });

    test('mobile already on another account surfaces already-in-use', () async {
      final h = Harness();
      h.gateway.linkPhoneFailCode = 'credential-already-in-use';
      await h.repo.sendOtpForLink('03001234567',
          onSent: () {}, onError: (_) {}, onAutoCredential: (_) {});
      expect(
          () => h.repo.linkPhoneWithCode('123456', '03001234567'),
          throwsA(isA<FirebaseAuthException>()
              .having((e) => e.code, 'code', 'credential-already-in-use')));
    });
  });

  group('Login both options', () {
    test('e-mail login uses e-mail, mobile login uses synthetic', () async {
      final h = Harness();
      await h.repo.loginWithEmail('User@Example.com', 'secret123');
      await h.repo.loginWithMobile('03001234567', 'secret123');
      expect(h.gateway.calls, [
        'signIn:user@example.com',
        'signIn:923001234567@users.hunarnearme.app',
      ]);
    });
  });

  group('Widgets at 360x740', () {
    testWidgets('signup choice shows both methods, switches fields',
        (tester) async {
      _phoneSize(tester);
      final h = Harness();
      await tester.pumpWidget(
          h.scope(const MaterialApp(home: SignupScreen(role: 'customer'))));
      await tester.pumpAndSettle();
      expect(find.text('Verify with Email'), findsOneWidget);
      expect(find.text('Verify with Mobile'), findsOneWidget);
      expect(find.text('Email'), findsOneWidget);
      await tester.tap(find.text('Verify with Mobile'));
      await tester.pumpAndSettle();
      expect(find.text('Mobile Number'), findsOneWidget);
      expect(find.text('Email (optional)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'e-mail registration reaches verify screen, cooldown, '
        'reload check, profile created', (tester) async {
      _phoneSize(tester);
      final h = Harness();
      final router = GoRouter(routes: [
        GoRoute(
            path: '/',
            builder: (_, __) => const SignupScreen(role: 'customer')),
        GoRoute(
            path: '/verify-email',
            builder: (_, s) =>
                VerifyEmailScreen(args: s.extra as VerifyEmailArgs)),
        GoRoute(
            path: '/location-picker',
            builder: (_, __) => const Scaffold(body: Text('location-step'))),
      ]);
      await tester
          .pumpWidget(h.scope(MaterialApp.router(routerConfig: router)));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Test User');
      await tester.enterText(fields.at(1), 'muhammad@example.com');
      await tester.enterText(fields.at(2), 'secret123');
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      // Masked e-mail, resend cooling down, no skip into the app.
      expect(find.text('mu•••@example.com'), findsOneWidget);
      expect(find.textContaining('Resend mail in'), findsOneWidget);
      expect(find.textContaining('Later'), findsNothing);
      expect(tester.takeException(), isNull);
      // Not verified yet: stays with a notice.
      await tester.tap(find.text('I have verified'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Not verified yet'), findsOneWidget);
      // Cooldown ends, resend works.
      await tester.pump(const Duration(seconds: 61));
      await tester.ensureVisible(find.text('Resend mail'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resend mail'));
      await tester.pumpAndSettle();
      expect(
          h.gateway.calls.where((c) => c == 'sendEmailVerification').length, 2);
      // Link tapped in mail app: reload now reports verified.
      h.gateway.verifyOnReload = true;
      await tester.tap(find.text('I have verified'));
      await tester.pumpAndSettle();
      expect(find.text('E-mail verified'), findsOneWidget);
      await tester.tap(find.textContaining('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('location-step'), findsOneWidget);
      expect(h.store.user?['authMethods'], ['email']);
      await tester.pump(const Duration(seconds: 61));
    });

    testWidgets('mobile registration reaches OTP screen', (tester) async {
      _phoneSize(tester);
      final h = Harness();
      final router = GoRouter(routes: [
        GoRoute(
            path: '/', builder: (_, __) => const SignupScreen(role: 'worker')),
        GoRoute(
            path: '/otp',
            builder: (_, s) => OtpScreen(data: s.extra as SignupData)),
      ]);
      await tester
          .pumpWidget(h.scope(MaterialApp.router(routerConfig: router)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verify with Mobile'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Test Worker');
      await tester.enterText(fields.at(1), '03001234567');
      await tester.enterText(fields.at(3), 'secret123');
      // Profession dropdown
      await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Electrician').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Verify your number'), findsOneWidget);
      expect(h.phoneGateway.sentTo, ['+923001234567']);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 61));
    });

    testWidgets('login by e-mail and by mobile both reach home',
        (tester) async {
      _phoneSize(tester);
      final h = Harness();
      h.store.user = {
        'name': 'Test Customer',
        'roles': ['customer'],
        'status': 'active',
        'createdAt': '2026-12-13',
      };
      GoRouter router() => GoRouter(routes: [
            GoRoute(path: '/', builder: (_, __) => const LoginScreen()),
            GoRoute(
                path: '/home',
                builder: (_, __) => const Scaffold(body: Text('home-step'))),
          ]);
      await tester
          .pumpWidget(h.scope(MaterialApp.router(routerConfig: router())));
      await tester.pumpAndSettle();
      expect(find.text('New to Hunar?'), findsOneWidget);
      var fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'user@example.com');
      await tester.enterText(fields.at(1), 'secret123');
      await tester.ensureVisible(find.text('Login'));
      await tester.tap(find.text('Login'));
      await tester.pumpAndSettle();
      expect(find.text('home-step'), findsOneWidget);

      await tester
          .pumpWidget(h.scope(MaterialApp.router(routerConfig: router())));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mobile Number'));
      await tester.pumpAndSettle();
      fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), '03001234567');
      await tester.enterText(fields.at(1), 'secret123');
      await tester.ensureVisible(find.text('Login'));
      await tester.tap(find.text('Login'));
      await tester.pumpAndSettle();
      expect(find.text('home-step'), findsOneWidget);
      // v5.1.3: token refresh after each login (stale-claim fix).
      expect(h.gateway.calls, [
        'signIn:user@example.com',
        'refreshIdToken',
        'signIn:923001234567@users.hunarnearme.app',
        'refreshIdToken',
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('verify screen from profile: skip leaves, no overflow',
        (tester) async {
      _phoneSize(tester);
      final h = Harness();
      h.gateway.email = '923001234567@users.hunarnearme.app';
      final router = GoRouter(initialLocation: '/verify-email', routes: [
        GoRoute(
            path: '/verify-email',
            builder: (_, __) => const VerifyEmailScreen(
                args: VerifyEmailArgs(
                    email: 'user@example.com', next: '/profile'))),
        GoRoute(
            path: '/profile',
            builder: (_, __) => const Scaffold(body: Text('profile-step'))),
      ]);
      await tester
          .pumpWidget(h.scope(MaterialApp.router(routerConfig: router)));
      await tester.pumpAndSettle();
      expect(find.text('us•••@example.com'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.textContaining('Later'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Later'));
      await tester.pumpAndSettle();
      expect(find.text('profile-step'), findsOneWidget);
    });

    testWidgets('add mobile links number after SMS code', (tester) async {
      _phoneSize(tester);
      final h = Harness();
      h.gateway.email = 'user@example.com';
      h.gateway.verified = true;
      await tester
          .pumpWidget(h.scope(const MaterialApp(home: AddMobileScreen())));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), '03001234567');
      await tester.tap(find.textContaining('Send SMS code'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(1), '123456');
      await tester.tap(find.textContaining('Verify & link'));
      await tester.pumpAndSettle();
      expect(find.text('Mobile number verified'), findsOneWidget);
      expect(h.gateway.profilePhoneWrites, ['+923001234567']);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 61));
    });

    testWidgets('forgot by e-mail shows generic message even if unknown',
        (tester) async {
      _phoneSize(tester);
      final h = Harness();
      h.gateway.resetFailCode = 'user-not-found';
      await tester
          .pumpWidget(h.scope(const MaterialApp(home: ForgotPasswordScreen())));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byType(TextFormField).at(0), 'nobody@example.com');
      await tester.tap(find.textContaining('Send reset link'));
      await tester.pumpAndSettle();
      expect(
          find.textContaining('If this e-mail is registered'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
