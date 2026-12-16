import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../features/admin/admin_auth_screens.dart';
import '../../features/admin/admin_branding.dart';
import '../../features/admin/admin_ops.dart';
import '../../features/admin/admin_ops2.dart';
import '../../features/admin/admin_people.dart';
import '../../features/admin/admin_screens.dart';
import '../../features/auth/add_mobile_screen.dart';
import '../../features/auth/auth_screens.dart';
import '../../features/auth/complete_profile_screen.dart';
import '../../features/auth/verify_email_screen.dart';
import '../../features/home/home_screens.dart';
import '../../features/journey/journey_screens.dart';
import '../../features/location/location_picker.dart';
import '../../features/profile/profile_extras.dart';
import '../../features/profile/profile_screen.dart';
import '../../features/request/request_screens.dart';
import '../../features/worker/worker_screens.dart';
import '../../screens/screen_registry.dart';
import '../build_flags.dart';
import '../data/screen_catalogue.dart';
import '../models/models.dart';
import 'gallery.dart';

/// Real routes for the wired journeys.
///
/// v5.1.2 build split (see lib/core/build_flags.dart):
/// * Admin routes exist only in the private Admin build
///   (`--dart-define=ADMIN_BUILD=true`). In the public build
///   [kAdminBuild] is const-false, so the admin screens tree-shake
///   out of the binary and any /admin path redirects to '/'.
/// * The generated-screen gallery (/gallery, /screen/:id — including
///   the generated admin SCRs) exists only with
///   `--dart-define=SHOW_GALLERY=true`, in neither release build.

const _protectedPrefixes = [
  '/home',
  '/search',
  '/requests',
  '/chats',
  '/chat/',
  '/profile',
  '/settings',
  '/favourites',
  '/saved-addresses',
  '/edit-profile',
  '/verify-email',
  '/add-mobile',
  '/complete-profile',
  '/worker',
  '/booking/',
  '/notifications',
  '/request/',
];

/// Pure redirect logic (unit-testable). Returns the path to redirect
/// to, or null to stay.
String? appRedirect({
  required String path,
  required bool signedIn,
  required bool firebaseReady,
  bool adminBuild = kAdminBuild,
  bool showGallery = kShowGallery,
}) {
  // Public build: admin does not exist. Admin build: the login /
  // setup / TOTP screens are reachable signed-out; the dashboard
  // itself is role-gated inside AdminGate.
  if (path == '/admin' ||
      path.startsWith('/admin/') ||
      path.startsWith('/admin-')) {
    if (!adminBuild) return '/';
    final isAuthScreen = path == '/admin-login' ||
        path == '/admin-setup' ||
        path == '/admin-totp' ||
        path == '/admin-totp-enroll';
    if (!isAuthScreen && firebaseReady && !signedIn) return '/admin-login';
    return null;
  }
  if ((path == '/gallery' || path.startsWith('/screen/')) && !showGallery) {
    return '/';
  }
  if (!firebaseReady) return null;
  if (!signedIn &&
      _protectedPrefixes.any((p) => path == p || path.startsWith(p))) {
    return '/login';
  }
  return null;
}

/// Admin routes — referenced only behind the const [kAdminBuild]
/// branch in [buildAppRoutes] (the parameter defaults to the const,
/// so the public build's single call site constant-folds and this
/// whole list, with every admin screen, tree-shakes out).
List<RouteBase> adminRoutes() => [
      GoRoute(
          path: '/admin-login', builder: (_, __) => const AdminLoginScreen()),
      GoRoute(
          path: '/admin-setup', builder: (_, __) => const OwnerSetupScreen()),
      GoRoute(
          path: '/admin-totp-enroll',
          builder: (_, __) => const TotpEnrollScreen()),
      GoRoute(
          path: '/admin-totp',
          builder: (_, s) => TotpVerifyScreen(justEnrolled: s.extra == true)),
      GoRoute(path: '/admin', builder: (_, __) => const AdminDashboardScreen()),
      GoRoute(
          path: '/admin/approvals',
          builder: (_, __) => const AdminApprovalsScreen()),
      GoRoute(
          path: '/admin/payments',
          builder: (_, __) => const AdminPaymentsScreen()),
      GoRoute(
          path: '/admin/support',
          builder: (_, __) => const AdminSupportScreen()),
      GoRoute(path: '/admin/more', builder: (_, __) => const AdminMoreScreen()),
      GoRoute(
          path: '/admin/users', builder: (_, __) => const AdminUsersScreen()),
      GoRoute(
          path: '/admin/workers',
          builder: (_, __) => const AdminWorkersScreen()),
      GoRoute(
          path: '/admin/requests',
          builder: (_, __) => const AdminRequestsScreen()),
      GoRoute(
          path: '/admin/bookings',
          builder: (_, __) => const AdminBookingsScreen()),
      GoRoute(
          path: '/admin/categories',
          builder: (_, __) => const AdminCategoriesScreen()),
      GoRoute(
          path: '/admin/locations',
          builder: (_, __) => const AdminLocationsScreen()),
      GoRoute(
          path: '/admin/announcements',
          builder: (_, __) => const AdminAnnouncementsScreen()),
      GoRoute(
          path: '/admin/analytics',
          builder: (_, __) => const AdminAnalyticsScreen()),
      GoRoute(
          path: '/admin/reviews',
          builder: (_, __) => const AdminReviewsScreen()),
      GoRoute(
          path: '/admin/reports',
          builder: (_, __) => const AdminReportsScreen()),
      GoRoute(
          path: '/admin/chats',
          builder: (_, __) => const AdminReportedChatsScreen()),
      GoRoute(
          path: '/admin/accounts',
          builder: (_, __) => const AdminAccountsScreen()),
      GoRoute(
          path: '/admin/settings',
          builder: (_, __) => const AdminSettingsScreen()),
      GoRoute(
          path: '/admin/system',
          builder: (_, __) => const AdminSystemSettingsScreen()),
      GoRoute(
          path: '/admin/branding',
          builder: (_, __) => const AdminBrandingScreen()),
      GoRoute(
          path: '/admin/audit', builder: (_, __) => const AdminAuditScreen()),
    ];

/// Dev-only generated-screen gallery routes (SHOW_GALLERY builds).
List<RouteBase> galleryRoutes() => [
      GoRoute(path: '/gallery', builder: (_, __) => const ScreenGallery()),
      GoRoute(
          path: '/screen/:id',
          builder: (c, s) {
            final id = int.tryParse(s.pathParameters['id'] ?? '') ?? 0;
            final b = screenBuilders[id];
            return b != null ? b(c) : PlaceholderScreen(id: id);
          }),
    ];

/// The full route table. Parameters exist for tests; production
/// selects between the const-guarded variants below so the public
/// binary cannot retain admin or gallery code at all.
List<RouteBase> buildAppRoutes({
  bool adminBuild = kAdminBuild,
  bool showGallery = kShowGallery,
}) =>
    adminBuild
        ? (showGallery ? adminGalleryAppRoutes() : adminAppRoutes())
        : (showGallery ? publicGalleryAppRoutes() : publicAppRoutes());

/// Public build routes: no admin, no gallery references at all.
List<RouteBase> publicAppRoutes() => _baseRoutes();

/// Public build + dev gallery (SHOW_GALLERY only).
List<RouteBase> publicGalleryAppRoutes() =>
    [...galleryRoutes(), ..._baseRoutes()];

/// Private Admin build routes.
List<RouteBase> adminAppRoutes() => [..._baseRoutes(), ...adminRoutes()];

/// Admin build + dev gallery (SHOW_GALLERY only).
List<RouteBase> adminGalleryAppRoutes() =>
    [...galleryRoutes(), ..._baseRoutes(), ...adminRoutes()];

List<RouteBase> _baseRoutes() => [
      GoRoute(path: '/', builder: (_, __) => const WelcomeScreen()),
      GoRoute(
          path: '/choose-service',
          builder: (_, __) => const ChooseServiceScreen()),
      GoRoute(
          path: '/signup/:role',
          builder: (_, s) => SignupScreen(role: s.pathParameters['role']!)),
      GoRoute(
          path: '/otp',
          builder: (_, s) => OtpScreen(data: s.extra as SignupData)),
      GoRoute(
          path: '/login',
          builder: (_, state) =>
              LoginScreen(initialPhone: state.extra as String? ?? '')),
      GoRoute(
          path: '/forgot-password',
          builder: (_, __) => const ForgotPasswordScreen()),
      // Dual verification: e-mail link and mobile OTP are both
      // first-class and linkable on one account (Profile).
      GoRoute(
          path: '/verify-email',
          builder: (_, s) => VerifyEmailScreen(
              args: s.extra as VerifyEmailArgs? ?? const VerifyEmailArgs())),
      GoRoute(path: '/add-mobile', builder: (_, __) => const AddMobileScreen()),
      GoRoute(
          path: '/complete-profile',
          builder: (_, __) => const CompleteProfileScreen()),
      GoRoute(path: '/home', builder: (_, __) => const HomeScreen()),
      GoRoute(path: '/search', builder: (_, __) => const SearchScreen()),
      GoRoute(
          path: '/categories', builder: (_, __) => const AllCategoriesScreen()),
      GoRoute(path: '/requests', builder: (_, __) => const MyRequestsScreen()),
      GoRoute(path: '/chats', builder: (_, __) => const ChatInboxScreen()),
      GoRoute(
          path: '/chat/:id',
          builder: (_, s) {
            final extra = s.extra as Map? ?? const {};
            return ChatRoomScreen(
              chatId: s.pathParameters['id']!,
              otherUid: '${extra['otherUid'] ?? ''}',
              otherName: '${extra['otherName'] ?? ''}',
              bookingId: extra['bookingId'] as String?,
              requestId: extra['requestId'] as String?,
            );
          }),
      GoRoute(path: '/profile', builder: (_, state) => ProfileScreen(mode: state.uri.queryParameters['mode'])),
      GoRoute(
          path: '/edit-profile', builder: (_, __) => const EditProfileScreen()),
      GoRoute(
          path: '/saved-addresses',
          builder: (_, __) => const SavedAddressesScreen()),
      GoRoute(
          path: '/favourites', builder: (_, __) => const FavouritesScreen()),
      GoRoute(path: '/settings', builder: (_, __) => const SettingsScreen()),
      GoRoute(path: '/help', builder: (_, __) => const HelpScreen()),
      GoRoute(path: '/terms', builder: (_, __) => const TermsScreen()),
      GoRoute(
          path: '/notifications',
          builder: (_, __) => const NotificationsScreen()),
      GoRoute(
          path: '/worker-profile/:id',
          builder: (_, s) =>
              WorkerProfileScreen(workerId: s.pathParameters['id']!)),
      GoRoute(
          path: '/location-picker',
          builder: (_, s) => LocationPickerScreen(
              returnTo: s.uri.queryParameters['returnTo'],
              purpose: s.uri.queryParameters['purpose'])),
      GoRoute(
          path: '/request/new',
          builder: (_, __) => const CreateRequestScreen()),
      GoRoute(path: '/request/price', builder: (_, __) => const PriceScreen()),
      GoRoute(
          path: '/request/waiting/:id',
          builder: (_, s) => WaitingScreen(requestId: s.pathParameters['id']!)),
      GoRoute(
          path: '/request/:id/offers',
          builder: (_, s) => OffersScreen(requestId: s.pathParameters['id']!)),
      GoRoute(
          path: '/booking/:id',
          builder: (_, s) =>
              BookingDetailScreen(bookingId: s.pathParameters['id']!)),
      GoRoute(
          path: '/booking/:id/review',
          builder: (_, s) => ReviewScreen(bookingId: s.pathParameters['id']!)),
      // Worker mode
      GoRoute(
          path: '/worker', builder: (_, __) => const WorkerDashboardScreen()),
      GoRoute(
          path: '/worker/profile',
          builder: (_, __) => const WorkerProfileEditScreen()),
      GoRoute(
          path: '/worker/requests',
          builder: (_, __) => const WorkerRequestsScreen()),
      GoRoute(
          path: '/worker/jobs', builder: (_, __) => const WorkerJobsScreen()),
    ];

final appRouter = GoRouter(
  initialLocation: kShowGallery ? '/gallery' : '/',
  redirect: (context, state) => appRedirect(
    path: state.uri.path,
    signedIn:
        Firebase.apps.isNotEmpty && FirebaseAuth.instance.currentUser != null,
    firebaseReady: Firebase.apps.isNotEmpty,
  ),
  // Const selection: the losing branches (admin screens in the
  // public build, gallery registry in both releases) tree-shake out.
  routes: kAdminBuild
      ? (kShowGallery ? adminGalleryAppRoutes() : adminAppRoutes())
      : (kShowGallery ? publicGalleryAppRoutes() : publicAppRoutes()),
);

class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({super.key, required this.id});
  final int id;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('SCR-${id.toString().padLeft(3, '0')}')),
        body: Center(
            child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(screenCatalogue[id] ?? 'Unknown screen',
                      style: const TextStyle(
                          fontSize: 20, fontWeight: FontWeight.w700),
                      textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  const Text(
                      'This screen is designed in the prototype but not built in code yet.',
                      textAlign: TextAlign.center),
                ]))),
      );
}
