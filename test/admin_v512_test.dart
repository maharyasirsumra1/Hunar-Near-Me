import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:hunar_near_me/core/build_flags.dart';
import 'package:hunar_near_me/core/data/providers.dart';
import 'package:hunar_near_me/core/router/app_router.dart';
import 'package:hunar_near_me/features/admin/admin_auth_screens.dart';
import 'package:hunar_near_me/features/admin/admin_core.dart';
import 'package:hunar_near_me/features/admin/admin_demo.dart';
import 'package:hunar_near_me/features/admin/admin_ops.dart';
import 'package:hunar_near_me/features/admin/admin_ops2.dart';
import 'package:hunar_near_me/features/admin/admin_people.dart';
import 'package:hunar_near_me/features/admin/admin_screens.dart';
import 'package:hunar_near_me/features/auth/auth_screens.dart';

void _phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

List<String> _paths(List<RouteBase> routes) =>
    routes.whereType<GoRoute>().map((r) => r.path).toList();

class _FakeGateway implements AdminAuthGateway {
  _FakeGateway({
    this.claims,
    this.totpEnrolled = true,
    this.claimError,
  });

  Map<String, dynamic>? claims;
  final bool totpEnrolled;
  final AdminCallException? claimError;
  final List<String> calls = [];

  @override
  Future<Map<String, dynamic>?> signIn(String email, String password) async =>
      claims;

  @override
  Future<Map<String, dynamic>?> createOrSignIn(
          String email, String password) async =>
      claims;

  @override
  Future<Map<String, dynamic>?> refreshClaims() async => claims;

  @override
  Future<Map<String, dynamic>> call(
      String name, Map<String, dynamic> data) async {
    calls.add(name);
    switch (name) {
      case 'adminTotpStatus':
        return {'enrolled': totpEnrolled, 'backupCodesRemaining': 7};
      case 'adminTotpVerify':
        return data['code'] == '123456'
            ? {
                'ok': true,
                'stepUpToken': 'test-token',
                'expiresAt': DateTime.now()
                    .add(const Duration(minutes: 10))
                    .toIso8601String(),
              }
            : {'ok': false};
      case 'claimSuperAdmin':
        if (claimError != null) throw claimError!;
        claims = {'adminRole': 'superAdmin', 'adminModules': <String>[]};
        return {'ok': true};
      default:
        return {'ok': true};
    }
  }
}

Widget _loginApp(_FakeGateway gateway) {
  final router = GoRouter(initialLocation: '/admin-login', routes: [
    GoRoute(
        path: '/admin-login',
        builder: (_, __) => AdminLoginScreen(gateway: gateway)),
    GoRoute(
        path: '/admin-setup',
        builder: (_, __) => const Scaffold(body: Text('setup stub'))),
    GoRoute(
        path: '/admin-totp-enroll',
        builder: (_, __) => const Scaffold(body: Text('enroll stub'))),
    GoRoute(
        path: '/admin',
        builder: (_, __) => const Scaffold(body: Text('dashboard stub'))),
    GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('home'))),
  ]);
  return ProviderScope(child: MaterialApp.router(routerConfig: router));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AdminSession.signOutReset();
    AdminSession.locked = true;
  });

  group('build split (public has no admin)', () {
    test('default flags are the public build', () {
      expect(kAdminBuild, isFalse);
      expect(kShowGallery, isFalse);
      expect(appLabel, 'Hunar Near Me');
    });

    test('public route table has no /admin or gallery routes', () {
      final paths = _paths(buildAppRoutes(adminBuild: false));
      expect(paths.where((p) => p.startsWith('/admin')), isEmpty);
      expect(paths, isNot(contains('/gallery')));
      expect(paths.where((p) => p.startsWith('/screen/')), isEmpty);
      expect(paths, contains('/home'));
      expect(paths, contains('/help'));
    });

    test('admin route table has the full dashboard', () {
      final paths = _paths(buildAppRoutes(adminBuild: true));
      for (final p in [
        '/admin-login',
        '/admin-setup',
        '/admin-totp',
        '/admin-totp-enroll',
        '/admin',
        '/admin/approvals',
        '/admin/payments',
        '/admin/support',
        '/admin/more',
        '/admin/users',
        '/admin/workers',
        '/admin/requests',
        '/admin/bookings',
        '/admin/categories',
        '/admin/locations',
        '/admin/announcements',
        '/admin/analytics',
        '/admin/reviews',
        '/admin/reports',
        '/admin/chats',
        '/admin/accounts',
        '/admin/settings',
        '/admin/system',
        '/admin/audit',
      ]) {
        expect(paths, contains(p), reason: 'missing $p');
      }
      // Gallery stays out of the admin release build too.
      expect(paths, isNot(contains('/gallery')));
    });

    test('gallery only with SHOW_GALLERY', () {
      final paths = _paths(buildAppRoutes(adminBuild: true, showGallery: true));
      expect(paths, contains('/gallery'));
      expect(paths, contains('/screen/:id'));
    });

    test('redirects: public /admin and gallery go home', () {
      expect(
          appRedirect(
              path: '/admin',
              signedIn: true,
              firebaseReady: true,
              adminBuild: false),
          '/');
      expect(
          appRedirect(
              path: '/admin-login',
              signedIn: false,
              firebaseReady: true,
              adminBuild: false),
          '/');
      expect(
          appRedirect(
              path: '/gallery',
              signedIn: true,
              firebaseReady: true,
              adminBuild: true),
          '/');
      expect(
          appRedirect(
              path: '/screen/122',
              signedIn: true,
              firebaseReady: true,
              adminBuild: true),
          '/');
    });

    test('redirects: admin build sends signed-out dashboard to login', () {
      expect(
          appRedirect(
              path: '/admin',
              signedIn: false,
              firebaseReady: true,
              adminBuild: true),
          '/admin-login');
      expect(
          appRedirect(
              path: '/admin-login',
              signedIn: false,
              firebaseReady: true,
              adminBuild: true),
          isNull);
      expect(
          appRedirect(
              path: '/admin-setup',
              signedIn: false,
              firebaseReady: true,
              adminBuild: true),
          isNull);
      expect(
          appRedirect(
              path: '/home',
              signedIn: false,
              firebaseReady: true,
              adminBuild: false),
          '/login');
    });
  });

  group('admin gate logic', () {
    test('access matrix', () {
      expect(adminAccessAllowed(null, 'dashboard', false), isFalse);
      expect(adminAccessAllowed({}, 'dashboard', false), isFalse);
      expect(
          adminAccessAllowed({
            'adminRole': 'support',
            'adminModules': ['support']
          }, 'support', false),
          isTrue);
      expect(
          adminAccessAllowed({
            'adminRole': 'support',
            'adminModules': ['support']
          }, 'payments', false),
          isFalse);
      expect(
          adminAccessAllowed({
            'adminRole': 'support',
            'adminModules': ['settings']
          }, 'settings', true),
          isFalse);
      expect(adminAccessAllowed({'adminRole': 'superAdmin'}, 'settings', true),
          isTrue);
    });

    test('step-up token attaches to callable payloads only when held', () {
      expect(AdminSession.withStepUp({'a': 1}), {'a': 1});
      AdminSession.storeStepUp(
          'tok', DateTime.now().add(const Duration(minutes: 5)));
      expect(AdminSession.hasStepUp, isTrue);
      expect(AdminSession.withStepUp({'a': 1})['stepUpToken'], 'tok');
      AdminSession.lock();
      expect(AdminSession.hasStepUp, isFalse);
    });

    test('plain callable errors are English with a Code line', () {
      expect(plainCallableError('resource-exhausted', null),
          contains('Too many attempts'));
      expect(plainCallableError('permission-denied', null),
          contains('not allowed'));
      expect(plainCallableError('weird-code', null), isNot(contains('weird')));
      expect(plainCallableError('internal', 'internal'),
          'Something went wrong. Please try again.');
      expect(
          plainCallableError('internal', 'internal'), isNot(contains('Code:')));
    });

    testWidgets('gate denies an account without admin role', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          adminClaimsProvider.overrideWith((ref) async => <String, dynamic>{}),
        ],
        child: MaterialApp(
          home: AdminGate(
              module: 'dashboard',
              builder: (_) => const Scaffold(body: Text('secret'))),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('secret'), findsNothing);
      expect(find.textContaining('does not have Admin access'), findsOneWidget);
    });

    testWidgets('gate opens for SuperAdmin', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          adminClaimsProvider
              .overrideWith((ref) async => {'adminRole': 'superAdmin'}),
        ],
        child: MaterialApp(
          home: AdminGate(
              module: 'settings',
              superAdminOnly: true,
              builder: (_) => const Scaffold(body: Text('secret'))),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('secret'), findsOneWidget);
    });
  });

  group('admin auth screens', () {
    testWidgets('login renders; no claim shows denial + owner setup',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(_loginApp(_FakeGateway(claims: {})));
      await tester.pumpAndSettle();
      expect(find.text('Admin login'), findsWidgets);
      await tester.enterText(
          find.byType(TextFormField).at(0), 'owner@example.com');
      await tester.enterText(find.byType(TextFormField).at(1), 'password123');
      await tester.tap(find.widgetWithText(FilledButton, 'Admin login'));
      await tester.pumpAndSettle();
      expect(find.text('No Admin access'), findsOneWidget);
      expect(find.text('Run Owner setup'), findsOneWidget);
      expect(find.text('dashboard stub'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('claim + TOTP: code step, wrong code, then dashboard',
        (tester) async {
      _phoneSize(tester);
      final gateway = _FakeGateway(
          claims: {'adminRole': 'superAdmin', 'adminModules': <String>[]});
      await tester.pumpWidget(_loginApp(gateway));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byType(TextFormField).at(0), 'owner@example.com');
      await tester.enterText(find.byType(TextFormField).at(1), 'password123');
      await tester.tap(find.widgetWithText(FilledButton, 'Admin login'));
      await tester.pumpAndSettle();
      expect(find.text('Authenticator code'), findsOneWidget);
      expect(find.textContaining('Backup codes remaining: 7'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '000000');
      await tester
          .tap(find.widgetWithText(FilledButton, 'Verify and open dashboard'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Incorrect code'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '123456');
      await tester
          .tap(find.widgetWithText(FilledButton, 'Verify and open dashboard'));
      await tester.pumpAndSettle();
      expect(find.text('dashboard stub'), findsOneWidget);
      expect(AdminSession.hasStepUp, isTrue);
      expect(AdminSession.locked, isFalse);
    });

    testWidgets('claim without TOTP goes to enrollment', (tester) async {
      _phoneSize(tester);
      final gateway = _FakeGateway(
          claims: {'adminRole': 'superAdmin'}, totpEnrolled: false);
      await tester.pumpWidget(_loginApp(gateway));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byType(TextFormField).at(0), 'owner@example.com');
      await tester.enterText(find.byType(TextFormField).at(1), 'password123');
      await tester.tap(find.widgetWithText(FilledButton, 'Admin login'));
      await tester.pumpAndSettle();
      expect(find.text('enroll stub'), findsOneWidget);
    });

    testWidgets('owner setup: wrong code is a plain error, no code shown',
        (tester) async {
      _phoneSize(tester);
      final gateway = _FakeGateway(
          claims: {},
          claimError:
              AdminCallException('permission-denied', 'server says no'));
      await tester.pumpWidget(ProviderScope(
          child: MaterialApp(home: OwnerSetupScreen(gateway: gateway))));
      await tester.pumpAndSettle();
      expect(find.textContaining('one-time'), findsWidgets);
      await tester.enterText(
          find.byType(TextFormField).at(0), 'owner@example.com');
      await tester.enterText(find.byType(TextFormField).at(1), 'password123');
      await tester.enterText(find.byType(TextFormField).at(2), 'password123');
      await tester.enterText(find.byType(TextFormField).at(3), 'wrong-code');
      await tester
          .ensureVisible(find.widgetWithText(FilledButton, 'Claim SuperAdmin'));
      await tester.tap(find.widgetWithText(FilledButton, 'Claim SuperAdmin'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Wrong setup code'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TOTP enroll demo state is labelled and confirm disabled',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: TotpEnrollScreen())));
      await tester.pumpAndSettle();
      expect(find.text('Set up your authenticator'), findsOneWidget);
      expect(find.text('Demo'), findsWidgets);
      expect(find.textContaining('DEMO'), findsWidgets);
      final button = tester.widget<FilledButton>(find.widgetWithText(
          FilledButton, 'Demo — confirmation will work after server setup'));
      expect(button.onPressed, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('public Welcome has no Admin entry', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: WelcomeScreen())));
      await tester.pumpAndSettle();
      expect(find.text('Admin login'), findsNothing);
    });
  });

  group('dashboard + modules at 360x740 (demo)', () {
    testWidgets('dashboard demo KPIs, charts, fees render, no overflow',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: AdminDashboardBody(data: AdminDashboardData.demo)),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Total users'), findsOneWidget);
      expect(find.text('128'), findsOneWidget);
      expect(find.text('Pending approvals'), findsOneWidget);
      expect(find.text('Demo'), findsWidgets);
      await tester.scrollUntilVisible(
          find.text('Registration fees collected'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Rs. 16,000'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Requests — last 7 days'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Requests by category'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('approvals demo renders and approve removes locally',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(const ProviderScope(
          child: MaterialApp(home: AdminApprovalsScreen())));
      await tester.pumpAndSettle();
      expect(find.text('Bilal Hussain'), findsOneWidget);
      expect(find.text('Demo'), findsWidgets);
      // Bilal's fee is pending, so approval is "Approve anyway"
      // with a confirmation dialog (v5.1.10).
      expect(find.text('Pending'), findsWidgets);
      await tester.scrollUntilVisible(find.text('Approve anyway').first, 120,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text('Approve anyway').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Approve anyway').first);
      await tester.pumpAndSettle();
      expect(find.text('Approve anyway?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Approve anyway'));
      await tester.pumpAndSettle();
      expect(find.text('Bilal Hussain'), findsNothing);
      expect(find.textContaining('Demo:'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('payments demo renders and verify removes locally',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: AdminPaymentsScreen())));
      await tester.pumpAndSettle();
      expect(find.textContaining('EP-88231'), findsWidgets);
      await tester.scrollUntilVisible(find.text('Verify').first, 120,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text('Verify').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verify').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('EP-88231'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('every admin module renders demo at 360x740, no overflow',
        (tester) async {
      _phoneSize(tester);
      const screens = <String, Widget>{
        'dashboard': AdminDashboardScreen(),
        'more': AdminMoreScreen(),
        'users': AdminUsersScreen(),
        'workers': AdminWorkersScreen(),
        'requests': AdminRequestsScreen(),
        'bookings': AdminBookingsScreen(),
        'categories': AdminCategoriesScreen(),
        'locations': AdminLocationsScreen(),
        'announcements': AdminAnnouncementsScreen(),
        'analytics': AdminAnalyticsScreen(),
        'reviews': AdminReviewsScreen(),
        'reports': AdminReportsScreen(),
        'chats': AdminReportedChatsScreen(),
        'accounts': AdminAccountsScreen(),
        'audit': AdminAuditScreen(),
        'system': AdminSystemSettingsScreen(),
        'fee settings': AdminSettingsScreen(),
      };
      for (final entry in screens.entries) {
        await tester
            .pumpWidget(ProviderScope(child: MaterialApp(home: entry.value)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull,
            reason: '${entry.key} overflowed or crashed at 360x740');
        // Scroll a little: lazy rows below the fold must also fit.
        final scrollable = find.byType(Scrollable);
        if (scrollable.evaluate().isNotEmpty) {
          await tester.drag(scrollable.first, const Offset(0, -320));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull,
              reason: '${entry.key} overflowed after scroll');
        }
      }
    });

    testWidgets('support demo renders tickets + moderation links',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: AdminSupportScreen())));
      await tester.pumpAndSettle();
      expect(find.text('Worker arrived late'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Review moderation'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Reported chats'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
