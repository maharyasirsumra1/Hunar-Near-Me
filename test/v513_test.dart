import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hunar_near_me/core/models/models.dart';
import 'package:hunar_near_me/features/auth/auth_repository.dart';
import 'package:hunar_near_me/features/auth/email_verification.dart';
import 'package:hunar_near_me/features/auth/profile_sync.dart';
import 'package:hunar_near_me/features/auth/verify_email_screen.dart';

import 'dual_auth_test.dart' show Harness;

void main() {
  group('v5.1.3 verified-but-app-error fix', () {
    test('checkVerified: reload -> token refresh -> profile write, in order',
        () async {
      final h = Harness();
      h.gateway.email = 'yasir@example.com';
      h.gateway.pendingEmail = 'yasir@example.com';
      h.gateway.verifyOnReload = true;
      final result = await h.service.checkVerified();
      expect(result, EmailCheckResult.verified);
      final calls = h.gateway.calls;
      expect(
          calls.indexOf('reload'), lessThan(calls.indexOf('refreshIdToken')));
      expect(calls.indexOf('refreshIdToken'),
          lessThan(calls.indexWhere((c) => c.startsWith('writeProfileEmail'))));
    });

    test(
        'checkVerified with NO profile document yet does not throw '
        '(the original dead end)', () async {
      final h = Harness();
      h.gateway.email = 'yasir@example.com';
      h.gateway.verifyOnReload = true;
      h.gateway.profileDocExists = false; // e-mail-first: no doc yet
      final result = await h.service.checkVerified();
      expect(result, EmailCheckResult.verified);
    });

    test('permission-denied on profile write retries once after refresh',
        () async {
      final h = Harness();
      h.gateway.email = 'yasir@example.com';
      h.gateway.verifyOnReload = true;
      h.gateway.writeEmailFailuresLeft = 1;
      final result = await h.service.checkVerified();
      expect(result, EmailCheckResult.verified);
      expect(h.gateway.calls.where((c) => c == 'refreshIdToken').length,
          greaterThanOrEqualTo(2));
    });

    test('persistent permission-denied -> verifiedSyncPending, never throws',
        () async {
      final h = Harness();
      h.gateway.email = 'yasir@example.com';
      h.gateway.verifyOnReload = true;
      h.gateway.writeEmailFailuresLeft = 5;
      final result = await h.service.checkVerified();
      expect(result, EmailCheckResult.verifiedSyncPending);
      expect(h.service.lastSyncErrorCode, 'permission-denied');
    });

    test('addOrChangeEmail stores pendingEmail, not the email field', () async {
      final h = Harness();
      h.gateway.email = '923001234567@users.hunarnearme.app';
      await h.service.addOrChangeEmail('yasir@example.com');
      expect(h.gateway.profileEmailWrites.single,
          {'pendingEmail': 'yasir@example.com'});
    });

    test('createOrQueueProfile queues on permission-denied, retry syncs',
        () async {
      final h = Harness();
      h.gateway.email = 'yasir@example.com';
      h.gateway.verified = true;
      h.store.failuresLeft = 10; // rules not deployed
      final outcome = await h.repo
          .createOrQueueProfile(name: 'Muhammad Yasir', role: 'customer');
      expect(outcome, ProfileCreateOutcome.queued);
      expect(h.repo.lastProfileErrorCode, 'permission-denied');
      expect((await h.pending.load())?.name, 'Muhammad Yasir');

      h.store.failuresLeft = 0; // rules deployed
      expect(await h.repo.retryPendingProfile(), isTrue);
      expect(await h.pending.load(), isNull);
      expect(h.store.user?['email'], 'yasir@example.com');
      expect(h.store.user?['emailVerified'], isTrue);
      expect(h.store.user?['authMethods'], contains('email'));
    });

    test('profile shape matches rules: no admin fields, public role only',
        () async {
      final h = Harness();
      h.gateway.email = 'yasir@example.com';
      h.gateway.verified = true;
      await h.repo.createOrQueueProfile(
          name: 'Muhammad Yasir', role: 'worker', trade: 'Electrician');
      final u = h.store.user!;
      expect(u.keys, isNot(contains('adminRole')));
      expect(u.keys, isNot(contains('isAdmin')));
      expect(u['roles'], ['worker']);
      expect(u['status'], 'active');
      expect(u['mobile'], '');
      expect(h.store.worker?['status'], 'draft');
      expect(h.store.worker?['feeStatus'], 'unpaid');
    });

    test('specific English errors with support code line', () {
      expect(mapProfileError('permission-denied'), contains('profile'));
      expect(
          RegExp(r'[\u0600-\u06ff]')
              .hasMatch(mapProfileError('permission-denied')),
          isFalse);
      expect(mapProfileError('unavailable'), contains('internet'));
      final e = FirebaseException(
          plugin: 'cloud_firestore', code: 'permission-denied');
      expect(describeProfileError(e), isNot(contains('Code:')));
      expect(errorCodeOf(FirebaseAuthException(code: 'too-many-requests')),
          'too-many-requests');
    });

    testWidgets('verify screen: resume auto-checks and shows verified',
        (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final h = Harness();
      h.gateway.email = 'yasir@example.com';
      h.gateway.verified = false;
      h.gateway.verifyOnReload = true;
      await tester.pumpWidget(h.scope(const MaterialApp(
        home: VerifyEmailScreen(
          args: VerifyEmailArgs(
            email: 'yasir@example.com',
            justSent: true,
            next: '/home',
            signupData: SignupData(
                role: 'customer',
                name: 'Muhammad Yasir',
                phone: '',
                password: 'x',
                email: 'yasir@example.com'),
          ),
        ),
      )));
      await tester.pump();
      // Simulate returning from the mail app.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('E-mail verified'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
