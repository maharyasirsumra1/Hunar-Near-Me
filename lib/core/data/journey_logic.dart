import 'dart:math' as math;

/// Pure customer/worker journey logic (v5.1.8): worker visibility,
/// request notification eligibility, document shapes that must match
/// firestore.rules, profile repair and saved-address/favourite
/// persistence shapes. No Firebase types, so every rule-facing shape
/// is unit-testable without a backend.
///
/// Spark-plan note: there are no Cloud Functions, so the customer
/// client computes `notifiedWorkerIds` when a request is created (and
/// refreshes it while waiting), and each side writes the other side's
/// in-app notification document directly. Rules validate both.

/// A worker is visible to customers only when an admin has approved
/// the application AND the worker has switched Available on.
bool workerVisibleToCustomers(Map<String, dynamic> worker) =>
    worker['status'] == 'approved' && worker['available'] == true;

/// Approval (v5.1.10, owner change request): payment never blocks
/// approval. An application awaiting review may always be approved;
/// when the fee is not verified the admin confirms "Approve anyway"
/// and the override is recorded on the worker document and in the
/// audit log (see [approvalNeedsFeeOverride] / [approveWorkerFields]).
/// Mirrored in firestore.rules and the approveWorker function.
bool workerApprovable(Map<String, dynamic> worker) =>
    worker['status'] == 'under_review' || worker['status'] == 'pending';

/// Registration-fee state shown to the admin (approval + fee review)
/// and to the worker (own dashboard/profile). [kind] is one of
/// paid / pending / unpaid / rejected / waived; [label] is the plain
/// English chip text. Amount/method/reference/date come from the
/// latest feePayments document when available, else from fee fields
/// mirrored on the worker row. A simulated payment is always
/// labelled simulated, never presented as real money.
class FeeStatusInfo {
  const FeeStatusInfo({
    required this.kind,
    required this.label,
    this.amount,
    this.method = '',
    this.reference = '',
    this.date,
    this.simulated = false,
  });

  final String kind;
  final String label;
  final num? amount;
  final String method;
  final String reference;

  /// Raw date value (Firestore Timestamp, DateTime, epoch or ISO
  /// string); formatting stays with the UI layer.
  final Object? date;
  final bool simulated;

  /// Fee settled (verified) or explicitly waived: plain "Approve".
  bool get isSettled => kind == 'paid' || kind == 'waived';

  /// Approving now would override an unverified fee.
  bool get needsOverride => !isSettled;
}

bool _looksSimulated(Map<String, dynamic>? m) {
  if (m == null) return false;
  if (m['simulated'] == true) return true;
  final method = '${m['method'] ?? ''}'.toLowerCase();
  return method.contains('simulat');
}

/// Fee state for a worker row, enriched with the latest payment
/// document when the caller could read one.
FeeStatusInfo feeStatusInfo(Map<String, dynamic> worker,
    {Map<String, dynamic>? payment}) {
  final amount = (payment?['amount'] as num?) ??
      (worker['feeAmount'] as num?) ??
      (worker['amount'] as num?);
  final method = '${payment?['method'] ?? worker['feeMethod'] ?? ''}'.trim();
  final reference =
      '${payment?['reference'] ?? worker['feeReference'] ?? ''}'.trim();
  final date = payment?['createdAt'] ??
      payment?['submittedAt'] ??
      worker['feeSubmittedAt'] ??
      worker['feePaidAt'];
  final simulated = _looksSimulated(payment) || _looksSimulated(worker);
  FeeStatusInfo make(String kind, String label) => FeeStatusInfo(
      kind: kind,
      label: label,
      amount: amount,
      method: method,
      reference: reference,
      date: date,
      simulated: simulated);
  if (worker['feeRequired'] == false) return make('waived', 'Fee waived');
  // A verified payment document settles the fee even if the worker
  // row has not caught up; a rejected latest payment does not undo
  // an already-verified fee.
  final fee = '${worker['feeStatus'] ?? ''}'.trim().toLowerCase();
  if (fee == 'verified' || payment?['status'] == 'verified') {
    return make('paid', 'Paid');
  }
  if (fee == 'pending' || payment?['status'] == 'pending') {
    return make('pending', 'Pending');
  }
  if (fee == 'rejected' || payment?['status'] == 'rejected') {
    return make('rejected', 'Payment rejected');
  }
  return make('unpaid', 'Unpaid');
}

/// Fee state for one feePayments row (fee review queue).
FeeStatusInfo paymentStatusInfo(Map<String, dynamic> payment) => feeStatusInfo(
      {'feeStatus': payment['status']},
      payment: payment,
    );

/// True when approving this worker overrides an unverified fee, so
/// the UI must ask "Approve anyway?" and audit the override.
bool approvalNeedsFeeOverride(Map<String, dynamic> worker) =>
    workerApprovable(worker) && feeStatusInfo(worker).needsOverride;

/// Worker-document fields written on approval. The fee state at
/// approval time is kept on the document so the override stays
/// visible afterwards (the fee itself is never marked paid).
/// [approvedAt]/[updatedAt] pass through (server timestamps in the
/// app, plain values in tests).
Map<String, dynamic> approveWorkerFields(
  Map<String, dynamic> worker, {
  required Object approvedAt,
  required Object updatedAt,
  String? approvedBy,
}) {
  final fee = feeStatusInfo(worker);
  return {
    'status': 'approved',
    'approvedAt': approvedAt,
    'updatedAt': updatedAt,
    'feeOverride': fee.needsOverride,
    'feeStatusAtApproval': '${worker['feeStatus'] ?? 'unpaid'}',
    if (approvedBy != null && approvedBy.isNotEmpty) 'approvedBy': approvedBy,
  };
}

// ---------------------------------------------------------- role label

/// Profile role label logic (v5.1.20):
///
/// * The label names how the account actually entered: a
///   worker-registered account reads "Worker" and a
///   customer-registered account reads "Customer", on every
///   profile screen and after every relogin. The profile route
///   opens in customer mode by default, so mode alone must never
///   relabel a worker-only account as "Customer" (the reported
///   bug), nor a customer-only account as "Worker".
/// * An account holding BOTH roles follows the current mode:
///   worker mode reads "Worker", customer mode reads "Customer".
/// * "Admin" reads only inside the Admin module (mode 'admin')
///   for a privileged account; the label itself is passed in by
///   the caller from behind the build-flavour guard, so no
///   privileged wording is compiled into the public build.
/// * With no stored role yet (registration still finishing), the
///   entry mode decides; everyone else reads "Customer".
String profileRoleLabel({
  required Iterable<Object?> roles,
  String? mode,
  bool isPrivilegedAccount = false,
  String? privilegedLabel,
}) {
  final held = roles.map((r) => '$r'.trim().toLowerCase()).toSet();
  final m = mode?.trim().toLowerCase();
  if (m == 'admin' &&
      isPrivilegedAccount &&
      privilegedLabel != null &&
      privilegedLabel.isNotEmpty) {
    return privilegedLabel;
  }
  final isWorker = held.contains('worker');
  final isCustomer = held.contains('customer');
  // Dual-role account: the current mode decides.
  if (isWorker && isCustomer) {
    return m == 'worker' ? 'Worker' : 'Customer';
  }
  // Single-role account: its registered role always wins over
  // whichever mode the profile screen happened to open in.
  if (isWorker) return 'Worker';
  if (isCustomer) return 'Customer';
  // No stored role yet: follow the entry mode.
  return m == 'worker' ? 'Worker' : 'Customer';
}

/// Plain English label for a stored status value, so raw codes such
/// as `under_review` / `on_the_way` never reach the screen.
String statusLabel(Object? status) {
  final s = '${status ?? ''}'.trim().toLowerCase();
  return switch (s) {
    '' => '',
    'under_review' => 'Under review',
    'on_the_way' => 'On the way',
    'in_progress' => 'In progress',
    'no_show' => 'No show',
    'done_by_worker' => 'Done by worker',
    _ => s
        .replaceAll('_', ' ')
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' '),
  };
}

double haversineKm(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLng = (lng2 - lng1) * math.pi / 180;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

/// Workers a new request is shown to — category-only routing
/// (v5.1.12): a worker is notified ONLY when their registered trade
/// matches the request category (case/space-insensitive), they are
/// approved + available, and (when both points are known) the job is
/// inside their service radius. A targeted worker is notified only
/// when their trade also matches the category, so a request can
/// never leak to another trade. The customer is never notified
/// about their own request. Capped at 50, which is also the rules
/// limit for `notifiedWorkerIds`.
bool tradeMatchesCategory(Object? mainTrade, String category) =>
    '${mainTrade ?? ''}'.trim().toLowerCase() == category.trim().toLowerCase();

List<String> eligibleNotifiedWorkerIds({
  required Iterable<({String id, Map<String, dynamic> data})> workers,
  required String category,
  required String customerId,
  String? targetWorkerId,
  double? lat,
  double? lng,
  int cap = 50,
}) {
  final out = <String>[];
  final seen = <String>{};
  for (final w in workers) {
    if (out.length >= cap) break;
    if (w.id == customerId || !seen.add(w.id)) continue;
    if (!workerVisibleToCustomers(w.data)) continue;
    // Category-only: every notified worker, targeted or not, must
    // belong to the request's trade.
    if (!tradeMatchesCategory(w.data['mainTrade'], category)) continue;
    if (targetWorkerId != null &&
        targetWorkerId.isNotEmpty &&
        w.id != targetWorkerId) {
      continue;
    }
    final base = w.data['base'];
    final baseLat = base is Map ? (base['lat'] as num?)?.toDouble() : null;
    final baseLng = base is Map ? (base['lng'] as num?)?.toDouble() : null;
    if (lat != null && lng != null && baseLat != null && baseLng != null) {
      final radius = (w.data['radiusKm'] as num?)?.toDouble() ?? 10;
      if (haversineKm(lat, lng, baseLat, baseLng) > radius) continue;
    }
    out.add(w.id);
  }
  return out;
}

/// Request document shape. [location], [geo], [scheduledAt],
/// [expiresAt] and [createdAt] are passed through (Firestore types in
/// the app, plain values in tests). Rules require: customerId == uid,
/// status 'open', offerCount 0, notifiedCount == notifiedWorkerIds
/// size (<= 50), no assignedWorkerId at create.
Map<String, dynamic> requestDocShape({
  required String customerId,
  required String category,
  required String subService,
  required String description,
  required Object location,
  required Object geo,
  required int proposedPrice,
  required List<String> notifiedWorkerIds,
  String? targetWorkerId,
  Object? scheduledAt,
  required Object expiresAt,
  required Object createdAt,
}) =>
    {
      'customerId': customerId,
      'category': category,
      'subService': subService,
      'description': description,
      'location': location,
      'geo': geo,
      'proposedPrice': proposedPrice,
      'scheduledAt': scheduledAt,
      'status': 'open',
      if (targetWorkerId != null && targetWorkerId.isNotEmpty)
        'targetWorkerId': targetWorkerId,
      'notifiedWorkerIds': notifiedWorkerIds,
      'notifiedCount': notifiedWorkerIds.length,
      'offerCount': 0,
      'expiresAt': expiresAt,
      'createdAt': createdAt,
    };

/// Offer document shape. Rules require: workerId == uid, status
/// 'pending', price > 0, request still 'open', worker approved.
Map<String, dynamic> offerDocShape({
  required String requestId,
  required String workerId,
  required String workerName,
  required String category,
  required int price,
  int? etaMinutes,
  String message = '',
  required Object createdAt,
}) =>
    {
      'requestId': requestId,
      'workerId': workerId,
      'workerName': workerName,
      'category': category,
      'price': price,
      'etaMinutes': etaMinutes,
      'message': message,
      'status': 'pending',
      'createdAt': createdAt,
    };

/// Booking document shape, created by the customer accepting an
/// offer. Rules require: customerId == uid, status 'booked', and the
/// request belongs to the customer.
Map<String, dynamic> bookingDocShape({
  required String requestId,
  required String customerId,
  required String workerId,
  required String workerName,
  required String category,
  required num agreedPrice,
  required Object createdAt,
}) =>
    {
      'requestId': requestId,
      'customerId': customerId,
      'workerId': workerId,
      'workerName': workerName,
      'category': category,
      'agreedPrice': agreedPrice,
      'status': 'booked',
      'createdAt': createdAt,
    };

const notificationTypes = [
  'new_request',
  'new_message',
  'new_offer',
  'offer_countered',
  'offer_accepted',
  'booking_update',
  'announcement',
];

/// In-app notification written by the other party (no Cloud
/// Functions on the Spark plan). Rules require: senderId == uid,
/// userId != uid, type in [notificationTypes], read == false,
/// title <= 120 chars, body <= 1000 chars, whitelisted keys only.
Map<String, dynamic> notificationDocShape({
  required String userId,
  required String senderId,
  required String type,
  required String title,
  required String body,
  String? requestId,
  String? bookingId,
  String? chatId,
  String? announcementId,
  required Object createdAt,
}) {
  assert(notificationTypes.contains(type), 'unknown notification type $type');
  return {
    'userId': userId,
    'senderId': senderId,
    'type': type,
    'title': title.length > 120 ? title.substring(0, 120) : title,
    'body': body.length > 1000 ? body.substring(0, 1000) : body,
    if (requestId != null) 'requestId': requestId,
    if (bookingId != null) 'bookingId': bookingId,
    if (chatId != null) 'chatId': chatId,
    if (announcementId != null) 'announcementId': announcementId,
    'read': false,
    'createdAt': createdAt,
  };
}

// ---------------------------------------------------------- profile

const publicRoles = ['customer', 'worker'];

/// True when a users/{uid} document is missing or incomplete (for
/// example a partial document left by an older merge-write) and must
/// be repaired before the account can use the app normally.
bool profileNeedsRepair(Map<String, dynamic>? profile) {
  if (profile == null) return true;
  final name = profile['name'];
  if (name is! String || name.trim().length < 3) return true;
  final roles = profile['roles'];
  if (roles is! List ||
      roles.isEmpty ||
      !roles.every((r) => publicRoles.contains(r))) {
    return true;
  }
  if (profile['status'] == null) return true;
  if (profile['createdAt'] == null) return true;
  return false;
}

/// True when the missing pieces can be filled without asking the
/// user (name and a valid role already exist).
bool profileRepairableWithoutInput(Map<String, dynamic>? profile) {
  if (profile == null) return false;
  final name = profile['name'];
  final roles = profile['roles'];
  return name is String &&
      name.trim().length >= 3 &&
      roles is List &&
      roles.isNotEmpty &&
      roles.every((r) => publicRoles.contains(r));
}

/// True when a profile document records a verified contact by any
/// route: Firebase e-mail link, SMS OTP, or the e-mail-code (OTP)
/// backend. The e-mail-code route never sets Firebase Auth's
/// email_verified claim, so `emailOtpVerified` on the document is
/// the record the rules check (see firestore.rules).
bool profileContactVerified(Map<String, dynamic>? profile) =>
    profile != null &&
    (profile['emailVerified'] == true ||
        profile['phoneVerified'] == true ||
        profile['emailOtpVerified'] == true);

/// Profile document shape written at registration. Must stay in
/// lock-step with the users/{uid} create rule: whichever contact was
/// verified is recorded so the rule can match it against the token —
/// `mobile` == verified number, `email` == verified address (link
/// OR e-mail code, with `emailOtpVerified` set for the code route),
/// an unverified address only ever lands in `pendingEmail`.
/// [termsAcceptedAt]/[createdAt] pass through (server timestamps).
Map<String, dynamic> profileCreateFields({
  required String name,
  required String role,
  String? email,
  bool emailLinkVerified = false,
  bool emailOtpVerified = false,
  String? phone,
  required Object termsAcceptedAt,
  required Object createdAt,
}) {
  final cleanEmail = (email ?? '').trim().toLowerCase();
  final emailVerified =
      cleanEmail.isNotEmpty && (emailLinkVerified || emailOtpVerified);
  final cleanPhone = (phone ?? '').trim();
  return {
    'name': name,
    'mobile': cleanPhone,
    if (emailVerified) 'email': cleanEmail,
    if (cleanEmail.isNotEmpty && !emailVerified) 'pendingEmail': cleanEmail,
    'emailVerified': emailLinkVerified && cleanEmail.isNotEmpty,
    if (emailOtpVerified && cleanEmail.isNotEmpty) 'emailOtpVerified': true,
    'phoneVerified': cleanPhone.isNotEmpty,
    'authMethods': [
      if (emailVerified) 'email',
      if (cleanPhone.isNotEmpty) 'phone',
    ],
    'language': 'en',
    'roles': [role],
    'status': 'active',
    'termsAcceptedAt': termsAcceptedAt,
    'termsVersion': '1.2',
    'createdAt': createdAt,
  };
}

/// Fields that repair an incomplete profile in place. Only missing
/// pieces are written; existing values (including a role the user
/// added later) are never removed. [createdAt] is passed through
/// (server timestamp in the app). When the account's verified
/// e-mail is known ([email] with [emailOtpVerified] for the
/// e-mail-code route), a missing `email`/`authMethods` record is
/// filled in too, so an e-mail-code profile stub left by
/// markEmailOtpVerified becomes a complete, rules-matching profile.
Map<String, dynamic> profileRepairFields(
  Map<String, dynamic> existing, {
  required String name,
  required String role,
  required Object createdAt,
  String? email,
  bool emailOtpVerified = false,
}) {
  final out = <String, dynamic>{};
  final existingName = existing['name'];
  if (existingName is! String || existingName.trim().length < 3) {
    out['name'] = name;
  }
  final roles = existing['roles'];
  final validRoles = roles is List
      ? roles.where((r) => publicRoles.contains(r)).cast<String>().toList()
      : <String>[];
  if (!validRoles.contains(role)) validRoles.add(role);
  if (roles is! List || roles.length != validRoles.length) {
    out['roles'] = validRoles;
  }
  if (existing['status'] == null) out['status'] = 'active';
  if (existing['createdAt'] == null) out['createdAt'] = createdAt;
  if (existing['language'] == null) out['language'] = 'en';
  final cleanEmail = (email ?? '').trim().toLowerCase();
  if (cleanEmail.isNotEmpty && '${existing['email'] ?? ''}'.trim().isEmpty) {
    out['email'] = cleanEmail;
  }
  if (emailOtpVerified && existing['emailOtpVerified'] != true) {
    out['emailOtpVerified'] = true;
  }
  final methods = existing['authMethods'];
  final methodSet =
      methods is List ? methods.map((e) => '$e').toSet() : <String>{};
  if (cleanEmail.isNotEmpty &&
      (emailOtpVerified || existing['emailVerified'] == true)) {
    methodSet.add('email');
  }
  if ('${existing['mobile'] ?? ''}'.trim().isNotEmpty) {
    methodSet.add('phone');
  }
  if (methodSet.isNotEmpty &&
      (methods is! List || methods.length != methodSet.length)) {
    out['authMethods'] = methodSet.toList();
  }
  return out;
}

// ------------------------------------------- addresses / favourites

/// Saved addresses as stored on users/{uid}.savedAddresses.
List<Map<String, dynamic>> addressesToFirestore(
        List<Map<String, String>> addresses) =>
    [
      for (final a in addresses)
        {
          'label': a['label'] ?? 'Home',
          'address': a['address'] ?? '',
          if (a['lat'] != null) 'lat': a['lat'],
          if (a['lng'] != null) 'lng': a['lng'],
        }
    ];

List<Map<String, String>> addressesFromFirestore(Object? raw) {
  if (raw is! List) return [];
  return [
    for (final e in raw)
      if (e is Map && '${e['address'] ?? ''}'.trim().isNotEmpty)
        {
          'label': '${e['label'] ?? 'Home'}',
          'address': '${e['address']}',
          if (e['lat'] != null) 'lat': '${e['lat']}',
          if (e['lng'] != null) 'lng': '${e['lng']}',
        }
  ];
}

/// Firestore is the source when signed in; local-only addresses (added
/// before sign-in or while offline) are merged in, never lost.
List<Map<String, String>> mergeAddresses(
  List<Map<String, String>> local,
  List<Map<String, String>> remote,
) {
  final seen = <String>{};
  final out = <Map<String, String>>[];
  for (final a in [...remote, ...local]) {
    final key = '${a['label']}|${a['address']}';
    if (seen.add(key)) out.add(a);
  }
  return out;
}

/// Favourites merge the same way: union, so a heart tapped offline
/// or on another phone is never silently dropped.
Set<String> mergeFavourites(Set<String> local, Object? remoteRaw) {
  final remote = remoteRaw is List
      ? remoteRaw.map((e) => '$e').where((e) => e.isNotEmpty)
      : const <String>[];
  return {...remote, ...local};
}


// ---------------------------------------------------------- nav badges

/// Unread in-app notifications of the given types (bottom-nav badge:
/// new requests for a worker, offers/bookings for a customer).
int unreadNotificationCount(
  Iterable<Map<String, dynamic>> notifications,
  Set<String> types,
) =>
    notifications
        .where((n) => n['read'] != true && types.contains('${n['type']}'))
        .length;

/// Total unread chat messages across my threads (Chats badge).
int chatUnreadTotal(
  Iterable<Map<String, dynamic>> chats,
  String uid,
) =>
    chats.fold(
        0,
        (sum, c) =>
            sum + (((c['unreadCounts'] as Map?)?[uid] as num?)?.toInt() ?? 0));
