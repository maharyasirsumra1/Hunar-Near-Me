import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/data/journey_logic.dart' show bookingDocShape, statusLabel;
import '../../core/data/notifications.dart';
import '../../core/data/providers.dart';
import '../../core/demo/demo_store.dart';
import '../../core/models/models.dart';
import '../../core/profile_photo.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import '../chat/chat_screens.dart' show openChat;
import '../profile/profile_extras.dart' show FavouriteButton;

export '../chat/chat_screens.dart'
    show ChatInboxScreen, ChatRoomScreen, openChat;

FirebaseFirestore get _db => FirebaseFirestore.instance;
String? get _uid =>
    firebaseReady ? FirebaseAuth.instance.currentUser?.uid : null;

void _snack(BuildContext c, String m) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

Widget _workerHeader({
  required String name,
  required String service,
  required String area,
  required double rating,
  required int reviews,
  required bool available,
  required bool verified,
  bool isDemo = false,
  String? photoData,
  String? photoUrl,
}) =>
    Card(
      elevation: 0.5,
      shadowColor: const Color(0x12000000),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              PhotoAvatar(
                  name: name,
                  photoData: photoData,
                  photoUrl: photoUrl,
                  radius: 31,
                  backgroundColor: AppColors.tint,
                  foregroundColor: AppColors.primaryPressed),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                          child: Text(name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w800))),
                      if (verified)
                        const Padding(
                            padding: EdgeInsets.only(left: 4),
                            child: Icon(Icons.verified,
                                size: 18, color: AppColors.primary)),
                      if (isDemo)
                        const Padding(
                            padding: EdgeInsets.only(left: 6),
                            child: DemoBadge()),
                    ]),
                    const SizedBox(height: 4),
                    Text('$service • $area',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: AppColors.textSecondary, fontSize: 13)),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 14),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF5E5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.star, size: 15, color: AppColors.accent),
                    const SizedBox(width: 4),
                    Text(rating.toStringAsFixed(1),
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 12.5)),
                    const SizedBox(width: 5),
                    Text('$reviews reviews',
                        style: const TextStyle(
                            color: AppColors.textSecondary, fontSize: 11.5)),
                  ]),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                  decoration: BoxDecoration(
                    color: available ? AppColors.tint : const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(
                      available ? Icons.check_circle : Icons.schedule,
                      size: 14,
                      color: available
                          ? AppColors.primary
                          : AppColors.textSecondary,
                    ),
                    const SizedBox(width: 5),
                    Text(available ? 'Available now' : 'Busy',
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 11.5,
                            color: available
                                ? AppColors.primaryPressed
                                : AppColors.textSecondary)),
                  ]),
                ),
              ],
            ),
          ],
        ),
      ),
    );

/// SCR-037/038/039/040 Worker profile, portfolio, reviews, services.
class WorkerProfileScreen extends ConsumerWidget {
  const WorkerProfileScreen({super.key, required this.workerId});
  final String workerId;

  Widget _demoProfile(BuildContext context, WidgetRef ref, Worker w,
          {VoidCallback? onRetry}) =>
      Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/home'),
            title: const Text('Worker profile'),
            actions: [FavouriteButton(workerId: w.id)]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          DemoBanner(onRetry: onRetry),
          const SizedBox(height: 12),
          _workerHeader(
              name: w.name,
              service: w.service,
              area: w.areaLabel,
              rating: w.rating,
              reviews: w.reviewCount,
              available: w.available,
              verified: w.verified,
              isDemo: true,
              photoData: w.photoData,
              photoUrl: w.photoUrl),
          const SizedBox(height: 16),
          Card(
              child: ListTile(
            title: const Text('Base fee'),
            trailing: Text(pkr(w.baseFee),
                style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary)),
            subtitle: Text(
                'Covers up to ${w.radiusKm.round()} km from ${w.areaLabel}'),
          )),
          const SizedBox(height: 14),
          const Text('About',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 4),
          Text('${w.name} provides ${w.service} services in ${w.areaLabel}. '
              'This is a demo profile; the real profile will appear after server setup.'),
          const SizedBox(height: 14),
          const Row(children: [
            Text('Portfolio · Work photos',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            SizedBox(width: 8),
            DemoBadge(),
          ]),
          const SizedBox(height: 8),
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            children: [
              for (final icon in [
                Icons.build_outlined,
                Icons.home_repair_service_outlined,
                Icons.handyman_outlined
              ])
                Container(
                  decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(14)),
                  child: Icon(icon, size: 34, color: AppColors.primary),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Row(children: [
            Text('Reviews',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            SizedBox(width: 8),
            DemoBadge(),
          ]),
          const SizedBox(height: 6),
          for (final r in demoReviews)
            Card(
                child: ListTile(
              leading: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.star, size: 15, color: AppColors.accent),
                Text(' ${r.$2}'),
              ]),
              title: Text(r.$1),
              subtitle: Text(r.$3),
            )),
          const SizedBox(height: 80),
        ]),
        bottomNavigationBar:
            _profileActions(context, ref, w.id, w.name, service: w.service),
      );

  Widget _profileActions(
          BuildContext context, WidgetRef ref, String id, String name,
          {String? service}) =>
      BottomBarButton(
        child: Row(children: [
          Expanded(
              child: OutlineButtonX(
                  label: 'Chat',
                  icon: Icons.chat_bubble_outline,
                  onPressed: () => openChat(context, id, otherName: name))),
          const SizedBox(width: 10),
          Expanded(
              flex: 2,
              child: PrimaryButton(
                  label: 'Request this worker',
                  onPressed: () {
                    if (service != null) {
                      ref.read(selectedCategoryProvider.notifier).state =
                          service;
                    }
                    ref.read(requestDraftProvider.notifier).state = ref
                        .read(requestDraftProvider)
                        .copyWith(targetWorkerId: id, category: service);
                    context.push('/request/new');
                  })),
        ]),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isDemoId(workerId) || !firebaseReady) {
      return _demoProfile(
          context, ref, demoWorkerById(workerId) ?? demoWorkers.first);
    }
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/home'),
          title: const Text('Worker profile')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _db.collection('workers').doc(workerId).snapshots(),
        builder: (context, snap) {
          if (snap.hasError) {
            logLoadError('worker profile', snap.error!);
            return FriendlyEmpty(
              icon: Icons.cloud_off_outlined,
              title: 'Could not load profile',
              subtitle:
                  'Check your internet connection or the server setup and try again.'
                  '\nCode: ${snap.error}',
              actionLabel: 'Try again',
              onAction: () =>
                  context.pushReplacement('/worker-profile/$workerId'),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final m = snap.data!.data();
          if (m == null) {
            return FriendlyEmpty(
              icon: Icons.person_off_outlined,
              title: 'This worker is no longer available',
              subtitle: 'View other workers on the map.',
              actionLabel: 'View workers on map',
              onAction: () => context.go('/search'),
            );
          }
          final name = (m['displayName'] as String?) ?? 'Worker';
          final services =
              (m['services'] as List?)?.cast<dynamic>() ?? const [];
          return ListView(padding: const EdgeInsets.all(16), children: [
            _workerHeader(
                name: name,
                service: '${m['mainTrade'] ?? ''}',
                area: '${m['areaLabel'] ?? ''}',
                rating: ((m['ratingAvg'] as num?) ?? 0).toDouble(),
                reviews: ((m['reviewCount'] as num?) ?? 0).toInt(),
                available: m['available'] == true,
                verified: m['verifiedId'] == true,
                photoData: m['photoData'] as String?,
                photoUrl: m['photoUrl'] as String?),
            const SizedBox(height: 16),
            Card(
                child: ListTile(
              title: const Text('Base fee'),
              trailing: Text(pkr((m['baseFee'] as num?) ?? 0),
                  style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary)),
              subtitle: Text(
                  'Covers up to ${(m['radiusKm'] as num?) ?? 10} km from ${m['areaLabel'] ?? 'base point'}'),
            )),
            if ((m['bio'] as String?)?.isNotEmpty == true) ...[
              const SizedBox(height: 14),
              const Text('About',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 4),
              Text(m['bio'] as String),
            ],
            if ((m['experienceYears'] as num?) != null) ...[
              const SizedBox(height: 10),
              Text('Experience: ${m['experienceYears']} years'),
            ],
            if (services.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Text('Services and prices',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              for (final s in services)
                if (s is Map)
                  ListTile(
                    dense: true,
                    title: Text('${s['name'] ?? ''}'),
                    trailing: Text(pkr((s['price'] as num?) ?? 0)),
                  ),
            ],
            if ((m['portfolioUrls'] as List?)?.isNotEmpty == true) ...[
              const SizedBox(height: 14),
              const Text('Portfolio · Work photos',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 8),
              GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                children: [
                  for (final u in (m['portfolioUrls'] as List))
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.network('$u',
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(
                              color: AppColors.surface,
                              child: Icon(Icons.image_not_supported_outlined))),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            const Text('Reviews',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 6),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _db
                  .collection('reviews')
                  .where('workerId', isEqualTo: workerId)
                  // Admin-hidden reviews are excluded by rules; the
                  // query must prove it only asks for visible ones.
                  .where('hidden', isEqualTo: false)
                  .limit(20)
                  .snapshots(),
              builder: (context, rs) {
                if (rs.hasError) logLoadError('reviews', rs.error!);
                final docs = rs.data?.docs ?? [];
                if (docs.isEmpty) {
                  return const Text('No reviews yet.',
                      style: TextStyle(color: AppColors.textSecondary));
                }
                return Column(children: [
                  for (final d in docs)
                    Card(
                        child: ListTile(
                      leading: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.star,
                            size: 15, color: AppColors.accent),
                        Text(' ${d.data()['rating'] ?? ''}'),
                      ]),
                      title: Text(
                          d.data()['customerName'] as String? ?? 'Customer'),
                      subtitle: Text(d.data()['text'] as String? ?? ''),
                    )),
                ]);
              },
            ),
            const SizedBox(height: 80),
          ]);
        },
      ),
      bottomNavigationBar: _RealProfileActions(workerId: workerId),
    );
  }
}

/// Bottom actions for a real worker profile, with the worker's real
/// name/trade from Firestore (v5.1.5 — was empty name + stale category).
class _RealProfileActions extends ConsumerWidget {
  const _RealProfileActions({required this.workerId});
  final String workerId;
  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _db.collection('workers').doc(workerId).snapshots(),
        builder: (context, snap) {
          final m = snap.data?.data();
          final name = (m?['displayName'] as String?) ?? 'Worker';
          final service = m?['mainTrade'] as String?;
          return BottomBarButton(
            child: Row(children: [
              FavouriteButton(workerId: workerId),
              Expanded(
                  child: OutlineButtonX(
                      label: 'Chat',
                      icon: Icons.chat_bubble_outline,
                      onPressed: () =>
                          openChat(context, workerId, otherName: name))),
              const SizedBox(width: 10),
              Expanded(
                  flex: 2,
                  child: PrimaryButton(
                      label: 'Request this worker',
                      onPressed: () {
                        if (service != null && service.isNotEmpty) {
                          ref.read(selectedCategoryProvider.notifier).state =
                              service;
                        }
                        ref.read(requestDraftProvider.notifier).state = ref
                            .read(requestDraftProvider)
                            .copyWith(
                                targetWorkerId: workerId, category: service);
                        context.push('/request/new');
                      })),
            ]),
          );
        },
      );
}

Widget _offerCard({
  required String workerName,
  required int price,
  String? message,
  int? etaMinutes,
  required String status,
  int? counterPrice,
  bool isDemo = false,
  VoidCallback? onAccept,
  VoidCallback? onCounter,
  VoidCallback? onChat,
  VoidCallback? onDecline,
}) =>
    Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Expanded(
                child: Row(children: [
              Flexible(
                  child: Text(workerName,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 16))),
              if (isDemo)
                const Padding(
                    padding: EdgeInsets.only(left: 6), child: DemoBadge()),
            ])),
            Text(pkr(price),
                style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 17,
                    color: AppColors.primary)),
          ]),
          if (message != null && message.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 4), child: Text(message)),
          if (etaMinutes != null)
            Text('Can arrive in about $etaMinutes minutes',
                style: const TextStyle(
                    color: AppColors.textSecondary, fontSize: 12.5)),
          if (status == 'countered' && counterPrice != null)
            Text('Your counter-offer: ${pkr(counterPrice)}',
                style: const TextStyle(
                    color: AppColors.warning, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          if (status == 'pending' || status == 'countered') ...[
            Row(children: [
              if (onChat != null) ...[
                IconButton.outlined(
                    onPressed: onChat,
                    icon: const Icon(Icons.chat_bubble_outline)),
                const SizedBox(width: 8),
              ],
              Expanded(
                  child: OutlinedButton(
                      onPressed: onCounter, child: const Text('Counter'))),
              const SizedBox(width: 10),
              Expanded(
                  child: FilledButton(
                      onPressed: onAccept, child: const Text('Accept'))),
            ]),
            if (onDecline != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                    onPressed: onDecline,
                    style:
                        TextButton.styleFrom(foregroundColor: AppColors.danger),
                    child: const Text('Decline offer')),
              ),
          ] else
            Text('Status: ${statusLabel(status)}',
                style: const TextStyle(color: AppColors.textSecondary)),
        ]),
      ),
    );

Future<int?> _counterDialog(BuildContext context) async {
  final ctrl = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('Counter-offer'),
      content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
              labelText: 'Your price (Rs.)', prefixText: 'Rs. ')),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send')),
      ],
    ),
  );
  final price = int.tryParse(ctrl.text.trim());
  return (ok == true && price != null && price > 0) ? price : null;
}

/// SCR-054/056 Offers on one of my requests; accept creates the booking.
/// v5.1.1: backend error -> labelled demo offers (accept/counter work
/// on-phone); empty -> friendly state with demo preview option.
class OffersScreen extends StatefulWidget {
  const OffersScreen({super.key, required this.requestId});
  final String requestId;
  @override
  State<OffersScreen> createState() => _OffersState();
}

class _OffersState extends State<OffersScreen> {
  bool _showDemo = false;
  int _retry = 0;

  /// Set the moment an offer is accepted: the whole pending list
  /// disappears at once, and only comes back if accepting fails.
  bool _accepted = false;

  Future<void> _acceptReal(
      QueryDocumentSnapshot<Map<String, dynamic>> offer) async {
    final o = offer.data();
    setState(() => _accepted = true);
    try {
      final bookingRef = _db.collection('bookings').doc();
      final batch = _db.batch();
      batch.set(
          bookingRef,
          bookingDocShape(
            requestId: widget.requestId,
            customerId: _uid!,
            workerId: o['workerId'] as String? ?? '',
            workerName: o['workerName'] as String? ?? '',
            category: o['category'] as String? ?? '',
            agreedPrice: (o['counterPrice'] ?? o['price']) as num? ?? 0,
            createdAt: FieldValue.serverTimestamp(),
          ));
      batch.update(_db.collection('requests').doc(widget.requestId), {
        'status': 'booked',
        'bookingId': bookingRef.id,
        'assignedWorkerId': o['workerId'],
      });
      batch.update(offer.reference, {'status': 'accepted'});
      await batch.commit();
      await sendNotification(
        userId: o['workerId'] as String? ?? '',
        type: 'offer_accepted',
        title: 'Your offer was accepted',
        body:
            '${o['category'] ?? ''} • ${pkr((o['counterPrice'] ?? o['price']) as num? ?? 0)}',
        requestId: widget.requestId,
        bookingId: bookingRef.id,
      );
      if (mounted) context.go('/booking/${bookingRef.id}');
    } on FirebaseException catch (e) {
      logLoadError('accept offer', e);
      if (mounted) {
        setState(() => _accepted = false);
        _snack(context,
            'Could not accept this offer. Check the server setup and try again.\nCode: ${e.code}');
      }
    } catch (e) {
      logLoadError('accept offer', e);
      if (mounted) {
        setState(() => _accepted = false);
        _snack(context,
            'Could not accept this offer. Check the server setup and try again.\nCode: internal');
      }
    }
  }

  Widget _demoOffers({VoidCallback? onRetry}) => ListenableBuilder(
        listenable: DemoStore.instance,
        builder: (context, _) {
          // Pending-only: accepted/declined demo offers never return.
          final pending = DemoStore.instance.pendingOffers(
              category: DemoStore.instance
                  .requests()
                  .where((r) => r.id == widget.requestId)
                  .firstOrNull
                  ?.category);
          return ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              DemoBanner(onRetry: onRetry),
              const SizedBox(height: 8),
              if (pending.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                      'No pending offers. Accepted and declined offers do not come back.',
                      textAlign: TextAlign.center),
                ),
              for (final o in pending)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: _offerCard(
                    workerName: o.workerName,
                    price: o.price,
                    message: o.message,
                    etaMinutes: o.etaMinutes,
                    status: o.status,
                    counterPrice: o.counterPrice,
                    isDemo: true,
                    onChat: () =>
                        openChat(context, o.workerId, otherName: o.workerName),
                    onCounter: () async {
                      final price = await _counterDialog(context);
                      if (price != null) {
                        DemoStore.instance.counterOffer(o, price);
                        if (context.mounted) {
                          _snack(context, 'Demo counter-offer sent.');
                        }
                      }
                    },
                    onAccept: () {
                      final booking = DemoStore.instance.acceptOffer(o);
                      context.go('/booking/${booking.id}');
                    },
                    onDecline: () {
                      DemoStore.instance.declineOffer(o);
                      _snack(context, 'Demo offer declined.');
                    },
                  ),
                ),
            ],
          );
        },
      );

  Widget _realOffers() => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        key: ValueKey(_retry),
        stream: _db
            .collection('offers')
            .where('requestId', isEqualTo: widget.requestId)
            .snapshots(),
        builder: (context, snap) {
          if (snap.hasError) {
            logLoadError('offers', snap.error!);
            return _demoOffers(onRetry: () => setState(() => _retry++));
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          // Pending-only: accepted/declined/withdrawn offers are gone
          // for good, and once one offer is accepted the rest of the
          // list disappears with it (v5.1.7).
          final docs = _accepted
              ? <QueryDocumentSnapshot<Map<String, dynamic>>>[]
              : (snap.data!.docs
                  .where((d) => const {'pending', 'countered'}
                      .contains(d.data()['status'] ?? 'pending'))
                  .toList()
                ..sort((a, b) => ((a.data()['price'] as num?) ?? 0)
                    .compareTo((b.data()['price'] as num?) ?? 0)));
          if (docs.isEmpty && snap.data!.docs.isNotEmpty) {
            // Offers existed but every one is decided (accepted /
            // declined): show the empty state, never resurrect them
            // and never fall back to demo offers here.
            return const FriendlyEmpty(
              icon: Icons.handshake_outlined,
              title: 'No pending offers',
              subtitle:
                  'Accepted and declined offers do not come back. Your booking is in My requests.',
            );
          }
          if (docs.isEmpty) {
            // No real offers yet: say so plainly. Demo offers are an
            // explicit opt-in, never mixed into the real list, so a
            // live request is never mistaken for demo data (v5.1.8).
            return FriendlyEmpty(
              icon: Icons.handshake_outlined,
              title: 'No offers yet',
              subtitle:
                  'Workers near you were notified. Offers will appear here live as soon as they arrive.',
              demoLabel: 'View demo offers',
              onDemo: () => setState(() => _showDemo = true),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: docs.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, i) {
              final d = docs[i];
              final o = d.data();
              return _offerCard(
                workerName: o['workerName'] as String? ?? 'Worker',
                price: ((o['price'] as num?) ?? 0).toInt(),
                message: o['message'] as String?,
                etaMinutes: (o['etaMinutes'] as num?)?.toInt(),
                status: o['status'] as String? ?? 'pending',
                counterPrice: (o['counterPrice'] as num?)?.toInt(),
                onChat: () => openChat(context, o['workerId'] as String? ?? '',
                    otherName: o['workerName'] as String? ?? ''),
                onCounter: () async {
                  final price = await _counterDialog(context);
                  if (price == null) return;
                  try {
                    await d.reference
                        .update({'counterPrice': price, 'status': 'countered'});
                    await sendNotification(
                      userId: o['workerId'] as String? ?? '',
                      type: 'offer_countered',
                      title: 'Customer sent a counter-offer',
                      body: '${o['category'] ?? ''} • ${pkr(price)}',
                      requestId: widget.requestId,
                    );
                    if (context.mounted) _snack(context, 'Counter-offer sent.');
                  } catch (e) {
                    logLoadError('counter offer', e);
                    if (context.mounted) {
                      _snack(context, 'Could not send the counter-offer.');
                    }
                  }
                },
                onAccept: () => _acceptReal(d),
                onDecline: () async {
                  try {
                    await d.reference.update({'status': 'declined'});
                    if (context.mounted) _snack(context, 'Offer declined.');
                  } catch (e) {
                    logLoadError('decline offer', e);
                    if (context.mounted) {
                      _snack(context, 'Could not decline this offer.');
                    }
                  }
                },
              );
            },
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    if (isDemoId(widget.requestId) || _showDemo || !firebaseReady) {
      return Scaffold(
          appBar: AppBar(
              leading: const AppBackButton(fallback: '/home'),
              title: const Text('Offers')),
          body: _demoOffers(
              onRetry: _showDemo
                  ? () => setState(() {
                        _showDemo = false;
                        _retry++;
                      })
                  : null));
    }
    return Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/home'),
            title: const Text('Offers')),
        body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: _db.collection('requests').doc(widget.requestId).snapshots(),
          builder: (context, reqSnap) {
            // Once the request is booked/cancelled/finished, its offers
            // are decided as a whole: never show the remaining pending
            // offers again on reopen (v5.1.7). Firestore rules do not
            // let the customer mark other workers' offers declined, so
            // the request status is the persisted decision here.
            final reqStatus = reqSnap.data?.data()?['status'] as String?;
            if (const {'booked', 'cancelled', 'completed', 'expired'}
                .contains(reqStatus)) {
              return const FriendlyEmpty(
                icon: Icons.handshake_outlined,
                title: 'No pending offers',
                subtitle:
                    'This request is already decided. Accepted and declined offers do not come back.',
              );
            }
            return _realOffers();
          },
        ));
  }
}

/// SCR-060/061/062/063 Booking detail with cancel / complete / chat.
class BookingDetailScreen extends StatefulWidget {
  const BookingDetailScreen({super.key, required this.bookingId});
  final String bookingId;
  @override
  State<BookingDetailScreen> createState() => _BookingDetailState();
}

class _BookingDetailState extends State<BookingDetailScreen> {
  int _retry = 0;

  String? _otherUid;
  String _category = '';

  Future<void> _setStatus(String status) async {
    try {
      await _db
          .collection('bookings')
          .doc(widget.bookingId)
          .update({'status': status});
      await sendNotification(
        userId: _otherUid ?? '',
        type: 'booking_update',
        title: 'Booking update: ${statusLabel(status)}',
        body: _category,
        bookingId: widget.bookingId,
      );
      if (mounted) _snack(context, 'Booking: ${statusLabel(status)}.');
    } catch (e) {
      logLoadError('booking status', e);
      if (mounted) {
        _snack(context, 'Could not update the booking.\nCode: $e');
      }
    }
  }

  Widget _bookingBody({
    required String category,
    required String workerName,
    required int price,
    required String status,
    required bool isCustomer,
    required bool isDemo,
    required void Function(String) setStatus,
    VoidCallback? onChat,
    VoidCallback? onRetry,
  }) =>
      ListView(padding: const EdgeInsets.only(bottom: 16), children: [
        if (isDemo) DemoBanner(onRetry: onRetry),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(children: [
            Card(
                child: ListTile(
              title: Row(children: [
                Flexible(
                    child: Text(category,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 17))),
                if (isDemo)
                  const Padding(
                      padding: EdgeInsets.only(left: 6), child: DemoBadge()),
              ]),
              subtitle: Text(
                  '${isCustomer ? workerName : 'Customer'} • Status: ${statusLabel(status)}'),
              trailing: Text(pkr(price),
                  style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 17,
                      color: AppColors.primary)),
            )),
            const SizedBox(height: 14),
            if (onChat != null)
              OutlineButtonX(
                  label: 'Chat',
                  icon: Icons.chat_bubble_outline,
                  onPressed: onChat),
            const SizedBox(height: 10),
            if (!isCustomer && status == 'booked')
              PrimaryButton(
                  label: 'I am on the way',
                  onPressed: () => setStatus('on_the_way')),
            if (!isCustomer && status == 'on_the_way')
              PrimaryButton(
                  label: 'Start job',
                  onPressed: () => setStatus('in_progress')),
            if (!isCustomer && status == 'in_progress')
              PrimaryButton(
                  label: 'Mark job done',
                  onPressed: () => setStatus('done_by_worker')),
            if (isCustomer && status == 'booked')
              PrimaryButton(
                  label: 'Worker arrived / Job done',
                  onPressed: () => setStatus('done_by_worker')),
            if (isCustomer && status == 'done_by_worker')
              PrimaryButton(
                  label: 'Confirm completion',
                  onPressed: () async {
                    setStatus('completed');
                    if (mounted) {
                      context.push('/booking/${widget.bookingId}/review');
                    }
                  }),
            if (isCustomer && status == 'completed')
              PrimaryButton(
                  label: 'Write a review',
                  onPressed: () =>
                      context.push('/booking/${widget.bookingId}/review')),
            const SizedBox(height: 10),
            if (status == 'booked' || status == 'on_the_way')
              OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.danger),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text('Cancel this booking?'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text('Keep booking')),
                          FilledButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: const Text('Cancel booking')),
                        ],
                      ),
                    );
                    if (ok == true) setStatus('cancelled');
                  },
                  child: const Text('Cancel booking')),
          ]),
        ),
      ]);

  Widget _demoBooking({VoidCallback? onRetry}) => ListenableBuilder(
        listenable: DemoStore.instance,
        builder: (context, _) {
          final b = DemoStore.instance.bookingById(widget.bookingId) ??
              DemoStore.instance.bookings().first;
          return _bookingBody(
            category: b.category,
            workerName: b.workerName,
            price: b.price,
            status: b.status,
            isCustomer: true,
            isDemo: true,
            onRetry: onRetry,
            setStatus: (s) => DemoStore.instance.setBookingStatus(b.id, s),
            onChat: () => openChat(context,
                'demo_w_${b.workerName.split(' ').first.toLowerCase()}',
                otherName: b.workerName),
          );
        },
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/home'),
            title: const Text('Booking')),
        body: isDemoId(widget.bookingId) || !firebaseReady
            ? _demoBooking()
            : StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                key: ValueKey(_retry),
                stream: _db
                    .collection('bookings')
                    .doc(widget.bookingId)
                    .snapshots(),
                builder: (context, snap) {
                  if (snap.hasError) {
                    logLoadError('booking', snap.error!);
                    return _demoBooking(
                        onRetry: () => setState(() => _retry++));
                  }
                  if (!snap.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final m = snap.data!.data();
                  if (m == null) {
                    return FriendlyEmpty(
                      icon: Icons.event_busy,
                      title: 'Booking not found',
                      subtitle: 'View your requests.',
                      actionLabel: 'My requests',
                      onAction: () => context.go('/requests'),
                    );
                  }
                  final status = m['status'] as String? ?? 'booked';
                  final isCustomer = m['customerId'] == _uid;
                  final otherUid =
                      (isCustomer ? m['workerId'] : m['customerId']) as String?;
                  _otherUid = otherUid;
                  _category = m['category'] as String? ?? '';
                  return _bookingBody(
                    category: m['category'] as String? ?? 'Booking',
                    workerName: m['workerName'] as String? ?? 'Worker',
                    price: ((m['agreedPrice'] as num?) ?? 0).toInt(),
                    status: status,
                    isCustomer: isCustomer,
                    isDemo: false,
                    setStatus: _setStatus,
                    onChat: otherUid == null
                        ? null
                        : () => openChat(context, otherUid,
                            otherName: m['workerName'] as String? ?? '',
                            bookingId: widget.bookingId),
                  );
                },
              ),
      );
}

/// SCR-066/169 Write review after a completed booking.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key, required this.bookingId});
  final String bookingId;
  @override
  State<ReviewScreen> createState() => _ReviewState();
}

class _ReviewState extends State<ReviewScreen> {
  int _rating = 5;
  final _text = TextEditingController();
  bool _busy = false;

  Future<void> _submit() async {
    if (isDemoId(widget.bookingId)) {
      DemoStore.instance.addReview(widget.bookingId, _rating, _text.text);
      _snack(context, 'Thank you! Demo review saved.');
      context.go('/requests');
      return;
    }
    setState(() => _busy = true);
    try {
      final booking =
          await _db.collection('bookings').doc(widget.bookingId).get();
      final b = booking.data() ?? {};
      final me = await _db.collection('users').doc(_uid).get();
      await _db.collection('reviews').add({
        'bookingId': widget.bookingId,
        'workerId': b['workerId'],
        'customerId': _uid,
        'customerName': me.data()?['name'] ?? 'Customer',
        'rating': _rating,
        'text': _text.text.trim(),
        'hidden': false,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await _db
          .collection('bookings')
          .doc(widget.bookingId)
          .update({'reviewed': true});
      if (mounted) {
        _snack(context, 'Thank you for your review.');
        context.go('/requests');
      }
    } catch (e) {
      logLoadError('review', e);
      if (mounted) {
        _snack(context, 'Could not save the review. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/home'),
            title: const Text('Rate your worker')),
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(children: [
            if (isDemoId(widget.bookingId)) const DemoBadge(),
            const SizedBox(height: 8),
            const Text('How was the work?',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 1; i <= 5; i++)
                  IconButton(
                    iconSize: 40,
                    onPressed: () => setState(() => _rating = i),
                    icon: Icon(i <= _rating ? Icons.star : Icons.star_border,
                        color: AppColors.accent),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _text,
              maxLines: 4,
              maxLength: 500,
              decoration: const InputDecoration(
                  hintText: 'Write a few words about the work (optional)'),
            ),
            const Spacer(),
            PrimaryButton(
                label: 'Submit review', loading: _busy, onPressed: _submit),
          ]),
        ),
      );
}

/// SCR-088 Notification centre.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});
  @override
  State<NotificationsScreen> createState() => _NotificationsState();
}

class _NotificationsState extends State<NotificationsScreen> {
  bool _showDemo = false;
  int _retry = 0;

  Widget _demoList({VoidCallback? onRetry}) => ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          DemoBanner(onRetry: onRetry),
          const SizedBox(height: 8),
          for (final n in DemoStore.instance.notifications())
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Card(
                child: ListTile(
                  onTap: () => context.push('/requests'),
                  leading: const Icon(Icons.notifications_outlined,
                      color: AppColors.primary),
                  title: Row(children: [
                    Flexible(
                        child: Text(n.title,
                            style:
                                const TextStyle(fontWeight: FontWeight.w700))),
                    const Padding(
                        padding: EdgeInsets.only(left: 6), child: DemoBadge()),
                  ]),
                  subtitle: Text(n.body),
                ),
              ),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final me = _uid;
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/home'),
          title: const Text('Notifications')),
      body: _showDemo
          ? _demoList(
              onRetry: () => setState(() {
                    _showDemo = false;
                    _retry++;
                  }))
          : me == null
              ? FriendlyEmpty(
                  icon: Icons.notifications_none,
                  title: 'Sign in for notifications',
                  subtitle: 'Sign in to see notifications.',
                  actionLabel: 'Login',
                  onAction: () => context.go('/login'),
                  demoLabel: 'View demo notifications',
                  onDemo: () => setState(() => _showDemo = true),
                )
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey(_retry),
                  stream: _db
                      .collection('notifications')
                      .where('userId', isEqualTo: me)
                      .limit(50)
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('notifications', snap.error!);
                      return _demoList(onRetry: () => setState(() => _retry++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final docs = [...snap.data!.docs]..sort((a, b) {
                        DateTime at(Map<String, dynamic> m) =>
                            m['createdAt'] is Timestamp
                                ? (m['createdAt'] as Timestamp).toDate()
                                : DateTime.fromMillisecondsSinceEpoch(0);
                        return at(b.data()).compareTo(at(a.data()));
                      });
                    if (docs.isEmpty) {
                      return FriendlyEmpty(
                        icon: Icons.notifications_none,
                        title: 'No notifications yet',
                        subtitle:
                            'News about new offers and bookings will appear here.',
                        demoLabel: 'View demo notifications',
                        onDemo: () => setState(() => _showDemo = true),
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: docs.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, i) {
                        final n = docs[i].data();
                        final unread = n['read'] != true;
                        return Card(
                          child: ListTile(
                            onTap: () async {
                              if (unread) {
                                try {
                                  await docs[i].reference.update({
                                    'read': true,
                                    'readAt': FieldValue.serverTimestamp(),
                                  });
                                } catch (e) {
                                  logLoadError('mark notification read', e);
                                }
                              }
                              if (!context.mounted) return;
                              context.push(n['type'] == 'new_request'
                                  ? '/worker/requests'
                                  : n['bookingId'] != null
                                      ? '/booking/${n['bookingId']}'
                                      : n['chatId'] != null
                                          ? '/chat/${n['chatId']}'
                                          : n['requestId'] != null
                                              ? '/request/${n['requestId']}/offers'
                                              : '/requests');
                            },
                            leading: Icon(
                                unread
                                    ? Icons.notifications_active_outlined
                                    : Icons.notifications_outlined,
                                color: AppColors.primary),
                            title: Text(n['title'] as String? ?? 'Notification',
                                style: TextStyle(
                                    fontWeight: unread
                                        ? FontWeight.w800
                                        : FontWeight.w600)),
                            subtitle: Text(n['body'] as String? ?? ''),
                            trailing: unread
                                ? const Icon(Icons.circle,
                                    size: 10, color: AppColors.primary)
                                : null,
                          ),
                        );
                      },
                    );
                  },
                ),
    );
  }
}

/// SCR-021 All categories.
class AllCategoriesScreen extends ConsumerWidget {
  const AllCategoriesScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(categoriesProvider).valueOrNull ?? const [];
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/home'),
          title: const Text('All services')),
      body: GridView.count(
        crossAxisCount: 3,
        padding: const EdgeInsets.all(14),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.92,
        children: [
          for (final name in (live.isNotEmpty
              ? live
              : const [
                  'Electrician',
                  'Plumber',
                  'AC Repair',
                  'Mechanic',
                  'Painter',
                  'Carpenter',
                  'Cleaning',
                  'Tutor',
                  'Tailor',
                  'Cook',
                  'Gardener'
                ]))
            GestureDetector(
              onTap: () {
                ref.read(selectedCategoryProvider.notifier).state = name;
                context.push('/search');
              },
              child: Container(
                decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.border)),
                child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.handyman_outlined,
                          size: 34, color: AppColors.primary),
                      const SizedBox(height: 8),
                      Text(name,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ]),
              ),
            ),
        ],
      ),
    );
  }
}
