import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import 'admin_core.dart';

/// Operations admin modules (v5.1.2): requests, bookings, locations,
/// announcements, review moderation, reports, reported chats, admin
/// accounts, audit log, system settings and analytics. Three-state
/// pattern throughout: real data, friendly empty, or a clean
/// sign-in / load-again state.

void _detailSheet(
    BuildContext context, String title, List<(String, String)> rows) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            for (final (label, value) in rows)
              if (value.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                            width: 128,
                            child: Text(label,
                                style: const TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 13))),
                        Expanded(child: Text(value)),
                      ]),
                ),
          ]),
    ),
  );
}

Widget _filterChips(List<(String, String)> filters, String selected,
        ValueChanged<String> onSelected) =>
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final (value, label) in filters)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(label),
              selected: selected == value,
              onSelected: (_) => onSelected(value),
            ),
          ),
      ]),
    );

// ------------------------------------------------------------ requests

class AdminRequestsScreen extends StatefulWidget {
  const AdminRequestsScreen({super.key});
  @override
  State<AdminRequestsScreen> createState() => _AdminRequestsState();
}

class _AdminRequestsState extends State<AdminRequestsScreen> {
  String _q = '';
  String _filter = 'all';
  int _refresh = 0;

  static const _filters = [
    ('all', 'All'),
    ('open', 'Open'),
    ('booked', 'Booked'),
    ('completed', 'Completed'),
    ('cancelled', 'Cancelled'),
    ('expired', 'Expired'),
  ];

  bool _matches(Map<String, dynamic> m) {
    if (_filter != 'all' && m['status'] != _filter) return false;
    if (_q.isEmpty) return true;
    return '${m['category']} ${m['description']} ${m['status']}'
        .toLowerCase()
        .contains(_q.toLowerCase());
  }

  String _area(Map<String, dynamic> m) {
    final loc = m['location'];
    if (loc is Map) return adminStr(loc.cast<String, dynamic>(), 'areaLabel');
    return adminStr(m, 'areaLabel');
  }

  Widget _card(Map<String, dynamic> m) {
    final category = adminStr(m, 'category', 'Request');
    final status = adminStr(m, 'status', 'open');
    return Card(
      child: ListTile(
        title: Text('$category • ${pkr(adminNum(m, 'proposedPrice'))}',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text([
          adminStr(m, 'description'),
          if (_area(m).isNotEmpty) _area(m),
          '${adminNum(m, 'offerCount').toInt()} offers',
          if (fmtAdminDate(m['createdAt']).isNotEmpty)
            fmtAdminDate(m['createdAt']),
        ].join('\n')),
        trailing: AdminStatusChip(status),
        onTap: () => _detailSheet(context, category, [
          ('Status', status),
          ('Description', adminStr(m, 'description')),
          ('Proposed price', pkr(adminNum(m, 'proposedPrice'))),
          ('Area', _area(m)),
          ('Offers', '${adminNum(m, 'offerCount').toInt()}'),
          ('Customer ID', adminStr(m, 'customerId')),
          ('Created', fmtAdminDate(m['createdAt'])),
          ('Request ID', '${m['id']}'),
        ]),
      ),
    );
  }

  Widget _header() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Column(children: [
          AdminSearchField(
              hint: 'Search by category or description',
              onChanged: (v) => setState(() => _q = v)),
          const SizedBox(height: 10),
          _filterChips(_filters, _filter, (v) => setState(() => _filter = v)),
        ]),
      );

  Widget _list(List<Map<String, dynamic>> rows) =>
      ListView(padding: const EdgeInsets.only(bottom: 16), children: [
        _header(),
        if (rows.isEmpty)
          const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No request matches this filter.',
                  textAlign: TextAlign.center)),
        for (final m in rows)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: _card(m)),
      ]);

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'requests',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Requests', showBack: true),
          body: !adminBackendReady
              ? const AdminEmptyState()
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey(_refresh),
                  stream: FirebaseFirestore.instance
                      .collection('requests')
                      .orderBy('createdAt', descending: true)
                      .limit(100)
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('admin requests', snap.error!);
                      return AdminEmptyState(
                          onRefresh: () => setState(() => _refresh++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snap.data!.docs.isEmpty) {
                      return const FriendlyEmpty(
                        icon: Icons.assignment_outlined,
                        title: 'No requests yet',
                        subtitle:
                            'Customer requests will appear here as soon as they arrive.',
                      );
                    }
                    final rows = snap.data!.docs
                        .map((d) => {...d.data(), 'id': d.id})
                        .where(_matches)
                        .toList();
                    return _list(rows);
                  },
                ),
          bottomNavigationBar: const AdminNav(index: 4),
        ),
      );
}

// ------------------------------------------------------------ bookings

class AdminBookingsScreen extends StatefulWidget {
  const AdminBookingsScreen({super.key});
  @override
  State<AdminBookingsScreen> createState() => _AdminBookingsState();
}

class _AdminBookingsState extends State<AdminBookingsScreen> {
  String _q = '';
  String _filter = 'all';
  int _refresh = 0;
  final Map<String, String> _statusOverride = {};

  static const _filters = [
    ('all', 'All'),
    ('booked', 'Booked'),
    ('on_the_way', 'On the way'),
    ('in_progress', 'In progress'),
    ('completed', 'Completed'),
    ('cancelled', 'Cancelled'),
  ];

  bool _matches(Map<String, dynamic> m) {
    if (_filter != 'all' && m['status'] != _filter) return false;
    if (_q.isEmpty) return true;
    return '${m['category']} ${m['workerName']} ${m['status']}'
        .toLowerCase()
        .contains(_q.toLowerCase());
  }

  Future<void> _action(Map<String, dynamic> m, String action) async {
    final label = action == 'cancel' ? 'Cancel booking' : 'Force complete';
    final reason = await promptReason(context,
        title: '$label?', hint: 'Enter a reason (kept in the record)');
    if (reason == null || !mounted) return;
    final newStatus = action == 'cancel' ? 'cancelled' : 'completed';

    if (!await ensureStepUp(context) || !mounted) return;
    setState(() => _statusOverride['${m['id']}'] = newStatus);
    final ok = await adminCall(context, 'adminBookingAction',
        {'bookingId': m['id'], 'action': action, 'reason': reason},
        doneMessage: 'Booking updated.');
    if (!ok && mounted) {
      setState(() => _statusOverride.remove('${m['id']}'));
    }
  }

  Widget _card(Map<String, dynamic> m) {
    final category = adminStr(m, 'category', 'Booking');
    final status =
        _statusOverride['${m['id']}'] ?? adminStr(m, 'status', 'booked');
    final active =
        status == 'booked' || status == 'on_the_way' || status == 'in_progress';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text('$category • ${pkr(adminNum(m, 'agreedPrice'))}',
                    style: const TextStyle(fontWeight: FontWeight.w700))),
            AdminStatusChip(status),
          ]),
          const SizedBox(height: 4),
          Text(
              'Worker: ${adminStr(m, 'workerName', '—')}'
              '${fmtAdminDate(m['createdAt']).isEmpty ? '' : ' • ${fmtAdminDate(m['createdAt'])}'}',
              style: const TextStyle(
                  fontSize: 12.5, color: AppColors.textSecondary)),
          const SizedBox(height: 8),
          Wrap(alignment: WrapAlignment.end, children: [
            TextButton(
                onPressed: () => _detailSheet(context, category, [
                      ('Status', status),
                      ('Worker', adminStr(m, 'workerName')),
                      ('Agreed price', pkr(adminNum(m, 'agreedPrice'))),
                      ('Customer ID', adminStr(m, 'customerId')),
                      ('Worker ID', adminStr(m, 'workerId')),
                      ('Request ID', adminStr(m, 'requestId')),
                      ('Created', fmtAdminDate(m['createdAt'])),
                      ('Booking ID', '${m['id']}'),
                    ]),
                child: const Text('Details')),
            if (active) ...[
              TextButton(
                  onPressed: () => _action(m, 'forceComplete'),
                  child: const Text('Force complete')),
              TextButton(
                  style:
                      TextButton.styleFrom(foregroundColor: AppColors.danger),
                  onPressed: () => _action(m, 'cancel'),
                  child: const Text('Cancel')),
            ],
          ]),
        ]),
      ),
    );
  }

  Widget _list(List<Map<String, dynamic>> rows) =>
      ListView(padding: const EdgeInsets.only(bottom: 16), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Column(children: [
            AdminSearchField(
                hint: 'Search by category or worker',
                onChanged: (v) => setState(() => _q = v)),
            const SizedBox(height: 10),
            _filterChips(_filters, _filter, (v) => setState(() => _filter = v)),
          ]),
        ),
        if (rows.isEmpty)
          const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No booking matches this filter.',
                  textAlign: TextAlign.center)),
        for (final m in rows)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: _card(m)),
      ]);

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'bookings',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Bookings', showBack: true),
          body: !adminBackendReady
              ? const AdminEmptyState()
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey(_refresh),
                  stream: FirebaseFirestore.instance
                      .collection('bookings')
                      .orderBy('createdAt', descending: true)
                      .limit(100)
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('admin bookings', snap.error!);
                      return AdminEmptyState(
                          onRefresh: () => setState(() => _refresh++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snap.data!.docs.isEmpty) {
                      return const FriendlyEmpty(
                        icon: Icons.event_available_outlined,
                        title: 'No bookings yet',
                        subtitle:
                            'Bookings will appear here as soon as they are created.',
                      );
                    }
                    final rows = snap.data!.docs
                        .map((d) => {...d.data(), 'id': d.id})
                        .where(_matches)
                        .toList();
                    return _list(rows);
                  },
                ),
          bottomNavigationBar: const AdminNav(index: 4),
        ),
      );
}

// ------------------------------------------------------------ locations

/// Popular areas / location shortcuts, stored as one settings doc:
/// `settings/popularAreas` = {areas: [{name, lat, lng, sortOrder}]}.
class AdminLocationsScreen extends StatefulWidget {
  const AdminLocationsScreen({super.key});
  @override
  State<AdminLocationsScreen> createState() => _AdminLocationsState();
}

class _AdminLocationsState extends State<AdminLocationsScreen> {
  List<Map<String, dynamic>>? _areas;
  bool _loadFailed = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!adminBackendReady) {
      setState(() {
        _areas = [];
        _loadFailed = true;
        _loading = false;
      });
      return;
    }
    try {
      final doc = await FirebaseFirestore.instance
          .collection('settings')
          .doc('popularAreas')
          .get();
      final raw = doc.data()?['areas'];
      final areas = raw is List
          ? raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList()
          : <Map<String, dynamic>>[];
      areas.sort((a, b) =>
          adminNum(a, 'sortOrder').compareTo(adminNum(b, 'sortOrder')));
      if (!mounted) return;
      setState(() {
        _areas = areas;
        _loadFailed = false;
        _loading = false;
      });
    } catch (e) {
      logLoadError('admin locations', e);
      if (!mounted) return;
      setState(() {
        _areas = [];
        _loadFailed = true;
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    final areas = _areas!;
    for (var i = 0; i < areas.length; i++) {
      areas[i]['sortOrder'] = i + 1;
    }
    if (!adminBackendReady) {
      adminSnack(
          context, 'Sign in with your admin account to save popular areas.');
      return;
    }
    if (!await ensureStepUp(context) || !mounted) return;
    try {
      await FirebaseFirestore.instance
          .collection('settings')
          .doc('popularAreas')
          .set({
        'areas': [
          for (final a in areas)
            {
              'name': a['name'],
              'lat': a['lat'],
              'lng': a['lng'],
              'sortOrder': a['sortOrder'],
            }
        ],
        'updatedAt': FieldValue.serverTimestamp(),
      });
      await auditAdmin('popular_areas_change');
      if (mounted) {
        setState(() => _loadFailed = false);
        adminSnack(context, 'Popular areas saved.');
      }
    } catch (e) {
      logLoadError('admin locations save', e);
      if (mounted) {
        adminSnack(
            context, 'Could not save. Check the server setup and permissions.');
      }
    }
  }

  Future<void> _edit([Map<String, dynamic>? existing]) async {
    final name = TextEditingController(text: adminStr(existing, 'name'));
    final lat = TextEditingController(
        text: existing == null ? '' : '${adminNum(existing, 'lat')}');
    final lng = TextEditingController(
        text: existing == null ? '' : '${adminNum(existing, 'lng')}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(existing == null ? 'New popular area' : 'Edit area'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: name,
              decoration: const InputDecoration(
                  labelText: 'Area name', hintText: 'Johar Town, Lahore')),
          TextField(
              controller: lat,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Latitude')),
          TextField(
              controller: lng,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Longitude')),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty || !mounted) return;
    setState(() {
      if (existing == null) {
        _areas!.add({
          'id': 'area-${DateTime.now().millisecondsSinceEpoch}',
          'name': name.text.trim(),
          'lat': double.tryParse(lat.text.trim()) ?? 0,
          'lng': double.tryParse(lng.text.trim()) ?? 0,
          'sortOrder': _areas!.length + 1,
        });
      } else {
        existing['name'] = name.text.trim();
        existing['lat'] = double.tryParse(lat.text.trim()) ?? existing['lat'];
        existing['lng'] = double.tryParse(lng.text.trim()) ?? existing['lng'];
      }
    });
    await _save();
  }

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'locations',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Popular areas', showBack: true),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.only(bottom: 16), children: [
                  if (_loadFailed)
                    AdminNotice(
                        message: 'Popular areas could not be loaded. '
                            'Sign in and check your connection.',
                        onRefresh: _load),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                        'These areas appear as shortcuts in location search. '
                        'Use up/down to change the order.',
                        style: TextStyle(color: AppColors.textSecondary)),
                  ),
                  if (_areas!.isEmpty)
                    const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                            'No popular areas yet. Tap + to add the first one.',
                            textAlign: TextAlign.center)),
                  for (var i = 0; i < _areas!.length; i++)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Card(
                        child: ListTile(
                          leading: const Icon(Icons.place_outlined,
                              color: AppColors.primary),
                          title: Text(adminStr(_areas![i], 'name'),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text(
                              '${adminNum(_areas![i], 'lat')}, ${adminNum(_areas![i], 'lng')}'),
                          trailing:
                              Row(mainAxisSize: MainAxisSize.min, children: [
                            IconButton(
                                icon: const Icon(Icons.arrow_upward, size: 19),
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                    minWidth: 32, minHeight: 40),
                                onPressed: i == 0
                                    ? null
                                    : () async {
                                        setState(() {
                                          final a = _areas!.removeAt(i);
                                          _areas!.insert(i - 1, a);
                                        });
                                        await _save();
                                      }),
                            IconButton(
                                icon:
                                    const Icon(Icons.arrow_downward, size: 19),
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                    minWidth: 32, minHeight: 40),
                                onPressed: i == _areas!.length - 1
                                    ? null
                                    : () async {
                                        setState(() {
                                          final a = _areas!.removeAt(i);
                                          _areas!.insert(i + 1, a);
                                        });
                                        await _save();
                                      }),
                            PopupMenuButton<String>(
                              icon: const Icon(Icons.more_vert, size: 20),
                              onSelected: (v) async {
                                if (v == 'edit') {
                                  await _edit(_areas![i]);
                                } else if (v == 'delete' &&
                                    await confirmAdminAction(context,
                                        title: 'Delete area?',
                                        body:
                                            '${adminStr(_areas![i], 'name')} will be removed from shortcuts.',
                                        confirmLabel: 'Delete',
                                        danger: true) &&
                                    mounted) {
                                  setState(() => _areas!.removeAt(i));
                                  await _save();
                                }
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                    value: 'edit', child: Text('Edit area')),
                                PopupMenuItem(
                                    value: 'delete',
                                    child: Text('Delete area')),
                              ],
                            ),
                          ]),
                        ),
                      ),
                    ),
                ]),
          floatingActionButton: FloatingActionButton(
              onPressed: () => _edit(), child: const Icon(Icons.add)),
          bottomNavigationBar: const AdminNav(index: 4),
        ),
      );
}

// ------------------------------------------------------------ announcements

class AdminAnnouncementsScreen extends StatefulWidget {
  const AdminAnnouncementsScreen({super.key});
  @override
  State<AdminAnnouncementsScreen> createState() => _AdminAnnouncementsState();
}

class _AdminAnnouncementsState extends State<AdminAnnouncementsScreen> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  String _segment = 'all';
  bool _busy = false;

  Future<void> _send() async {
    if (_title.text.trim().isEmpty || _body.text.trim().isEmpty) {
      adminSnack(context, 'Enter both a title and a message.');
      return;
    }
    if (!adminBackendReady) {
      adminSnack(
          context,
          'Sign in with your admin account to send an announcement. '
          'Nothing was sent.');
      return;
    }
    if (!await confirmAdminAction(context,
            title: 'Send announcement?',
            body:
                'Segment: $_segment\n${_title.text.trim()}\n\nThis will go to real users.',
            confirmLabel: 'Send') ||
        !mounted) {
      return;
    }
    if (!await ensureStepUp(context) || !mounted) return;
    setState(() => _busy = true);
    try {
      final res = await adminCallableOrDirect('adminSendAnnouncement', {
        'segment': _segment,
        'title': _title.text.trim(),
        'body': _body.text.trim(),
      });
      await auditAdmin('announcement_send');
      if (mounted) {
        adminSnack(
            context,
            'Announcement sent. It reached ${res['sent'] ?? 0} users.'
            '${res['note'] == null ? '' : ' ${res['note']}'}');
        _title.clear();
        _body.clear();
      }
    } on AdminCallException catch (e) {
      if (mounted) adminSnack(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'announcements',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Announcements', showBack: true),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            if (!adminBackendReady) ...[
              const AdminNotice(
                  message: 'Sign in with your admin account to send '
                      'announcements to real users.'),
              const SizedBox(height: 12),
            ],
            const Text('Who should receive it?',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 8),
            _filterChips(const [
              ('all', 'All users'),
              ('customers', 'Customers'),
              ('workers', 'Workers'),
            ], _segment, (v) => setState(() => _segment = v)),
            const SizedBox(height: 16),
            AppField(
                controller: _title,
                hint: 'Announcement title',
                icon: Icons.campaign_outlined),
            const SizedBox(height: 12),
            AppField(
                controller: _body,
                hint: 'Enter a message',
                icon: Icons.message_outlined,
                maxLines: 4),
            const SizedBox(height: 16),
            PrimaryButton(
                label: 'Send announcement',
                trailing: Icons.send_outlined,
                loading: _busy,
                onPressed: _busy ? null : _send),
          ]),
          bottomNavigationBar: const AdminNav(index: 4),
        ),
      );
}
