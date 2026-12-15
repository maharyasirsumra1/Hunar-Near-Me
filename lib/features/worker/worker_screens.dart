import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/data/categories.dart';
import '../../core/data/journey_logic.dart'
    show feeStatusInfo, offerDocShape, statusLabel, tradeMatchesCategory;
import '../../core/data/notifications.dart';
import '../../core/data/providers.dart' show firebaseReady;
import '../../core/theme/app_colors.dart';
import '../../core/validation.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import '../chat/chat_screens.dart' show openChat;
import '../home/app_nav.dart' show WorkerNav;
import '../profile/local_profile.dart';

FirebaseFirestore get _db => FirebaseFirestore.instance;
String? get _uid =>
    firebaseReady ? FirebaseAuth.instance.currentUser?.uid : null;

void _snack(BuildContext c, String m) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

/// SCR-112 Worker dashboard: availability, application/fee status, earnings.
class WorkerDashboardScreen extends StatelessWidget {
  const WorkerDashboardScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final me = _uid;
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/worker'),
          title: const Text('Worker dashboard')),
      body: me == null
          ? Center(
              child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('Sign in as a worker to see your dashboard.',
                    textAlign: TextAlign.center),
                const SizedBox(height: 16),
                SizedBox(
                    width: 220,
                    child: PrimaryButton(
                        label: 'Login', onPressed: () => context.go('/login'))),
              ]),
            ))
          : StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: _db.collection('workers').doc(me).snapshots(),
              builder: (context, snap) {
                if (snap.hasError) {
                  logLoadError('worker dashboard', snap.error!);
                }
                if (!snap.hasData && !snap.hasError) {
                  return const Center(child: CircularProgressIndicator());
                }
                final m = snap.data?.data();
                if (m == null) {
                  // No worker profile yet: clean empty state with the
                  // real next step.
                  return FriendlyEmpty(
                    icon: Icons.handyman_outlined,
                    title: 'No worker profile yet',
                    subtitle: 'Create your worker profile, submit it for admin '
                        'review, and new requests for your trade will '
                        'appear here.',
                    actionLabel: 'Create worker profile',
                    onAction: () => context.push('/worker/profile'),
                  );
                }
                final status = m['status'] as String? ?? 'draft';
                final fee = feeStatusInfo(m);
                return ListView(padding: const EdgeInsets.all(16), children: [
                  Card(
                      child: ListTile(
                    leading: ProfileAvatar(
                        name: m['displayName'] as String? ?? 'Worker',
                        radius: 24),
                    title: Text(m['displayName'] as String? ?? 'Worker',
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 17)),
                    subtitle: Text(
                        'Worker • ${m['mainTrade'] ?? ''} • ${m['areaLabel'] ?? ''}\n'
                        'Application: ${statusLabel(status)} • Fee: ${fee.label}'
                        '${status == 'approved' && fee.needsOverride ? '\nApproved before fee verification — the fee is still ${fee.label.toLowerCase()}.' : ''}'),
                    isThreeLine: true,
                  )),
                  const SizedBox(height: 10),
                  Card(
                      child: SwitchListTile(
                    title: const Text('Available for work'),
                    subtitle: Text(status == 'approved'
                        ? 'Customers can see you in search when this is on.'
                        : 'You appear in search after approval.'),
                    value: m['available'] == true,
                    onChanged: (v) async {
                      if (v && status != 'approved') {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'Admin approval comes first; then Available '
                                    'can be turned on. Submit your profile.')));
                        return;
                      }
                      try {
                        await _db
                            .collection('workers')
                            .doc(me)
                            .update({'available': v});
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text('Could not change availability.'
                                  '')));
                        }
                      }
                    },
                  )),
                  const SizedBox(height: 10),
                  StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: _db
                        .collection('bookings')
                        .where('workerId', isEqualTo: me)
                        .where('status', isEqualTo: 'completed')
                        .snapshots(),
                    builder: (context, bs) {
                      if (bs.hasError) logLoadError('earnings', bs.error!);
                      final docs = bs.data?.docs ?? [];
                      final total = docs.fold<num>(
                          0,
                          (s, d) =>
                              s + ((d.data()['agreedPrice'] as num?) ?? 0));
                      return Card(
                          child: ListTile(
                        leading: const Icon(Icons.payments_outlined,
                            color: AppColors.primary),
                        title: Text('Earnings: ${pkr(total)}',
                            style:
                                const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(
                            '${docs.length} completed ${docs.length == 1 ? 'job' : 'jobs'}'),
                      ));
                    },
                  ),
                  const SizedBox(height: 14),
                  PrimaryButton(
                      label: 'Edit profile, services and fee',
                      onPressed: () => context.push('/worker/profile')),
                  const SizedBox(height: 10),
                  OutlineButtonX(
                      label: 'New requests near me',
                      icon: Icons.inbox_outlined,
                      onPressed: () => context.go('/worker/requests')),
                  const SizedBox(height: 10),
                  OutlineButtonX(
                      label: 'My jobs',
                      icon: Icons.work_outline,
                      onPressed: () => context.go('/worker/jobs')),
                  const SizedBox(height: 10),
                  OutlineButtonX(
                      label: 'Customer view',
                      icon: Icons.home_outlined,
                      onPressed: () {
                        LocalProfile.instance.setActiveMode('customer');
                        context.go('/home');
                      }),
                ]);
              },
            ),
      bottomNavigationBar: const WorkerNav(index: 0),
    );
  }
}

/// SCR-092..110 Worker onboarding/profile/services/fee in one working form.
/// The worker document never stores phone, CNIC or payment evidence: it is
/// publicly readable once approved. Fee proof references go to feePayments.
class WorkerProfileEditScreen extends StatefulWidget {
  const WorkerProfileEditScreen({super.key});
  @override
  State<WorkerProfileEditScreen> createState() => _WorkerProfileEditState();
}

class _WorkerProfileEditState extends State<WorkerProfileEditScreen> {
  final _name = TextEditingController();
  final _bio = TextEditingController();
  final _area = TextEditingController();
  final _fee = TextEditingController();
  final _radius = TextEditingController();
  final _experience = TextEditingController();
  final _services = TextEditingController();
  final _payRef = TextEditingController();
  String? _trade;
  String _payMethod = 'EasyPaisa';
  String _status = 'draft';
  String _feeStatus = 'unpaid';
  bool _loaded = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final me = _uid;
    if (me == null) {
      if (mounted) setState(() => _loaded = true);
      return;
    }
    try {
      final d = await _db.collection('workers').doc(me).get();
      final m = d.data() ?? {};
      if (!mounted) return;
      setState(() {
        _name.text = m['displayName'] as String? ?? '';
        _bio.text = m['bio'] as String? ?? '';
        _area.text = m['areaLabel'] as String? ?? '';
        _fee.text = '${(m['baseFee'] as num?) ?? ''}';
        _radius.text = '${(m['radiusKm'] as num?) ?? 10}';
        _experience.text = '${(m['experienceYears'] as num?) ?? ''}';
        _trade = m['mainTrade'] as String?;
        _status = m['status'] as String? ?? 'draft';
        _feeStatus = m['feeStatus'] as String? ?? 'unpaid';
        final services = (m['services'] as List?) ?? const [];
        _services.text = services
            .whereType<Map>()
            .map((s) => '${s['name']}: ${s['price']}')
            .join('\n');
        _loaded = true;
      });
    } catch (e) {
      logLoadError('worker profile load', e);
      if (mounted) setState(() => _loaded = true);
    }
  }

  List<Map<String, dynamic>> _parseServices() {
    final out = <Map<String, dynamic>>[];
    for (final line in _services.text.split('\n')) {
      final parts = line.split(':');
      if (parts.length == 2) {
        final price = int.tryParse(parts[1].trim());
        if (parts[0].trim().isNotEmpty && price != null) {
          out.add({'name': parts[0].trim(), 'price': price});
        }
      }
    }
    return out;
  }

  Future<void> _save({bool submit = false}) async {
    final me = _uid;
    if (me == null) return;
    final nameErr = Validate.nameError(_name.text);
    if (nameErr != null) {
      _snack(context, nameErr);
      return;
    }
    if (_trade == null) {
      _snack(context, 'Select your main profession.');
      return;
    }
    final areaErr = Validate.textError(_area.text,
        label: 'your base area', minLength: 3, maxLength: 120);
    if (areaErr != null) {
      _snack(context, areaErr);
      return;
    }
    if (_fee.text.trim().isNotEmpty) {
      final feeErr = Validate.priceError(_fee.text, label: 'base fee');
      if (feeErr != null) {
        _snack(context, feeErr);
        return;
      }
    }
    final radiusErr = Validate.wholeNumberError(_radius.text,
        min: 1, max: 100, label: 'Service radius (km)');
    if (radiusErr != null) {
      _snack(context, radiusErr);
      return;
    }
    if (_experience.text.trim().isNotEmpty) {
      final expErr = Validate.wholeNumberError(_experience.text,
          min: 0, max: 60, label: 'Years of experience');
      if (expErr != null) {
        _snack(context, expErr);
        return;
      }
    }
    if (_bio.text.trim().length > 500) {
      _snack(context, 'About your work is too long (500 characters max).');
      return;
    }
    // Every service line must be "Name: price" with a real price;
    // a malformed line is an error, never silently dropped.
    for (final line in _services.text.split('\n')) {
      if (line.trim().isEmpty) continue;
      final parts = line.split(':');
      if (parts.length != 2 ||
          parts[0].trim().length < 2 ||
          Validate.priceError(parts[1], label: 'service price') != null) {
        _snack(context,
            'Each service line must look like "Fan repair: 500". Fix: $line');
        return;
      }
    }
    if (submit) {
      // Approval gate: at least one verified contact — e-mail OR mobile
      // (dual verification). The FR-FEE-06 fee gate is unchanged and
      // still enforced by rules / admin review.
      final user = FirebaseAuth.instance.currentUser;
      var contactVerified =
          user?.phoneNumber != null || (user?.emailVerified ?? false);
      if (!contactVerified) {
        try {
          final doc = await _db.collection('users').doc(me).get();
          contactVerified = doc.data()?['emailVerified'] == true ||
              doc.data()?['phoneVerified'] == true ||
              doc.data()?['emailOtpVerified'] == true;
        } catch (_) {}
      }
      if (!contactVerified) {
        if (mounted) {
          _snack(
              context,
              'Verify your e-mail or mobile number first (Profile), '
              'then submit for review.');
        }
        return;
      }
    }
    setState(() => _busy = true);
    try {
      final ref = _db.collection('workers').doc(me);
      final exists = (await ref.get()).exists;
      final data = <String, dynamic>{
        'displayName': _name.text.trim(),
        'mainTrade': _trade,
        'bio': _bio.text.trim(),
        'areaLabel': _area.text.trim(),
        'baseFee': int.tryParse(_fee.text.trim()) ?? 0,
        'radiusKm': double.tryParse(_radius.text.trim()) ?? 10,
        'experienceYears': int.tryParse(_experience.text.trim()) ?? 0,
        'services': _parseServices(),
        // This worker's own synced photo on their listing only;
        // '' when they have none (initials avatar shows instead).
        'photoData': LocalProfile.instance.photoDataFor(me) ?? '',
        'photoUrl': LocalProfile.instance.photoBelongsTo(me)
            ? (LocalProfile.instance.photoUrl ?? '')
            : '',
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (!exists) {
        data.addAll({
          'status': 'draft',
          'available': false,
          'ratingAvg': 0,
          'reviewCount': 0,
          'feeStatus': 'unpaid',
          'createdAt': FieldValue.serverTimestamp(),
        });
      } else if (submit && _status != 'approved') {
        data['status'] = 'under_review';
      }
      await ref.set(data, SetOptions(merge: true));
      if (!exists && submit) {
        // Rules only allow creating as draft; move to review in a
        // second write so first-time submit reaches the admin queue.
        await ref.update({'status': 'under_review'});
      }
      if (mounted) {
        setState(() {
          if (submit && _status != 'approved') _status = 'under_review';
        });
        _snack(context,
            submit ? 'Sent for admin review.' : 'Worker profile saved.');
      }
    } catch (e) {
      if (mounted) {
        _snack(context,
            'Could not save your profile. Check the server setup.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitFee() async {
    final me = _uid;
    if (_feeStatus == 'verified') {
      _snack(context, 'Your registration fee is already paid.');
      return;
    }
    if (_feeStatus == 'pending') {
      _snack(context,
          'Your fee payment is already sent and waiting for verification.');
      return;
    }
    final refErr = Validate.referenceError(_payRef.text);
    if (me == null || refErr != null) {
      _snack(context, refErr ?? 'Sign in again to send the fee payment.');
      return;
    }
    // The fee write merges into the worker document; without a saved
    // profile first it would create a broken partial document (and
    // the rules refuse it), so ask for the profile first.
    final profileExists =
        (await _db.collection('workers').doc(me).get()).exists;
    if (!profileExists) {
      if (mounted) {
        _snack(context,
            'Save your worker profile first, then send the fee payment.');
      }
      return;
    }
    setState(() => _busy = true);
    try {
      final settings = await _db.collection('settings').doc('fees').get();
      final amount = (settings.data()?['registrationFee'] as num?) ?? 500;
      await _db.collection('feePayments').add({
        'workerId': me,
        'workerName': _name.text.trim(),
        'method': _payMethod,
        'reference': _payRef.text.trim(),
        'amount': amount,
        'status': 'pending',
        'createdAt': FieldValue.serverTimestamp(),
      });
      await _db
          .collection('workers')
          .doc(me)
          .set({'feeStatus': 'pending'}, SetOptions(merge: true));
      if (mounted) {
        setState(() => _feeStatus = 'pending');
        _snack(context, 'Fee payment sent for admin verification.');
      }
    } catch (e) {
      if (mounted) {
        _snack(context, 'Could not send the fee payment.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/worker'),
            title: const Text('Worker profile')),
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.all(16), children: [
                Card(
                    child: ListTile(
                  leading: const Icon(Icons.badge_outlined,
                      color: AppColors.primary),
                  title: Text('Worker • Application: ${statusLabel(_status)}'),
                  subtitle: Text('Registration fee: ${feeStatusInfo({
                        'feeStatus': _feeStatus
                      }).label}'),
                )),
                const SizedBox(height: 14),
                OutlineButtonX(
                    label: 'Add / change profile photo',
                    icon: Icons.photo_camera_outlined,
                    onPressed: () => context.push('/edit-profile')),
                const SizedBox(height: 10),
                AppField(
                    controller: _name,
                    hint: 'Display name',
                    icon: Icons.person_outline),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _trade,
                  decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.work_outline),
                      hintText: 'Main profession'),
                  items: [
                    for (final c
                        in fallbackCategories.where((c) => c.name != 'More'))
                      DropdownMenuItem(value: c.name, child: Text(c.name))
                  ],
                  onChanged: (v) => setState(() => _trade = v),
                ),
                const SizedBox(height: 10),
                AppField(
                    controller: _area,
                    hint: 'Base area, e.g. Johar Town, Lahore',
                    icon: Icons.place_outlined),
                const SizedBox(height: 10),
                OutlineButtonX(
                    label: 'Set base point on map',
                    icon: Icons.map_outlined,
                    onPressed: () => context.push(
                        '/location-picker?returnTo=/worker/profile&purpose=workerBase')),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                      child: AppField(
                          controller: _fee,
                          hint: 'Base fee Rs.',
                          keyboard: TextInputType.number)),
                  const SizedBox(width: 10),
                  Expanded(
                      child: AppField(
                          controller: _radius,
                          hint: 'Radius km',
                          keyboard: TextInputType.number)),
                ]),
                const SizedBox(height: 10),
                AppField(
                    controller: _experience,
                    hint: 'Years of experience',
                    keyboard: TextInputType.number),
                const SizedBox(height: 10),
                AppField(
                    controller: _bio, hint: 'About your work', maxLines: 3),
                const SizedBox(height: 10),
                const Text(
                    'Services and prices (one per line, e.g. Fan repair: 500)',
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                const SizedBox(height: 6),
                AppField(
                    controller: _services,
                    hint: 'Fan repair: 500',
                    maxLines: 4),
                const SizedBox(height: 16),
                PrimaryButton(
                    label: 'Save profile', loading: _busy, onPressed: _save),
                const SizedBox(height: 10),
                if (_status != 'approved' && _status != 'under_review')
                  OutlineButtonX(
                      label: 'Submit for admin review',
                      icon: Icons.send_outlined,
                      onPressed: () => _save(submit: true)),
                const Divider(height: 36),
                const Text('Registration fee',
                    style:
                        TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 6),
                const Text(
                    'Pay the registration fee to the merchant account shown by admin, then send the transfer reference here. The admin sees your fee status (Paid, Pending or Unpaid) and verifies it against the statement. Approval is the admin decision and is not blocked by the fee: submit your profile, send the fee, and once approved you can switch Available on.',
                    style: TextStyle(
                        color: AppColors.textSecondary, fontSize: 13)),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _payMethod,
                  decoration: const InputDecoration(labelText: 'Paid by'),
                  items: const [
                    DropdownMenuItem(
                        value: 'EasyPaisa', child: Text('EasyPaisa')),
                    DropdownMenuItem(
                        value: 'JazzCash', child: Text('JazzCash')),
                    DropdownMenuItem(
                        value: 'Bank', child: Text('Bank transfer')),
                  ],
                  onChanged: (v) =>
                      setState(() => _payMethod = v ?? 'EasyPaisa'),
                ),
                const SizedBox(height: 10),
                AppField(controller: _payRef, hint: 'Transfer reference / TID'),
                const SizedBox(height: 10),
                PrimaryButton(
                    label: 'Send fee payment for verification',
                    loading: _busy,
                    onPressed: _submitFee),
                const SizedBox(height: 24),
              ]),
      );
}

/// SCR-114/115 Open requests matching my trade; make an offer.
class WorkerRequestsScreen extends StatefulWidget {
  const WorkerRequestsScreen({super.key});
  @override
  State<WorkerRequestsScreen> createState() => _WorkerRequestsState();
}

class _WorkerRequestsState extends State<WorkerRequestsScreen> {
  /// Real requests decided in this session (offer sent / declined):
  /// hidden immediately, restored if the backend write fails.
  final Set<String> _hidden = {};

  @override
  void initState() {
    super.initState();
    _markRequestNotificationsRead();
  }

  /// Opening Requests clears the bottom-nav new-request badge.
  Future<void> _markRequestNotificationsRead() async {
    final me = _uid;
    if (me == null) return;
    try {
      final snap = await _db
          .collection('notifications')
          .where('userId', isEqualTo: me)
          .limit(50)
          .get();
      final batch = _db.batch();
      var dirty = false;
      for (final d in snap.docs) {
        final n = d.data();
        if (n['read'] != true &&
            (n['type'] == 'new_request' || n['type'] == 'offer_countered')) {
          batch.update(d.reference, {
            'read': true,
            'readAt': FieldValue.serverTimestamp(),
          });
          dirty = true;
        }
      }
      if (dirty) await batch.commit();
    } catch (e) {
      logLoadError('mark request notifications read', e);
    }
  }

  Future<void> _offer(
      BuildContext context,
      QueryDocumentSnapshot<Map<String, dynamic>> request,
      String myName,
      {bool acceptAtProposedPrice = false}) async {
    final price = TextEditingController(
        text: '${(request.data()['proposedPrice'] as num?) ?? ''}');
    final message = TextEditingController(
        text: acceptAtProposedPrice
            ? 'I accept your request and can come to do this work.'
            : '');
    final eta = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(acceptAtProposedPrice ? 'Accept request' : 'Make an offer'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: price,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Your price (Rs.)')),
          TextField(
              controller: eta,
              keyboardType: TextInputType.number,
              decoration:
                  const InputDecoration(labelText: 'Arrival time (minutes)')),
          TextField(
              controller: message,
              decoration:
                  const InputDecoration(labelText: 'Message (optional)')),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(acceptAtProposedPrice ? 'Accept' : 'Send offer')),
        ],
      ),
    );
    if (ok != true || _uid == null) return;
    final priceErr = Validate.priceError(price.text, label: 'offer price');
    if (priceErr != null) {
      if (context.mounted) _snack(context, priceErr);
      return;
    }
    if (eta.text.trim().isNotEmpty) {
      final etaErr = Validate.wholeNumberError(eta.text,
          min: 5, max: 1440, label: 'Arrival time (minutes)');
      if (etaErr != null) {
        if (context.mounted) _snack(context, etaErr);
        return;
      }
    }
    if (message.text.trim().length > 500) {
      if (context.mounted) {
        _snack(context, 'Message is too long (500 characters max).');
      }
      return;
    }
    final p = int.parse(price.text.trim());
    // Disappear immediately; come back only if the write fails.
    if (mounted) setState(() => _hidden.add(request.id));
    try {
      // One batch: the offer, the request counter and my decided
      // list move together, so a failure cannot leave a half-sent
      // offer or a request that reappears (v5.1.7/v5.1.8).
      final batch = _db.batch();
      batch.set(
        _db.collection('offers').doc(),
        offerDocShape(
          requestId: request.id,
          workerId: _uid!,
          workerName: myName,
          category: request.data()['category'] as String? ?? '',
          price: p,
          etaMinutes: int.tryParse(eta.text.trim()),
          message: message.text.trim(),
          createdAt: FieldValue.serverTimestamp(),
        ),
      );
      batch.update(request.reference, {'offerCount': FieldValue.increment(1)});
      batch.update(_db.collection('workers').doc(_uid), {
        'offeredRequestIds': FieldValue.arrayUnion([request.id])
      });
      await batch.commit();
      await sendNotification(
        userId: request.data()['customerId'] as String? ?? '',
        type: 'new_offer',
        title: 'New offer from $myName',
        body: '${request.data()['category'] ?? ''} • ${pkr(p)}',
        requestId: request.id,
      );
      if (context.mounted) {
        _snack(context,
            acceptAtProposedPrice ? 'Request accepted. The customer will confirm and the job will appear in My jobs.' : 'Offer sent.');
      }
    } on FirebaseException {
      if (mounted) setState(() => _hidden.remove(request.id));
      if (context.mounted) {
        _snack(context,
            'Could not send the offer. Please try again.');
      }
    } catch (_) {
      if (mounted) setState(() => _hidden.remove(request.id));
      if (context.mounted) {
        _snack(context,
            'Could not send the offer. Please try again.');
      }
    }
  }

  /// Declining persists on my own worker doc; the request leaves my
  /// incoming list immediately and never comes back (v5.1.7).
  Future<void> _decline(
      QueryDocumentSnapshot<Map<String, dynamic>> request) async {
    if (_uid == null) return;
    setState(() => _hidden.add(request.id));
    try {
      await _db.collection('workers').doc(_uid).update({
        'declinedRequestIds': FieldValue.arrayUnion([request.id])
      });
      if (mounted) _snack(context, 'Request declined.');
    } on FirebaseException {
      if (mounted) {
        setState(() => _hidden.remove(request.id));
        _snack(context,
            'Could not decline this request. Please try again.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _hidden.remove(request.id));
        _snack(context,
            'Could not decline this request. Please try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = _uid;
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/worker'),
          title: const Text('New requests')),
      body: me == null
          ? FriendlyEmpty(
              icon: Icons.inbox_outlined,
              title: 'Sign in as a worker',
              subtitle: 'Sign in as a worker to see new requests.',
              actionLabel: 'Login',
              onAction: () => context.go('/login'),
            )
          : FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              future: _db.collection('workers').doc(me).get(),
              builder: (context, ws) {
                if (ws.hasError) {
                  logLoadError('worker profile for requests', ws.error!);
                  return FriendlyEmpty(
                    icon: Icons.cloud_off_outlined,
                    title: 'Requests could not be loaded',
                    subtitle:
                        'New requests will appear here when the connection '
                        'returns.\n${describeLoadError(ws.error!)}',
                  );
                }
                if (!ws.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final trade = ws.data!.data()?['mainTrade'] as String? ?? '';
                final myName =
                    ws.data!.data()?['displayName'] as String? ?? 'Worker';
                final decided = <String>{
                  ...((ws.data!.data()?['declinedRequestIds'] as List?) ??
                          const [])
                      .map((e) => '$e'),
                  ...((ws.data!.data()?['offeredRequestIds'] as List?) ??
                          const [])
                      .map((e) => '$e'),
                };
                if (trade.trim().isEmpty) {
                  return FriendlyEmpty(
                    icon: Icons.handyman_outlined,
                    title: 'Set your profession first',
                    subtitle:
                        'Requests are matched to your trade. Add your main '
                        'profession to your worker profile to receive them.',
                    actionLabel: 'Worker profile',
                    onAction: () => context.push('/worker/profile'),
                  );
                }
                return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  // Category-only routing: only requests this worker was
                  // notified about (notifiedWorkerIds is computed from
                  // the request category), re-checked against my trade
                  // here; status filtered client-side, no composite index.
                  stream: _db
                      .collection('requests')
                      .where('notifiedWorkerIds', arrayContains: me)
                      .limit(50)
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('worker requests', snap.error!);
                      return FriendlyEmpty(
                        icon: Icons.cloud_off_outlined,
                        title: 'Requests could not be loaded',
                        subtitle: 'New requests will appear here when the '
                            'connection returns.\n${describeLoadError(snap.error!)}',
                      );
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final docs = snap.data!.docs
                        .where((d) =>
                            d.data()['status'] == 'open' &&
                            !_hidden.contains(d.id) &&
                            !decided.contains(d.id) &&
                            d.data()['customerId'] != me &&
                            tradeMatchesCategory(
                                trade, '${d.data()['category'] ?? ''}') &&
                            (d.data()['targetWorkerId'] == null ||
                                d.data()['targetWorkerId'] == me))
                        .toList();
                    if (docs.isEmpty) {
                      return const FriendlyEmpty(
                        icon: Icons.inbox_outlined,
                        title: 'No new requests yet',
                        subtitle:
                            'New requests for your trade will appear here live.',
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: docs.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, i) {
                        final d = docs[i];
                        final r = d.data();
                        final loc = (r['location'] as Map?) ?? const {};
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                            child: Text(
                                                '${r['category'] ?? ''} • ${r['subService'] ?? ''}',
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.w700))),
                                        Text(
                                            pkr((r['proposedPrice'] as num?) ??
                                                0),
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.primary)),
                                      ]),
                                  const SizedBox(height: 4),
                                  Text(r['description'] as String? ?? ''),
                                  Text(
                                      '${loc['areaLabel'] ?? ''} ${loc['address'] ?? ''}',
                                      style: const TextStyle(
                                          color: AppColors.textSecondary,
                                          fontSize: 12.5)),
                                  const SizedBox(height: 10),
                                  Wrap(spacing: 10, runSpacing: 8, children: [
                                    FilledButton.icon(
                                        onPressed: () => _offer(context, d,
                                            myName,
                                            acceptAtProposedPrice: true),
                                        icon: const Icon(Icons.check, size: 18),
                                        label: const Text('Accept')),
                                    OutlinedButton(
                                        onPressed: () =>
                                            _offer(context, d, myName),
                                        child: const Text('Make offer')),
                                    OutlinedButton(
                                        onPressed: () => _decline(d),
                                        child: const Text('Decline')),
                                    OutlinedButton.icon(
                                        onPressed: () => openChat(context,
                                            r['customerId'] as String? ?? '',
                                            otherName: 'Customer',
                                            requestId: d.id),
                                        icon: const Icon(
                                            Icons.chat_bubble_outline,
                                            size: 18),
                                        label: const Text('Chat')),
                                  ]),
                                ]),
                          ),
                        );
                      },
                    );
                  },
                );
              },
            ),
      bottomNavigationBar: const WorkerNav(index: 1),
    );
  }
}

/// SCR-116/117 My jobs (bookings where I am the worker).
class WorkerJobsScreen extends StatefulWidget {
  const WorkerJobsScreen({super.key});
  @override
  State<WorkerJobsScreen> createState() => _WorkerJobsState();
}

class _WorkerJobsState extends State<WorkerJobsScreen> {
  @override
  Widget build(BuildContext context) {
    final me = _uid;
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/worker'),
          title: const Text('My jobs')),
      body: me == null
          ? FriendlyEmpty(
              icon: Icons.work_outline,
              title: 'Sign in as a worker',
              subtitle: 'Sign in as a worker to see your jobs.',
              actionLabel: 'Login',
              onAction: () => context.go('/login'),
            )
          : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _db
                  .collection('bookings')
                  .where('workerId', isEqualTo: me)
                  .snapshots(),
              builder: (context, snap) {
                if (snap.hasError) {
                  logLoadError('worker jobs', snap.error!);
                  return FriendlyEmpty(
                    icon: Icons.cloud_off_outlined,
                    title: 'Jobs could not be loaded',
                    subtitle: 'Your jobs will appear here when the connection '
                        'returns.\n${describeLoadError(snap.error!)}',
                  );
                }
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = snap.data!.docs;
                if (docs.isEmpty) {
                  return FriendlyEmpty(
                    icon: Icons.work_outline,
                    title: 'No jobs yet',
                    subtitle:
                        'Send offers on new requests; once booked, the job '
                        'will appear here.',
                    actionLabel: 'View new requests',
                    onAction: () => context.go('/worker/requests'),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: docs.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final b = docs[i].data();
                    return Card(
                      child: ListTile(
                        title: Text(b['category'] as String? ?? 'Job',
                            style:
                                const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('Status: ${statusLabel(b['status'])}'),
                        trailing: Text(pkr((b['agreedPrice'] as num?) ?? 0),
                            style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary)),
                        onTap: () => context.push('/booking/${docs[i].id}'),
                      ),
                    );
                  },
                );
              },
            ),
      bottomNavigationBar: const WorkerNav(index: 2),
    );
  }
}
