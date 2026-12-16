import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/data/journey_logic.dart';
import '../../core/data/notifications.dart';
import '../../core/data/providers.dart';
import '../../core/models/models.dart';
import '../../core/theme/app_colors.dart';
import '../../core/validation.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import '../home/home_screens.dart' show CustomerNav;

class RequestRepository {
  /// Approved + available workers this request should be shown to.
  /// Spark plan: no onRequestCreated Cloud Function can run, so the
  /// customer client computes the notified list itself (rules cap
  /// and validate it). A failed lookup returns just the targeted
  /// worker (if any) instead of blocking the request.
  Future<List<String>> eligibleWorkerIds(
      RequestDraft d, String customerId) async {
    try {
      // Category-only routing: approved + available workers in this
      // trade are notified, wherever they are. Distance/radius must
      // not silently drop a matching worker from notifiedWorkerIds.
      var query = FirebaseFirestore.instance
          .collection('workers')
          .where('status', isEqualTo: 'approved');
      final target = d.targetWorkerId;
      if (target == null || target.isEmpty) {
        query = query.where('mainTrade', isEqualTo: d.category);
      }
      final snap =
          await query.limit(200).get().timeout(const Duration(seconds: 8));
      return eligibleNotifiedWorkerIds(
        workers: snap.docs.map((doc) {
          final data = {...doc.data()};
          final base = data['base'];
          if (base is GeoPoint) {
            data['base'] = {'lat': base.latitude, 'lng': base.longitude};
          }
          return (id: doc.id, data: data);
        }),
        category: d.category,
        customerId: customerId,
        targetWorkerId: d.targetWorkerId,
        // No lat/lng: category is the only routing filter.
      );
    } catch (e) {
      logLoadError('eligible workers', e);
      final target = d.targetWorkerId;
      return (target != null && target.isNotEmpty && target != customerId)
          ? [target]
          : const [];
    }
  }

  /// Creates the request, notifies the eligible workers in-app and
  /// returns the request id. Push (FCM) needs Cloud Functions/Blaze;
  /// the worker's live Requests list + notification centre are the
  /// Spark-plan channel (SRS 9.4, FR-NOT-01).
  Future<String> create(RequestDraft d, int minGuide) async {
    final u = FirebaseAuth.instance.currentUser!;
    final notified = await eligibleWorkerIds(d, u.uid);
    final ref = await FirebaseFirestore.instance.collection('requests').add(
          requestDocShape(
            customerId: u.uid,
            category: d.category,
            subService: d.subService,
            description: d.description,
            location: d.location!.toMap(),
            geo: GeoPoint(d.location!.lat, d.location!.lng),
            proposedPrice: d.price,
            notifiedWorkerIds: notified,
            targetWorkerId: d.targetWorkerId,
            scheduledAt: d.scheduledAt,
            expiresAt: Timestamp.fromDate(
                DateTime.now().add(const Duration(minutes: 15))),
            createdAt: FieldValue.serverTimestamp(),
          ),
        );
    await sendNotifications(
      notified,
      type: 'new_request',
      title: 'New booking request',
      body: '${d.description} • ${pkr(d.price)}',
      requestId: ref.id,
    );
    // Admin must also see/know about the request: push backend
    // expands '__admins__' to accounts with an adminRole claim.
    sendPushBestEffort(
      const ['__admins__'],
      type: 'new_request',
      title: 'New booking request',
      body: '${d.category}: ${d.description} • ${pkr(d.price)}',
      requestId: ref.id,
    );
    return ref.id;
  }

  /// While the customer waits, add workers who became available
  /// after the request was posted (rules allow additions only) and
  /// notify just the newly added ones.
  Future<void> refreshNotifiedWorkers(String requestId) async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;
    try {
      final db = FirebaseFirestore.instance;
      final ref = db.collection('requests').doc(requestId);
      final snap = await ref.get();
      final r = snap.data();
      if (r == null || r['status'] != 'open' || r['customerId'] != u.uid) {
        return;
      }
      final existing = ((r['notifiedWorkerIds'] as List?) ?? const [])
          .map((e) => '$e')
          .toList();
      final geo = r['geo'];
      final draft = RequestDraft(
        category: r['category'] as String? ?? '',
        targetWorkerId: r['targetWorkerId'] as String?,
        location: geo is GeoPoint
            ? LocationPoint(lat: geo.latitude, lng: geo.longitude)
            : null,
      );
      final eligible = await eligibleWorkerIds(draft, u.uid);
      final added = eligible.where((id) => !existing.contains(id)).toList();
      if (added.isEmpty) return;
      final merged = [...existing, ...added].take(50).toList();
      await ref.update({
        'notifiedWorkerIds': merged,
        'notifiedCount': merged.length,
      });
      await sendNotifications(
        added,
        type: 'new_request',
        title: 'New booking request',
        body:
            '${r['description'] ?? ''} • ${pkr((r['proposedPrice'] as num?) ?? 0)}',
        requestId: requestId,
      );
    } catch (e) {
      logLoadError('refresh notified workers', e);
    }
  }
}

Widget _top(BuildContext c, int step, String label) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Step $step of 5 • $label',
            style:
                const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        StepBar(current: step, total: 5),
      ]),
    );

/// SCR-042 Create request: category and details
class CreateRequestScreen extends ConsumerStatefulWidget {
  const CreateRequestScreen({super.key});
  @override
  ConsumerState<CreateRequestScreen> createState() => _CreateState();
}

class _CreateState extends ConsumerState<CreateRequestScreen> {
  final _desc = TextEditingController();
  String _sub = 'General work';
  DateTime? _when;
  LocationPoint? _picked;
  bool _continuing = false;

  @override
  void initState() {
    super.initState();
    // Restore anything already entered: if this screen is rebuilt
    // (for example after returning from the location picker) the
    // description, sub-service, time and location must not reset.
    final draft = ref.read(requestDraftProvider);
    _desc.text = draft.description;
    if (_subs.contains(draft.subService)) _sub = draft.subService;
    _when = draft.scheduledAt;
    _picked = draft.location ?? ref.read(selectedLocationProvider);
    _desc.addListener(_saveDraft);
  }

  @override
  void dispose() {
    _desc.removeListener(_saveDraft);
    _desc.dispose();
    super.dispose();
  }

  void _saveDraft() {
    if (!mounted) return;
    ref.read(requestDraftProvider.notifier).state =
        ref.read(requestDraftProvider).copyWith(
              subService: _sub,
              description: _desc.text.trim(),
              location: _picked,
              scheduledAt: _when,
            );
  }

  Future<void> _chooseLocation() async {
    _saveDraft();
    // Await the picker's result instead of relying only on shared
    // state: the exact point the user confirmed is what Continue
    // submits, even if providers rebuild while the picker is open.
    final picked = await context
        .push<LocationPoint>('/location-picker?returnTo=/request/new');
    if (!mounted) return;
    final point = picked ?? ref.read(selectedLocationProvider);
    if (point != null) {
      setState(() => _picked = point);
      _saveDraft();
    }
  }

  Future<void> _continue(String cat, LocationPoint? loc) async {
    if (_continuing) return;
    if (loc == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Choose the job location to continue.')));
      await _chooseLocation();
      return;
    }
    final descErr = Validate.textError(_desc.text,
        label: 'the problem description', minLength: 5, maxLength: 500);
    if (descErr != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(descErr)));
      return;
    }
    if (_when != null && _when!.isBefore(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Choose a future date and time for the job.')));
      return;
    }
    _continuing = true;
    ref.read(requestDraftProvider.notifier).state =
        ref.read(requestDraftProvider).copyWith(
              category: cat,
              subService: _sub,
              description: _desc.text.trim(),
              location: loc,
              scheduledAt: _when,
            );
    try {
      await context.push('/request/price');
    } finally {
      // Back from the price step: allow Continue again. The guard
      // only stops a double tap pushing the price step twice.
      _continuing = false;
    }
  }

  static const _subs = [
    'General work',
    'Repair',
    'Installation',
    'Maintenance',
    'Urgent / today'
  ];
  @override
  Widget build(BuildContext context) {
    final rawCat = ref.watch(selectedCategoryProvider);
    final cat = rawCat == 'All' ? 'Electrician' : rawCat;
    final loc = _picked ?? ref.watch(selectedLocationProvider);
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/requests'),
          title: const Text('New request',
              style: TextStyle(fontWeight: FontWeight.w700))),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        _top(context, 1, 'Details'),
        Padding(
            padding: const EdgeInsets.all(16),
            child: Card(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side:
                        const BorderSide(color: AppColors.primary, width: 1.5)),
                child: ListTile(
                    title: Text(cat,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text(
                        'Negotiable price • guide Rs. 300 to Rs. 800'),
                    trailing: const Text('Change',
                        style: TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w600)),
                    onTap: () => context.push('/categories')))),
        const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text('What do you need?',
                style: TextStyle(fontWeight: FontWeight.w700))),
        Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final s in _subs)
                SelectChip(
                    label: s,
                    selected: _sub == s,
                    onTap: () => setState(() {
                          _sub = s;
                          _saveDraft();
                        })),
            ])),
        const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text('Describe the problem',
                style: TextStyle(fontWeight: FontWeight.w700))),
        Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
                controller: _desc,
                maxLines: 4,
                maxLength: 500,
                decoration: const InputDecoration(
                    hintText: 'Mention brand, size and when it started'))),
        ListTile(
          leading: const Icon(Icons.place_outlined, color: AppColors.primary),
          title: Text(
              loc?.address.isNotEmpty == true
                  ? loc!.address
                  : 'Choose job location',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          trailing: const Text('Change',
              style: TextStyle(
                  color: AppColors.primary, fontWeight: FontWeight.w600)),
          onTap: _chooseLocation,
        ),
        ListTile(
          leading:
              const Icon(Icons.schedule_outlined, color: AppColors.primary),
          title: Text(
              _when == null
                  ? 'When do you need it? (optional)'
                  : 'Scheduled: ${_when!.day}/${_when!.month}/${_when!.year} ${_when!.hour}:${_when!.minute.toString().padLeft(2, '0')}',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          trailing: const Text('Choose',
              style: TextStyle(
                  color: AppColors.primary, fontWeight: FontWeight.w600)),
          onTap: () async {
            final date = await showDatePicker(
                context: context,
                firstDate: DateTime.now(),
                lastDate: DateTime.now().add(const Duration(days: 30)),
                initialDate: DateTime.now());
            if (date == null || !context.mounted) return;
            final time = await showTimePicker(
                context: context, initialTime: TimeOfDay.now());
            if (time == null) return;
            setState(() => _when = DateTime(
                date.year, date.month, date.day, time.hour, time.minute));
            _saveDraft();
          },
        ),
      ]),
      bottomNavigationBar: BottomBarButton(
          child: PrimaryButton(
              label: 'Continue',
              trailing: Icons.arrow_forward,
              onPressed: () => _continue(cat, loc))),
    );
  }
}

/// SCR-046 Propose price
class PriceScreen extends ConsumerStatefulWidget {
  const PriceScreen({super.key});
  @override
  ConsumerState<PriceScreen> createState() => _PriceState();
}

class _PriceState extends ConsumerState<PriceScreen> {
  int _price = 400;
  bool _busy = false;
  static const min = 300, max = 800;
  Future<void> _submit() async {
    if (_busy) return;
    var draft = ref.read(requestDraftProvider);
    // The location confirmed in the picker is also kept in shared
    // state; never submit (or bounce back) without it.
    if (draft.location == null) {
      final loc = ref.read(selectedLocationProvider);
      if (loc != null) {
        draft = draft.copyWith(location: loc);
        ref.read(requestDraftProvider.notifier).state = draft;
      }
    }
    if (draft.location == null || draft.description.trim().length < 5) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Add the job location and description, then send again.')));
      final picked = await context
          .push<LocationPoint>('/location-picker?returnTo=/request/price');
      if (!mounted) return;
      final point = picked ?? ref.read(selectedLocationProvider);
      if (point != null) {
        ref.read(requestDraftProvider.notifier).state =
            ref.read(requestDraftProvider).copyWith(location: point);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Location saved. Tap Send request to finish.')));
      }
      return;
    }
    setState(() => _busy = true);
    try {
      final id =
          await RequestRepository().create(draft.copyWith(price: _price), min);
      if (mounted) context.go('/request/waiting/$id');
    } catch (e) {
      logLoadError('create request', e);
      if (mounted) {
        // Stay on this step with everything filled in, so sending
        // again is one tap. Nothing is posted until the server
        // accepts the request.
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('Request could not be sent. Check your connection and '
                    'tap Send request again. ${describeLoadError(e)}')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/requests'),
            title: const Text('New request',
                style: TextStyle(fontWeight: FontWeight.w700))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          _top(context, 4, 'Your price'),
          const SizedBox(height: 16),
          const Center(
              child: Text('What price do you offer?',
                  style: TextStyle(fontWeight: FontWeight.w600))),
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            IconButton.outlined(
                onPressed: () =>
                    setState(() => _price = (_price - 50).clamp(100, 5000)),
                icon: const Icon(Icons.remove)),
            Text(pkr(_price),
                style: const TextStyle(
                    fontSize: 44,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary)),
            IconButton.outlined(
                onPressed: () => setState(() => _price += 50),
                icon: const Icon(Icons.add)),
          ]),
          const SizedBox(height: 24),
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Price guide for this service',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 14),
                        LinearProgressIndicator(
                            value: ((_price - min) / (max - min))
                                .clamp(0, 1)
                                .toDouble(),
                            minHeight: 8,
                            borderRadius: BorderRadius.circular(4),
                            color: AppColors.primary,
                            backgroundColor: AppColors.tint),
                        const SizedBox(height: 6),
                        Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [Text(pkr(min)), Text(pkr(max))]),
                      ]))),
          if (_price < min)
            const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                    'This is below the usual minimum. You may get fewer offers.',
                    style: TextStyle(
                        color: AppColors.warning,
                        fontWeight: FontWeight.w600))),
          const SizedBox(height: 12),
          const Text(
              'Workers can accept your price or send a counter-offer. The request expires in 15 minutes if nobody accepts.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
        ]),
        bottomNavigationBar: BottomBarButton(
            child: PrimaryButton(
                label: 'Send request', loading: _busy, onPressed: _submit)),
      );
}

/// SCR-049 Request sent: waiting for offers (live counter from Firestore)
class WaitingScreen extends StatefulWidget {
  const WaitingScreen({super.key, required this.requestId});
  final String requestId;
  @override
  State<WaitingScreen> createState() => _WaitingState();
}

class _WaitingState extends State<WaitingScreen> {
  int _refresh = 0;

  /// 1-second ticker so the 15-minute expiry countdown actually
  /// counts down. The remaining time is always computed from the
  /// stored deadline ([_deadline], the request's expiresAt), never
  /// decremented, so it stays correct after pauses or rebuilds.
  Timer? _ticker;
  DateTime _now = DateTime.now();
  DateTime? _deadline;

  @override
  void initState() {
    super.initState();
    // Workers who switched Available on after posting join the
    // notified list while the customer waits here.
    RequestRepository().refreshNotifiedWorkers(widget.requestId);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      final deadline = _deadline;
      if (deadline != null && !_now.isBefore(deadline)) {
        _ticker?.cancel();
        _ticker = null;
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _ticker = null;
    super.dispose();
  }

  Future<void> _editRequest(BuildContext context, Map<String, dynamic> m,
      {bool fareOnly = false}) async {
    final price = TextEditingController(
        text: '${((m['proposedPrice'] as num?) ?? 0).toInt()}');
    final desc = TextEditingController(text: '${m['description'] ?? ''}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(fareOnly ? 'Change fare' : 'Edit request'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (!fareOnly) ...[
            TextField(
                controller: desc,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Description')),
            const SizedBox(height: 12),
          ],
          TextField(
              controller: price,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Your price (Rs.)')),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final value = int.tryParse(price.text.trim()) ?? 0;
    if (value < 100 ||
        value > 5000 ||
        (!fareOnly && desc.text.trim().length < 10)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Enter a price from Rs. 100 to Rs. 5,000 and a clear description.')));
      return;
    }
    try {
      await FirebaseFirestore.instance
          .collection('requests')
          .doc(widget.requestId)
          .update({
        'proposedPrice': value,
        if (!fareOnly) 'description': desc.text.trim(),
      });
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Request updated.')));
      }
    } catch (e) {
      logLoadError('edit request', e);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('Request could not be updated yet. Please try again.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/requests'),
            title: const Text('Request')),
        body: SafeArea(
          child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            key: ValueKey(_refresh),
            stream: FirebaseFirestore.instance
                .collection('requests')
                .doc(widget.requestId)
                .snapshots(),
            builder: (context, snap) {
              if (snap.hasError) {
                logLoadError('waiting', snap.error!);
                return FriendlyEmpty(
                  icon: Icons.cloud_off_outlined,
                  title: 'Request could not be loaded',
                  subtitle: 'Check your connection and load it again. '
                      '${describeLoadError(snap.error!)}',
                  actionLabel: 'Load again',
                  onAction: () => setState(() => _refresh++),
                );
              }
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final m = snap.data!.data() ?? const <String, dynamic>{};
              if (m.isEmpty) {
                return FriendlyEmpty(
                  icon: Icons.assignment_outlined,
                  title: 'Request not found',
                  subtitle: 'This request is no longer available. Post a new '
                      'request and workers can send you offers.',
                  actionLabel: 'Post a request',
                  onAction: () => context.push('/request/new'),
                );
              }
              final offers = ((m['offerCount'] as num?) ?? 0).toInt();
              final notified = ((m['notifiedCount'] as num?) ?? 0).toInt();
              final exp = (m['expiresAt'] as Timestamp?)?.toDate();
              _deadline = exp;
              final left = exp == null ? Duration.zero : exp.difference(_now);
              final expired = exp != null && left.isNegative;
              return Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(children: [
                    const Spacer(),
                    Container(
                        width: 150,
                        height: 150,
                        decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppColors.primary.withValues(alpha: .14)),
                        child: Center(
                            child: Container(
                                width: 96,
                                height: 96,
                                decoration: const BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: AppColors.primary),
                                child: Center(
                                    child: Text(
                                        left.isNegative
                                            ? '0:00'
                                            : '${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}',
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 22,
                                            fontWeight: FontWeight.w700)))))),
                    const SizedBox(height: 20),
                    Text(expired ? 'Request expired' : 'Looking for workers',
                        style: const TextStyle(
                            fontSize: 22, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(
                        expired
                            ? 'No worker accepted in time. Post the '
                                'request again and workers in this trade '
                                'will be notified.'
                            : notified > 0
                                ? '$notified ${notified == 1 ? 'worker' : 'workers'} in this trade ${notified == 1 ? 'was' : 'were'} notified. Offers appear here live.'
                                : 'No available workers for this trade yet. '
                                    'Your request stays open and workers who '
                                    'come online will be notified.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.textSecondary)),
                    const SizedBox(height: 18),
                    Card(
                        child: ListTile(
                            title: Text('${m['category'] ?? ''}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                            subtitle: Text(
                                '${pkr((m['proposedPrice'] as num?) ?? 0)} • ${m['description'] ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            trailing: Chip(
                                label: Text('$offers offers'),
                                backgroundColor: AppColors.tint))),
                    const Spacer(),
                    PrimaryButton(
                        label: 'View offers',
                        onPressed: () => context
                            .push('/request/${widget.requestId}/offers')),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(
                          child: OutlineButtonX(
                              label: 'Change fare',
                              onPressed: expired
                                  ? null
                                  : () => _editRequest(context, m,
                                      fareOnly: true))),
                      const SizedBox(width: 10),
                      Expanded(
                          child: OutlineButtonX(
                              label: 'Edit request',
                              onPressed: expired
                                  ? null
                                  : () => _editRequest(context, m))),
                    ]),
                    const SizedBox(height: 10),
                    OutlineButtonX(
                        label: 'Cancel request',
                        onPressed: () async {
                          try {
                            await FirebaseFirestore.instance
                                .collection('requests')
                                .doc(widget.requestId)
                                .update({'status': 'cancelled'});
                          } catch (e) {
                            logLoadError('cancel request', e);
                          }
                          if (context.mounted) context.go('/home');
                        }),
                  ]));
            },
          ),
        ),
      );
}

class MyRequestsScreen extends StatefulWidget {
  const MyRequestsScreen({super.key});

  @override
  State<MyRequestsScreen> createState() => _MyRequestsScreenState();
}

class _MyRequestsScreenState extends State<MyRequestsScreen> {
  static const _tabs = ['Open', 'Offers', 'Booked', 'Done'];
  int _selectedTab = 0;
  int _refresh = 0;

  bool _matchesTab(Map<String, dynamic> request) {
    final status = (request['status'] as String? ?? 'open').toLowerCase();
    final offers = (request['offerCount'] as num?)?.toInt() ?? 0;
    switch (_selectedTab) {
      case 1:
        // Only still-open requests with offers: once booked/done, a
        // request leaves the Offers tab for good (v5.1.7).
        return const {'open', 'offered', 'offers', 'pending', 'waiting'}
                .contains(status) &&
            (offers > 0 || status == 'offered' || status == 'offers');
      case 2:
        return const {'booked', 'accepted', 'confirmed', 'in_progress'}
            .contains(status);
      case 3:
        return const {'completed', 'done', 'cancelled', 'expired'}
            .contains(status);
      default:
        return const {'open', 'pending', 'waiting'}.contains(status) &&
            offers == 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = firebaseReady ? FirebaseAuth.instance.currentUser?.uid : null;
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/requests'),
          title: const Text('My requests')),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: List.generate(_tabs.length, (index) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(_tabs[index]),
                    selected: _selectedTab == index,
                    onSelected: (_) => setState(() => _selectedTab = index),
                  ),
                );
              }),
            ),
          ),
          Expanded(
            child: uid == null
                ? FriendlyEmpty(
                    icon: Icons.lock_outline,
                    title: 'Sign in to view your requests',
                    subtitle: 'Your requests, offers and bookings appear here '
                        'after you sign in.',
                    actionLabel: 'Sign in',
                    onAction: () => context.go('/login'),
                  )
                : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    key: ValueKey(_refresh),
                    stream: FirebaseFirestore.instance
                        .collection('requests')
                        .where('customerId', isEqualTo: uid)
                        .snapshots(),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        logLoadError('my requests', snapshot.error!);
                        return FriendlyEmpty(
                          icon: Icons.cloud_off_outlined,
                          title: 'Requests could not be loaded',
                          subtitle:
                              'Check your connection and load them again. '
                              '${describeLoadError(snapshot.error!)}',
                          actionLabel: 'Load again',
                          onAction: () => setState(() => _refresh++),
                        );
                      }
                      if (!snapshot.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final requests = snapshot.data!.docs
                          .where((doc) => _matchesTab(doc.data()))
                          .toList()
                        ..sort((a, b) {
                          DateTime createdAt(
                            QueryDocumentSnapshot<Map<String, dynamic>> doc,
                          ) {
                            final value = doc.data()['createdAt'];
                            return value is Timestamp
                                ? value.toDate()
                                : DateTime.fromMillisecondsSinceEpoch(0);
                          }

                          return createdAt(b).compareTo(createdAt(a));
                        });
                      if (requests.isEmpty) {
                        return FriendlyEmpty(
                          icon: Icons.inbox_outlined,
                          title:
                              'No ${_tabs[_selectedTab].toLowerCase()} requests yet',
                          subtitle: _selectedTab == 0
                              ? 'Post a request and workers in that trade '
                                  'can send you offers.'
                              : 'Requests will appear here as they move '
                                  'through this stage.',
                          actionLabel:
                              _selectedTab == 0 ? 'Create a request' : null,
                          onAction: _selectedTab == 0
                              ? () => context.push('/request/new')
                              : null,
                        );
                      }
                      return ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: requests.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final doc = requests[index];
                          final request = doc.data();
                          final category = request['category'] as String? ??
                              request['subService'] as String? ??
                              'Service request';
                          final description =
                              request['description'] as String? ?? '';
                          final price =
                              (request['proposedPrice'] as num?)?.toInt() ?? 0;
                          final offers =
                              (request['offerCount'] as num?)?.toInt() ?? 0;
                          final bookingId = request['bookingId'] as String?;
                          return Card(
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 8),
                              title: Text(category,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (description.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(description,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis),
                                  ],
                                  const SizedBox(height: 6),
                                  Text(
                                    '${pkr(price)}  •  $offers ${offers == 1 ? 'offer' : 'offers'}',
                                    style: const TextStyle(
                                        color: AppColors.textSecondary),
                                  ),
                                ],
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () {
                                if (bookingId != null) {
                                  context.push('/booking/$bookingId');
                                } else if (offers > 0) {
                                  context.push('/request/${doc.id}/offers');
                                } else {
                                  context.push('/request/waiting/${doc.id}');
                                }
                              },
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
      bottomNavigationBar: const CustomerNav(index: 2),
    );
  }
}
