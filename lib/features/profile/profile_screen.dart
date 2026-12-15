import 'package:cloud_firestore/cloud_firestore.dart';
import '../../core/branding.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/app_config.dart';
import '../../core/build_flags.dart';
import '../../core/data/journey_logic.dart' show profileRoleLabel;
import '../../core/data/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/connection_status.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import '../auth/auth_screens.dart' show authRepoProvider;
import '../auth/verify_email_screen.dart'
    show VerifyEmailArgs, emailServiceProvider;
import '../home/app_nav.dart' show CustomerNav, WorkerNav;
import 'local_profile.dart';
import 'profile_extras.dart';

/// SCR-069/070/071/073 Profile, edit name, role switch, settings links.
/// Admin mode entry appears only when the account carries an admin custom
/// claim (SRS FR-ADM-M1); normal users never see it.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key, this.mode});

  /// Entry mode when the route names one ('customer'/'worker');
  /// otherwise the account's persisted entry mode decides, so a
  /// worker reads Worker and a customer reads Customer on every
  /// screen (v5.1.22).
  final String? mode;
  @override
  ConsumerState<ProfileScreen> createState() => _ProfileState();
}

class _ProfileState extends ConsumerState<ProfileScreen> {
  final _name = TextEditingController();
  bool _nameLoaded = false;
  bool _emailSynced = false;

  Widget _badge(bool verified) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
            color: verified ? AppColors.tint : const Color(0xFFFFF3D6),
            borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(verified ? Icons.verified : Icons.pending_outlined,
              size: 14,
              color: verified ? AppColors.primary : const Color(0xFF9A6B00)),
          const SizedBox(width: 4),
          Text(verified ? 'Verified' : 'Not verified',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: verified
                      ? AppColors.primaryPressed
                      : const Color(0xFF9A6B00))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(myProfileProvider);
    final user = firebaseReady ? FirebaseAuth.instance.currentUser : null;
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: user == null
          ? FriendlyEmpty(
              icon: Icons.person_outline,
              title: 'Sign in to see your profile',
              subtitle:
                  'Your photo, addresses, favourite workers and settings will appear here.',
              actionLabel: 'Login',
              onAction: () => context.go('/login'),
            )
          : profile.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              // Profile still renders from the signed-in account when
              // the live document cannot be loaded.
              error: (e, _) {
                logLoadError('profile', e);
                return _body(null, loadFailed: true);
              },
              data: (m) => _body(m),
            ),
      bottomNavigationBar: _nav(profile.valueOrNull),
    );
  }

  String _effectiveMode(Map<String, dynamic>? m) {
    final roles = ((m?['roles'] as List?) ?? const []).map((e) => '$e').toSet();
    // Single-role accounts always read as that role, any screen.
    if (roles.contains('worker') && !roles.contains('customer')) {
      return 'worker';
    }
    if (roles.contains('customer') && !roles.contains('worker')) {
      return 'customer';
    }
    return widget.mode ?? LocalProfile.instance.activeMode;
  }

  Widget _nav(Map<String, dynamic>? m) =>
      _effectiveMode(m) == 'worker'
          ? const WorkerNav(index: 4)
          : const CustomerNav(index: 4);

  Widget _body(Map<String, dynamic>? m, {bool loadFailed = false}) {
    // Addresses/favourites/preferences merge with Firestore on entry.
    LocalProfile.instance.syncWithFirestore();
    // Live-adopt a photo changed/removed on another device.
    if (m != null && m.containsKey('photoData')) {
      LocalProfile.instance.adoptRemotePhotoData(m['photoData']);
    }
    // Admin entry exists only in the private Admin build; in the
    // public build this branch is const-false and tree-shakes out,
    // and the claims provider is not even watched (v5.1.2).
    final claims = kAdminBuild ? ref.watch(adminClaimsProvider) : null;
    final user = FirebaseAuth.instance.currentUser!;
    final isAdmin =
        kAdminBuild && (claims?.valueOrNull?['adminRole'] as String?) != null;
    // While the claim check is still running in the private build,
    // show no role yet instead of flashing the public profile role
    // ("customer") under the owner's name (v5.1.10).
    {
      if (!_nameLoaded && m != null) {
        _name.text = m['name'] as String? ?? '';
        _nameLoaded = true;
      }
      final roles = (m?['roles'] as List?)?.cast<dynamic>() ?? const [];
      // Own role, derived from the account: an admin-claim account
      // in the private build reads "Admin" (the label literal sits
      // behind the const build guard so it never reaches the public
      // binary); otherwise customer mode / held roles decide.
      final roleLabel = profileRoleLabel(
        roles: roles,
        mode: _effectiveMode(m),
        isPrivilegedAccount: isAdmin,
        privilegedLabel: kAdminBuild ? 'Admin' : null,
      );
      return ListView(padding: const EdgeInsets.all(16), children: [
        if (loadFailed) ...[
          const InfoBanner(
            margin: EdgeInsets.zero,
            icon: Icons.cloud_off_outlined,
            message: 'Your live profile could not be loaded from the '
                'server. Your signed-in account details are shown below.',
          ),
          const SizedBox(height: 12),
        ],
        // Header: the user's own name/photo.
        ListenableBuilder(
          listenable: LocalProfile.instance,
          builder: (_, __) {
            final displayName = LocalProfile.instance.name.isNotEmpty
                ? LocalProfile.instance.name
                : (m?['name'] as String? ?? user.displayName ?? 'My profile');
            final contact = (m?['mobile'] as String?)?.isNotEmpty == true
                ? m!['mobile'] as String
                : (user.phoneNumber ?? m?['email'] ?? user.email ?? '');
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
              decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(20)),
              child: Column(children: [
                ProfileAvatar(name: displayName, radius: 38, onDark: true),
                const SizedBox(height: 10),
                Text(displayName,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 3),
                if (contact.isNotEmpty)
                  Text(contact,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70)),
                const SizedBox(height: 8),
                ProfileRoleChip(label: roleLabel),
              ]),
            );
          },
        ),
        const SizedBox(height: 14),
        const ConnectionStatusCard(),
        const SizedBox(height: 10),
        Card(
            child: ListTile(
          leading: const Icon(Icons.edit_outlined, color: AppColors.primary),
          title: const Text('Edit profile'),
          subtitle: const Text('Change your photo, name, bio and city'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/edit-profile'),
        )),
        const SizedBox(height: 10),
        Card(
            child: ListTile(
          leading: const Icon(Icons.place_outlined, color: AppColors.primary),
          title: const Text('Saved addresses'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/saved-addresses'),
        )),
        const SizedBox(height: 10),
        Card(
            child: ListTile(
          leading: const Icon(Icons.favorite_border, color: AppColors.primary),
          title: const Text('Favourite workers'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/favourites'),
        )),
        const SizedBox(height: 10),
        Card(
            child: ListTile(
          leading: const Icon(Icons.swap_horiz, color: AppColors.primary),
          title: Text(roles.contains('worker')
              ? 'Switch to worker'
              : 'Become a worker'),
          subtitle: const Text('Dashboard, requests and jobs'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final router = GoRouter.of(context);
            if (!roles.contains('worker')) {
              try {
                await FirebaseFirestore.instance
                    .collection('users')
                    .doc(user.uid)
                    .set({
                  'roles': FieldValue.arrayUnion(['worker'])
                }, SetOptions(merge: true));
              } catch (e) {
                logLoadError('become worker', e);
              }
              LocalProfile.instance.setActiveMode('worker');
              router.push('/worker/profile');
            } else {
              LocalProfile.instance.setActiveMode('worker');
              context.go('/worker');
            }
          },
        )),
        const SizedBox(height: 10),
        Card(
            child: ListTile(
          leading:
              const Icon(Icons.settings_outlined, color: AppColors.primary),
          title: const Text('Settings'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/settings'),
        )),
        const SizedBox(height: 18),
        const Text('Verified contacts',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
        const SizedBox(height: 4),
        const Text(
            'Verify by e-mail or mobile number — both can be '
            'linked to this account.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
        const SizedBox(height: 10),
        Builder(builder: (context) {
          final service = ref.read(emailServiceProvider);
          final email = (m?['email'] as String?) ?? service.realAccountEmail;
          final emailVerified = m?['emailVerified'] == true ||
              (service.realAccountEmail != null &&
                  service.accountEmailVerified);
          if (!_emailSynced) {
            _emailSynced = true;
            // Link may have been tapped outside the app.
            service.syncProfileFromAccount(
                profileEmail: m?['email'] as String?,
                profileVerified: m?['emailVerified'] == true);
          }
          final mobile = (m?['mobile'] as String?)?.isNotEmpty == true
              ? m!['mobile'] as String
              : user.phoneNumber;
          final phoneVerified =
              m?['phoneVerified'] == true || user.phoneNumber != null;
          return Column(children: [
            Card(
                child: ListTile(
              leading:
                  const Icon(Icons.email_outlined, color: AppColors.primary),
              title: Text(email ?? 'Add e-mail'),
              subtitle: Text(email == null
                  ? 'Verify with a link sent to your e-mail'
                  : 'E-mail'),
              trailing: email == null
                  ? const Icon(Icons.chevron_right)
                  : _badge(emailVerified),
              onTap: () => context.push('/verify-email',
                  extra:
                      VerifyEmailArgs(email: email, verified: emailVerified)),
            )),
            Card(
                child: ListTile(
              leading:
                  const Icon(Icons.phone_android, color: AppColors.primary),
              title: Text(mobile ?? 'Add mobile number'),
              subtitle: Text(
                  mobile == null ? 'Verify with an SMS code' : 'Mobile number'),
              trailing: mobile == null
                  ? const Icon(Icons.chevron_right)
                  : _badge(phoneVerified),
              onTap: () => context.push('/add-mobile'),
            )),
          ]);
        }),
        const SizedBox(height: 8),
        const SizedBox(height: 10),
        Card(
            child: ListTile(
          leading: const Icon(Icons.place_outlined, color: AppColors.primary),
          title: const Text('My location'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/location-picker?returnTo=/profile'),
        )),
        const SizedBox(height: 10),
        Card(
            child: ListTile(
          leading:
              const Icon(Icons.notifications_none, color: AppColors.primary),
          title: const Text('Notifications'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/notifications'),
        )),
        // Admin mode: hidden from normal users (FR-ADM-M1).
        if (kAdminBuild && isAdmin)
          Card(
              child: ListTile(
            leading: const Icon(Icons.admin_panel_settings_outlined,
                color: AppColors.primary),
            title: const Text('Admin mode'),
            subtitle: const Text('Role: Admin'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/admin'),
          )),
        const SizedBox(height: 10),
        Card(
            child: ListTile(
          leading: const Icon(Icons.help_outline, color: AppColors.primary),
          title: const Text('Help and support'),
          subtitle:
              const Text('Call or WhatsApp ${AppConfig.supportPhoneDisplay}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/help'),
        )),
        const SizedBox(height: 10),
        Card(
            child: ListTile(
          leading:
              const Icon(Icons.description_outlined, color: AppColors.primary),
          title: const Text('Terms and privacy'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/terms'),
        )),
        const SizedBox(height: 14),
        OutlineButtonX(
            label: 'Logout',
            icon: Icons.logout,
            onPressed: () async {
              final router = GoRouter.of(context);
              await ref.read(authRepoProvider).logout();
              ref.invalidate(adminClaimsProvider);
              router.go('/');
            }),
        const SizedBox(height: 14),
        const Center(
            child: BrandingAppName(
                suffix: ' · ${AppConfig.versionLabel}',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary))),
      ]);
    }
  }
}

/// Role pill under the profile name/phone: Customer, Worker or
/// (private build, admin-claim account) Admin. The label is derived
/// by profileRoleLabel and passed in, so this public widget carries
/// no privileged wording of its own.
class ProfileRoleChip extends StatelessWidget {
  const ProfileRoleChip({super.key, required this.label});
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
            color: Colors.white24, borderRadius: BorderRadius.circular(20)),
        child: Text(label,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w700)),
      );
}

/// Help & support (replaces the old generated-screen link; the
/// gallery is not part of either release build, v5.1.2).
class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  Future<void> _open(BuildContext context, Uri uri) async {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication)
        .catchError((_) => false);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Could not open it. Please dial ${AppConfig.supportPhoneDisplay} manually.')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/profile'),
            title: const Text('Help and support')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            color: AppColors.tint,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                const BrandingLogo(size: 64),
                const SizedBox(height: 10),
                const BrandingAppName(
                    suffix: ' support',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                const Text(AppConfig.supportPhoneDisplay,
                    style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryPressed)),
                const SizedBox(height: 4),
                const Text('Call or message us on WhatsApp for help.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.textSecondary)),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                          backgroundColor: AppColors.primary,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14))),
                      onPressed: () => _open(context,
                          Uri.parse('tel:${AppConfig.supportPhoneIntl}')),
                      icon: const Icon(Icons.call),
                      label: const Text('Call'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                          backgroundColor: const Color(0xFF128C4B),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14))),
                      onPressed: () => _open(
                          context, Uri.parse(AppConfig.supportWhatsAppUrl)),
                      icon: const Icon(Icons.chat),
                      label: const Text('WhatsApp'),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
          const SizedBox(height: 10),
          const Card(
              child: ListTile(
            leading: Icon(Icons.assignment_outlined, color: AppColors.primary),
            title: Text('How do I send a request?'),
            subtitle:
                Text('Choose a service on Home, set your location and price, '
                    'then compare worker offers and accept one.'),
          )),
          const Card(
              child: ListTile(
            leading: Icon(Icons.payments_outlined, color: AppColors.primary),
            title: Text('How do I pay the worker fee?'),
            subtitle: Text(
                'Send the registration fee by EasyPaisa/JazzCash from your '
                'worker profile and enter the reference number. An admin will verify it.'),
          )),
          const Card(
              child: ListTile(
            leading: Icon(Icons.verified_outlined, color: AppColors.primary),
            title: Text('How do I verify my account?'),
            subtitle: Text(
                'Verify with the OTP code sent to your e-mail, or sign in with '
                'Google. You can add a mobile number later from Profile.'),
          )),
          const Card(
              child: ListTile(
            leading: Icon(Icons.support_agent, color: AppColors.primary),
            title: Text('Still need help?'),
            subtitle: Text(
                'Call or WhatsApp ${AppConfig.supportPhoneDisplay}, or report it from your booking or chat and our support team will review it.'),
          )),
        ]),
      );
}

/// Terms & privacy summary.
class TermsScreen extends StatelessWidget {
  const TermsScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/profile'),
            title: const Text('Terms and privacy')),
        body: ListView(padding: const EdgeInsets.all(16), children: const [
          Text('Terms of use',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          SizedBox(height: 8),
          Text('Hunar Near Me connects customers with local skilled workers. '
              'The price is agreed between the customer and the worker; both '
              'parties are responsible for the quality of work and payment. '
              'Accounts may be suspended for false information, fraud or misconduct.'),
          SizedBox(height: 16),
          Text('Privacy',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          SizedBox(height: 8),
          Text('Your mobile number and e-mail are not shown to other users. '
              'Your location is used only to find workers near you. '
              'Chat is for booking-related messages only; an admin may '
              'review it if a report is made.'),
        ]),
      );
}
