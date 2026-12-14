import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import 'admin_core.dart';

/// Moderation, admin accounts, audit, system settings and analytics
/// modules (v5.1.2). See admin_ops.dart for the shared pattern.

// ------------------------------------------------------------ reviews

/// Review moderation: admin reads ALL reviews (including hidden);
/// public queries filter `hidden == false`.
class AdminReviewsScreen extends StatefulWidget {
  const AdminReviewsScreen({super.key});
  @override
  State<AdminReviewsScreen> createState() => _AdminReviewsState();
}

class _AdminReviewsState extends State<AdminReviewsScreen> {
  String _q = '';
  int _refresh = 0;

  /// Optimistic hidden-state overrides for real reviews, rolled
  /// back if the backend call fails (v5.1.7).
  final Map<String, bool> _hiddenOverride = {};

  Future<void> _setHidden(Map<String, dynamic> m, bool hidden) async {
    if (!await ensureStepUp(context) || !mounted) return;
    setState(() => _hiddenOverride['${m['id']}'] = hidden);
    final ok = await adminCall(
        context, 'adminModerateReview', {'reviewId': m['id'], 'hidden': hidden},
        doneMessage: hidden ? 'Review hidden.' : 'Review is now visible.');
    if (!ok && mounted) {
      setState(() => _hiddenOverride.remove('${m['id']}'));
    }
  }

  bool _matches(Map<String, dynamic> m) =>
      _q.isEmpty ||
      '${m['customerName']} ${m['text']}'
          .toLowerCase()
          .contains(_q.toLowerCase());

  Widget _card(Map<String, dynamic> m) {
    final hidden = _hiddenOverride['${m['id']}'] ?? (m['hidden'] == true);
    final rating = adminNum(m, 'rating').toInt();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text(adminStr(m, 'customerName', 'Customer'),
                    style: const TextStyle(fontWeight: FontWeight.w700))),
            AdminStatusChip(hidden ? 'hidden' : 'visible'),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            for (var i = 1; i <= 5; i++)
              Icon(i <= rating ? Icons.star : Icons.star_border,
                  size: 17, color: AppColors.accent),
            const SizedBox(width: 8),
            Text(fmtAdminDate(m['createdAt']),
                style: const TextStyle(
                    fontSize: 12, color: AppColors.textSecondary)),
          ]),
          const SizedBox(height: 6),
          Text(adminStr(m, 'text')),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: hidden
                ? FilledButton.icon(
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    label: const Text('Unhide'),
                    onPressed: () => _setHidden(m, false))
                : OutlinedButton.icon(
                    icon: const Icon(Icons.visibility_off_outlined, size: 18),
                    label: const Text('Hide review'),
                    style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.danger),
                    onPressed: () => _setHidden(m, true)),
          ),
        ]),
      ),
    );
  }

  Widget _list(List<Map<String, dynamic>> rows) =>
      ListView(padding: const EdgeInsets.only(bottom: 16), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: AdminSearchField(
              hint: 'Search reviews', onChanged: (v) => setState(() => _q = v)),
        ),
        if (rows.isEmpty)
          const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No review found.', textAlign: TextAlign.center)),
        for (final m in rows)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: _card(m)),
      ]);

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'support',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Review moderation', showBack: true),
          body: !adminBackendReady
              ? const AdminEmptyState()
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey(_refresh),
                  stream: FirebaseFirestore.instance
                      .collection('reviews')
                      .limit(100)
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('admin reviews', snap.error!);
                      return AdminEmptyState(
                          onRefresh: () => setState(() => _refresh++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snap.data!.docs.isEmpty) {
                      return const FriendlyEmpty(
                        icon: Icons.rate_review_outlined,
                        title: 'No reviews yet',
                        subtitle:
                            'Reviews will appear here as soon as they arrive.',
                      );
                    }
                    final rows = snap.data!.docs
                        .map((d) => {...d.data(), 'id': d.id})
                        .where(_matches)
                        .toList();
                    return _list(rows);
                  },
                ),
          bottomNavigationBar: const AdminNav(index: 3),
        ),
      );
}

// ------------------------------------------------------------ reports

class AdminReportsScreen extends StatefulWidget {
  const AdminReportsScreen({super.key});
  @override
  State<AdminReportsScreen> createState() => _AdminReportsState();
}

class _AdminReportsState extends State<AdminReportsScreen> {
  int _refresh = 0;
  final Set<String> _hidden = {};

  Future<void> _resolve(Map<String, dynamic> m,
      {required DocumentReference? ref}) async {
    if (ref == null) return;
    setState(() => _hidden.add('${m['id']}'));
    try {
      await ref.update({'status': 'resolved'});
      await auditAdmin('report_resolve');
      if (mounted) adminSnack(context, 'Report resolved.');
    } on FirebaseException catch (e) {
      if (mounted) {
        setState(() => _hidden.remove('${m['id']}'));
        adminSnack(context,
            'Could not resolve this report. Please try again.\nCode: ${e.code}');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _hidden.remove('${m['id']}'));
        adminSnack(context,
            'Could not resolve this report. Please try again.\nCode: internal');
      }
    }
  }

  Widget _card(Map<String, dynamic> m, {required DocumentReference? ref}) {
    final status = adminStr(m, 'status', 'open');
    return Card(
      child: ListTile(
        leading: const Icon(Icons.flag_outlined, color: AppColors.danger),
        title: Text(adminStr(m, 'reason', 'Report'),
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text([
          if (adminStr(m, 'reportedName').isNotEmpty)
            'Reported: ${adminStr(m, 'reportedName')}',
          if (adminStr(m, 'details').isNotEmpty) adminStr(m, 'details'),
          if (fmtAdminDate(m['createdAt']).isNotEmpty)
            fmtAdminDate(m['createdAt']),
        ].join('\n')),
        trailing: status == 'resolved'
            ? const AdminStatusChip('resolved')
            : TextButton(
                onPressed: () => _resolve(m, ref: ref),
                child: const Text('Resolve')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'support',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Reports', showBack: true),
          body: !adminBackendReady
              ? const AdminEmptyState()
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey(_refresh),
                  stream: FirebaseFirestore.instance
                      .collection('reports')
                      .where('status', isEqualTo: 'open')
                      .limit(100)
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('admin reports', snap.error!);
                      return AdminEmptyState(
                          onRefresh: () => setState(() => _refresh++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snap.data!.docs.isEmpty) {
                      return const FriendlyEmpty(
                        icon: Icons.flag_outlined,
                        title: 'No reports',
                        subtitle:
                            'User reports will appear here as soon as they arrive.',
                      );
                    }
                    final docs = snap.data!.docs
                        .where((d) =>
                            d.data()['status'] == 'open' &&
                            !_hidden.contains(d.id))
                        .toList();
                    if (docs.isEmpty) {
                      return const FriendlyEmpty(
                        icon: Icons.flag_outlined,
                        title: 'No open reports',
                        subtitle:
                            'User reports will appear here as soon as they arrive.',
                      );
                    }
                    return ListView(
                        padding: const EdgeInsets.only(bottom: 16),
                        children: [
                          for (final d in docs)
                            Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 8, 16, 0),
                                child: _card({...d.data(), 'id': d.id},
                                    ref: d.reference)),
                        ]);
                  },
                ),
          bottomNavigationBar: const AdminNav(index: 3),
        ),
      );
}

// ------------------------------------------------------------ reported chats

/// Read-only view of chats a user reported. Admin never sends
/// messages from here.
class AdminReportedChatsScreen extends StatefulWidget {
  const AdminReportedChatsScreen({super.key});
  @override
  State<AdminReportedChatsScreen> createState() => _AdminReportedChatsState();
}

class _AdminReportedChatsState extends State<AdminReportedChatsScreen> {
  int _refresh = 0;

  void _openChat(String chatId, String title) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Row(children: [
              Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w700))),
              const AdminStatusChip('read-only'),
            ]),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('chats')
                  .doc(chatId)
                  .collection('messages')
                  .orderBy('createdAt')
                  .limit(100)
                  .snapshots(),
              builder: (context, snap) {
                if (snap.hasError) {
                  logLoadError('admin chat read', snap.error!);
                  return const Center(
                      child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                        'Could not open the chat. Check permissions and server setup.',
                        textAlign: TextAlign.center),
                  ));
                }
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = snap.data!.docs;
                if (docs.isEmpty) {
                  return const Center(
                      child: Text('There are no messages in this chat.'));
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: docs.length,
                  itemBuilder: (_, i) {
                    final m = docs[i].data();
                    return Card(
                      child: ListTile(
                        title: Text(adminStr(m, 'text', '(attachment)')),
                        subtitle: Text(
                            '${adminStr(m, 'senderName', adminStr(m, 'senderId'))}'
                            ' • ${fmtAdminDate(m['createdAt'])}'),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'support',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Reported chats', showBack: true),
          body: !adminBackendReady
              ? const AdminEmptyState()
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey(_refresh),
                  stream: FirebaseFirestore.instance
                      .collection('chats')
                      .where('reported', isEqualTo: true)
                      .limit(50)
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('admin reported chats', snap.error!);
                      return AdminEmptyState(
                          onRefresh: () => setState(() => _refresh++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snap.data!.docs.isEmpty) {
                      return const FriendlyEmpty(
                        icon: Icons.forum_outlined,
                        title: 'No reported chats',
                        subtitle:
                            'Reported chats will appear here in read-only form.',
                      );
                    }
                    return ListView(
                        padding: const EdgeInsets.only(bottom: 16),
                        children: [
                          for (final d in snap.data!.docs)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                              child: Card(
                                child: ListTile(
                                  leading: const Icon(Icons.forum_outlined,
                                      color: AppColors.primary),
                                  title: Text(
                                      adminStr(d.data(), 'title',
                                          'Chat ${d.id.substring(0, 6)}'),
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700)),
                                  subtitle:
                                      Text(adminStr(d.data(), 'lastMessage')),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: () => _openChat(d.id,
                                      adminStr(d.data(), 'title', 'Chat')),
                                ),
                              ),
                            ),
                        ]);
                  },
                ),
          bottomNavigationBar: const AdminNav(index: 3),
        ),
      );
}

// ------------------------------------------------------------ admin accounts

/// SuperAdmin only: admin accounts, roles and modules.
class AdminAccountsScreen extends StatefulWidget {
  const AdminAccountsScreen({super.key});
  @override
  State<AdminAccountsScreen> createState() => _AdminAccountsState();
}

class _AdminAccountsState extends State<AdminAccountsScreen> {
  List<Map<String, dynamic>>? _admins;
  bool _loadFailed = false;
  bool _truncated = false;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    if (!adminBackendReady) {
      setState(() {
        _admins = [];
        _loadFailed = false;
        _loading = false;
        _error = null;
      });
      return;
    }
    try {
      final res = await adminCallable('adminListAccounts', const {});
      final list = res['admins'];
      if (!mounted) return;
      setState(() {
        _admins = list is List
            ? list
                .whereType<Map>()
                .map((e) => e.cast<String, dynamic>())
                .toList()
            : [];
        _truncated = res['truncated'] == true;
        _loadFailed = false;
        _loading = false;
        _error = null;
      });
    } on AdminCallException catch (e) {
      // Spark plan: adminListAccounts is not deployed, so the call
      // fails (internal/not-found). Fall back to a rules-gated
      // Firestore read instead of showing an internal error.
      if (e.code == 'internal' ||
          e.code == 'not-found' ||
          e.code == 'unavailable') {
        await _loadDirect();
        return;
      }
      if (!mounted) return;
      setState(() {
        _admins = [];
        _loadFailed = true;
        _loading = false;
        _error = e.message;
      });
    }
  }

  /// Direct Firestore fallback (no Cloud Functions): the signed-in
  /// admin from their ID-token claims, plus any user documents that
  /// carry admin markers. Rules only let an admin read these.
  Future<void> _loadDirect() async {
    final byUid = <String, Map<String, dynamic>>{};
    final me = FirebaseAuth.instance.currentUser;
    if (me != null && (AdminSession.role ?? '').isNotEmpty) {
      byUid[me.uid] = {
        'uid': me.uid,
        'email': AdminSession.email ?? me.email ?? '',
        'role': AdminSession.role,
        'modules': AdminSession.modules,
        'disabled': false,
      };
    }
    try {
      final snap =
          await FirebaseFirestore.instance.collection('users').limit(200).get();
      for (final d in snap.docs) {
        final m = d.data();
        final roles = m['roles'];
        final isAdminDoc = m['isAdmin'] == true ||
            (m['adminRole'] is String &&
                (m['adminRole'] as String).isNotEmpty) ||
            (roles is List &&
                (roles.contains('admin') || roles.contains('superAdmin')));
        if (!isAdminDoc) continue;
        byUid[d.id] = {
          'uid': d.id,
          'email': m['email'] ?? '',
          'role': m['adminRole'] ?? 'admin',
          'modules': m['adminModules'] is List ? m['adminModules'] : const [],
          'disabled': m['status'] == 'suspended',
        };
      }
    } catch (_) {
      // Keep the claims-derived entry; never surface an internal error.
    }
    if (!mounted) return;
    setState(() {
      _admins = byUid.values.toList();
      _truncated = false;
      _loadFailed = false;
      _loading = false;
      _error = null;
    });
  }

  Future<void> _create() async {
    final email = TextEditingController();
    final password = TextEditingController();
    var role = 'support';
    final modules = <String>{'dashboard', 'support'};
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) => AlertDialog(
          title: const Text('New admin account'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'Admin email')),
              TextField(
                  controller: password,
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: 'Temporary password',
                      hintText: 'At least 8 characters')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: role,
                decoration: const InputDecoration(labelText: 'Role'),
                items: [
                  for (final r in adminRoleNames)
                    DropdownMenuItem(value: r, child: Text(r))
                ],
                onChanged: (v) => setLocal(() => role = v ?? role),
              ),
              const SizedBox(height: 8),
              const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Modules',
                      style: TextStyle(fontWeight: FontWeight.w600))),
              Wrap(spacing: 6, children: [
                for (final m in adminModuleNames)
                  FilterChip(
                    label: Text(m, style: const TextStyle(fontSize: 12)),
                    selected: modules.contains(m),
                    onSelected: (v) =>
                        setLocal(() => v ? modules.add(m) : modules.remove(m)),
                  ),
              ]),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Create admin')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    if (!email.text.contains('@') || password.text.length < 8) {
      adminSnack(context,
          'Enter a valid email and a password of 8 or more characters.');
      return;
    }
    if (!adminBackendReady) {
      adminSnack(context,
          'Sign in with your admin account to create an admin account.');
      return;
    }
    if (!await ensureStepUp(context) || !mounted) return;
    final done = await adminCall(
        context,
        'adminCreateAccount',
        {
          'email': email.text.trim(),
          'password': password.text,
          'role': role,
          'modules': modules.toList(),
        },
        doneMessage: 'Admin account created.');
    if (done) await _load();
  }

  Future<void> _editRole(Map<String, dynamic> a) async {
    var role = adminStr(a, 'role', 'support');
    final modules = <String>{
      if (a['modules'] is List)
        for (final m in a['modules'] as List) '$m',
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) => AlertDialog(
          title: Text('Role — ${adminStr(a, 'email')}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: adminRoleNames.contains(role) ? role : 'support',
                decoration: const InputDecoration(labelText: 'Role'),
                items: [
                  for (final r in adminRoleNames)
                    DropdownMenuItem(value: r, child: Text(r))
                ],
                onChanged: (v) => setLocal(() => role = v ?? role),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 6, children: [
                for (final m in adminModuleNames)
                  FilterChip(
                    label: Text(m, style: const TextStyle(fontSize: 12)),
                    selected: modules.contains(m),
                    onSelected: (v) =>
                        setLocal(() => v ? modules.add(m) : modules.remove(m)),
                  ),
              ]),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Save role')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    if (!adminBackendReady) {
      adminSnack(
          context, 'Sign in with your admin account to change admin roles.');
      return;
    }
    if (!await ensureStepUp(context) || !mounted) return;
    final done = await adminCall(context, 'setAdminRole',
        {'uid': a['uid'], 'role': role, 'modules': modules.toList()},
        doneMessage: 'Role updated.');
    if (done) await _load();
  }

  Future<void> _suspend(Map<String, dynamic> a) async {
    final disabled = a['disabled'] == true;
    if (!await confirmAdminAction(context,
            title: disabled ? 'Restore admin?' : 'Suspend admin?',
            body: disabled
                ? '${adminStr(a, 'email')} will regain admin access. The role will need to be set again.'
                : '${adminStr(a, 'email')} will lose admin access.',
            confirmLabel: disabled ? 'Restore' : 'Suspend',
            danger: !disabled) ||
        !mounted) {
      return;
    }
    if (!adminBackendReady) {
      adminSnack(
          context, 'Sign in with your admin account to change admin access.');
      return;
    }
    if (!await ensureStepUp(context) || !mounted) return;
    final done = await adminCall(context, 'setAdminRole',
        {'uid': a['uid'], 'role': null, 'modules': const <String>[]},
        doneMessage: 'Admin access removed.');
    if (done) await _load();
  }

  Future<void> _resetTotp(Map<String, dynamic> a) async {
    if (!await confirmAdminAction(context,
            title: 'Reset authenticator?',
            body:
                '${adminStr(a, 'email')} will need to set up a new authenticator at the next sign-in.',
            confirmLabel: 'Reset TOTP',
            danger: true) ||
        !mounted) {
      return;
    }
    if (!adminBackendReady) {
      adminSnack(context,
          'Sign in with your admin account to reset an authenticator.');
      return;
    }
    if (!await ensureStepUp(context) || !mounted) return;
    await adminCall(context, 'adminTotpReset', {'uid': a['uid']},
        doneMessage: 'Authenticator reset.');
  }

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'settings',
        superAdminOnly: true,
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Admin accounts & roles',
              subtitle: 'SuperAdmin', showBack: true),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.only(bottom: 16), children: [
                  if (_loadFailed)
                    AdminNotice(
                        message: 'Admin accounts could not be loaded. '
                            'Sign in and check your connection.',
                        onRefresh: _load),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                      child: Text(_error!,
                          style: const TextStyle(color: AppColors.danger)),
                    ),
                  if (_truncated)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 10, 16, 0),
                      child: Text(
                          'Note: the list was long, so some accounts are not shown (truncated).',
                          style: TextStyle(color: AppColors.textSecondary)),
                    ),
                  if ((_admins ?? []).isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No admin account found.',
                          textAlign: TextAlign.center),
                    ),
                  for (final a in _admins ?? <Map<String, dynamic>>[])
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(children: [
                                  Expanded(
                                      child: Text(adminStr(a, 'email'),
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700))),
                                  AdminStatusChip(a['disabled'] == true
                                      ? 'suspended'
                                      : adminStr(a, 'role', 'admin')),
                                ]),
                                const SizedBox(height: 4),
                                Text(
                                    'Modules: ${a['modules'] is List ? (a['modules'] as List).join(', ') : '—'}',
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        color: AppColors.textSecondary)),
                                const SizedBox(height: 8),
                                Wrap(spacing: 8, children: [
                                  OutlinedButton(
                                      onPressed: () => _editRole(a),
                                      child: const Text('Role / modules')),
                                  OutlinedButton(
                                      onPressed: () => _resetTotp(a),
                                      child: const Text('Reset TOTP')),
                                  OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                          foregroundColor: AppColors.danger),
                                      onPressed: () => _suspend(a),
                                      child: Text(a['disabled'] == true
                                          ? 'Restore'
                                          : 'Suspend')),
                                ]),
                              ]),
                        ),
                      ),
                    ),
                ]),
          floatingActionButton: FloatingActionButton.extended(
              onPressed: _create,
              icon: const Icon(Icons.person_add_outlined),
              label: const Text('New admin')),
          bottomNavigationBar: const AdminNav(index: 4),
        ),
      );
}

// ------------------------------------------------------------ audit log

class AdminAuditScreen extends StatefulWidget {
  const AdminAuditScreen({super.key});
  @override
  State<AdminAuditScreen> createState() => _AdminAuditState();
}

class _AdminAuditState extends State<AdminAuditScreen> {
  String _q = '';
  int _refresh = 0;

  bool _matches(Map<String, dynamic> m) =>
      _q.isEmpty ||
      '${m['action']} ${m['actorEmail']} ${m['actorId']}'
          .toLowerCase()
          .contains(_q.toLowerCase());

  Widget _list(List<Map<String, dynamic>> rows) =>
      ListView(padding: const EdgeInsets.only(bottom: 16), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: AdminSearchField(
              hint: 'Search by action or admin email',
              onChanged: (v) => setState(() => _q = v)),
        ),
        if (rows.isEmpty)
          const Padding(
              padding: EdgeInsets.all(24),
              child:
                  Text('No audit entry found.', textAlign: TextAlign.center)),
        for (final m in rows)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Card(
              child: ListTile(
                leading: const Icon(Icons.history_outlined,
                    color: AppColors.primary),
                title: Text(adminStr(m, 'action', 'action'),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text([
                  adminStr(m, 'actorEmail', adminStr(m, 'actorId')),
                  fmtAdminDate(m['createdAt']),
                ].where((s) => s.isNotEmpty).join(' • ')),
              ),
            ),
          ),
      ]);

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'settings',
        superAdminOnly: true,
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Audit log',
              subtitle: 'SuperAdmin', showBack: true),
          body: !adminBackendReady
              ? const AdminEmptyState()
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey(_refresh),
                  stream: FirebaseFirestore.instance
                      .collection('auditLog')
                      .orderBy('createdAt', descending: true)
                      .limit(100)
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('admin audit', snap.error!);
                      return AdminEmptyState(
                          onRefresh: () => setState(() => _refresh++));
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snap.data!.docs.isEmpty) {
                      return const FriendlyEmpty(
                        icon: Icons.history_outlined,
                        title: 'The audit log is empty',
                        subtitle: 'Admin actions will be recorded here.',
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

// ------------------------------------------------------------ system settings

/// SuperAdmin only: `settings/system` doc.
class AdminSystemSettingsScreen extends StatefulWidget {
  const AdminSystemSettingsScreen({super.key});
  @override
  State<AdminSystemSettingsScreen> createState() => _AdminSystemSettingsState();
}

class _AdminSystemSettingsState extends State<AdminSystemSettingsScreen> {
  final _radius = TextEditingController(text: '10');
  final _expiry = TextEditingController(text: '15');
  final _otpAttempts = TextEditingController(text: '5');
  final _otpCooldown = TextEditingController(text: '60');
  final _minVersion = TextEditingController(text: '5.1.2');
  bool _maintenance = false;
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
          .doc('system')
          .get();
      final m = doc.data() ?? const <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _radius.text = '${adminNum(m, 'defaultRadiusKm', 10)}';
        _expiry.text = '${adminNum(m, 'requestExpiryMinutes', 15).toInt()}';
        _otpAttempts.text = '${adminNum(m, 'otpMaxAttempts', 5).toInt()}';
        _otpCooldown.text = '${adminNum(m, 'otpCooldownSeconds', 60).toInt()}';
        _minVersion.text = adminStr(m, 'minAppVersion', '5.1.2');
        _maintenance = m['maintenanceMode'] == true;
        _loaded = true;
      });
    } catch (e) {
      logLoadError('admin system settings', e);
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
          context, 'Sign in with your admin account to save system settings.');
      return;
    }
    if (!await ensureStepUp(context) || !mounted) return;
    try {
      await FirebaseFirestore.instance
          .collection('settings')
          .doc('system')
          .set({
        'defaultRadiusKm': double.tryParse(_radius.text.trim()) ?? 10,
        'requestExpiryMinutes': int.tryParse(_expiry.text.trim()) ?? 15,
        'otpMaxAttempts': int.tryParse(_otpAttempts.text.trim()) ?? 5,
        'otpCooldownSeconds': int.tryParse(_otpCooldown.text.trim()) ?? 60,
        'maintenanceMode': _maintenance,
        'minAppVersion': _minVersion.text.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await auditAdmin('system_settings_change');
      if (mounted) {
        setState(() => _loadFailed = false);
        adminSnack(context, 'System settings saved.');
      }
    } catch (e) {
      logLoadError('admin system save', e);
      if (mounted) {
        adminSnack(
            context, 'Could not save. Check the server setup and permissions.');
      }
    }
  }

  Widget _numField(TextEditingController c, String label, IconData icon) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: AppField(
            controller: c,
            hint: label,
            icon: icon,
            keyboard: TextInputType.number),
      );

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'settings',
        superAdminOnly: true,
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'System settings',
              subtitle: 'SuperAdmin', showBack: true),
          body: !_loaded
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.all(16), children: [
                  if (_loadFailed) ...[
                    const AdminNotice(
                        message: 'Saved system settings could not be '
                            'read. Check your connection, then load '
                            'this screen again before saving.'),
                    const SizedBox(height: 12),
                  ],
                  _numField(_radius, 'Default worker radius (km)',
                      Icons.radar_outlined),
                  _numField(_expiry, 'Request expiry (minutes)',
                      Icons.timer_outlined),
                  _numField(
                      _otpAttempts, 'OTP max attempts', Icons.pin_outlined),
                  _numField(_otpCooldown, 'OTP resend cooldown (seconds)',
                      Icons.hourglass_bottom_outlined),
                  AppField(
                      controller: _minVersion,
                      hint: 'Minimum app version (force update)',
                      icon: Icons.system_update_outlined),
                  const SizedBox(height: 8),
                  Card(
                    child: SwitchListTile(
                      title: const Text('Maintenance mode',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: const Text(
                          'When this is on, users will see a maintenance message.'),
                      value: _maintenance,
                      onChanged: (v) => setState(() => _maintenance = v),
                    ),
                  ),
                  const SizedBox(height: 16),
                  PrimaryButton(
                      label: 'Save system settings', onPressed: _save),
                ]),
          bottomNavigationBar: const AdminNav(index: 4),
        ),
      );
}

// ------------------------------------------------------------ analytics

class AdminAnalyticsScreen extends StatefulWidget {
  const AdminAnalyticsScreen({super.key});
  @override
  State<AdminAnalyticsScreen> createState() => _AdminAnalyticsState();
}

class _AdminAnalyticsState extends State<AdminAnalyticsScreen> {
  bool _loading = true;
  bool _loadFailed = false;
  List<(String, num)> _byCategory = const [];
  List<(String, num)> _byArea = const [];
  List<(String, num)> _noResult = const [];
  int _totalRequests = 0;
  int _completed = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _emptyState({bool failed = false}) {
    if (!mounted) return;
    setState(() {
      _loadFailed = failed;
      _loading = false;
      _byCategory = const [];
      _byArea = const [];
      _noResult = const [];
      _totalRequests = 0;
      _completed = 0;
    });
  }

  Future<void> _load() async {
    if (!adminBackendReady) {
      _emptyState(failed: true);
      return;
    }
    try {
      final db = FirebaseFirestore.instance;
      final requests = await db.collection('requests').limit(500).get();
      if (requests.docs.isEmpty) {
        _emptyState();
        return;
      }
      final cat = <String, int>{};
      final area = <String, int>{};
      final expired = <String, int>{};
      for (final d in requests.docs) {
        final m = d.data();
        final c = adminStr(m, 'category', 'Other');
        cat[c] = (cat[c] ?? 0) + 1;
        final loc = m['location'];
        final a = loc is Map
            ? adminStr(loc.cast<String, dynamic>(), 'areaLabel')
            : adminStr(m, 'areaLabel');
        if (a.isNotEmpty) area[a] = (area[a] ?? 0) + 1;
        if (m['status'] == 'expired') expired[c] = (expired[c] ?? 0) + 1;
      }
      final bookings = await db
          .collection('bookings')
          .where('status', isEqualTo: 'completed')
          .count()
          .get();
      List<(String, num)> sorted(Map<String, int> m) =>
          (m.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
              .take(6)
              .map((e) => (e.key, e.value as num))
              .toList();
      if (!mounted) return;
      setState(() {
        _loadFailed = false;
        _loading = false;
        _byCategory = sorted(cat);
        _byArea = sorted(area);
        _noResult = sorted(expired);
        _totalRequests = requests.docs.length;
        _completed = bookings.count ?? 0;
      });
    } catch (e) {
      logLoadError('admin analytics', e);
      _emptyState(failed: true);
    }
  }

  Widget _barsCard(String title, List<(String, num)> rows,
      {String emptyText = 'No data yet.'}) {
    final maxV = rows.fold<num>(1, (m, r) => r.$2 > m ? r.$2 : m);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text(title,
                    style: const TextStyle(fontWeight: FontWeight.w700))),
          ]),
          const SizedBox(height: 8),
          if (rows.isEmpty)
            Text(emptyText,
                style: const TextStyle(color: AppColors.textSecondary))
          else
            for (final (label, value) in rows)
              AdminHBar(label: label, value: value, max: maxV),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AdminGate(
        module: 'analytics',
        builder: (context) => Scaffold(
          appBar: adminBar(context, 'Analytics', showBack: true),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.all(16), children: [
                  if (_loadFailed) ...[
                    AdminNotice(
                        message: 'Analytics could not be loaded. '
                            'Sign in and check your connection.',
                        onRefresh: _load),
                    const SizedBox(height: 12),
                  ] else if (_totalRequests == 0) ...[
                    const AdminNotice(
                        message: 'No requests recorded yet. Analytics '
                            'will appear as customers post requests.'),
                    const SizedBox(height: 12),
                  ],
                  Row(children: [
                    Expanded(
                        child: AdminKpiCard(
                            icon: Icons.assignment_outlined,
                            label: 'Total requests',
                            value: '$_totalRequests')),
                    const SizedBox(width: 10),
                    Expanded(
                        child: AdminKpiCard(
                            icon: Icons.task_alt_outlined,
                            label: 'Completed jobs',
                            value: '$_completed')),
                  ]),
                  const AdminSectionTitle('Top categories'),
                  _barsCard('Requests by category', _byCategory),
                  const AdminSectionTitle('Top areas / cities'),
                  _barsCard('Requests by area', _byArea),
                  const AdminSectionTitle('No-result demand (expired)'),
                  _barsCard('Expired requests by category', _noResult,
                      emptyText: 'No expired requests — demand is being met.'),
                ]),
          bottomNavigationBar: const AdminNav(index: 4),
        ),
      );
}
