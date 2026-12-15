import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/data/journey_logic.dart'
    show approvalNeedsFeeOverride, feeStatusInfo, paymentStatusInfo;
import '../../core/profile_photo.dart';
import '../profile/local_profile.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import 'admin_core.dart';

export 'admin_core.dart'
    show AdminGate, AdminNav, AdminSession, SecureScreen, stepUp;

/// Proper admin dashboard (v5.1.2, private Admin build only).
/// Bottom nav: Dashboard, Approvals, Payments, Support, More.
/// Every module shows real Firestore data, a friendly empty state,
/// or a clean sign-in / load-again state — never placeholder rows.

// ------------------------------------------------------------ dashboard

Future<AdminDashboardData> _loadDashboard() async {
  final db = FirebaseFirestore.instance;
  // Each count is read independently: one refused query (a module
  // this admin was not granted, rules not deployed yet) must not
  // blank the whole dashboard. Only a total failure (every count
  // refused) is treated as unreachable.
  var failures = 0;
  Future<int> count(Query<Map<String, dynamic>> q) async {
    try {
      return (await q.count().get()).count ?? 0;
    } catch (e) {
      failures++;
      logLoadError('admin dashboard count', e);
      return 0;
    }
  }

  Future<QuerySnapshot<Map<String, dynamic>>?> docs(
      Query<Map<String, dynamic>> q) async {
    try {
      return await q.get();
    } catch (e) {
      failures++;
      logLoadError('admin dashboard docs', e);
      return null;
    }
  }

  final since = DateTime.now().subtract(const Duration(days: 6));
  final sinceDay = DateTime(since.year, since.month, since.day);
  final results = await Future.wait<dynamic>([
    count(db.collection('users')),
    count(db.collection('users').where('roles', arrayContains: 'customer')),
    count(db.collection('workers').where('status', isEqualTo: 'approved')),
    count(db.collection('workers').where('status', isEqualTo: 'under_review')),
    count(db.collection('feePayments').where('status', isEqualTo: 'pending')),
    count(db.collection('requests').where('status', isEqualTo: 'open')),
    count(db
        .collection('bookings')
        .where('status', whereIn: ['booked', 'on_the_way', 'in_progress'])),
    count(db.collection('bookings').where('status', isEqualTo: 'completed')),
    docs(db
        .collection('feePayments')
        .where('status', whereIn: ['verified', 'approved']).limit(500)),
    docs(db
        .collection('requests')
        .where('createdAt',
            isGreaterThanOrEqualTo: Timestamp.fromDate(sinceDay))
        .orderBy('createdAt')
        .limit(500)),
    docs(db
        .collection('auditLog')
        .orderBy('createdAt', descending: true)
        .limit(5)),
  ]);
  const totalQueries = 11;
  if (failures >= totalQueries) {
    // Firestore unreachable / rules refusing everything: show the
    // clean load-again state, never silent zeros.
    throw StateError('dashboard unreachable');
  }

  final fees =
      ((results[8] as QuerySnapshot<Map<String, dynamic>>?)?.docs ?? const [])
          .fold<num>(0, (total, d) => total + adminNum(d.data(), 'amount'));
  final recentRequests =
      (results[9] as QuerySnapshot<Map<String, dynamic>>?)?.docs ?? const [];

  const dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  final perDay = <(String, num)>[];
  for (var i = 0; i < 7; i++) {
    final day = sinceDay.add(Duration(days: i));
    final n = recentRequests.where((d) {
      final created = parseAdminDate(d.data()['createdAt']);
      return created != null &&
          created.year == day.year &&
          created.month == day.month &&
          created.day == day.day;
    }).length;
    perDay.add((dayNames[day.weekday - 1], n));
  }
  final catCounts = <String, int>{};
  for (final d in recentRequests) {
    final c = adminStr(d.data(), 'category', 'Other');
    catCounts[c] = (catCounts[c] ?? 0) + 1;
  }
  final byCategory = (catCounts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value)))
      .take(6)
      .map((e) => (e.key, e.value as num))
      .toList();

  final auditDocs =
      (results[10] as QuerySnapshot<Map<String, dynamic>>?)?.docs ?? const [];
  final activity = auditDocs.isNotEmpty
      ? auditDocs
          .map((d) => (
                adminStr(d.data(), 'action', 'Admin action'),
                [
                  adminStr(d.data(), 'actorEmail'),
                  fmtAdminDate(d.data()['createdAt']),
                ].where((s) => s.isNotEmpty).join(' \u2022 ')
              ))
          .toList()
      : recentRequests.reversed
          .take(5)
          .map((d) => (
                'New request \u2014 ${adminStr(d.data(), 'category')}',
                pkr(adminNum(d.data(), 'proposedPrice'))
              ))
          .toList();

  // An empty backend shows real zeros and empty states.
  return AdminDashboardData(
    totalUsers: results[0] as int,
    customers: results[1] as int,
    workers: results[2] as int,
    pendingApprovals: results[3] as int,
    pendingPayments: results[4] as int,
    openRequests: results[5] as int,
    activeBookings: results[6] as int,
    completedJobs: results[7] as int,
    feesCollected: fees,
    requestsLast7Days: perDay,
    requestsByCategory: byCategory,
    activity: activity,
    partialNote: failures == 0
        ? ''
        : 'Some counts could not be read ($failures of $totalQueries). '
            'Check the admin modules on this account and that the latest '
            'Firestore rules are deployed.',
  );
}

/// Pure dashboard body (unit-testable at 360×740 without Firebase).
class AdminDashboardBody extends StatelessWidget {
  const AdminDashboardBody({super.key, required this.data, this.onRefresh});
  final AdminDashboardData data;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final maxCat =
        data.requestsByCategory.fold<num>(1, (m, r) => r.$2 > m ? r.$2 : m);
    final needsAttention = data.pendingApprovals + data.pendingPayments;
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0E7C46), Color(0xFF0A5C35)],
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: const [
              BoxShadow(
                  blurRadius: 16,
                  offset: Offset(0, 6),
                  color: Color(0x330A5C35))
            ],
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Today at a glance',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2)),
            const SizedBox(height: 4),
            Text(
                needsAttention == 0
                    ? 'Nothing waiting for review. New requests and '
                        'applications will appear here live.'
                    : '$needsAttention ${needsAttention == 1 ? 'item needs' : 'items need'} '
                        'your review: ${data.pendingApprovals} worker '
                        '${data.pendingApprovals == 1 ? 'approval' : 'approvals'} and '
                        '${data.pendingPayments} fee '
                        '${data.pendingPayments == 1 ? 'payment' : 'payments'}.',
                style: const TextStyle(color: Color(0xFFD9F2E3), height: 1.4)),
            const SizedBox(height: 14),
            Row(children: [
              _summaryChip(Icons.assignment_outlined,
                  '${data.openRequests} open requests'),
              const SizedBox(width: 8),
              _summaryChip(Icons.event_available_outlined,
                  '${data.activeBookings} active bookings'),
            ]),
          ]),
        ),
      ),
      if (data.partialNote.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Card(
            color: const Color(0xFFFFF3D6),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                const Icon(Icons.warning_amber_outlined,
                    color: Color(0xFF9A6B00)),
                const SizedBox(width: 10),
                Expanded(child: Text(data.partialNote)),
              ]),
            ),
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(
                child: Text('Overview',
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16.5,
                        letterSpacing: -0.2))),
            if (onRefresh != null)
              IconButton(
                  tooltip: 'Refresh',
                  visualDensity: VisualDensity.compact,
                  onPressed: onRefresh,
                  icon: const Icon(Icons.refresh, color: AppColors.primary)),
          ]),
          const SizedBox(height: 8),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.06,
            children: [
              AdminKpiCard(
                  icon: Icons.people_outline,
                  label: 'Total users',
                  value: '${data.totalUsers}',
                  onTap: () => context.push('/admin/users')),
              AdminKpiCard(
                  icon: Icons.person_outline,
                  label: 'Customers',
                  value: '${data.customers}',
                  onTap: () => context.push('/admin/users')),
              AdminKpiCard(
                  icon: Icons.engineering_outlined,
                  label: 'Approved workers',
                  value: '${data.workers}',
                  onTap: () => context.push('/admin/workers')),
              AdminKpiCard(
                  icon: Icons.pending_actions,
                  label: 'Pending approvals',
                  value: '${data.pendingApprovals}',
                  warn: data.pendingApprovals > 0,
                  onTap: () => context.go('/admin/approvals')),
              AdminKpiCard(
                  icon: Icons.payments_outlined,
                  label: 'Payments to review',
                  value: '${data.pendingPayments}',
                  warn: data.pendingPayments > 0,
                  onTap: () => context.go('/admin/payments')),
              AdminKpiCard(
                  icon: Icons.assignment_outlined,
                  label: 'Open requests',
                  value: '${data.openRequests}',
                  onTap: () => context.push('/admin/requests')),
              AdminKpiCard(
                  icon: Icons.event_available_outlined,
                  label: 'Active bookings',
                  value: '${data.activeBookings}',
                  onTap: () => context.push('/admin/bookings')),
              AdminKpiCard(
                  icon: Icons.task_alt_outlined,
                  label: 'Completed jobs',
                  value: '${data.completedJobs}',
                  onTap: () => context.push('/admin/bookings')),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            color: AppColors.tint,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: Color(0xFFCFEBDB))),
            child: ListTile(
              leading: const Icon(Icons.account_balance_wallet_outlined,
                  color: AppColors.primary),
              title: const Text('Registration fees collected',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              trailing: Text(pkr(data.feesCollected),
                  style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary)),
              onTap: () => context.go('/admin/payments'),
            ),
          ),
          const AdminSectionTitle('Requests — last 7 days'),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
              child: AdminBarChart(bars: data.requestsLast7Days),
            ),
          ),
          const AdminSectionTitle('Requests by category'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: data.requestsByCategory.isEmpty
                  ? const Text('No category data yet.',
                      style: TextStyle(color: AppColors.textSecondary))
                  : Column(children: [
                      for (final (label, value) in data.requestsByCategory)
                        AdminHBar(label: label, value: value, max: maxCat),
                    ]),
            ),
          ),
          const AdminSectionTitle('Quick actions'),
          if (adminCan('approvals'))
            const AdminModuleTile(
                icon: Icons.how_to_reg_outlined,
                title: 'Worker approvals',
                route: '/admin/approvals'),
          if (adminCan('payments'))
            const AdminModuleTile(
                icon: Icons.payments_outlined,
                title: 'Fee payments review',
                route: '/admin/payments'),
          if (adminCan('announcements'))
            const AdminModuleTile(
                icon: Icons.campaign_outlined,
                title: 'Send announcement',
                route: '/admin/announcements'),
          if (adminCan('support'))
            const AdminModuleTile(
                icon: Icons.support_agent,
                title: 'Support tickets',
                route: '/admin/support'),
          const AdminSectionTitle('Recent activity'),
          if (data.activity.isEmpty)
            const Text('No activity yet.',
                style: TextStyle(color: AppColors.textSecondary))
          else
            for (final (title, subtitle) in data.activity)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.history_outlined,
                      color: AppColors.primary),
                  title: Text(title,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: subtitle.isEmpty ? null : Text(subtitle),
                ),
              ),
        ]),
      ),
    ]);
  }
}

Widget _summaryChip(IconData icon, String label) => Flexible(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
            color: Colors.white24, borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: Colors.white),
          const SizedBox(width: 6),
          Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600))),
        ]),
      ),
    );

/// SCR-123 Admin dashboard.
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});
  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboardScreen> {
  int _refresh = 0;

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'dashboard',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Dashboard'),
          body: !adminBackendReady
              ? const AdminEmptyState(
                  title: 'Sign in to view the dashboard',
                  subtitle: 'Live users, workers, requests and payments appear '
                      'here after admin sign-in.')
              : FutureBuilder<AdminDashboardData>(
                  key: ValueKey(_refresh),
                  future: _loadDashboard(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('admin dashboard', snap.error!);
                      return AdminEmptyState(
                          title: 'Dashboard could not be loaded',
                          subtitle: 'Check your connection and load it again.',
                          onRefresh: () => setState(() => _refresh++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return AdminDashboardBody(
                        data: snap.data!,
                        onRefresh: () => setState(() => _refresh++));
                  },
                ),
          bottomNavigationBar: const AdminNav(index: 0),
        ),
      );
}

// ------------------------------------------------------------ approvals

/// SCR-125 Worker approvals queue.
class AdminApprovalsScreen extends StatefulWidget {
  const AdminApprovalsScreen({super.key});
  @override
  State<AdminApprovalsScreen> createState() => _AdminApprovalsState();
}

class _AdminApprovalsState extends State<AdminApprovalsScreen> {
  String _q = '';
  int _refresh = 0;

  /// Real items decided in this session: hidden immediately
  /// (optimistic), restored if the backend call fails (v5.1.7).
  final Set<String> _hidden = {};

  bool _matches(Map<String, dynamic> m) =>
      _q.isEmpty ||
      '${m['displayName']} ${m['mainTrade']} ${m['areaLabel']}'
          .toLowerCase()
          .contains(_q.toLowerCase());

  Future<void> _approve(Map<String, dynamic> m) async {
    // v5.1.10: payment never blocks approval. An unverified fee
    // needs an explicit "Approve anyway" confirmation, and the
    // override is audit-logged with the fee state.
    final fee = feeStatusInfo(m);
    final override = approvalNeedsFeeOverride(m);
    if (override) {
      final ok = await confirmAdminAction(context,
          title: 'Approve anyway?',
          body: '${adminStr(m, 'displayName', 'This worker')} has not '
              'paid the verified registration fee yet '
              '(fee: ${fee.label.toLowerCase()}). Approving now lets '
              'them work; the fee stays ${fee.label.toLowerCase()} '
              'until it is verified, and this override is recorded '
              'in the audit log.',
          confirmLabel: 'Approve anyway');
      if (!ok || !mounted) return;
    }

    if (!await ensureStepUp(context) || !mounted) return;
    setState(() => _hidden.add('${m['id']}'));
    final ok = await adminCall(context, 'approveWorker', {'workerId': m['id']},
        doneMessage: override ? 'Worker approved anyway.' : 'Worker approved.',
        auditDetails: {
          'workerId': '${m['id']}',
          'feeOverride': override,
          'feeStatusAtApproval': '${m['feeStatus'] ?? 'unpaid'}',
        });
    if (!ok && mounted) setState(() => _hidden.remove('${m['id']}'));
  }

  Future<void> _reject(Map<String, dynamic> m) async {
    final reason = await promptReason(context,
        title: 'Reject ${adminStr(m, 'displayName')}?',
        hint: 'The worker will see this reason');
    if (reason == null || !mounted) return;

    if (!await ensureStepUp(context) || !mounted) return;
    setState(() => _hidden.add('${m['id']}'));
    final ok = await adminCall(
        context, 'rejectWorker', {'workerId': m['id'], 'reason': reason},
        doneMessage: 'Application rejected.');
    if (!ok && mounted) setState(() => _hidden.remove('${m['id']}'));
  }

  Widget _card(Map<String, dynamic> m) {
    final name = adminStr(m, 'displayName', 'Worker');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            PhotoAvatar(
                name: name,
                photoData: m['photoData'] as String?,
                photoUrl: m['photoUrl'] as String?,
                backgroundColor: AppColors.tint,
                foregroundColor: AppColors.primaryPressed),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(name,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                      '${adminStr(m, 'mainTrade')} • ${adminStr(m, 'areaLabel')}',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.textSecondary)),
                ])),
            const AdminStatusChip('under_review'),
          ]),
          // Fee state is always visible before deciding (v5.1.10):
          // Paid / Pending / Unpaid, amount, method and date when a
          // payment exists.
          AdminWorkerFeeLine(worker: m),
          AdminContactLine(uid: '${m['id']}'),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
                child: FilledButton.icon(
                    icon: const Icon(Icons.check, size: 18),
                    onPressed: () => _approve(m),
                    label: Text(approvalNeedsFeeOverride(m)
                        ? 'Approve anyway'
                        : 'Approve'))),
            const SizedBox(width: 10),
            Expanded(
                child: OutlinedButton.icon(
                    icon: const Icon(Icons.close, size: 18),
                    style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.danger),
                    onPressed: () => _reject(m),
                    label: const Text('Reject'))),
          ]),
        ]),
      ),
    );
  }

  Widget _list(List<Map<String, dynamic>> rows) =>
      ListView(padding: const EdgeInsets.only(bottom: 16), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(children: [
            Expanded(
                child: AdminSearchField(
                    hint: 'Search workers',
                    onChanged: (v) => setState(() => _q = v))),
            TextButton(
                onPressed: () => context.push('/admin/workers'),
                child: const Text('All workers')),
          ]),
        ),
        if (rows.isEmpty)
          Padding(
              padding: const EdgeInsets.all(24),
              child: Column(children: [
                const Text('No applications to review.',
                    textAlign: TextAlign.center),
                if (_q.isNotEmpty)
                  TextButton(
                      onPressed: () => setState(() => _q = ''),
                      child: const Text('Clear search')),
              ])),
        for (final m in rows)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: _card(m)),
      ]);

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'approvals',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Worker approvals'),
          body: !adminBackendReady
              ? const AdminEmptyState()
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey(_refresh),
                  stream: FirebaseFirestore.instance
                      .collection('workers')
                      .where('status', isEqualTo: 'under_review')
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('admin approvals', snap.error!);
                      return AdminEmptyState(
                          onRefresh: () => setState(() => _refresh++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snap.data!.docs.isEmpty) {
                      return const FriendlyEmpty(
                        icon: Icons.how_to_reg_outlined,
                        title: 'No applications to review',
                        subtitle:
                            'Worker applications will appear here as soon as they arrive.',
                      );
                    }
                    final rows = snap.data!.docs
                        .map((d) => {...d.data(), 'id': d.id})
                        .where((m) =>
                            m['status'] == 'under_review' &&
                            !_hidden.contains('${m['id']}'))
                        .where(_matches)
                        .toList();
                    return _list(rows);
                  },
                ),
          bottomNavigationBar: const AdminNav(index: 1),
        ),
      );
}

// ------------------------------------------------------------ payments

/// SCR-137 Payment review queue.
class AdminPaymentsScreen extends StatefulWidget {
  const AdminPaymentsScreen({super.key});
  @override
  State<AdminPaymentsScreen> createState() => _AdminPaymentsState();
}

class _AdminPaymentsState extends State<AdminPaymentsScreen> {
  String _q = '';
  int _refresh = 0;
  final Set<String> _hidden = {};

  bool _matches(Map<String, dynamic> m) =>
      _q.isEmpty ||
      '${m['workerName']} ${m['method']} ${m['reference']}'
          .toLowerCase()
          .contains(_q.toLowerCase());

  Future<void> _verify(Map<String, dynamic> m) async {
    if (!await ensureStepUp(context) || !mounted) return;
    setState(() => _hidden.add('${m['id']}'));
    final ok = await adminCall(context, 'verifyPayment', {'paymentId': m['id']},
        doneMessage: 'Payment verified.',
        auditDetails: {
          'paymentId': '${m['id']}',
          'workerId': '${m['workerId'] ?? ''}'
        });
    if (!ok && mounted) setState(() => _hidden.remove('${m['id']}'));
  }

  Future<void> _reject(Map<String, dynamic> m) async {
    final reason = await promptReason(context,
        title: 'Reject payment?', hint: 'The worker will see this reason');
    if (reason == null || !mounted) return;

    if (!await ensureStepUp(context) || !mounted) return;
    setState(() => _hidden.add('${m['id']}'));
    final ok = await adminCall(
        context, 'rejectPayment', {'paymentId': m['id'], 'reason': reason},
        doneMessage: 'Payment rejected.',
        auditDetails: {
          'paymentId': '${m['id']}',
          'workerId': '${m['workerId'] ?? ''}'
        });
    if (!ok && mounted) setState(() => _hidden.remove('${m['id']}'));
  }

  Widget _card(Map<String, dynamic> m) {
    final evidence = adminStr(m, 'screenshotUrl', adminStr(m, 'evidenceUrl'));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text(adminStr(m, 'workerName', 'Worker'),
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15))),
            Text(pkr(adminNum(m, 'amount')),
                style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                    fontSize: 17)),
          ]),
          const SizedBox(height: 4),
          Text('${adminStr(m, 'method')} • Ref ${adminStr(m, 'reference')}',
              style: const TextStyle(color: AppColors.textSecondary)),
          if (fmtAdminDate(m['createdAt']).isNotEmpty)
            Text(fmtAdminDate(m['createdAt']),
                style: const TextStyle(
                    fontSize: 12, color: AppColors.textSecondary)),
          AdminPaymentStatusLine(info: paymentStatusInfo(m)),
          if (evidence.isNotEmpty) ...[
            const SizedBox(height: 6),
            const Text('Payment evidence:',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
            SelectableText(evidence,
                style: const TextStyle(
                    fontSize: 12, color: AppColors.primaryPressed)),
          ],
          const SizedBox(height: 6),
          const Text(
              'Verify by matching against the merchant statement. '
              'A screenshot alone is not proof.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
                child: FilledButton.icon(
                    icon: const Icon(Icons.check, size: 18),
                    onPressed: () => _verify(m),
                    label: const Text('Verify'))),
            const SizedBox(width: 10),
            Expanded(
                child: OutlinedButton.icon(
                    icon: const Icon(Icons.close, size: 18),
                    style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.danger),
                    onPressed: () => _reject(m),
                    label: const Text('Reject'))),
          ]),
        ]),
      ),
    );
  }

  Widget _list(List<Map<String, dynamic>> rows) =>
      ListView(padding: const EdgeInsets.only(bottom: 16), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(children: [
            Expanded(
                child: AdminSearchField(
                    hint: 'Search by worker or reference',
                    onChanged: (v) => setState(() => _q = v))),
            TextButton(
                onPressed: () => context.push('/admin/settings'),
                child: const Text('Fee settings')),
          ]),
        ),
        if (rows.isEmpty)
          Padding(
              padding: const EdgeInsets.all(24),
              child: Column(children: [
                const Text('No payments to review.',
                    textAlign: TextAlign.center),
                if (_q.isNotEmpty)
                  TextButton(
                      onPressed: () => setState(() => _q = ''),
                      child: const Text('Clear search')),
              ])),
        for (final m in rows)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: _card(m)),
      ]);

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'payments',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Payments'),
          body: !adminBackendReady
              ? const AdminEmptyState()
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey(_refresh),
                  stream: FirebaseFirestore.instance
                      .collection('feePayments')
                      .where('status', isEqualTo: 'pending')
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('admin payments', snap.error!);
                      return AdminEmptyState(
                          onRefresh: () => setState(() => _refresh++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snap.data!.docs.isEmpty) {
                      return const FriendlyEmpty(
                        icon: Icons.payments_outlined,
                        title: 'No payments to review',
                        subtitle:
                            'Worker fee payments will appear here as soon as they arrive.',
                      );
                    }
                    final rows = snap.data!.docs
                        .map((d) => {...d.data(), 'id': d.id})
                        .where((m) =>
                            m['status'] == 'pending' &&
                            !_hidden.contains('${m['id']}'))
                        .where(_matches)
                        .toList();
                    return _list(rows);
                  },
                ),
          bottomNavigationBar: const AdminNav(index: 2),
        ),
      );
}

// ------------------------------------------------------------ categories

/// SCR-129/130 Categories: add, edit, enable/disable (soft delete),
/// reorder, pricing mode. Step-up required for real changes.
class AdminCategoriesScreen extends StatefulWidget {
  const AdminCategoriesScreen({super.key});
  @override
  State<AdminCategoriesScreen> createState() => _AdminCategoriesState();
}

class _AdminCategoriesState extends State<AdminCategoriesScreen> {
  String _q = '';
  int _refresh = 0;

  Future<void> _edit({Map<String, dynamic>? existing}) async {
    final name = TextEditingController(text: adminStr(existing, 'name'));
    var pricing = adminStr(existing, 'pricingMode', 'negotiable');
    if (pricing != 'fixed' && pricing != 'negotiable') pricing = 'negotiable';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) => AlertDialog(
          title: Text(existing == null ? 'New category' : 'Edit category'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Category name')),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: pricing,
              decoration: const InputDecoration(labelText: 'Pricing mode'),
              items: const [
                DropdownMenuItem(
                    value: 'negotiable', child: Text('Negotiable price')),
                DropdownMenuItem(value: 'fixed', child: Text('Fixed price')),
              ],
              onChanged: (v) => setLocal(() => pricing = v ?? pricing),
            ),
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
      ),
    );
    if (ok != true || name.text.trim().isEmpty || !mounted) return;
    if (!adminBackendReady) {
      adminSnack(
          context, 'Sign in with your admin account to change categories.');
      return;
    }
    if (!await ensureStepUp(context) || !mounted) return;
    try {
      final col = FirebaseFirestore.instance.collection('categories');
      if (existing == null) {
        await col.add({
          'name': name.text.trim(),
          'active': true,
          'pricingMode': pricing,
          'sortOrder': 999,
          'createdAt': FieldValue.serverTimestamp(),
        });
      } else {
        await col.doc('${existing['id']}').update({
          'name': name.text.trim(),
          'pricingMode': pricing,
        });
      }
      await auditAdmin('category_change');
      if (mounted) adminSnack(context, 'Category saved.');
    } catch (e) {
      logLoadError('admin category save', e);
      if (mounted) {
        adminSnack(context, 'Could not save. Check permissions.');
      }
    }
  }

  Future<void> _toggle(Map<String, dynamic> m, bool value) async {
    if (!adminBackendReady) {
      adminSnack(
          context, 'Sign in with your admin account to change categories.');
      return;
    }
    if (!await ensureStepUp(context) || !mounted) return;
    await FirebaseFirestore.instance
        .collection('categories')
        .doc('${m['id']}')
        .update({'active': value});
    await auditAdmin('category_toggle');
  }

  Future<void> _move(
      List<Map<String, dynamic>> rows, int index, int delta) async {
    final other = index + delta;
    if (other < 0 || other >= rows.length) return;
    if (!adminBackendReady) {
      adminSnack(
          context, 'Sign in with your admin account to change categories.');
      return;
    }
    if (!await ensureStepUp(context) || !mounted) return;
    final batch = FirebaseFirestore.instance.batch();
    final col = FirebaseFirestore.instance.collection('categories');
    batch.update(col.doc('${rows[index]['id']}'),
        {'sortOrder': adminNum(rows[other], 'sortOrder', other + 1)});
    batch.update(col.doc('${rows[other]['id']}'),
        {'sortOrder': adminNum(rows[index], 'sortOrder', index + 1)});
    await batch.commit();
    await auditAdmin('category_reorder');
  }

  Widget _list(List<Map<String, dynamic>> rows) {
    final sorted = [...rows]..sort((a, b) =>
        adminNum(a, 'sortOrder', 999).compareTo(adminNum(b, 'sortOrder', 999)));
    final visible = sorted
        .where((m) =>
            _q.isEmpty ||
            adminStr(m, 'name').toLowerCase().contains(_q.toLowerCase()))
        .toList();
    return ListView(padding: const EdgeInsets.only(bottom: 80), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: AdminSearchField(
            hint: 'Search categories',
            onChanged: (v) => setState(() => _q = v)),
      ),
      if (visible.isEmpty)
        const Padding(
            padding: EdgeInsets.all(24),
            child: Text('No categories yet. Tap + to add the first one.',
                textAlign: TextAlign.center)),
      for (var i = 0; i < visible.length; i++)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Column(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      icon: const Icon(Icons.arrow_upward, size: 18),
                      visualDensity: VisualDensity.compact,
                      onPressed: i == 0
                          ? null
                          : () =>
                              _move(sorted, sorted.indexOf(visible[i]), -1)),
                  IconButton(
                      icon: const Icon(Icons.arrow_downward, size: 18),
                      visualDensity: VisualDensity.compact,
                      onPressed: i == visible.length - 1
                          ? null
                          : () => _move(sorted, sorted.indexOf(visible[i]), 1)),
                ]),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(adminStr(visible[i], 'name'),
                            style:
                                const TextStyle(fontWeight: FontWeight.w700)),
                        Text(
                            '${visible[i]['active'] != false ? 'Visible to customers' : 'Disabled'}'
                            ' • ${adminStr(visible[i], 'pricingMode', 'negotiable')} price',
                            style: const TextStyle(
                                fontSize: 12, color: AppColors.textSecondary)),
                      ]),
                ),
                IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    onPressed: () => _edit(existing: visible[i])),
                Switch(
                  value: visible[i]['active'] != false,
                  onChanged: (v) => _toggle(visible[i], v),
                ),
              ]),
            ),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'categories',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Categories', showBack: true),
          body: !adminBackendReady
              ? const AdminEmptyState()
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey(_refresh),
                  stream: FirebaseFirestore.instance
                      .collection('categories')
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('admin categories', snap.error!);
                      return AdminEmptyState(
                          onRefresh: () => setState(() => _refresh++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snap.data!.docs.isEmpty) {
                      // Clean empty list: the + button adds the
                      // first live category.
                      return _list(const []);
                    }
                    final rows = snap.data!.docs
                        .map((d) => {...d.data(), 'id': d.id})
                        .toList();
                    return _list(rows);
                  },
                ),
          floatingActionButton: FloatingActionButton(
              onPressed: () => _edit(), child: const Icon(Icons.add)),
          bottomNavigationBar: const AdminNav(index: 4),
        ),
      );
}

// ------------------------------------------------------------ fee settings

/// SCR-136 Fee settings. SuperAdmin only, step-up on save.
class AdminSettingsScreen extends StatefulWidget {
  const AdminSettingsScreen({super.key});
  @override
  State<AdminSettingsScreen> createState() => _AdminSettingsState();
}

class _AdminSettingsState extends State<AdminSettingsScreen> {
  final _fee = TextEditingController(text: '500');
  final _easypaisa = TextEditingController();
  final _jazzcash = TextEditingController();
  final _merchant = TextEditingController();
  bool _loaded = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!adminBackendReady) {
      setState(() {
        _loaded = true;
        _loadFailed = true;
      });
      return;
    }
    try {
      final doc = await FirebaseFirestore.instance
          .collection('settings')
          .doc('fees')
          .get();
      final m = doc.data() ?? const <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _fee.text = '${adminNum(m, 'registrationFee', 500).toInt()}';
        _easypaisa.text = adminStr(m, 'easypaisaNumber');
        _jazzcash.text = adminStr(m, 'jazzcashNumber');
        _merchant.text = adminStr(m, 'merchantAccount');
        _loaded = true;
      });
    } catch (e) {
      logLoadError('admin fee settings', e);
      if (mounted) {
        setState(() {
          _loaded = true;
          _loadFailed = true;
        });
      }
    }
  }

  Future<void> _save() async {
    if (!adminBackendReady) {
      adminSnack(
          context, 'Sign in with your admin account to save fee settings.');
      return;
    }
    if (!await ensureStepUp(context) || !mounted) return;
    try {
      await FirebaseFirestore.instance.collection('settings').doc('fees').set({
        'registrationFee': int.tryParse(_fee.text.trim()) ?? 500,
        'easypaisaNumber': _easypaisa.text.trim(),
        'jazzcashNumber': _jazzcash.text.trim(),
        'merchantAccount': _merchant.text.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await auditAdmin('fee_settings_change');
      if (mounted) {
        setState(() => _loadFailed = false);
        adminSnack(context, 'Fee settings saved.');
      }
    } catch (e) {
      logLoadError('admin fee save', e);
      if (mounted) {
        adminSnack(
            context, 'Could not save. Check the server setup and permissions.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'settings',
        superAdminOnly: true,
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Fee settings',
              subtitle: 'SuperAdmin', showBack: true),
          body: !_loaded
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.all(16), children: [
                  if (_loadFailed) ...[
                    const AdminNotice(
                        message: 'Saved fee settings could not be read. '
                            'Check your connection, then load this '
                            'screen again before saving.'),
                    const SizedBox(height: 12),
                  ],
                  AppField(
                      controller: _fee,
                      hint: 'Worker registration fee (Rs.)',
                      icon: Icons.payments_outlined,
                      keyboard: TextInputType.number),
                  const SizedBox(height: 12),
                  AppField(
                      controller: _easypaisa,
                      hint: 'EasyPaisa number (workers send payments here)',
                      icon: Icons.phone_android,
                      keyboard: TextInputType.phone),
                  const SizedBox(height: 12),
                  AppField(
                      controller: _jazzcash,
                      hint: 'JazzCash number (workers send payments here)',
                      icon: Icons.phone_android,
                      keyboard: TextInputType.phone),
                  const SizedBox(height: 12),
                  AppField(
                      controller: _merchant,
                      hint: 'Merchant account (if any)',
                      icon: Icons.account_balance_outlined),
                  const SizedBox(height: 16),
                  PrimaryButton(label: 'Save fee settings', onPressed: _save),
                  const SizedBox(height: 12),
                  const Text(
                      'Provider keys and admin passwords stay on the server; '
                      'they are never stored in the app.',
                      style: TextStyle(color: AppColors.textSecondary)),
                ]),
          bottomNavigationBar: const AdminNav(index: 4),
        ),
      );
}

// ------------------------------------------------------------ support

/// SCR-149 Support tickets + moderation shortcuts.
class AdminSupportScreen extends StatefulWidget {
  const AdminSupportScreen({super.key});
  @override
  State<AdminSupportScreen> createState() => _AdminSupportState();
}

class _AdminSupportState extends State<AdminSupportScreen> {
  String _q = '';
  int _refresh = 0;
  final Set<String> _hidden = {};

  Future<void> _resolve(Map<String, dynamic> m,
      {required DocumentReference? ref}) async {
    if (ref == null) return;
    setState(() => _hidden.add('${m['id']}'));
    try {
      await ref.update({'status': 'resolved'});
      await auditAdmin('support_resolve');
      if (mounted) adminSnack(context, 'Ticket resolved.');
    } on FirebaseException catch (e) {
      if (mounted) {
        setState(() => _hidden.remove('${m['id']}'));
        adminSnack(context,
            'Could not resolve this ticket. Please try again.\nCode: ${e.code}');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _hidden.remove('${m['id']}'));
        adminSnack(context,
            'Could not resolve this ticket. Please try again.\nCode: internal');
      }
    }
  }

  bool _matches(Map<String, dynamic> m) =>
      _q.isEmpty ||
      '${m['subject']} ${m['message']}'
          .toLowerCase()
          .contains(_q.toLowerCase());

  Widget _moderationLinks() => const Column(children: [
        AdminSectionTitle('Moderation'),
        AdminModuleTile(
            icon: Icons.rate_review_outlined,
            title: 'Review moderation',
            subtitle: 'Hide or unhide reviews',
            route: '/admin/reviews'),
        AdminModuleTile(
            icon: Icons.flag_outlined,
            title: 'Reports',
            subtitle: 'View user reports',
            route: '/admin/reports'),
        AdminModuleTile(
            icon: Icons.forum_outlined,
            title: 'Reported chats',
            subtitle: 'Read-only chat view',
            route: '/admin/chats'),
      ]);

  Widget _ticketCard(Map<String, dynamic> m,
      {required DocumentReference? ref}) {
    final status = adminStr(m, 'status', 'open');
    return Card(
      child: ListTile(
        title: Text(adminStr(m, 'subject', 'Ticket'),
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text([
          adminStr(m, 'message'),
          if (fmtAdminDate(m['createdAt']).isNotEmpty)
            fmtAdminDate(m['createdAt']),
        ].where((s) => s.isNotEmpty).join('\n')),
        trailing: status == 'resolved'
            ? const AdminStatusChip('resolved')
            : TextButton(
                onPressed: () => _resolve(m, ref: ref),
                child: const Text('Resolve')),
      ),
    );
  }

  Widget _list(List<Widget> tickets) =>
      ListView(padding: const EdgeInsets.only(bottom: 16), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: AdminSearchField(
              hint: 'Search tickets', onChanged: (v) => setState(() => _q = v)),
        ),
        if (tickets.isEmpty)
          const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No open support tickets.',
                  textAlign: TextAlign.center)),
        for (final t in tickets)
          Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: t),
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _moderationLinks()),
      ]);

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'support',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Support tickets'),
          body: !adminBackendReady
              ? const AdminEmptyState()
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey(_refresh),
                  stream: FirebaseFirestore.instance
                      .collection('supportTickets')
                      .where('status', isEqualTo: 'open')
                      .limit(50)
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('admin support', snap.error!);
                      return AdminEmptyState(
                          onRefresh: () => setState(() => _refresh++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final tickets = snap.data!.docs
                        .where((d) =>
                            d.data()['status'] == 'open' &&
                            !_hidden.contains(d.id))
                        .where((d) => _matches(d.data()))
                        .map((d) => _ticketCard({...d.data(), 'id': d.id},
                            ref: d.reference))
                        .toList();
                    return _list(tickets);
                  },
                ),
          bottomNavigationBar: const AdminNav(index: 3),
        ),
      );
}

// ------------------------------------------------------------ more

/// Admin "More" menu: only modules the account may open are listed.
class AdminMoreScreen extends StatelessWidget {
  const AdminMoreScreen({super.key});

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'dashboard',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Admin modules'),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            if (AdminSession.email != null)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.admin_panel_settings_outlined,
                      color: AppColors.primary),
                  title: Text(AdminSession.email!,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('Role: ${AdminSession.role ?? 'Admin'}'),
                ),
              ),
            const AdminSectionTitle('People'),
            if (adminCan('users'))
              const AdminModuleTile(
                  icon: Icons.people_outline,
                  title: 'Users & customers',
                  route: '/admin/users'),
            if (adminCan('workers'))
              const AdminModuleTile(
                  icon: Icons.engineering_outlined,
                  title: 'All workers',
                  route: '/admin/workers'),
            if (adminCan('approvals'))
              const AdminModuleTile(
                  icon: Icons.how_to_reg_outlined,
                  title: 'Worker approvals',
                  route: '/admin/approvals'),
            const AdminSectionTitle('Operations'),
            if (adminCan('requests'))
              const AdminModuleTile(
                  icon: Icons.assignment_outlined,
                  title: 'Requests',
                  route: '/admin/requests'),
            if (adminCan('bookings'))
              const AdminModuleTile(
                  icon: Icons.event_available_outlined,
                  title: 'Bookings',
                  route: '/admin/bookings'),
            if (adminCan('payments'))
              const AdminModuleTile(
                  icon: Icons.payments_outlined,
                  title: 'Fee payments',
                  route: '/admin/payments'),
            if (adminCan('categories'))
              const AdminModuleTile(
                  icon: Icons.category_outlined,
                  title: 'Categories',
                  route: '/admin/categories'),
            if (adminCan('locations'))
              const AdminModuleTile(
                  icon: Icons.place_outlined,
                  title: 'Popular areas',
                  route: '/admin/locations'),
            if (adminCan('announcements'))
              const AdminModuleTile(
                  icon: Icons.campaign_outlined,
                  title: 'Announcements',
                  route: '/admin/announcements'),
            if (adminCan('analytics'))
              const AdminModuleTile(
                  icon: Icons.bar_chart_outlined,
                  title: 'Analytics',
                  route: '/admin/analytics'),
            const AdminSectionTitle('Support & moderation'),
            if (adminCan('support')) ...[
              const AdminModuleTile(
                  icon: Icons.support_agent,
                  title: 'Support tickets',
                  route: '/admin/support'),
              const AdminModuleTile(
                  icon: Icons.rate_review_outlined,
                  title: 'Review moderation',
                  route: '/admin/reviews'),
              const AdminModuleTile(
                  icon: Icons.flag_outlined,
                  title: 'Reports',
                  route: '/admin/reports'),
              const AdminModuleTile(
                  icon: Icons.forum_outlined,
                  title: 'Reported chats',
                  route: '/admin/chats'),
            ],
            if (adminCan('settings', superOnly: true)) ...[
              const AdminSectionTitle('SuperAdmin'),
              const AdminModuleTile(
                  icon: Icons.group_outlined,
                  title: 'Admin accounts & roles',
                  route: '/admin/accounts',
                  superOnly: true),
              const AdminModuleTile(
                  icon: Icons.payments_outlined,
                  title: 'Fee settings',
                  route: '/admin/settings',
                  superOnly: true),
              const AdminModuleTile(
                  icon: Icons.settings_outlined,
                  title: 'System settings',
                  route: '/admin/system',
                  superOnly: true),
              const AdminModuleTile(
                  icon: Icons.image_outlined,
                  title: 'App logo / Branding',
                  route: '/admin/branding',
                  superOnly: true),
              const AdminModuleTile(
                  icon: Icons.history_outlined,
                  title: 'Audit log',
                  route: '/admin/audit',
                  superOnly: true),
            ],
            const SizedBox(height: 18),
            OutlineButtonX(
                label: 'Lock Admin mode',
                icon: Icons.lock_outline,
                onPressed: () {
                  AdminSession.lock();
                  context.go('/admin-login');
                }),
            const SizedBox(height: 10),
            OutlineButtonX(
                label: 'Back to customer view',
                icon: Icons.home_outlined,
                onPressed: () => context.go('/home')),
            const SizedBox(height: 10),
            OutlineButtonX(
                label: 'Admin logout',
                icon: Icons.logout,
                onPressed: () async {
                  AdminSession.signOutReset();
                  await LocalProfile.instance.resetForSignOut();
                  if (adminBackendReady) {
                    await FirebaseAuth.instance.signOut();
                  }
                  if (context.mounted) context.go('/admin-login');
                }),
          ]),
          bottomNavigationBar: const AdminNav(index: 4),
        ),
      );
}
