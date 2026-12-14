import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/data/notifications.dart' show NotificationService;
import '../../core/data/providers.dart' show firebaseReady;
import 'auth_repository.dart';
import 'verify_email_screen.dart' show emailServiceProvider;

/// Silent profile sync (v5.1.12). Formerly a visible "profile sync
/// pending" banner with a button; now it renders nothing and simply
/// retries a queued profile in the background — on show, on app
/// resume, and a few times with backoff — so a verified user is
/// never nagged and never dead-ends. With the rules fix for
/// e-mail-code accounts the write normally lands first try anyway.
class ProfileSyncBanner extends ConsumerStatefulWidget {
  const ProfileSyncBanner({super.key});
  @override
  ConsumerState<ProfileSyncBanner> createState() => _ProfileSyncBannerState();
}

class _ProfileSyncBannerState extends ConsumerState<ProfileSyncBanner>
    with WidgetsBindingObserver {
  int _attempts = 0;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      NotificationService.instance.start();
      _attempt();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _attempt();
  }

  Future<void> _attempt() async {
    if (_running || !firebaseReady || !mounted) return;
    _running = true;
    try {
      final repo = ref.read(authRepoProvider);
      final service = ref.read(emailServiceProvider);
      if (service.uid == null) return;
      final pending = await repo.pendingProfile();
      if (pending == null) {
        // Nothing queued: quietly repair an incomplete profile if
        // one exists; a missing profile needs name/role input,
        // which the auth flow collects — nothing to show here.
        await repo.ensureProfileRepaired();
        return;
      }
      final done = await repo.retryPendingProfile();
      if (!done && mounted && _attempts < 5) {
        _attempts++;
        Future.delayed(Duration(seconds: 10 * _attempts), () {
          if (mounted) _attempt();
        });
      }
    } catch (_) {
      // Silent by design; the next resume/entry tries again.
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
