import 'package:flutter/material.dart';
import '../../core/branding.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/data/categories.dart';
import '../../core/data/providers.dart';
import '../../core/models/models.dart';
import '../../core/theme/app_colors.dart';
import '../../core/demo/demo_store.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import '../../core/profile_photo.dart';
import '../auth/profile_sync_banner.dart';
import '../profile/local_profile.dart';
import 'map_search_screen.dart';

/// Worker card used on Home and Search (SRS FR-SRCH-05).
class WorkerCard extends StatelessWidget {
  const WorkerCard({super.key, required this.w, this.onRequest});
  final Worker w;
  final VoidCallback? onRequest;
  @override
  Widget build(BuildContext context) => Card(
        elevation: 0.5,
        shadowColor: const Color(0x12000000),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: AppColors.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onRequest ?? () => context.push('/worker-profile/${w.id}'),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Stack(children: [
                  PhotoAvatar(
                      name: w.name,
                      photoData: w.photoData,
                      photoUrl: w.photoUrl,
                      radius: 26,
                      backgroundColor: AppColors.tint,
                      foregroundColor: AppColors.primaryPressed),
                  Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                          width: 13,
                          height: 13,
                          decoration: BoxDecoration(
                              color: w.available
                                  ? const Color(0xFF1FA45F)
                                  : Colors.grey,
                              shape: BoxShape.circle,
                              border:
                                  Border.all(color: Colors.white, width: 2)))),
                ]),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Row(children: [
                        Flexible(
                            child: Text(w.name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15))),
                        if (w.verified)
                          const Padding(
                              padding: EdgeInsets.only(left: 4),
                              child: Icon(Icons.verified,
                                  size: 16, color: AppColors.primary)),
                        if (w.isDemo)
                          const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: DemoBadge())
                      ]),
                      Text('${w.service} • ${w.areaLabel}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12.5, color: AppColors.textSecondary)),
                      const SizedBox(height: 4),
                      Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 7,
                          runSpacing: 4,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF5E5),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.star,
                                        size: 13, color: AppColors.accent),
                                    const SizedBox(width: 3),
                                    Text(w.rating.toStringAsFixed(1),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12)),
                                  ]),
                            ),
                            Text(
                                '${w.reviewCount} ${w.reviewCount == 1 ? 'review' : 'reviews'}',
                                style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary)),
                            if (w.distanceKm != null)
                              Row(mainAxisSize: MainAxisSize.min, children: [
                                const Icon(Icons.near_me_outlined,
                                    size: 13, color: AppColors.textSecondary),
                                const SizedBox(width: 3),
                                Text('~${w.distanceKm!.toStringAsFixed(1)} km',
                                    style: const TextStyle(
                                        fontSize: 11.5,
                                        color: AppColors.textSecondary)),
                              ]),
                          ]),
                    ])),
              ]),
              const Divider(height: 20),
              Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                            color: w.available
                                ? AppColors.tint
                                : const Color(0xFFF3F4F6),
                            borderRadius: BorderRadius.circular(10)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: w.available
                                  ? const Color(0xFF1FA45F)
                                  : AppColors.textSecondary,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(w.available ? 'Available now' : 'Busy',
                              style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: w.available
                                      ? AppColors.primaryPressed
                                      : AppColors.textSecondary)),
                        ])),
                    Text.rich(TextSpan(
                        text: 'Base fee ',
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textSecondary),
                        children: [
                          TextSpan(
                              text: pkr(w.baseFee),
                              style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primary))
                        ])),
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: AppColors.tint,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.arrow_forward_rounded,
                          color: AppColors.primary, size: 17),
                    ),
                  ]),
            ]),
          ),
        ),
      );
}

/// SCR-020 Customer home
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Account photo/profile sync on entry: a photo set on another
    // device appears here after sign-in (v5.1.11).
    LocalProfile.instance.syncWithFirestore();
    final loc = ref.watch(selectedLocationProvider);
    final cat = ref.watch(selectedCategoryProvider);
    final workers = ref.watch(workersProvider(cat));
    final connection = ref.watch(connectionStatusProvider);
    // Live admin-edited categories when Firestore has them; the bundled
    // service list is only the first-run/offline catalogue, not demo data.
    final liveCategories =
        ref.watch(categoriesProvider).valueOrNull ?? const <String>[];
    final homeCategories = liveCategories.isNotEmpty
        ? liveCategories
            .map((name) => fallbackCategories.firstWhere(
                (c) => c.name.toLowerCase() == name.toLowerCase(),
                orElse: () => Category(name, '')))
            .take(8)
            .toList()
        : fallbackCategories.take(8).toList();
    return Scaffold(
      body: ListView(padding: EdgeInsets.zero, children: [
        Container(
          padding: EdgeInsets.fromLTRB(
              16, MediaQuery.paddingOf(context).top + 16, 16, 22),
          decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.primaryPressed, AppColors.primary],
              ),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(28))),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const BrandingLogo(size: 40),
              const SizedBox(width: 10),
              const Expanded(
                  child: BrandingAppName(
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700))),
              const SizedBox(width: 10),
              // Own synced photo; tap opens Profile.
              GestureDetector(
                onTap: () => context.go('/profile'),
                child: ListenableBuilder(
                  listenable: LocalProfile.instance,
                  builder: (_, __) => ProfileAvatar(
                      name: LocalProfile.instance.name,
                      radius: 20,
                      onDark: true),
                ),
              ),
            ]),
            const SizedBox(height: 20),
            GestureDetector(
              onTap: () => context.push('/location-picker'),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.place_outlined,
                      color: Colors.white, size: 21),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'YOUR LOCATION',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(children: [
                        Flexible(
                          child: Text(
                            loc == null || loc.areaLabel.isEmpty
                                ? 'Choose your location'
                                : loc.areaLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w700),
                          ),
                        ),
                        const Icon(Icons.keyboard_arrow_down,
                            color: Colors.white, size: 19),
                      ]),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: 'Notifications',
                    onPressed: () => context.push('/notifications'),
                    icon: const Icon(Icons.notifications_none,
                        color: Colors.white, size: 22),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 20),
            const Text('Find trusted skilled\nprofessionals near you',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    height: 1.2)),
            const SizedBox(height: 16),
            GestureDetector(
              onTap: () => context.push('/search'),
              child: Container(
                  height: 54,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x22000000),
                          blurRadius: 16,
                          offset: Offset(0, 6),
                        )
                      ]),
                  child: Row(children: [
                    const Icon(Icons.search,
                        color: AppColors.primary, size: 22),
                    const SizedBox(width: 10),
                    const Expanded(
                        child: Text('Search service or place',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: AppColors.textSecondary))),
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: AppColors.tint,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(Icons.arrow_forward_rounded,
                          color: AppColors.primary, size: 18),
                    ),
                  ])),
            ),
          ]),
        ),
        const ProfileSyncBanner(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => context.push('/request/new'),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: AppColors.tint,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: const Icon(Icons.handyman_outlined,
                        color: AppColors.primary, size: 23),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Need a skilled professional?',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13.5, fontWeight: FontWeight.w700)),
                        SizedBox(height: 3),
                        Text('Post a request and get offers',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: AppColors.textSecondary, fontSize: 12)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.arrow_forward_rounded,
                        color: Colors.white, size: 18),
                  ),
                ]),
              ),
            ),
          ),
        ),
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                      child: Text('Explore services',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700))),
                  TextButton(
                      onPressed: () => context.push('/categories'),
                      child: const Text('View all')),
                ])),
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: 4,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          childAspectRatio: 0.85,
          children: [
            for (final c in homeCategories)
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () {
                    ref.read(selectedCategoryProvider.notifier).state = c.name;
                    context.push('/search');
                  },
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: AppColors.tint,
                            borderRadius: BorderRadius.circular(17),
                          ),
                          alignment: Alignment.center,
                          child: c.asset.isNotEmpty
                              ? Image.asset(c.asset,
                                  width: 48, height: 48, fit: BoxFit.contain)
                              : const Icon(Icons.handyman_outlined,
                                  color: AppColors.primary),
                        ),
                        const SizedBox(height: 6),
                        Text(c.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11.5, fontWeight: FontWeight.w600))
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                  child: Text('Top rated near you',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700))),
              TextButton(
                  onPressed: () => context.push('/search'),
                  child: const Text('See all')),
            ],
          ),
        ),
        // Real Firestore workers are always primary. When there are none,
        // the real empty/offline state comes first with real actions, and
        // demo workers follow in their own labelled section below — never
        // mixed into the real list and never presented as the live list
        // (v5.1.8).
        workers.when(
          loading: () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator())),
          error: (e, _) {
            logLoadError('home workers', e);
            return _noLiveWorkers(context, ref, cat,
                connected: false,
                errorLabel: describeLoadError(e),
                lat: loc?.lat,
                lng: loc?.lng);
          },
          data: (list) {
            if (list.isNotEmpty) {
              return Column(children: [
                for (final w in list.take(8))
                  Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: WorkerCard(w: w))
              ]);
            }
            return connection.when(
              loading: () => const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator())),
              error: (e, _) => _noLiveWorkers(context, ref, cat,
                  connected: false,
                  errorLabel: describeLoadError(e),
                  lat: loc?.lat,
                  lng: loc?.lng),
              data: (s) => _noLiveWorkers(context, ref, cat,
                  connected: s.isConnected,
                  errorLabel: s.isConnected || s.detail.isEmpty
                      ? null
                      : 'Code: ${s.detail}',
                  lat: loc?.lat,
                  lng: loc?.lng),
            );
          },
        ),
      ]),
      bottomNavigationBar: const CustomerNav(index: 0),
    );
  }
}

/// Real empty/offline state first, then the separated demo section below.
Widget _noLiveWorkers(
  BuildContext context,
  WidgetRef ref,
  String cat, {
  required bool connected,
  String? errorLabel,
  double? lat,
  double? lng,
}) {
  void retry() {
    ref.invalidate(connectionStatusProvider);
    ref.invalidate(workersProvider(cat));
  }

  final demo = (lat != null && lng != null
          ? demoWorkersNear(lat, lng)
              .where((w) =>
                  cat == 'All' || w.service.toLowerCase() == cat.toLowerCase())
              .toList()
          : DemoStore.instance.workersFor(cat))
      .take(8)
      .toList();
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      NoLiveWorkersCard(
        connected: connected,
        category: cat,
        errorLabel: errorLabel,
        onPostRequest: () => context.push('/request/new'),
        onBecomeWorker: () => context.push('/worker/profile'),
        onRetry: retry,
      ),
      if (demo.isNotEmpty) ...[
        const DemoSectionHeader(),
        for (final w in demo)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: WorkerCard(w: w)),
      ],
    ],
  );
}

class CustomerNav extends StatelessWidget {
  const CustomerNav({super.key, required this.index});
  final int index;
  @override
  Widget build(BuildContext context) => NavigationBar(
        selectedIndex: index,
        backgroundColor: Colors.white,
        indicatorColor: AppColors.tint,
        onDestinationSelected: (i) => context
            .go(['/home', '/search', '/requests', '/chats', '/profile'][i]),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home, color: AppColors.primary),
              label: 'Home'),
          NavigationDestination(icon: Icon(Icons.search), label: 'Search'),
          NavigationDestination(
              icon: Icon(Icons.inbox_outlined), label: 'Requests'),
          NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline), label: 'Chats'),
          NavigationDestination(
              icon: Icon(Icons.person_outline), label: 'Profile'),
        ],
      );
}

/// SCR-032/033 Search + live map: Google-Maps-style full-screen map with
/// worker pins and a draggable nearby list (see map_search_screen.dart).
typedef SearchScreen = MapSearchScreen;
