import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/data/journey_logic.dart'
    show chatUnreadTotal, unreadNotificationCount;
import '../../core/data/notifications.dart' show NotificationHost;
import '../../core/data/providers.dart' show firebaseReady;
import '../../core/theme/app_colors.dart';
import '../profile/local_profile.dart';

/// Bottom navigation with live badges (v5.1.22):
///
/// * A worker sees the count of unread new-request notifications on
///   the Requests tab, so a customer request for their trade is
///   visible from every worker screen, not only inside Requests.
/// * Both sides see their total unread chat messages on Chats.
/// * A customer sees unread offer/booking notifications on Requests.
/// * Tapping through a shell records the entry mode, so profile and
///   chat screens keep reading Worker for a worker and Customer for
///   a customer on every screen.
String? get _uid =>
    firebaseReady ? FirebaseAuth.instance.currentUser?.uid : null;

Widget _badged(IconData icon, int count) => Badge(
      isLabelVisible: count > 0,
      label: Text(count > 99 ? '99+' : '$count'),
      backgroundColor: AppColors.primary,
      child: Icon(icon),
    );

/// Live badge counts: (requestNotifications, unreadChats).
Widget _withBadges({
  required Set<String> notificationTypes,
  required Widget Function(int requests, int chats) build,
}) {
  final uid = _uid;
  if (uid == null) return build(0, 0);
  final db = FirebaseFirestore.instance;
  return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: db
        .collection('notifications')
        .where('userId', isEqualTo: uid)
        .limit(50)
        .snapshots(),
    builder: (context, notifSnap) {
      final requests = unreadNotificationCount(
        (notifSnap.data?.docs ?? const []).map((d) => d.data()),
        notificationTypes,
      );
      return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db
            .collection('chats')
            .where('participants', arrayContains: uid)
            .snapshots(),
        builder: (context, chatSnap) => build(
          requests,
          chatUnreadTotal(
            (chatSnap.data?.docs ?? const []).map((d) => d.data()),
            uid,
          ),
        ),
      );
    },
  );
}

class CustomerNav extends StatelessWidget {
  const CustomerNav({super.key, required this.index});
  final int index;
  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const NotificationHost(),
          _withBadges(
            notificationTypes: const {
              'new_offer',
              'offer_accepted',
              'booking_update',
            },
            build: (requests, chats) => NavigationBar(
              selectedIndex: index,
              backgroundColor: Colors.white,
              indicatorColor: AppColors.tint,
              onDestinationSelected: (i) {
                LocalProfile.instance.setActiveMode('customer');
                context.go(
                    ['/home', '/search', '/requests', '/chats', '/profile'][i]);
              },
              destinations: [
                const NavigationDestination(
                    icon: Icon(Icons.home_outlined),
                    selectedIcon: Icon(Icons.home, color: AppColors.primary),
                    label: 'Home'),
                const NavigationDestination(
                    icon: Icon(Icons.search), label: 'Search'),
                NavigationDestination(
                    icon: _badged(Icons.inbox_outlined, requests),
                    label: 'Requests'),
                NavigationDestination(
                    icon: _badged(Icons.chat_bubble_outline, chats),
                    label: 'Chats'),
                const NavigationDestination(
                    icon: Icon(Icons.person_outline), label: 'Profile'),
              ],
            ),
          ),
        ],
      );
}

class WorkerNav extends StatelessWidget {
  const WorkerNav({super.key, required this.index});
  final int index;
  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const NotificationHost(),
          _withBadges(
            notificationTypes: const {'new_request', 'offer_countered'},
            build: (requests, chats) => NavigationBar(
              selectedIndex: index,
              backgroundColor: Colors.white,
              indicatorColor: AppColors.tint,
              onDestinationSelected: (i) {
                LocalProfile.instance.setActiveMode('worker');
                context.go([
                  '/worker',
                  '/worker/requests',
                  '/worker/jobs',
                  '/chats',
                  '/profile?mode=worker'
                ][i]);
              },
              destinations: [
                const NavigationDestination(
                    icon: Icon(Icons.dashboard_outlined), label: 'Dashboard'),
                NavigationDestination(
                    icon: _badged(Icons.inbox_outlined, requests),
                    label: 'Requests'),
                const NavigationDestination(
                    icon: Icon(Icons.work_outline), label: 'Jobs'),
                NavigationDestination(
                    icon: _badged(Icons.chat_bubble_outline, chats),
                    label: 'Chats'),
                const NavigationDestination(
                    icon: Icon(Icons.person_outline), label: 'Profile'),
              ],
            ),
          ),
        ],
      );
}
