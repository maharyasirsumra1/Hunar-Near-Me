import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/app_config.dart';
import '../../core/data/journey_logic.dart'
    show
        FeeStatusInfo,
        approveWorkerFields,
        feeStatusInfo,
        notificationDocShape,
        statusLabel,
        workerApprovable;
import '../../core/data/notifications.dart'
    show NotificationHost, sendPushBestEffort;
import '../../core/data/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/widgets.dart';

/// Shared admin plumbing (v5.1.2): session lock, role gate, step-up
/// (password + TOTP), callable wrapper and the small shared widgets
/// every admin module uses.
///
/// This file is only reachable from the private Admin build
/// (`--dart-define=ADMIN_BUILD=true`); in the public build every
/// reference to it sits behind a const-false branch and tree-shakes
/// out. See lib/core/build_flags.dart.

bool get adminBackendReady => Firebase.apps.isNotEmpty;

/// Admin session state (SRS FR-ADM-M7): locks after 30 minutes of
/// inactivity and whenever the app goes to the background. Unlocking
/// needs the admin password again, plus a TOTP code when the account
/// has an authenticator enrolled. The step-up token issued by
/// `adminTotpVerify` lives only in memory and is attached to
/// sensitive callable payloads while it is valid.
class AdminSession {
  static DateTime? _lastActivity;
  static bool locked = true;

  /// Step-up token from adminTotpVerify (memory only, never stored).
  static String? stepUpToken;
  static DateTime? stepUpExpiresAt;

  /// Null = not checked yet this session.
  static bool? totpEnrolled;
  static int? backupCodesRemaining;

  /// Cached from the ID-token claims by AdminGate / admin login.
  static String? role;
  static List<String> modules = const [];
  static String? email;

  static void touch() => _lastActivity = DateTime.now();

  static bool get expired =>
      _lastActivity == null ||
      DateTime.now().difference(_lastActivity!) > const Duration(minutes: 30);

  static bool get hasStepUp =>
      stepUpToken != null &&
      (stepUpExpiresAt == null || DateTime.now().isBefore(stepUpExpiresAt!));

  static void storeStepUp(String? token, Object? expiresAt) {
    if (token == null || token.isEmpty) return;
    stepUpToken = token;
    stepUpExpiresAt = parseAdminDate(expiresAt) ??
        DateTime.now().add(const Duration(minutes: 10));
  }

  static void markUnlocked() {
    locked = false;
    touch();
  }

  static void lock() {
    locked = true;
    stepUpToken = null;
    stepUpExpiresAt = null;
  }

  static void signOutReset() {
    lock();
    totpEnrolled = null;
    backupCodesRemaining = null;
    role = null;
    modules = const [];
    email = null;
    _lastActivity = null;
  }

  /// Adds the step-up token to a callable payload when we hold a
  /// valid one. The server only requires it from TOTP-enrolled
  /// admins, so sending it whenever available is always safe.
  static Map<String, dynamic> withStepUp(Map<String, dynamic> data) => {
        ...data,
        if (hasStepUp && !data.containsKey('stepUpToken'))
          'stepUpToken': stepUpToken,
      };
}

DateTime? parseAdminDate(Object? v) {
  if (v is Timestamp) return v.toDate();
  if (v is DateTime) return v;
  if (v is num) {
    // Epoch seconds or milliseconds from a callable response.
    final ms = v > 100000000000 ? v.toInt() : (v * 1000).toInt();
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }
  if (v is String) return DateTime.tryParse(v);
  if (v is Map) {
    final s = v['_seconds'] ?? v['seconds'];
    if (s is num) {
      return DateTime.fromMillisecondsSinceEpoch((s * 1000).toInt());
    }
  }
  return null;
}

String fmtAdminDate(Object? v) {
  final d = parseAdminDate(v);
  if (d == null) return '';
  final now = DateTime.now();
  final sameDay =
      d.year == now.year && d.month == now.month && d.day == now.day;
  final hh = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final mm = d.minute.toString().padLeft(2, '0');
  final ap = d.hour >= 12 ? 'PM' : 'AM';
  if (sameDay) return 'Today $hh:$mm $ap';
  return '${d.day}/${d.month}/${d.year} $hh:$mm $ap';
}

String adminStr(Map<String, dynamic>? m, String key, [String fallback = '']) {
  final v = m?[key];
  if (v == null) return fallback;
  final s = '$v'.trim();
  return s.isEmpty ? fallback : s;
}

num adminNum(Map<String, dynamic>? m, String key, [num fallback = 0]) {
  final v = m?[key];
  return v is num ? v : fallback;
}

void adminSnack(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// Best-effort audit entry (FR-ADM-M9). Server rules/functions remain
/// the authority; a denied write never blocks the admin action.
Future<void> auditAdmin(String action,
    [Map<String, dynamic> details = const {}]) async {
  if (!adminBackendReady) return;
  try {
    await FirebaseFirestore.instance.collection('auditLog').add({
      'action': action,
      'actorId': FirebaseAuth.instance.currentUser?.uid,
      'actorEmail': FirebaseAuth.instance.currentUser?.email,
      'appVersion': AppConfig.appVersion,
      ...details,
      'createdAt': FieldValue.serverTimestamp(),
    });
  } catch (_) {}
}

// ------------------------------------------------------------ callables

class AdminCallException implements Exception {
  AdminCallException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}

/// Plain English wording for callable failures, no raw codes.
/// The server message is used when it already reads plainly;
/// unknown codes are reported as internal, never shown raw.
String plainCallableError(String? code, String? serverMessage) {
  // A bare code word from the server (e.g. "internal") is not a
  // message; never show it to the user.
  final raw = serverMessage?.trim();
  if (raw == null ||
      raw.isEmpty ||
      raw == code ||
      const {'internal', 'unknown', 'unavailable', 'not-found'}
          .contains(raw.toLowerCase())) {
    serverMessage = null;
  }
  switch (code) {
    case 'permission-denied':
      return '${serverMessage ?? 'This account is not allowed to do that.'}';
    case 'unauthenticated':
      return 'Your session has expired. Please sign in again.';
    case 'not-found':
      return '${serverMessage ?? 'Not found on the server. Check that the functions are deployed.'}';
    case 'already-exists':
      return serverMessage ?? 'Already exists.';
    case 'resource-exhausted':
      return 'Too many attempts. Please wait and try again.';
    case 'invalid-argument':
      return '${serverMessage ?? 'Please check the details and try again.'}';
    case 'failed-precondition':
      return '${serverMessage ?? 'This cannot be done right now.'}';
    case 'unavailable':
    case 'deadline-exceeded':
      return 'Could not reach the server. Check your connection and try again.';
    default:
      return '${serverMessage ?? 'Something went wrong. Please try again.'}';
  }
}

Map<String, dynamic> _asStringMap(Object? v) {
  if (v is Map) {
    return v.map((k, value) => MapEntry('$k', _deepConvert(value)));
  }
  return const {};
}

Object? _deepConvert(Object? v) {
  if (v is Map) return _asStringMap(v);
  if (v is List) return v.map(_deepConvert).toList();
  return v;
}

/// Calls a Cloud Function with the step-up token attached when held.
/// Throws [AdminCallException] with a plain message on failure.
Future<Map<String, dynamic>> adminCallable(
    String name, Map<String, dynamic> data) async {
  if (!adminBackendReady) {
    throw AdminCallException(
        'unavailable', plainCallableError('unavailable', null));
  }
  try {
    final result = await FirebaseFunctions.instance
        .httpsCallable(name)
        .call(AdminSession.withStepUp(data));
    return _asStringMap(result.data);
  } on FirebaseFunctionsException catch (e) {
    throw AdminCallException(e.code, plainCallableError(e.code, e.message));
  } catch (e) {
    throw AdminCallException('internal', plainCallableError(null, null));
  }
}

/// Actions that can run as direct, rules-gated Firestore writes when
/// Cloud Functions are not deployed (Spark plan: Functions cannot
/// deploy without Blaze, so approval/fee/booking actions must not
/// depend on them). Each mirrors its callable's gates; the rules
/// enforce the module claim and the state transition.
const adminDirectActions = {
  'approveWorker',
  'rejectWorker',
  'verifyPayment',
  'rejectPayment',
  'adminSetUserStatus',
  'adminBookingAction',
  'adminModerateReview',
  'adminSendAnnouncement',
};

/// Runs [fn] as a direct Firestore write. Returns a result map like
/// the callable's, plus an optional plain-English `note` when the
/// direct path cannot do everything the function would (for example
/// disabling an Auth sign-in). Throws [AdminCallException] with a
/// plain message on refusal. Only call this when the callable is
/// missing/unreachable — never to bypass a permission or step-up
/// refusal from a deployed function.
Future<Map<String, dynamic>> adminDirectAction(
    String fn, Map<String, dynamic> data) async {
  final db = FirebaseFirestore.instance;
  final me = FirebaseAuth.instance.currentUser?.uid;
  if (me == null) {
    throw AdminCallException(
        'unauthenticated', plainCallableError('unauthenticated', null));
  }
  String need(String key) {
    final v = data[key];
    if (v is String && v.isNotEmpty) return v;
    throw AdminCallException('invalid-argument', 'Missing $key.');
  }

  try {
    switch (fn) {
      case 'approveWorker':
        final ref = db.collection('workers').doc(need('workerId'));
        final w = (await ref.get()).data();
        if (w == null) {
          throw AdminCallException('not-found', 'Worker not found.');
        }
        if (!workerApprovable(w)) {
          throw AdminCallException('failed-precondition',
              'Worker is not awaiting approval (status: ${w['status'] ?? 'unknown'}).');
        }
        // v5.1.10: an unverified fee never blocks approval. The
        // override is recorded on the worker document (feeOverride +
        // fee state at approval) and audit-logged by the caller.
        final fields = approveWorkerFields(w,
            approvedAt: FieldValue.serverTimestamp(),
            updatedAt: FieldValue.serverTimestamp(),
            approvedBy: me);
        await ref.update(fields);
        return {
          'ok': true,
          'feeOverride': fields['feeOverride'],
          'feeStatusAtApproval': fields['feeStatusAtApproval'],
        };
      case 'rejectWorker':
        final ref = db.collection('workers').doc(need('workerId'));
        final w = (await ref.get()).data();
        if (w == null) {
          throw AdminCallException('not-found', 'Worker not found.');
        }
        if (!['under_review', 'pending', 'draft'].contains(w['status'])) {
          throw AdminCallException('failed-precondition',
              'Worker cannot be rejected from status: ${w['status'] ?? 'unknown'}.');
        }
        await ref.update({
          'status': 'rejected',
          'rejectReason': need('reason'),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        return {'ok': true};
      case 'verifyPayment':
      case 'rejectPayment':
        final ref = db.collection('feePayments').doc(need('paymentId'));
        final p = (await ref.get()).data();
        if (p == null) {
          throw AdminCallException('not-found', 'Payment not found.');
        }
        if (p['status'] != 'pending') {
          throw AdminCallException('failed-precondition',
              'Payment already ${p['status'] ?? 'processed'}.');
        }
        final workerRef = db.collection('workers').doc('${p['workerId']}');
        final w = (await workerRef.get()).data();
        if (w == null) {
          throw AdminCallException('not-found', 'Worker not found.');
        }
        final batch = db.batch();
        if (fn == 'verifyPayment') {
          batch.update(ref, {
            'status': 'verified',
            'reviewerId': me,
            'reviewedAt': FieldValue.serverTimestamp(),
          });
          batch.update(workerRef, {
            'feeStatus': 'verified',
            if (['draft', 'pending', 'rejected'].contains(w['status']))
              'status': 'under_review',
            'updatedAt': FieldValue.serverTimestamp(),
          });
        } else {
          batch.update(ref, {
            'status': 'rejected',
            'reason': need('reason'),
            'reviewerId': me,
            'reviewedAt': FieldValue.serverTimestamp(),
          });
          batch.update(workerRef, {
            'feeStatus': 'rejected',
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
        await batch.commit();
        return {'ok': true};
      case 'adminSetUserStatus':
        final uid = need('uid');
        final status = need('status');
        if (status != 'active' && status != 'suspended') {
          throw AdminCallException(
              'invalid-argument', "status must be 'active' or 'suspended'.");
        }
        if (uid == me) {
          throw AdminCallException(
              'failed-precondition', 'You cannot suspend your own account.');
        }
        final batch = db.batch();
        batch.update(db.collection('users').doc(uid), {
          'status': status,
          'statusReason': data['reason'] as String? ?? '',
          'statusUpdatedAt': FieldValue.serverTimestamp(),
        });
        final workerRef = db.collection('workers').doc(uid);
        final w = (await workerRef.get()).data();
        if (w != null) {
          if (status == 'suspended' && w['status'] == 'approved') {
            batch.update(workerRef, {
              'status': 'suspended',
              'available': false,
              'suspendedFrom': 'approved',
              'updatedAt': FieldValue.serverTimestamp(),
            });
          } else if (status == 'active' && w['status'] == 'suspended') {
            batch.update(workerRef, {
              'status': 'approved',
              'suspendedFrom': FieldValue.delete(),
              'updatedAt': FieldValue.serverTimestamp(),
            });
          }
        }
        await batch.commit();
        return {
          'ok': true,
          'note':
              'Profile status updated. Blocking the sign-in itself needs Cloud Functions (Blaze plan).',
        };
      case 'adminBookingAction':
        final bookingId = need('bookingId');
        final action = need('action');
        final reason = need('reason');
        if (action != 'cancel' && action != 'forceComplete') {
          throw AdminCallException('invalid-argument',
              "action must be 'cancel' or 'forceComplete'.");
        }
        final ref = db.collection('bookings').doc(bookingId);
        final b = (await ref.get()).data();
        if (b == null) {
          throw AdminCallException('not-found', 'Booking not found.');
        }
        if (!['booked', 'on_the_way', 'in_progress'].contains(b['status'])) {
          throw AdminCallException('failed-precondition',
              'Booking cannot be ${action == 'cancel' ? 'cancelled' : 'completed'} from status: ${b['status'] ?? 'unknown'}.');
        }
        final newStatus = action == 'cancel' ? 'cancelled' : 'completed';
        final batch = db.batch();
        batch.update(ref, {
          'status': newStatus,
          'adminAction': action,
          'adminReason': reason,
          'adminActorId': me,
          if (action == 'cancel')
            'cancelledAt': FieldValue.serverTimestamp()
          else ...{
            'completedAt': FieldValue.serverTimestamp(),
            'forcedComplete': true,
          },
        });
        for (final userId in [b['customerId'], b['workerId']]) {
          if (userId is String && userId.isNotEmpty && userId != me) {
            batch.set(
                db.collection('notifications').doc(),
                notificationDocShape(
                  userId: userId,
                  senderId: me,
                  type: 'booking_update',
                  title: action == 'cancel'
                      ? 'Booking cancelled by admin'
                      : 'Booking completed by admin',
                  body: reason,
                  bookingId: bookingId,
                  createdAt: FieldValue.serverTimestamp(),
                ));
          }
        }
        await batch.commit();
        sendPushBestEffort(
          [b['customerId'], b['workerId']]
              .whereType<String>()
              .where((id) => id.isNotEmpty && id != me),
          type: 'booking_update',
          title: action == 'cancel'
              ? 'Booking cancelled by admin'
              : 'Booking completed by admin',
          body: reason,
          bookingId: bookingId,
        );
        return {'ok': true, 'bookingId': bookingId, 'status': newStatus};
      case 'adminModerateReview':
        final hidden = data['hidden'];
        if (hidden is! bool) {
          throw AdminCallException(
              'invalid-argument', 'hidden must be true or false.');
        }
        await db.collection('reviews').doc(need('reviewId')).update({
          'hidden': hidden,
          'moderatedBy': me,
          'moderatedAt': FieldValue.serverTimestamp(),
        });
        return {'ok': true, 'hidden': hidden};
      case 'adminSendAnnouncement':
        final segment = need('segment');
        final title = need('title');
        final body = need('body');
        if (!['all', 'customers', 'workers'].contains(segment)) {
          throw AdminCallException(
              'invalid-argument', 'Please choose all, customers or workers.');
        }
        Query<Map<String, dynamic>> q = db.collection('users').limit(500);
        if (segment == 'customers') {
          q = db
              .collection('users')
              .where('roles', arrayContains: 'customer')
              .limit(500);
        } else if (segment == 'workers') {
          q = db
              .collection('users')
              .where('roles', arrayContains: 'worker')
              .limit(500);
        }
        final snap = await q.get();
        final recipients = snap.docs
            .where((d) => d.data()['status'] != 'suspended' && d.id != me)
            .map((d) => d.id)
            .toList();
        final announcementRef = db.collection('announcements').doc();
        await announcementRef.set({
          'segment': segment,
          'segmentValue': null,
          'title': title,
          'body': body,
          'sentBy': me,
          'sentCount': recipients.length,
          'createdAt': FieldValue.serverTimestamp(),
        });
        for (var i = 0; i < recipients.length; i += 400) {
          final batch = db.batch();
          for (final userId in recipients.skip(i).take(400)) {
            batch.set(
                db.collection('notifications').doc(),
                notificationDocShape(
                  userId: userId,
                  senderId: me,
                  type: 'announcement',
                  title: title,
                  body: body,
                  announcementId: announcementRef.id,
                  createdAt: FieldValue.serverTimestamp(),
                ));
          }
          await batch.commit();
        }
        sendPushBestEffort(
          recipients,
          type: 'announcement',
          title: title,
          body: body,
          announcementId: announcementRef.id,
        );
        return {
          'ok': true,
          'sent': recipients.length,
          'announcementId': announcementRef.id,
          'note': 'Notifications sent.',
        };
      default:
        throw AdminCallException(
            'not-found', 'This action is not available yet.');
    }
  } on AdminCallException {
    rethrow;
  } on FirebaseException catch (e) {
    throw AdminCallException(
        e.code,
        e.code == 'permission-denied'
            ? 'This action was not allowed. Please sign in again as Admin and try again.'
            : 'Could not save to Firestore. Please try again.');
  }
}

/// Callable first; when the function is not deployed (Spark plan —
/// web reports a bare internal/unknown for a missing function) the
/// same action runs as a direct rules-gated Firestore write.
/// A permission/step-up refusal from a deployed function is never
/// bypassed.
Future<Map<String, dynamic>> adminCallableOrDirect(
    String fn, Map<String, dynamic> data) async {
  try {
    return await adminCallable(fn, data);
  } on AdminCallException catch (e) {
    if ((e.code == 'not-found' ||
            e.code == 'unavailable' ||
            e.code == 'internal' ||
            e.code == 'unknown') &&
        adminDirectActions.contains(fn)) {
      return adminDirectAction(fn, data);
    }
    rethrow;
  }
}

/// Fire-and-report variant for module actions: shows Done / the plain
/// error and returns whether it succeeded.
Future<bool> adminCall(
    BuildContext context, String fn, Map<String, dynamic> data,
    {String doneMessage = 'Done',
    Map<String, dynamic> auditDetails = const {}}) async {
  try {
    final res = await adminCallableOrDirect(fn, data);
    await auditAdmin(fn, {
      ...auditDetails,
      // The direct path reports the fee override it just recorded;
      // keep it in the audit entry even if the caller did not.
      if (res['feeOverride'] != null) 'feeOverride': res['feeOverride'],
      if (res['feeStatusAtApproval'] != null)
        'feeStatusAtApproval': res['feeStatusAtApproval'],
    });
    if (context.mounted) {
      final note = res['note'] as String?;
      adminSnack(context, note == null ? doneMessage : '$doneMessage $note');
    }
    return true;
  } on AdminCallException catch (e) {
    if (context.mounted) adminSnack(context, e.message);
    return false;
  }
}

// ------------------------------------------------------------ step-up

/// Password step-up: re-enter the admin password (SRS FR-SENS-02).
/// With no backend connected there is no admin session to confirm,
/// so sensitive actions stay blocked until sign-in.
Future<bool> stepUp(BuildContext context) async {
  if (!adminBackendReady) return false;
  final user = FirebaseAuth.instance.currentUser;
  if (user == null || user.email == null) return false;
  final c = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Confirm it is you'),
      content: TextField(
        controller: c,
        obscureText: true,
        autofocus: true,
        decoration: const InputDecoration(
            labelText: 'Admin password', hintText: 'Your admin password'),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirm')),
      ],
    ),
  );
  if (ok != true) return false;
  try {
    await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: user.email!, password: c.text));
    return true;
  } catch (_) {
    if (context.mounted) {
      adminSnack(context, 'Wrong password. Please try again.');
    }
    return false;
  }
}

/// Asks for a 6-digit authenticator code (or a backup code).
Future<String?> promptTotpCode(BuildContext context,
    {String title = 'Authenticator code'}) async {
  final c = TextEditingController();
  final remaining = AdminSession.backupCodesRemaining;
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text(
            'Enter the 6-digit code from your authenticator app. A backup code also works.',
            style: TextStyle(fontSize: 13)),
        const SizedBox(height: 12),
        TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
              labelText: '6-digit code', hintText: '123456'),
        ),
        if (remaining != null) ...[
          const SizedBox(height: 8),
          Text('Backup codes remaining: $remaining',
              style: const TextStyle(
                  fontSize: 12, color: AppColors.textSecondary)),
        ],
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Verify')),
      ],
    ),
  );
  if (ok != true) return null;
  final code = c.text.trim().replaceAll(' ', '');
  return code.isEmpty ? null : code;
}

/// Verifies a TOTP code with the server and stores the step-up token.
Future<bool> verifyTotpCode(BuildContext context, String code) async {
  try {
    final res = await adminCallable('adminTotpVerify', {'code': code});
    if (res['ok'] == true) {
      AdminSession.storeStepUp(res['stepUpToken'] as String?, res['expiresAt']);
      AdminSession.totpEnrolled = true;
      return true;
    }
    if (context.mounted) {
      adminSnack(context, 'Incorrect code. Wait for a new code and try again.');
    }
    return false;
  } on AdminCallException catch (e) {
    if (context.mounted) adminSnack(context, e.message);
    return false;
  }
}

/// Makes sure a sensitive action is allowed right now: a live step-up
/// token passes silently; otherwise TOTP (when enrolled) or the admin
/// password is asked again.
Future<bool> ensureStepUp(BuildContext context) async {
  if (!adminBackendReady) return true;
  if (AdminSession.hasStepUp) {
    AdminSession.touch();
    return true;
  }
  if (AdminSession.totpEnrolled == true) {
    final code = await promptTotpCode(context, title: 'Confirm with code');
    if (code == null || !context.mounted) return false;
    return verifyTotpCode(context, code);
  }
  return stepUp(context);
}

/// Full unlock: admin password, then TOTP when enrolled. When the
/// TOTP functions are not deployed yet (not-found / unavailable) the
/// owner is told plainly and password-only unlock is allowed for now,
/// so a missing deploy can never lock the owner out of his own app;
/// every other failure keeps the lock on.
Future<bool> unlockAdmin(BuildContext context) async {
  if (!adminBackendReady) {
    AdminSession.markUnlocked();
    return true;
  }
  if (!await stepUp(context) || !context.mounted) return false;
  try {
    final status = await adminCallable('adminTotpStatus', const {});
    AdminSession.totpEnrolled = status['enrolled'] == true;
    AdminSession.backupCodesRemaining =
        (status['backupCodesRemaining'] as num?)?.toInt();
    if (AdminSession.totpEnrolled != true) {
      AdminSession.markUnlocked();
      await auditAdmin('admin_mode_open');
      return true;
    }
    if (!context.mounted) return false;
    final code = await promptTotpCode(context);
    if (code == null || !context.mounted) return false;
    if (!await verifyTotpCode(context, code)) return false;
    AdminSession.markUnlocked();
    await auditAdmin('admin_mode_open');
    return true;
  } on AdminCallException catch (e) {
    if (e.code == 'not-found' || e.code == 'unavailable') {
      if (context.mounted) {
        adminSnack(
            context,
            'The authenticator server is not ready yet, so the dashboard is opening with your password only. '
            'A code will also be required once the functions are deployed.');
      }
      AdminSession.markUnlocked();
      return true;
    }
    if (context.mounted) adminSnack(context, e.message);
    return false;
  }
}

Future<String?> promptReason(BuildContext context,
    {required String title,
    String hint = 'Enter a reason (the user will see this)',
    bool required = true}) async {
  final c = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        maxLines: 3,
        decoration: InputDecoration(labelText: 'Reason', hintText: hint),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirm')),
      ],
    ),
  );
  if (ok != true) return null;
  final reason = c.text.trim();
  if (required && reason.isEmpty) {
    if (context.mounted) adminSnack(context, 'A reason is required.');
    return null;
  }
  return reason;
}

Future<bool> confirmAdminAction(BuildContext context,
    {required String title,
    required String body,
    String confirmLabel = 'Confirm',
    bool danger = false}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel')),
        FilledButton(
          style: danger
              ? FilledButton.styleFrom(backgroundColor: AppColors.danger)
              : null,
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok == true;
}

// ------------------------------------------------------------ gate

/// Pure access check, unit-testable without Firebase.
bool adminAccessAllowed(
    Map<String, dynamic>? claims, String module, bool superAdminOnly) {
  final role = claims?['adminRole'] as String?;
  if (role == null) return false;
  if (role == 'superAdmin') return true;
  if (superAdminOnly) return false;
  final mods = claims?['adminModules'];
  return mods is List && mods.contains(module);
}

/// Role gate. The real protection is on the server (Cloud Functions +
/// Firestore rules); this only hides screens the account may not open
/// (SRS FR-ADM-M1, M3). With no backend connected, or no admin role
/// on the account, a clean sign-in state is shown instead.
class AdminGate extends ConsumerWidget {
  const AdminGate(
      {super.key,
      required this.module,
      required this.builder,
      this.superAdminOnly = false});
  final String module;
  final WidgetBuilder builder;

  /// FR-ADM-M5: roles, system settings, fee/merchant settings and the
  /// audit log are SuperAdmin-only.
  final bool superAdminOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(adminClaimsProvider)
      .when(
        loading: () =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (_, __) => const _AdminDenied(),
        data: (claims) {
          if (!adminBackendReady) return const _AdminDenied();
          if (!adminAccessAllowed(claims, module, superAdminOnly)) {
            return const _AdminDenied();
          }
          AdminSession.role = claims?['adminRole'] as String?;
          final mods = claims?['adminModules'];
          AdminSession.modules =
              mods is List ? mods.map((e) => '$e').toList() : const [];
          AdminSession.email = adminBackendReady
              ? FirebaseAuth.instance.currentUser?.email
              : AdminSession.email;
          return SecureScreen(child: Builder(builder: builder));
        },
      );
}

class _AdminDenied extends StatelessWidget {
  const _AdminDenied();
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Admin')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.shield_outlined,
                  size: 52, color: AppColors.primary),
              const SizedBox(height: 14),
              const Text('This account does not have Admin access.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              const Text(
                  'This account has no admin role. Sign in with your admin email, '
                  'or run Owner setup if this is the first time.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary)),
              const SizedBox(height: 18),
              SizedBox(
                width: 280,
                child: PrimaryButton(
                    label: 'Admin login',
                    onPressed: () => context.go('/admin-login')),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: 280,
                child: OutlineButtonX(
                    label: 'Back to app',
                    icon: Icons.home_outlined,
                    onPressed: () => context.go('/home')),
              ),
            ]),
          ),
        ),
      );
}

/// Blocks screenshots/recents previews on Admin screens (FLAG_SECURE,
/// SRS FR-ADM-M8) and re-locks on background / 30-minute inactivity.
class SecureScreen extends StatefulWidget {
  const SecureScreen({super.key, required this.child});
  final Widget child;
  @override
  State<SecureScreen> createState() => _SecureState();
}

class _SecureState extends State<SecureScreen> with WidgetsBindingObserver {
  static const _ch = MethodChannel('hunar/secure');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ch.invokeMethod('enable').catchError((_) {});
    if (AdminSession.expired) {
      AdminSession.lock();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!adminBackendReady) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      AdminSession.lock();
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ch.invokeMethod('disable').catchError((_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (adminBackendReady && AdminSession.locked) {
      return Scaffold(
        appBar: AppBar(title: const Text('Admin mode locked')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.lock_outline,
                  size: 52, color: AppColors.primary),
              const SizedBox(height: 14),
              const Text('The Admin dashboard is locked.',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text(
                  'Confirm it is you to open Admin mode. '
                  'You will need your password and, if an authenticator is set up, a code as well.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary)),
              const SizedBox(height: 18),
              SizedBox(
                width: 280,
                child: PrimaryButton(
                    label: 'Unlock Admin',
                    trailing: Icons.lock_open_outlined,
                    onPressed: () async {
                      if (await unlockAdmin(context) && mounted) {
                        setState(() {});
                      }
                    }),
              ),
              const SizedBox(height: 10),
              TextButton(
                  onPressed: () => context.go('/home'),
                  child: const Text('Back to app')),
            ]),
          ),
        ),
      );
    }
    AdminSession.touch();
    return widget.child;
  }
}

// ------------------------------------------------------------ shared UI

PreferredSizeWidget adminBar(BuildContext context, String title,
        {String? subtitle, bool showBack = false}) =>
    PreferredSize(
      preferredSize: const Size.fromHeight(92),
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0B6B3A), AppColors.primaryPressed],
          ),
          boxShadow: [
            BoxShadow(
                blurRadius: 14, offset: Offset(0, 4), color: Color(0x2A0A5C35))
          ],
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (showBack)
                IconButton(
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  onPressed: () {
                    if (context.canPop()) {
                      context.pop();
                    } else {
                      context.go('/admin/more');
                    }
                  },
                )
              else
                const SizedBox(width: 8),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              letterSpacing: -0.3,
                              fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Row(children: [
                        Flexible(
                            child: _adminPill(Icons.shield_outlined,
                                subtitle ?? adminRoleLabel(AdminSession.role))),
                        const SizedBox(width: 8),
                        Flexible(
                            child: _adminPill(
                                Icons.timer_outlined, 'Session 30 min')),
                      ]),
                    ]),
              ),
              IconButton(
                tooltip: 'Lock Admin',
                icon: const Icon(Icons.lock_outline, color: Colors.white),
                onPressed: () {
                  AdminSession.lock();
                  context.go('/admin-login');
                },
              ),
            ]),
          ),
        ),
      ),
    );

Widget _adminPill(IconData i, String t) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
        color: Colors.white24, borderRadius: BorderRadius.circular(14)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(i, size: 14, color: Colors.white),
      const SizedBox(width: 6),
      Flexible(
          child: Text(t,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 12)))
    ]));

class AdminNav extends StatelessWidget {
  const AdminNav({super.key, required this.index});
  final int index;
  @override
  // NotificationHost included so Admin also registers its FCM
  // token and gets live banners (it was only in customer/worker
  // shells, so admin push/banner never arrived).
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const NotificationHost(),
          NavigationBar(
        selectedIndex: index,
        backgroundColor: Colors.white,
        indicatorColor: AppColors.tint,
        onDestinationSelected: (i) => context.go([
          '/admin',
          '/admin/approvals',
          '/admin/payments',
          '/admin/support',
          '/admin/more'
        ][i]),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.grid_view), label: 'Dashboard'),
          NavigationDestination(
              icon: Icon(Icons.how_to_reg_outlined), label: 'Approvals'),
          NavigationDestination(
              icon: Icon(Icons.payments_outlined), label: 'Payments'),
          NavigationDestination(
              icon: Icon(Icons.support_agent), label: 'Support'),
          NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
        ],
          ),
        ],
      );
}

class AdminSectionTitle extends StatelessWidget {
  const AdminSectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 10),
        child: Row(children: [
          Container(
              width: 4,
              height: 18,
              decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 9),
          Expanded(
              child: Text(text,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15.5,
                      letterSpacing: -0.2))),
          if (trailing != null) trailing!,
        ]),
      );
}

class AdminSearchField extends StatelessWidget {
  const AdminSearchField(
      {super.key, required this.onChanged, this.hint = 'Search'});
  final ValueChanged<String> onChanged;
  final String hint;
  @override
  Widget build(BuildContext context) => TextField(
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Icons.search),
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        ),
      );
}

class AdminKpiCard extends StatelessWidget {
  const AdminKpiCard(
      {super.key,
      required this.icon,
      required this.label,
      required this.value,
      this.warn = false,
      this.onTap});
  final IconData icon;
  final String label;
  final String value;
  final bool warn;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
              color: warn ? const Color(0xFFF2D38A) : AppColors.border),
          boxShadow: const [
            BoxShadow(
                blurRadius: 12, offset: Offset(0, 4), color: Color(0x0F1F2937))
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                              gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: warn
                                      ? const [
                                          Color(0xFFFFF3D6),
                                          Color(0xFFFFE3A3)
                                        ]
                                      : const [
                                          AppColors.tint,
                                          Color(0xFFCFEBDB)
                                        ]),
                              borderRadius: BorderRadius.circular(12)),
                          child: Icon(icon,
                              size: 20,
                              color: warn
                                  ? const Color(0xFFB26A00)
                                  : AppColors.primary)),
                      const Spacer(),
                      if (warn)
                        Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                                color: AppColors.warning,
                                shape: BoxShape.circle)),
                    ]),
                    const SizedBox(height: 10),
                    Text(value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 24,
                            letterSpacing: -0.5,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12,
                            height: 1.25,
                            color: AppColors.textSecondary)),
                  ]),
            ),
          ),
        ),
      );
}

/// Vertical bar chart drawn with containers (no chart dependency).
class AdminBarChart extends StatelessWidget {
  const AdminBarChart({super.key, required this.bars, this.height = 120});
  final List<(String, num)> bars;
  final double height;
  @override
  Widget build(BuildContext context) {
    final maxV = bars.fold<num>(1, (m, b) => b.$2 > m ? b.$2 : m);
    return SizedBox(
      height: height + 46,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final (label, value) in bars)
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text('${value.toInt()}',
                      style: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Container(
                    height: (height * (value / maxV)).clamp(4, height),
                    margin: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: const BoxDecoration(
                      color: AppColors.primary,
                      borderRadius:
                          BorderRadius.vertical(top: Radius.circular(6)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10.5, color: AppColors.textSecondary)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Horizontal labelled bars (e.g. requests by category).
class AdminHBar extends StatelessWidget {
  const AdminHBar(
      {super.key, required this.label, required this.value, required this.max});
  final String label;
  final num value;
  final num max;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          SizedBox(
              width: 104,
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5))),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: max <= 0 ? 0 : (value / max).clamp(0, 1).toDouble(),
                minHeight: 12,
                backgroundColor: AppColors.tint,
                color: AppColors.primary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
              width: 36,
              child: Text('${value.toInt()}',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w700))),
        ]),
      );
}

class AdminStatusChip extends StatelessWidget {
  const AdminStatusChip(this.status, {super.key});
  final String status;
  @override
  Widget build(BuildContext context) {
    final s = status.toLowerCase();
    final (bg, fg) = switch (s) {
      'approved' ||
      'verified' ||
      'paid' ||
      'fee waived' ||
      'completed' ||
      'active' ||
      'resolved' =>
        (AppColors.tint, AppColors.primaryPressed),
      'pending' ||
      'unpaid' ||
      'under_review' ||
      'open' ||
      'booked' ||
      'offered' =>
        (const Color(0xFFFFF3D6), const Color(0xFF9A6B00)),
      'rejected' ||
      'payment rejected' ||
      'suspended' ||
      'cancelled' ||
      'hidden' =>
        (const Color(0xFFFDECEA), AppColors.danger),
      _ => (const Color(0xFFEEF2F7), AppColors.textSecondary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Text(statusLabel(status),
          style:
              TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg)),
    );
  }
}

class AdminVerifiedLine extends StatelessWidget {
  const AdminVerifiedLine(
      {super.key,
      required this.icon,
      required this.value,
      required this.verified});
  final IconData icon;
  final String value;
  final bool verified;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(children: [
          Icon(icon, size: 15, color: AppColors.textSecondary),
          const SizedBox(width: 6),
          Expanded(
              child: Text(value,
                  style: const TextStyle(fontSize: 12.5),
                  overflow: TextOverflow.ellipsis)),
          Icon(verified ? Icons.verified : Icons.pending_outlined,
              size: 15,
              color: verified ? AppColors.primary : const Color(0xFF9A6B00)),
          const SizedBox(width: 3),
          Text(verified ? 'Verified' : 'Not verified',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: verified
                      ? AppColors.primaryPressed
                      : const Color(0xFF9A6B00))),
        ]),
      );
}

/// Contact line for a user/worker uid, read from `users/{uid}`.
/// Rules only allow this for admins; without permission it hides
/// itself instead of erroring. Private contact details never live on
/// the public worker document.
class AdminContactLine extends StatelessWidget {
  const AdminContactLine({super.key, required this.uid});
  final String uid;
  @override
  Widget build(BuildContext context) {
    if (!adminBackendReady) return const SizedBox.shrink();
    return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      future: FirebaseFirestore.instance.collection('users').doc(uid).get(),
      builder: (context, snap) {
        final m = snap.data?.data();
        if (m == null) return const SizedBox.shrink();
        final email = m['email'] as String?;
        final mobile = m['mobile'] as String?;
        return Column(children: [
          if (email != null && email.isNotEmpty)
            AdminVerifiedLine(
                icon: Icons.email_outlined,
                value: email,
                verified: m['emailVerified'] == true),
          if (mobile != null && mobile.isNotEmpty)
            AdminVerifiedLine(
                icon: Icons.phone_android,
                value: mobile,
                verified: m['phoneVerified'] == true),
          if ((email == null || email.isEmpty) &&
              (mobile == null || mobile.isEmpty))
            const AdminVerifiedLine(
                icon: Icons.contact_mail_outlined,
                value: 'No contact on profile',
                verified: false),
        ]);
      },
    );
  }
}

/// Card title text: bold, one line, never overflowing.
Widget adminTitle(String title) => Text(title,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15));

/// Module list tile used on Dashboard quick actions and More.
class AdminModuleTile extends StatelessWidget {
  const AdminModuleTile(
      {super.key,
      required this.icon,
      required this.title,
      this.subtitle,
      required this.route,
      this.superOnly = false});
  final IconData icon;
  final String title;
  final String? subtitle;
  final String route;
  final bool superOnly;
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 10),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: AppColors.border)),
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  color: AppColors.tint,
                  borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: AppColors.primary, size: 21)),
          title:
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: subtitle == null
              ? (superOnly ? const Text('SuperAdmin only') : null)
              : Text(subtitle!),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(route),
        ),
      );
}

/// Plain profile/header label for an admin claim role: the owner
/// reads "Admin", never the raw claim value (`superAdmin`).
String adminRoleLabel(String? role) => switch (role) {
      null || '' => 'Admin',
      'superAdmin' => 'Admin',
      _ => statusLabel(
          role.replaceAllMapped(RegExp(r'(?<=[a-z])(?=[A-Z])'), (_) => ' ')),
    };

/// Registration-fee state for one worker, always visible to the
/// admin: Paid / Pending / Unpaid / Payment rejected / Fee waived,
/// with amount, method, reference and date when a payment exists.
/// Simulated payments are labelled simulated.
class AdminFeeStatusLine extends StatelessWidget {
  const AdminFeeStatusLine({super.key, required this.worker, this.payment});
  final Map<String, dynamic> worker;
  final Map<String, dynamic>? payment;

  @override
  Widget build(BuildContext context) {
    final fee = feeStatusInfo(worker, payment: payment);
    return _feeLine(fee);
  }
}

/// Same line for a feePayments row (fee review queue).
class AdminPaymentStatusLine extends StatelessWidget {
  const AdminPaymentStatusLine({super.key, required this.info});
  final FeeStatusInfo info;
  @override
  Widget build(BuildContext context) => _feeLine(info);
}

Widget _feeLine(FeeStatusInfo fee) {
  final bits = <String>[
    if (fee.amount != null) pkr(fee.amount!),
    if (fee.method.isNotEmpty) fee.method,
    if (fee.reference.isNotEmpty) 'Ref ${fee.reference}',
    if (fmtAdminDate(fee.date).isNotEmpty) fmtAdminDate(fee.date),
    if (fee.simulated) 'Simulated payment',
  ];
  return Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          const Text('Registration fee:',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          AdminStatusChip(fee.label),
          if (bits.isNotEmpty)
            Text(bits.join(' • '),
                style: const TextStyle(
                    fontSize: 12, color: AppColors.textSecondary)),
        ]),
  );
}

/// Fee line enriched with the worker's latest feePayments document
/// (amount/method/date). Reading payments needs the payments
/// module; without it the worker row's own fee state still shows,
/// so the admin always sees Paid/Pending/Unpaid.
class AdminWorkerFeeLine extends StatelessWidget {
  const AdminWorkerFeeLine({super.key, required this.worker});
  final Map<String, dynamic> worker;

  Future<Map<String, dynamic>?> _latestPayment() async {
    final uid = '${worker['id'] ?? ''}';
    if (!adminBackendReady || uid.isEmpty) return null;
    try {
      final snap = await FirebaseFirestore.instance
          .collection('feePayments')
          .where('workerId', isEqualTo: uid)
          .limit(10)
          .get();
      if (snap.docs.isEmpty) return null;
      final rows = snap.docs.map((d) => {...d.data(), 'id': d.id}).toList()
        ..sort((a, b) {
          final da = parseAdminDate(a['createdAt']);
          final db = parseAdminDate(b['createdAt']);
          if (da == null || db == null) return 0;
          return db.compareTo(da);
        });
      return rows.first;
    } catch (_) {
      return null; // no payments module: fee state still shows
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>?>(
        future: _latestPayment(),
        builder: (context, snap) =>
            AdminFeeStatusLine(worker: worker, payment: snap.data),
      );
}

/// Whether the signed-in admin may open [module] (for menus).
bool adminCan(String module, {bool superOnly = false}) {
  if (!adminBackendReady) return false;
  if (AdminSession.role == 'superAdmin') return true;
  if (superOnly) return false;
  // Claim module names (set by Cloud Functions) and menu names for
  // the same area are accepted interchangeably, as in the rules.
  const aliases = {
    'users': 'customers',
    'customers': 'users',
    'requests': 'bookings',
    'bookings': 'requests',
    'workers': 'approvals',
    'approvals': 'workers',
    'announcements': 'support',
    'support': 'announcements',
    'analytics': 'dashboard',
    'dashboard': 'analytics',
  };
  return AdminSession.modules.contains(module) ||
      AdminSession.modules.contains(aliases[module]);
}

// ------------------------------------------------------------ dashboard data

/// Live dashboard numbers, read from Firestore by the dashboard
/// screen. [AdminDashboardData.empty] is the clean zero state shown
/// before anything has been recorded.
class AdminDashboardData {
  const AdminDashboardData({
    required this.totalUsers,
    required this.customers,
    required this.workers,
    required this.pendingApprovals,
    required this.pendingPayments,
    required this.openRequests,
    required this.activeBookings,
    required this.completedJobs,
    required this.feesCollected,
    required this.requestsLast7Days,
    required this.requestsByCategory,
    required this.activity,
    this.partialNote = '',
  });

  final int totalUsers;
  final int customers;
  final int workers;
  final int pendingApprovals;
  final int pendingPayments;
  final int openRequests;
  final int activeBookings;
  final int completedJobs;
  final num feesCollected;

  /// (day label, count) oldest to today.
  final List<(String, num)> requestsLast7Days;

  /// (category, count) largest first.
  final List<(String, num)> requestsByCategory;

  /// (title, subtitle) recent activity rows.
  final List<(String, String)> activity;

  /// Set when some real counts could not be read (module not
  /// granted / rules not deployed): shown plainly above the KPIs so
  /// a partial dashboard is never mistaken for complete data.
  final String partialNote;

  static const empty = AdminDashboardData(
    totalUsers: 0,
    customers: 0,
    workers: 0,
    pendingApprovals: 0,
    pendingPayments: 0,
    openRequests: 0,
    activeBookings: 0,
    completedJobs: 0,
    feesCollected: 0,
    requestsLast7Days: [
      ('Mon', 0),
      ('Tue', 0),
      ('Wed', 0),
      ('Thu', 0),
      ('Fri', 0),
      ('Sat', 0),
      ('Sun', 0),
    ],
    requestsByCategory: [],
    activity: [],
  );
}

/// Clean empty / sign-in state for admin modules: shown when the
/// backend is not connected or a list could not be loaded. No
/// placeholder rows are ever mixed into real admin data.
class AdminEmptyState extends StatelessWidget {
  const AdminEmptyState({
    super.key,
    this.icon = Icons.cloud_off_outlined,
    this.title = 'Nothing to show yet',
    this.subtitle =
        'Sign in with your admin account and check your connection. '
            'Live records will appear here.',
    this.onRefresh,
    this.showLogin = true,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onRefresh;
  final bool showLogin;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 84,
              height: 84,
              decoration: const BoxDecoration(
                  color: AppColors.tint, shape: BoxShape.circle),
              child: Icon(icon, size: 40, color: AppColors.primary),
            ),
            const SizedBox(height: 16),
            Text(title,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppColors.textSecondary, height: 1.4)),
            if (onRefresh != null) ...[
              const SizedBox(height: 18),
              FilledButton.icon(
                  onPressed: onRefresh,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Load again')),
            ],
            if (showLogin) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                  onPressed: () => context.go('/admin-login'),
                  icon: const Icon(Icons.lock_outline, size: 18),
                  label: const Text('Admin login')),
            ],
          ]),
        ),
      );
}

/// Small notice card above a module list (for example when saved
/// values could not be read). Plain wording, optional refresh.
class AdminNotice extends StatelessWidget {
  const AdminNotice({super.key, required this.message, this.onRefresh});
  final String message;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: const Color(0xFFFFF8E6),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE8C877))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_outline, size: 20, color: Color(0xFF9A6B00)),
          const SizedBox(width: 10),
          Expanded(
              child: Text(message,
                  style: const TextStyle(fontSize: 13, height: 1.4))),
          if (onRefresh != null)
            TextButton.icon(
              onPressed: onRefresh,
              icon: const Icon(Icons.refresh, size: 17),
              label: const Text('Refresh'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            ),
        ]),
      );
}

/// Admin module names an account can be granted (mirrors the
/// server-side module list).
const adminModuleNames = [
  'dashboard',
  'approvals',
  'payments',
  'users',
  'workers',
  'requests',
  'bookings',
  'categories',
  'locations',
  'support',
  'announcements',
  'analytics',
  'settings',
];

/// Admin role names (mirrors the server-side role list).
const adminRoleNames = [
  'superAdmin',
  'operations',
  'paymentsReviewer',
  'support',
  'analyst',
];
