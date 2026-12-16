/// Pure chat logic (SRS FR-CHAT): deterministic room ids, message shapes
/// that match firestore.rules exactly, tick state, delete/edit windows,
/// and specific English error text. Kept free of Firebase types so it
/// is unit-testable without a backend.
library;

/// Deterministic 1-to-1 room id: same pair always opens the same room,
/// from either side, so customer and worker never get duplicate chats.
String chatIdForPair(String a, String b) {
  final pair = [a, b]..sort();
  return pair.join('_');
}

List<String> sortedPair(String a, String b) => [a, b]..sort();

/// Chat document shape written by openChat. Must stay in lock-step with
/// the chats/{id} block in firestore.rules.
Map<String, dynamic> chatDocShape({
  required String me,
  required String otherUid,
  String myName = '',
  String otherName = '',
  String? myPhotoData,
  String? otherPhotoData,
  String? requestId,
  String? bookingId,
  String? customerId,
  String? workerId,
}) {
  final pair = sortedPair(me, otherUid);
  return {
    'participants': pair,
    'participantIds': pair,
    'participantNames': {me: myName, otherUid: otherName},
    // Synced profile photos (base64 JPEG data URIs, v5.1.11) so both
    // sides see each other's photo in inbox/thread. Each side also
    // refreshes its own entry when opening the thread.
    'participantPhotos': <String, String>{
      if (myPhotoData != null && myPhotoData.isNotEmpty) me: myPhotoData,
      if (otherPhotoData != null && otherPhotoData.isNotEmpty)
        otherUid: otherPhotoData,
    },
    'customerId': customerId ?? me,
    'workerId': workerId ?? otherUid,
    if (requestId != null) 'requestId': requestId,
    if (bookingId != null) 'bookingId': bookingId,
    'lastMessage': '',
    'lastSenderId': '',
    'unreadCounts': {me: 0, otherUid: 0},
    'typing': <String, dynamic>{},
    'presence': <String, dynamic>{},
    'pinnedBy': <String>[],
    'mutedBy': <String>[],
    'archivedBy': <String>[],
    'blockedBy': <String>[],
  };
}

/// Shape accepted by the older deployed Firestore rules (published
/// before the v5.1.23 presence field). Those rules whitelist every
/// field of the full shape EXCEPT `presence`, and they REQUIRE
/// `participantIds` to equal `participants` — stripping it (the
/// v5.1.26 fallback) made every room create permission-denied, so
/// the room never existed and every message failed. Keep
/// participantIds and participantPhotos; drop only presence.
Map<String, dynamic> legacyChatDocShape(Map<String, dynamic> full) {
  final out = Map<String, dynamic>.from(full)..remove('presence');
  return out;
}

/// Smallest shape the deployed rules accept: identity fields
/// (participantIds included — the rules require it to equal
/// participants) plus the live-state fields. Last fallback so a
/// booking participant can always create/open their room.
Map<String, dynamic> minimalChatDocShape(Map<String, dynamic> full) {
  const keep = {
    'participants', 'participantIds', 'customerId', 'workerId',
    'lastMessage', 'lastSenderId', 'unreadCounts', 'pinnedBy',
    'mutedBy', 'archivedBy', 'blockedBy', 'typing', 'createdAt',
    'updatedAt', 'lastMessageAt',
  };
  return Map.fromEntries(full.entries.where((e) => keep.contains(e.key)));
}

/// Message shape for the older deployed rules, whose whitelist
/// predates chatId/receiverId/status/isEdited/isDeletedForEveryone/
/// audioUrl/duration/mediaData. Voice keeps its base64 payload in
/// mediaUrl (a data URI), so it still plays on the receiver.
Map<String, dynamic> legacyMessageDocShape(Map<String, dynamic> full) {
  return Map.of(full)
    ..removeWhere((k, _) => const {
          'chatId',
          'receiverId',
          'status',
          'isEdited',
          'isDeletedForEveryone',
          'audioUrl',
          'duration',
          'mediaData',
        }.contains(k));
}

/// Smallest message shape every deployed rules version accepts.
/// Keeps the receipt/delete lists so ticks and delete-for-me keep
/// working, and the media fields so voice notes still play.
Map<String, dynamic> minimalMessageDocShape(Map<String, dynamic> full) {
  const keep = {
    'senderId', 'type', 'text', 'mediaUrl', 'mediaPath', 'mediaName',
    'mediaSize', 'mediaMime', 'durationMs', 'lat', 'lng',
    'locationLabel', 'reactions', 'starredBy', 'deletedFor',
    'deletedForEveryone', 'deliveredTo', 'readBy', 'forwarded',
    'clientId',
  };
  return Map.fromEntries(full.entries.where((e) => keep.contains(e.key)));
}

const chatMessageTypes = [
  'text',
  'image',
  'video',
  'document',
  'voice',
  'location',
  'live_location',
  'contact',
  'system',
];

/// Message document shape. [createdAt] is added by the caller as a
/// server timestamp (kept out of the pure shape for tests).
Map<String, dynamic> messageDocShape({
  required String senderId,
  required String type,
  String chatId = '',
  String receiverId = '',
  String text = '',
  String? mediaUrl,
  String? mediaPath,
  String? mediaName,
  int? mediaSize,
  String? mediaMime,
  int? durationMs,
  double? lat,
  double? lng,
  String? locationLabel,
  String? replyToId,
  String? replyToText,
  String? replyToSenderId,
  bool forwarded = false,
  required String clientId,
}) {
  assert(chatMessageTypes.contains(type), 'unknown chat message type $type');
  return {
    'senderId': senderId,
    'chatId': chatId,
    'receiverId': receiverId,
    'status': 'sent',
    'isEdited': false,
    'isDeletedForEveryone': false,
    if (type == 'voice' && mediaUrl != null) 'audioUrl': mediaUrl,
    if (durationMs != null) 'duration': (durationMs / 1000).ceil(),
    'type': type,
    'text': text.length > 4000 ? text.substring(0, 4000) : text,
    if (mediaUrl != null) 'mediaUrl': mediaUrl,
    if (mediaPath != null) 'mediaPath': mediaPath,
    if (mediaName != null) 'mediaName': mediaName,
    if (mediaSize != null) 'mediaSize': mediaSize,
    if (mediaMime != null) 'mediaMime': mediaMime,
    if (durationMs != null) 'durationMs': durationMs,
    if (lat != null) 'lat': lat,
    if (lng != null) 'lng': lng,
    if (locationLabel != null) 'locationLabel': locationLabel,
    if (replyToId != null) 'replyToId': replyToId,
    if (replyToText != null) 'replyToText': replyToText,
    if (replyToSenderId != null) 'replyToSenderId': replyToSenderId,
    'reactions': <String, String>{},
    'starredBy': <String>[],
    'deletedFor': <String>[],
    'deletedForEveryone': false,
    'deliveredTo': <String>[],
    'readBy': <String>[],
    'forwarded': forwarded,
    'clientId': clientId,
  };
}

enum TickState { queued, sent, delivered, read }

/// WhatsApp-style ticks from deliveredTo/readBy lists (FR-CHAT-05).
TickState tickStateFor({
  required bool hasServerTimestamp,
  required List<dynamic> deliveredTo,
  required List<dynamic> readBy,
  required String otherUid,
}) {
  if (!hasServerTimestamp) return TickState.queued;
  if (readBy.contains(otherUid)) return TickState.read;
  if (deliveredTo.contains(otherUid)) return TickState.delivered;
  return TickState.sent;
}

/// Delete-for-everyone window: 60 minutes (FR-CHAT-02/19).
bool canDeleteForEveryone(DateTime sentAt, DateTime now) =>
    now.difference(sentAt) <= const Duration(minutes: 60);

/// Edit window: 15 minutes.
bool canEditMessage(DateTime sentAt, DateTime now) =>
    now.difference(sentAt) <= const Duration(minutes: 15);

/// Media size limits (FR-CHAT-06 defaults).
int mediaLimitBytes(String type) => switch (type) {
      'image' => 10 * 1024 * 1024,
      'video' => 50 * 1024 * 1024,
      'document' => 25 * 1024 * 1024,
      'voice' => 16 * 1024 * 1024,
      _ => 25 * 1024 * 1024,
    };

String mediaTooLargeMessage(String type) {
  final mb = mediaLimitBytes(type) ~/ (1024 * 1024);
  return 'File is too large. Maximum $mb MB.';
}

/// Specific English chat error, no raw code. Never a bare
/// generic message when the cause is known.
String chatErrorMessage(Object error) {
  final s = '$error';
  final code = RegExp(r'\[([a-z-]+)/([a-z-]+)\]').firstMatch(s)?.group(2) ??
      (s.contains('permission-denied')
          ? 'permission-denied'
          : s.contains('unavailable')
              ? 'unavailable'
              : s.contains('unauthenticated')
                  ? 'unauthenticated'
                  : s.contains('not-found')
                      ? 'not-found'
                      : 'unknown');
  final body = switch (code) {
    'permission-denied' => 'You do not have access to this chat yet.',
    'unavailable' ||
    'network-request-failed' =>
      'No internet connection. Check your connection and try again.',
    'unauthenticated' => 'Session expired. Please log in again.',
    'not-found' => 'Chat not found. It may have been deleted.',
    'quota-exceeded' ||
    'resource-exhausted' =>
      'Limit reached. Please try again later.',
    'unauthorized' ||
    'object-not-found' =>
      'File upload failed. Storage may not be set up yet.',
    _ => 'Something went wrong in chat. Please try again.',
  };
  return body;
}

/// Last-message preview for inbox (media gets a labelled preview).
String messagePreview(Map<String, dynamic> m) {
  if (m['deletedForEveryone'] == true) return 'This message was deleted';
  return switch (m['type'] as String? ?? 'text') {
    'image' => '📷 Photo',
    'video' => '🎥 Video',
    'document' => '📄 ${m['mediaName'] ?? 'Document'}',
    'voice' => '🎤 Voice message',
    'location' => '📍 Location',
    'live_location' => '📍 Live location',
    'contact' => '👤 Contact',
    _ => (m['text'] as String? ?? ''),
  };
}

String formatChatTime(DateTime t, DateTime now) {
  final diff = now.difference(t);
  if (diff.inDays == 0 && t.day == now.day) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m ${t.hour >= 12 ? 'PM' : 'AM'}';
  }
  if (diff.inDays < 7) {
    return ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][t.weekday - 1];
  }
  return '${t.day}/${t.month}/${t.year}';
}

String formatDurationMs(int ms) {
  final s = (ms / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}
