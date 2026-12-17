// WhatsApp-style customer ↔ worker chat (SRS 6.11, FR-CHAT-01..25).
//
// Real rooms only (v5.1.12): Firestore `chats/{pairId}/messages`
// with media in Firebase Storage, live both ways between the two
// registered participants. No sample threads, no auto-replies; an
// empty inbox/thread is a clean empty state and a backend failure
// is a plain named error, never a substitute conversation.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../core/data/notifications.dart' show sendNotification;
import '../../core/data/providers.dart';
import '../../core/profile_photo.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import '../home/app_nav.dart' show CustomerNav, WorkerNav;
import '../profile/local_profile.dart';
import 'chat_models.dart';

FirebaseFirestore get _db => FirebaseFirestore.instance;
String? get _uid =>
    firebaseReady ? FirebaseAuth.instance.currentUser?.uid : null;

void _snack(BuildContext c, String m) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

/// Opens the private 1-to-1 room between the signed-in user and
/// [otherUid] (FR-CHAT-01). Navigation is immediate (v5.1.27): the
/// room screen opens on the tap and creates/loads the Firestore room
/// in the background, so a slow profile sync or room write can never
/// make the Chat button look dead.
Future<void> openChat(BuildContext context, String otherUid,
    {String otherName = '', String? bookingId, String? requestId}) async {
  if (!firebaseReady) {
    _snack(context, 'Chat is unavailable right now. Please try again later.');
    return;
  }
  final me = _uid;
  if (me == null) {
    context.push('/login');
    return;
  }
  if (otherUid.isEmpty) {
    _snack(context, 'Could not load the worker details. Please try again.');
    return;
  }
  if (me == otherUid) {
    _snack(context, 'This is your own profile.');
    return;
  }
  final chatId = chatIdForPair(me, otherUid);
  context.push('/chat/$chatId', extra: {
    'otherUid': otherUid,
    'otherName': otherName,
    if (bookingId != null) 'bookingId': bookingId,
    if (requestId != null) 'requestId': requestId,
  });
}

/// Creates the room if missing (full shape, then legacy, then minimal
/// for older deployed rules). Every network step is time-boxed so the
/// room screen can show Retry instead of hanging forever.
Future<void> ensureChatRoom({
  required String chatId,
  required String otherUid,
  String otherName = '',
  String? bookingId,
  String? requestId,
}) async {
  final me = _uid;
  if (me == null || otherUid.isEmpty || me == otherUid) return;
  const limit = Duration(seconds: 10);
  // Profile sync is best-effort here; never block the room on it.
  try {
    await LocalProfile.instance.syncWithFirestore().timeout(limit);
  } catch (_) {}
  final ref = _db.collection('chats').doc(chatId);
  DocumentSnapshot<Map<String, dynamic>>? snap;
  try {
    snap = await ref.get().timeout(limit);
  } on FirebaseException catch (e) {
    if (e.code != 'permission-denied' && e.code != 'not-found') rethrow;
    snap = null; // missing room reads denied under participant rules
  }
  if (snap != null && snap.exists) return;
  var customerId = me;
  var workerId = otherUid;
  if (bookingId != null) {
    try {
      final b =
          (await _db.collection('bookings').doc(bookingId).get().timeout(limit))
              .data();
      if (b?['customerId'] is String && b?['workerId'] is String) {
        customerId = b!['customerId'] as String;
        workerId = b['workerId'] as String;
      }
    } catch (_) {}
  } else if (requestId != null) {
    try {
      final req = await _db
          .collection('requests')
          .doc(requestId)
          .get()
          .timeout(limit);
      final cid = req.data()?['customerId'];
      if (cid is String && cid.isNotEmpty) {
        customerId = cid;
        workerId = cid == me ? otherUid : me;
      }
    } catch (_) {}
  }
  String? otherPhoto;
  try {
    final w = await _db.collection('workers').doc(otherUid).get().timeout(limit);
    otherPhoto = w.data()?['photoData'] as String?;
  } catch (_) {}
  final doc = <String, dynamic>{
    ...chatDocShape(
        me: me,
        otherUid: otherUid,
        myName: LocalProfile.instance.name,
        otherName: otherName,
        myPhotoData: LocalProfile.instance.photoDataFor(me),
        otherPhotoData: otherPhoto,
        requestId: requestId,
        bookingId: bookingId,
        customerId: customerId,
        workerId: workerId),
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
    'lastMessageAt': FieldValue.serverTimestamp(),
  };
  Object? lastError;
  // Legacy shape first: it is valid under BOTH the older deployed
  // rules and the updated rules (presence is optional there), so
  // the room creates on the first try either way. Minimal is the
  // last resort if a photo entry ever fails validation.
  for (final shape in [legacyChatDocShape(doc), minimalChatDocShape(doc)]) {
    try {
      await ref.set(shape).timeout(limit);
      return;
    } on FirebaseException catch (e) {
      lastError = e;
      if (e.code != 'permission-denied') rethrow;
      // Room may already exist (created by the other side): then the
      // set was an update and denied, but the room is openable.
      try {
        final check = await ref.get().timeout(limit);
        if (check.exists) return;
      } catch (_) {}
    }
  }
  throw lastError ?? StateError('chat room could not be created');
}

// ---------------------------------------------------------------- inbox

class _InboxRow {
  _InboxRow({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.time,
    required this.unread,
    required this.pinned,
    required this.muted,
    required this.archived,
    this.photoData,
  });
  final String id, title, subtitle;
  final DateTime time;
  final int unread;
  final bool pinned, muted, archived;
  final String? photoData;
}

/// SCR-074 Chat inbox: search, pin/mute/archive, unread badges (FR-CHAT-20).
class ChatInboxScreen extends StatefulWidget {
  const ChatInboxScreen({super.key});
  @override
  State<ChatInboxScreen> createState() => _ChatInboxState();
}

class _ChatInboxState extends State<ChatInboxScreen> {
  bool _showArchived = false;
  String _query = '';

  List<_InboxRow> _sorted(List<_InboxRow> rows) {
    final q = _query.trim().toLowerCase();
    final filtered = rows
        .where((r) =>
            (_showArchived || !r.archived) &&
            (q.isEmpty ||
                r.title.toLowerCase().contains(q) ||
                r.subtitle.toLowerCase().contains(q)))
        .toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return b.time.compareTo(a.time);
      });
    return filtered;
  }

  Future<void> _rowActions(_InboxRow r) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading:
                  Icon(r.pinned ? Icons.push_pin : Icons.push_pin_outlined),
              title: Text(r.pinned ? 'Unpin chat' : 'Pin chat'),
              onTap: () {
                Navigator.pop(sheet);
                _toggleChatListField(r.id, 'pinnedBy');
              }),
          ListTile(
              leading: Icon(
                  r.muted ? Icons.volume_up : Icons.notifications_off_outlined),
              title: Text(r.muted ? 'Unmute' : 'Mute notifications'),
              onTap: () {
                Navigator.pop(sheet);
                _toggleChatListField(r.id, 'mutedBy');
              }),
          ListTile(
              leading: const Icon(Icons.archive_outlined),
              title: Text(r.archived ? 'Unarchive chat' : 'Archive chat'),
              onTap: () {
                Navigator.pop(sheet);
                _toggleChatListField(r.id, 'archivedBy');
              }),
        ]),
      ),
    );
  }

  Future<void> _toggleChatListField(String chatId, String field) async {
    final me = _uid;
    if (me == null) return;
    try {
      final ref = _db.collection('chats').doc(chatId);
      final snap = await ref.get();
      final list = ((snap.data()?[field] as List?) ?? const []).cast<dynamic>();
      await ref.update({
        field: list.contains(me)
            ? FieldValue.arrayRemove([me])
            : FieldValue.arrayUnion([me]),
      });
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
    }
  }

  Widget _rowTile(_InboxRow r) => Card(
        child: ListTile(
          leading: PhotoAvatar(
              name: r.title,
              photoData: r.photoData,
              backgroundColor: AppColors.tint,
              foregroundColor: AppColors.primaryPressed),
          title: Row(children: [
            Flexible(
                child: Text(r.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700))),
            if (r.pinned)
              const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.push_pin, size: 14)),
            if (r.muted)
              const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.volume_off, size: 14)),
          ]),
          subtitle:
              Text(r.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(formatChatTime(r.time, DateTime.now()),
                    style: const TextStyle(
                        fontSize: 11.5, color: AppColors.textSecondary)),
                if (r.unread > 0)
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(10)),
                    child: Text('${r.unread}',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700)),
                  ),
              ]),
          onTap: () => context.push('/chat/${r.id}'),
          onLongPress: () => _rowActions(r),
        ),
      );

  Widget _list(List<_InboxRow> rows) {
    if (rows.isEmpty) {
      return FriendlyEmpty(
        icon: Icons.chat_bubble_outline,
        title: 'No chats yet',
        subtitle: 'Open a worker profile and tap Chat; '
            'your conversation will appear here.',
        actionLabel: 'View workers',
        onAction: () => context.go('/search'),
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        const SizedBox(height: 8),
        for (final r in rows)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: _rowTile(r)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = _uid;
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/home'),
          title: const Text('Chats'),
          actions: [
            IconButton(
              icon: Icon(
                  _showArchived ? Icons.unarchive : Icons.archive_outlined),
              tooltip: _showArchived ? 'Hide archived' : 'Show archived',
              onPressed: () => setState(() => _showArchived = !_showArchived),
            ),
          ]),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            onChanged: (v) => setState(() => _query = v),
            decoration: const InputDecoration(
              hintText: 'Search chats',
              prefixIcon: Icon(Icons.search),
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: me == null
              ? FriendlyEmpty(
                  icon: Icons.chat_bubble_outline,
                  title: 'Sign in to view chats',
                  subtitle: 'Sign in to see your chats.',
                  actionLabel: 'Login',
                  onAction: () => context.go('/login'),
                )
              : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: _db
                      .collection('chats')
                      .where('participants', arrayContains: me)
                      .snapshots(),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      logLoadError('chats', snap.error!);
                      return FriendlyEmpty(
                        icon: Icons.cloud_off_outlined,
                        title: 'Chats could not be loaded',
                        subtitle:
                            'Your conversations will appear here when the '
                            'connection returns.\n${describeLoadError(snap.error!)}',
                      );
                    }
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final rows = snap.data!.docs.map((d) {
                      final m = d.data();
                      final names = (m['participantNames'] as Map?) ?? const {};
                      final other = ((m['participants'] as List?) ?? const [])
                          .firstWhere((p) => p != me, orElse: () => '');
                      final title =
                          (names[other] as String?)?.isNotEmpty == true
                              ? names[other] as String
                              : 'Chat';
                      final ts = m['lastMessageAt'] ?? m['updatedAt'];
                      final unread =
                          ((m['unreadCounts'] as Map?)?[me] as num?)?.toInt() ??
                              0;
                      bool has(String f) =>
                          ((m[f] as List?) ?? const []).contains(me);
                      final photos =
                          (m['participantPhotos'] as Map?) ?? const {};
                      return _InboxRow(
                        id: d.id,
                        title: title,
                        photoData: photos[other] as String?,
                        subtitle: m['lastMessage'] as String? ?? '',
                        time: ts is Timestamp ? ts.toDate() : DateTime(2000),
                        unread: unread,
                        pinned: has('pinnedBy'),
                        muted: has('mutedBy'),
                        archived: has('archivedBy'),
                      );
                    }).toList();
                    return _list(_sorted(rows));
                  },
                ),
        ),
      ]),
      bottomNavigationBar: LocalProfile.instance.activeMode == 'worker'
          ? const WorkerNav(index: 3)
          : const CustomerNav(index: 3),
    );
  }
}

// ---------------------------------------------------------------- room

/// One rendered message.
class _Msg {
  _Msg({
    required this.id,
    required this.mine,
    required this.type,
    required this.text,
    required this.at,
    this.mediaUrl,
    this.mediaName,
    this.durationMs,
    this.lat,
    this.lng,
    this.locationLabel,
    this.replyToText,
    this.reactions = const {},
    this.starred = false,
    this.deletedForEveryone = false,
    this.isEdited = false,
    this.mediaData,
    this.tick = TickState.sent,
    this.raw,
  });
  final String id, type, text;
  final bool mine;
  final DateTime at;
  final String? mediaUrl, mediaName, locationLabel, replyToText;
  final String? localPath = null;
  final int? durationMs;
  final double? lat, lng;
  final Map<String, String> reactions;
  final bool starred, deletedForEveryone, isEdited;
  final String? mediaData;
  final TickState tick;
  final Map<String, dynamic>? raw;
}

class _QueuedMedia {
  _QueuedMedia(this.file, this.type, this.name, this.mime, this.size,
      {this.durationMs, this.bytes});
  final File? file;
  final Uint8List? bytes;
  final String type, name, mime;
  final int size;
  final int? durationMs;
  double progress = 0;
  UploadTask? task;
  bool failed = false;
  String? error;
}

/// SCR-075 Chat room: text/emoji, media, voice, location, reply, react,
/// delete, ticks, typing, block/report (FR-CHAT-02..11, 14, 19).
class ChatRoomScreen extends StatefulWidget {
  const ChatRoomScreen(
      {super.key,
      required this.chatId,
      this.otherUid = '',
      this.otherName = '',
      this.bookingId,
      this.requestId});
  final String chatId;
  final String otherUid;
  final String otherName;
  final String? bookingId;
  final String? requestId;
  @override
  State<ChatRoomScreen> createState() => _ChatRoomState();
}

class _ChatRoomState extends State<ChatRoomScreen> {
  final _ctrl = TextEditingController();
  final _scroll = ScrollController();
  AudioRecorder? _recorder;
  AudioPlayer? _player;
  AudioRecorder get _rec => _recorder ??= AudioRecorder();
  AudioPlayer get _play => _player ??= AudioPlayer();
  _Msg? _replyTo;
  String _otherName = 'Chat';
  String _presenceText = '';
  String _otherUid = '';
  String? _otherPhoto;
  bool _otherPhotoTried = false;
  bool _blocked = false;
  bool _recording = false;
  DateTime? _recordStart;
  Timer? _recordTimer;
  int _recordSecs = 0;
  String? _playingId;
  final List<_QueuedMedia> _uploads = [];
  final List<Map<String, dynamic>> _failedTexts = [];
  double _recordDrag = 0;
  bool _recordCancelArmed = false;
  Duration _playPos = Duration.zero;
  StreamSubscription<Duration>? _posSub;
  Timer? _typingTimer;
  bool _typingSent = false;
  bool _ensuring = false;
  String? _ensureError;
  Future<void>? _ensureFuture;

  @override
  void initState() {
    super.initState();
    if (widget.otherUid.isNotEmpty) _otherUid = widget.otherUid;
    if (_otherUid.isEmpty) {
      // Inbox / notification entry passes only the room id; the pair
      // id is sorted uid_uid, so the other participant is derivable
      // and the room can still be ensured before any send.
      final me = FirebaseAuth.instance.currentUser?.uid ?? '';
      final parts = widget.chatId.split('_');
      if (parts.length == 2 && parts.contains(me)) {
        _otherUid = parts.firstWhere((x) => x != me);
      }
    }
    if (widget.otherName.isNotEmpty) _otherName = widget.otherName;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _ensureRoom();
      _markReadAndDelivered();
    });
  }

  Future<void> _ensureRoom() {
    if (_otherUid.isEmpty) return Future.value();
    if (_ensuring && _ensureFuture != null) return _ensureFuture!;
    setState(() {
      _ensuring = true;
      _ensureError = null;
    });
    _ensureFuture = ensureChatRoom(
      chatId: widget.chatId,
      otherUid: _otherUid,
      otherName: widget.otherName,
      bookingId: widget.bookingId,
      requestId: widget.requestId,
    ).then((_) {
      if (mounted) setState(() => _ensuring = false);
    }).catchError((Object e) {
      logLoadError('ensure chat room', e);
      if (mounted) {
        setState(() {
          _ensuring = false;
          _ensureError = chatErrorMessage(e);
        });
      }
    });
    return _ensureFuture!;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _scroll.dispose();
    _recordTimer?.cancel();
    _typingTimer?.cancel();
    _recorder?.dispose();
    _posSub?.cancel();
    _player?.dispose();
    super.dispose();
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  // ---- real backend helpers ----
  DocumentReference<Map<String, dynamic>> get _chatRef =>
      _db.collection('chats').doc(widget.chatId);

  bool _markingRead = false;
  String _lastMarkedMessageId = '';

  Future<void> _markReadAndDelivered({String latestIncomingId = ''}) async {
    final me = _uid;
    if (me == null || _markingRead) return;
    // Already marked up to this message: writing again on every
    // rebuild looped Firestore writes and froze the thread.
    if (latestIncomingId.isNotEmpty &&
        latestIncomingId == _lastMarkedMessageId) {
      return;
    }
    _markingRead = true;
    try {
      // Receipts first and independently: if the unread-count update
      // is denied (legacy room shape), blue ticks must still move.
      final msgs = await _chatRef
          .collection('messages')
          .orderBy('createdAt', descending: true)
          .limit(50)
          .get();
      final batch = _db.batch();
      var dirty = false;
      for (final d in msgs.docs) {
        final m = d.data();
        if (m['senderId'] == me) continue;
        final readBy = (m['readBy'] as List?) ?? const [];
        final deliveredTo = (m['deliveredTo'] as List?) ?? const [];
        if (!readBy.contains(me) || !deliveredTo.contains(me)) {
          batch.update(d.reference, {
            'readBy': FieldValue.arrayUnion([me]),
            'deliveredTo': FieldValue.arrayUnion([me]),
          });
          dirty = true;
        }
      }
      if (dirty) await batch.commit();
      _chatRef.update({'unreadCounts.$me': 0}).catchError((_) {});
      if (latestIncomingId.isNotEmpty) {
        _lastMarkedMessageId = latestIncomingId;
      }
    } catch (e) {
      logLoadError('chat mark read', e);
    } finally {
      _markingRead = false;
    }
  }

  void _onTyping(String v) {
    if (_uid == null) return;
    if (!_typingSent && v.isNotEmpty) {
      _typingSent = true;
      _chatRef.update(
          {'typing.$_uid': FieldValue.serverTimestamp()}).catchError((_) {});
    }
    _typingTimer?.cancel();
    _typingTimer = Timer(const Duration(seconds: 3), () {
      _typingSent = false;
      _chatRef.update({'typing.$_uid': null}).catchError((_) {});
    });
  }

  Future<void> _sendReal(Map<String, dynamic> shape, String preview) async {
    final me = _uid!;
    // Every send path (text/photo/voice/location) ensures the room
    // first: a message under a not-yet-created room is denied by
    // participant rules, which read as "photo/voice not sending".
    await _ensureRoom();
    // Resolve the other participant even if the chat document stream
    // has not delivered yet, so unread counts and the notification
    // are never silently skipped on a fast first message.
    if (_otherUid.isEmpty) {
      try {
        final data = (await _chatRef.get()).data() ?? const {};
        _otherUid = ((data['participants'] as List?) ?? const [])
            .firstWhere((p) => p != me, orElse: () => '') as String;
      } catch (_) {}
    }
    final fullShape = {
      ...shape,
      'chatId': widget.chatId,
      'receiverId': _otherUid
    };
    final msgRef = _chatRef.collection('messages').doc('${shape['clientId']}');
    // The message create stands alone (v5.1.28): coupling it to the
    // room-summary update in one transaction meant any denial of
    // the summary update (older rules, odd room shape) killed the
    // message itself — "Not sent" on a healthy connection. Shapes
    // fall back full -> legacy -> minimal for the older deployed
    // rules; the summary update afterwards is best-effort.
    var created = false;
    Object? lastError;
    // Legacy-compatible shape FIRST (v5.1.30): it is valid under
    // both the older deployed rules and the updated rules, so the
    // first write succeeds instead of being denied and leaving the
    // bubble stuck on the pending clock. Ticks/delete lists and
    // the media data URI are all in the legacy shape.
    for (final attemptShape in [
      legacyMessageDocShape(fullShape),
      minimalMessageDocShape(fullShape),
      fullShape,
    ]) {
      try {
        // Dedupe check is best-effort: reading a not-yet-existing
        // message can itself be denied under participant rules,
        // and that must not block the create below.
        var alreadyThere = false;
        try {
          alreadyThere = (await msgRef.get().timeout(
                  const Duration(seconds: 12)))
              .exists;
        } catch (_) {}
        if (alreadyThere) {
          created = false;
          lastError = null;
          break;
        }
        await msgRef
            .set({...attemptShape, 'createdAt': FieldValue.serverTimestamp()})
            .timeout(const Duration(seconds: 12));
        created = true;
        lastError = null;
        break;
      } on FirebaseException catch (e) {
        lastError = e;
        if (e.code != 'permission-denied') rethrow;
        // Older deployed rules rejected this shape; try the next.
      } on TimeoutException catch (e) {
        // A hung write must not block the fallback shapes: the same
        // document id is reused, so a late ack cannot duplicate.
        lastError = e;
      }
    }
    if (lastError != null) throw lastError;
    if (!created) return;
    try {
      await _chatRef.update({
        'lastMessage': preview.length > 4000
            ? preview.substring(0, 4000)
            : preview,
        'lastSenderId': me,
        'lastMessageAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        if (_otherUid.isNotEmpty)
          'unreadCounts.$_otherUid': FieldValue.increment(1),
      }).timeout(const Duration(seconds: 12));
    } catch (e) {
      // Message is saved and live for both sides; only the inbox
      // preview/unread badge lags. Never fail the send for this.
      logLoadError('chat summary update', e);
    }
    // Notify the other participant live (in-app banner + centre;
    // their stored FCM token is ready for a server push).
    if (_otherUid.isNotEmpty) {
      await sendNotification(
        userId: _otherUid,
        type: 'new_message',
        title:
            'New message from ${LocalProfile.instance.name.isEmpty ? 'Hunar Near Me' : LocalProfile.instance.name}',
        body: preview,
        chatId: widget.chatId,
      );
    }
  }

  Future<void> _sendText() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    if (text.length > 4000) {
      _snack(context, 'Message is too long (4000 characters max).');
      return;
    }
    if (_blocked) {
      _snack(context,
          'You have blocked this user. Unblock them to send a message.');
      return;
    }
    _ctrl.clear();
    final reply = _replyTo;
    await _ensureRoom();
    setState(() => _replyTo = null);
    try {
      await _sendReal(
        messageDocShape(
          senderId: _uid!,
          type: 'text',
          text: text,
          replyToId: reply?.id,
          replyToText: reply?.text,
          clientId: '${DateTime.now().microsecondsSinceEpoch}',
        ),
        text,
      );
      _scrollDown();
    } catch (e) {
      logLoadError('send message', e);
      if (mounted)
        setState(() => _failedTexts.add({'text': text, 'reply': reply}));
    }
  }

  Future<void> _retryText(Map<String, dynamic> item) async {
    setState(() => _failedTexts.remove(item));
    final reply = item['reply'] as _Msg?;
    try {
      await _sendReal(
          messageDocShape(
              senderId: _uid!,
              type: 'text',
              text: item['text'] as String,
              replyToId: reply?.id,
              replyToText: reply?.text,
              clientId: '${DateTime.now().microsecondsSinceEpoch}'),
          item['text'] as String);
    } catch (_) {
      if (mounted) setState(() => _failedTexts.add(item));
    }
  }

  // ---- media ----
  Future<void> _pickImage(ImageSource source) async {
    // Bytes, not File(path): on web the picker path is a blob URL
    // and File() cannot read it (photo send silently failed).
    final picked = await ImagePicker()
        .pickImage(source: source, imageQuality: 72, maxWidth: 1600);
    if (picked == null) return;
    await _queueMedia(null, 'image', picked.name, 'image/jpeg',
        bytes: await picked.readAsBytes());
  }

  Future<void> _pickVideo() async {
    final picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (picked == null) return;
    await _queueMedia(null, 'video', picked.name, 'video/mp4',
        bytes: await picked.readAsBytes());
  }

  Future<void> _pickDocument() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'txt', 'zip'],
      withData: true, // web has no file path; bytes always work
    );
    final pickedBytes = result?.files.single.bytes;
    final path = result?.files.single.path;
    if (pickedBytes == null && path == null) return;
    final name = result!.files.single.name;
    final ext = name.split('.').last.toLowerCase();
    final mime = switch (ext) {
      'pdf' => 'application/pdf',
      'doc' => 'application/msword',
      'docx' =>
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'xls' => 'application/vnd.ms-excel',
      'xlsx' =>
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'zip' => 'application/zip',
      _ => 'text/plain',
    };
    await _queueMedia(path == null ? null : File(path), 'document', name, mime,
        bytes: pickedBytes);
  }

  Future<void> _queueMedia(File? file, String type, String name, String mime,
      {int? durationMs, Uint8List? bytes}) async {
    final data = bytes ?? await file!.readAsBytes();
    if (data.isEmpty) {
      if (mounted) _snack(context, 'That file was empty. Please try again.');
      return;
    }
    final size = data.length;
    if (size > mediaLimitBytes(type)) {
      if (mounted) _snack(context, mediaTooLargeMessage(type));
      return;
    }
    final q = _QueuedMedia(file, type, name, mime, size,
        durationMs: durationMs, bytes: data);
    setState(() => _uploads.add(q));
    await _upload(q);
  }

  Future<void> _upload(_QueuedMedia q) async {
    setState(() {
      q.failed = false;
      q.error = null;
      q.progress = 0;
    });
    try {
      var bytes = q.bytes ?? await q.file!.readAsBytes();
      // Photos travel as base64 in Firestore (Storage is
      // Blaze-blocked), so shrink any photo to fit instead of
      // failing the upload: resize + JPEG quality steps.
      if (q.type == 'image' && bytes.length > 450000) {
        final decoded = img.decodeImage(bytes);
        if (decoded != null) {
          var w = decoded.width > 1280 ? 1280 : decoded.width;
          while (true) {
            final resized = img.copyResize(decoded, width: w);
            final jpg = img.encodeJpg(resized, quality: 62);
            bytes = Uint8List.fromList(jpg);
            if (bytes.length <= 450000 || w <= 320) break;
            w = (w * 0.75).round();
          }
        }
      }
      String? url;
      String? path;
      String? mediaData;
      // Storage is Blaze-blocked on Spark: small voice/image payloads
      // travel as base64 in Firestore (like profile photos), so the
      // receiver can play/view them on any device. Larger files use
      // Firebase Storage when it is enabled.
      if ((q.type == 'voice' || q.type == 'image') && bytes.length <= 520000) {
        q.progress = .7;
        mediaData = 'data:${q.mime};base64,${base64Encode(bytes)}';
        url = mediaData;
      } else {
        path =
            'chats/${widget.chatId}/$_uid/${DateTime.now().millisecondsSinceEpoch}_${q.name}';
        final ref = FirebaseStorage.instance.ref(path);
        q.task = ref.putData(bytes, SettableMetadata(contentType: q.mime));
        q.task!.snapshotEvents.listen((snap) {
          if (mounted && snap.totalBytes > 0)
            setState(
                () => q.progress = snap.bytesTransferred / snap.totalBytes);
        });
        await q.task!.timeout(const Duration(seconds: 45));
        url = await ref.getDownloadURL();
      }
      final shape = messageDocShape(
        senderId: _uid!,
        type: q.type,
        mediaUrl: url,
        mediaPath: path,
        mediaName: q.name,
        mediaSize: bytes.length,
        mediaMime: q.mime,
        durationMs: q.durationMs,
        clientId: '${DateTime.now().microsecondsSinceEpoch}',
      );
      if (mediaData != null) shape['mediaData'] = mediaData;
      await _sendReal(shape, messagePreview(shape));
      if (mounted) setState(() => _uploads.remove(q));
      _scrollDown();
    } catch (e) {
      logLoadError('chat media upload', e);
      if (mounted) {
        setState(() {
          q.failed = true;
          q.error = chatErrorMessage(e);
        });
      }
    }
  }

  // ---- voice notes ----
  Future<void> _toggleRecord() async {
    if (_recording) {
      final path = await _rec.stop();
      _recordTimer?.cancel();
      final secs = _recordSecs;
      setState(() {
        _recording = false;
        _recordSecs = 0;
      });
      final elapsedMs = _recordStart == null
          ? secs * 1000
          : DateTime.now().difference(_recordStart!).inMilliseconds;
      if (path != null && elapsedMs >= 600) {
        // On web stop() returns a blob URL: read its bytes through
        // XFile (File(path) cannot). Native returns a real path.
        final voiceBytes = await XFile(path).readAsBytes();
        await _queueMedia(null, 'voice',
            'voice_${DateTime.now().millisecondsSinceEpoch}.${kIsWeb ? 'webm' : 'm4a'}',
            kIsWeb ? 'audio/webm' : 'audio/mp4',
            durationMs: elapsedMs, bytes: voiceBytes);
        if (voiceBytes.isEmpty && mounted) {
          _snack(context, 'Voice note was empty. Please record again.');
        }
      }
      return;
    }
    if (!await _rec.hasPermission()) {
      if (mounted) {
        _snack(context, 'Microphone permission is needed for voice notes.');
      }
      return;
    }
    // getTemporaryDirectory throws on web; the web recorder takes
    // an empty path and returns a blob URL. Opus/WebM on web,
    // AAC/M4A on Android — both play back via BytesSource.
    final path = kIsWeb
        ? ''
        : '${(await getTemporaryDirectory()).path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _rec.start(
        RecordConfig(
            encoder: kIsWeb ? AudioEncoder.opus : AudioEncoder.aacLc,
            bitRate: 32000,
            sampleRate: 24000),
        path: path);
    setState(() {
      _recording = true;
      _recordStart = DateTime.now();
      _recordSecs = 0;
    });
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() =>
          _recordSecs = DateTime.now().difference(_recordStart!).inSeconds);
      if (_recordSecs >= 120) _toggleRecord();
    });
  }

  Future<void> _playVoice(_Msg m) async {
    if (_playingId == m.id) {
      await _play.pause();
      setState(() => _playingId = null);
      return;
    }
    setState(() => _playingId = m.id);
    try {
      _posSub?.cancel();
      _posSub = _play.onPositionChanged.listen((d) {
        if (mounted) setState(() => _playPos = d);
      });
      // Voice payload may sit in mediaData (new rules) or as a
      // data URI in mediaUrl (older deployed rules reject
      // mediaData); both must play on the receiver.
      final dataUri = (m.mediaData != null && m.mediaData!.contains(','))
          ? m.mediaData
          : (m.mediaUrl != null && m.mediaUrl!.startsWith('data:'))
              ? m.mediaUrl
              : null;
      if (dataUri != null) {
        // BytesSource needs the mime type: WebM/Opus (web-recorded)
        // and AAC/M4A (Android-recorded) otherwise fail silently on
        // the other platform — "voice gaya, awaz nahi aayi".
        final mime = dataUri.substring(5, dataUri.indexOf(';'));
        try {
          await _play.play(BytesSource(
              base64Decode(dataUri.split(',').last),
              mimeType: mime));
        } catch (_) {
          await _play.play(UrlSource(dataUri));
        }
      } else if (m.mediaUrl != null && !m.mediaUrl!.startsWith('data:')) {
        await _play.play(UrlSource(m.mediaUrl!));
      } else if (m.localPath != null) {
        await _play.play(DeviceFileSource(m.localPath!));
      } else {
        _snack(context, 'This voice note could not be played.');
        setState(() => _playingId = null);
        return;
      }
      _play.onPlayerComplete.first.then((_) {
        if (mounted) setState(() => _playingId = null);
      });
    } catch (e) {
      if (mounted) {
        _snack(context, chatErrorMessage(e));
        setState(() => _playingId = null);
      }
    }
  }

  // ---- location ----
  Future<void> _shareLocation({bool live = false}) async {
    // Real pin only: the user's actual GPS position.
    double lat, lng;
    String label;
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) {
          _snack(context, 'Location permission is needed to share a pin.');
        }
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
          locationSettings:
              const LocationSettings(accuracy: LocationAccuracy.high));
      lat = pos.latitude;
      lng = pos.longitude;
      label = live ? 'Live location' : 'My location';
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
      return;
    }
    try {
      final shape = messageDocShape(
        senderId: _uid!,
        type: live ? 'live_location' : 'location',
        lat: lat,
        lng: lng,
        locationLabel: label,
        clientId: '${DateTime.now().microsecondsSinceEpoch}',
      );
      await _sendReal(shape, messagePreview(shape));
      _scrollDown();
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
    }
  }

  void _openMapCard(_Msg m) {
    if (m.lat == null || m.lng == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.62,
        child: Column(children: [
          ListTile(
            leading: const Icon(Icons.location_on, color: AppColors.primary),
            title: Text(m.locationLabel ?? 'Location'),
            subtitle: Text(m.type == 'live_location'
                ? 'Live location (booking tracking)'
                : 'Shared location pin'),
          ),
          Expanded(
            child: FlutterMap(
              options: MapOptions(
                  initialCenter: LatLng(m.lat!, m.lng!), initialZoom: 15),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  subdomains: const ['a', 'b', 'c', 'd'],
                  userAgentPackageName: 'pk.hunarnearme.hunar_near_me',
                ),
                MarkerLayer(markers: [
                  Marker(
                      point: LatLng(m.lat!, m.lng!),
                      width: 44,
                      height: 44,
                      child: const Icon(Icons.location_on,
                          color: AppColors.danger, size: 40)),
                ]),
                const RichAttributionWidget(attributions: [
                  TextSourceAttribution('© OpenStreetMap contributors')
                ]),
              ],
            ),
          ),
        ]),
      ),
    );
  }

  // ---- calls (honest: media needs TURN + two devices) ----
  void _openCall({required bool video}) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          _CallScreen(name: _otherName, video: video, photoData: _otherPhoto),
    ));
  }

  // ---- block / report ----
  Future<void> _toggleBlock() async {
    try {
      await _chatRef.update({
        'blockedBy': _blocked
            ? FieldValue.arrayRemove([_uid])
            : FieldValue.arrayUnion([_uid]),
      });
      setState(() => _blocked = !_blocked);
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
    }
  }

  Future<void> _report() async {
    final reasonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Report'),
        content: TextField(
          controller: reasonCtrl,
          maxLines: 3,
          decoration: const InputDecoration(
              hintText: 'Enter a reason (spam, abuse, fraud…)'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send report')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _db.collection('reports').add({
        'type': 'chat',
        'chatId': widget.chatId,
        'reportedUserId': _otherUid,
        'reporterId': _uid,
        'reason': reasonCtrl.text.trim(),
        'status': 'open',
        'createdAt': FieldValue.serverTimestamp(),
      });
      // Flag the thread so it appears in the admin reported-chats
      // queue (rules allow participants to set `reported`).
      await _chatRef.update({'reported': true}).catchError((_) {});
      if (mounted) {
        _snack(context, 'Report sent. The admin team will review it.');
      }
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
    }
  }

  // ---- message actions (FR-CHAT-19) ----
  Future<void> _messageActions(_Msg m) async {
    final now = DateTime.now();
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (final e in ['❤️', '👍', '😂', '😮', '😢', '🙏'])
                  InkWell(
                    onTap: () {
                      Navigator.pop(sheet);
                      _react(m, e);
                    },
                    child: Text(e, style: const TextStyle(fontSize: 27)),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          ListTile(
              leading: const Icon(Icons.reply),
              title: const Text('Reply'),
              onTap: () {
                Navigator.pop(sheet);
                setState(() => _replyTo = m);
              }),
          if (m.type == 'text' && m.text.isNotEmpty)
            ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('Copy'),
                onTap: () {
                  Navigator.pop(sheet);
                  Clipboard.setData(ClipboardData(text: m.text));
                  _snack(context, 'Copied.');
                }),
          ListTile(
              leading: Icon(m.starred ? Icons.star : Icons.star_border),
              title: Text(m.starred ? 'Unstar' : 'Star'),
              onTap: () {
                Navigator.pop(sheet);
                _toggleStar(m);
              }),
          ListTile(
              leading: const Icon(Icons.forward),
              title: const Text('Forward'),
              onTap: () {
                Navigator.pop(sheet);
                _forward(m);
              }),
          if (m.mine && m.type == 'text' && canEditMessage(m.at, now))
            ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit (within 15 minutes)'),
                onTap: () {
                  Navigator.pop(sheet);
                  _editMessage(m);
                }),
          ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete for me'),
              onTap: () {
                Navigator.pop(sheet);
                _deleteForMe(m);
              }),
          if (m.mine && canDeleteForEveryone(m.at, now))
            ListTile(
                leading: const Icon(Icons.delete_forever_outlined,
                    color: AppColors.danger),
                title: const Text('Delete for everyone (within 60 minutes)'),
                onTap: () {
                  Navigator.pop(sheet);
                  _deleteForEveryone(m);
                }),
        ]),
      ),
    );
  }

  Future<void> _react(_Msg m, String emoji) async {
    try {
      final current = m.reactions[_uid];
      await _chatRef.collection('messages').doc(m.id).update({
        'reactions.$_uid': current == emoji ? FieldValue.delete() : emoji,
      });
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
    }
  }

  Future<void> _toggleStar(_Msg m) async {
    try {
      await _chatRef.collection('messages').doc(m.id).update({
        'starredBy': m.starred
            ? FieldValue.arrayRemove([_uid])
            : FieldValue.arrayUnion([_uid]),
      });
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
    }
  }

  Future<void> _deleteForMe(_Msg m) async {
    try {
      await _chatRef.collection('messages').doc(m.id).update({
        'deletedFor': FieldValue.arrayUnion([_uid]),
      });
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
    }
  }

  Future<void> _deleteForEveryone(_Msg m) async {
    try {
      // Clear every media pointer (incl. base64 payload) so a
      // deleted photo/voice cannot resurface; legacy fallback for
      // older deployed rules that reject the new field names.
      try {
        await _chatRef.collection('messages').doc(m.id).update({
          'deletedForEveryone': true,
          'isDeletedForEveryone': true,
          'text': '',
          'mediaUrl': '',
          'audioUrl': '',
          'mediaData': '',
          'mediaPath': '',
          'mediaName': '',
        });
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied') rethrow;
        await _chatRef.collection('messages').doc(m.id).update({
          'deletedForEveryone': true,
          'text': '',
          'mediaUrl': '',
        });
      }
      await _chatRef.update({'lastMessage': 'This message was deleted'});
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
    }
  }

  Future<void> _editMessage(_Msg m) async {
    final ctrl = TextEditingController(text: m.text);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Edit message'),
        content: TextField(controller: ctrl, maxLines: 3),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || ctrl.text.trim().isEmpty) return;
    try {
      await _chatRef.collection('messages').doc(m.id).update({
        'text': ctrl.text.trim(),
        'editedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
    }
  }

  Future<void> _forward(_Msg m) async {
    // Forward into another real chat the user belongs to.
    final me = _uid;
    if (me == null) return;
    List<QueryDocumentSnapshot<Map<String, dynamic>>> chats;
    try {
      final snap = await _db
          .collection('chats')
          .where('participants', arrayContains: me)
          .limit(50)
          .get();
      chats = snap.docs.where((d) => d.id != widget.chatId).toList();
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
      return;
    }
    if (!mounted) return;
    if (chats.isEmpty) {
      await Clipboard.setData(ClipboardData(text: m.text));
      if (mounted) {
        _snack(context, 'Message copied. Paste it in another chat.');
      }
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(title: Text('Forward to')),
          for (final c in chats)
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person)),
              title: Text(_otherNameOf(c.data(), me)),
              onTap: () => Navigator.pop(sheet, c.id),
            ),
        ]),
      ),
    );
    if (picked == null) return;
    try {
      final shape = messageDocShape(
        senderId: me,
        type: m.type,
        text: m.text,
        mediaUrl: m.mediaUrl,
        mediaName: m.mediaName,
        durationMs: m.durationMs,
        lat: m.lat,
        lng: m.lng,
        locationLabel: m.locationLabel,
        forwarded: true,
        clientId: '${DateTime.now().microsecondsSinceEpoch}',
      );
      final ref = _db.collection('chats').doc(picked);
      await ref.collection('messages').add({
        ...legacyMessageDocShape(shape),
        'createdAt': FieldValue.serverTimestamp(),
      });
      final data = (await ref.get()).data() ?? const {};
      final other = ((data['participants'] as List?) ?? const [])
          .firstWhere((p) => p != me, orElse: () => '') as String;
      await ref.update({
        'lastMessage': messagePreview(shape),
        'lastSenderId': me,
        'lastMessageAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        if (other.isNotEmpty) 'unreadCounts.$other': FieldValue.increment(1),
      });
      if (other.isNotEmpty) {
        await sendNotification(
          userId: other,
          type: 'new_message',
          title: 'New message',
          body: messagePreview(shape),
          chatId: picked,
        );
      }
      if (mounted) _snack(context, 'Message forwarded.');
    } catch (e) {
      if (mounted) _snack(context, chatErrorMessage(e));
    }
  }

  String _otherNameOf(Map<String, dynamic> chat, String me) {
    final other = ((chat['participants'] as List?) ?? const [])
        .firstWhere((p) => p != me, orElse: () => '');
    final names = (chat['participantNames'] as Map?) ?? const {};
    final name = names[other] as String?;
    return (name == null || name.isEmpty) ? 'Chat' : name;
  }

  // ---- rendering ----
  Widget _ticks(_Msg m) {
    if (!m.mine) return const SizedBox.shrink();
    final (icon, color) = switch (m.tick) {
      TickState.queued => (Icons.schedule, Colors.white70),
      TickState.sent => (Icons.done, Colors.white70),
      TickState.delivered => (Icons.done_all, Colors.white70),
      TickState.read => (Icons.done_all, const Color(0xFF7DD3FC)),
    };
    return Icon(icon, size: 15, color: color);
  }

  Widget _bubbleContent(_Msg m) {
    if (m.deletedForEveryone) {
      return const Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.block, size: 15),
        SizedBox(width: 5),
        Text('This message was deleted',
            style: TextStyle(fontStyle: FontStyle.italic)),
      ]);
    }
    switch (m.type) {
      case 'image':
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (m.mediaUrl != null)
            InkWell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => Scaffold(
                        backgroundColor: Colors.black,
                        appBar: AppBar(
                            leading: const AppBackButton(fallback: '/chats'),
                            backgroundColor: Colors.black),
                        body: Center(
                            child: InteractiveViewer(
                                child: Image.network(m.mediaUrl!,
                                    errorBuilder: (_, __, ___) => const Icon(
                                        Icons.broken_image,
                                        color: Colors.white,
                                        size: 48)))),
                      ))),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(m.mediaUrl!,
                    width: 220,
                    height: 160,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(
                        width: 220,
                        height: 120,
                        child: Icon(Icons.broken_image, size: 40))),
              ),
            )
          else
            const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.photo, size: 34),
              SizedBox(width: 8),
              Text('Photo'),
            ]),
          if (m.text.isNotEmpty) Text(m.text),
        ]);
      case 'video':
        return Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.play_circle_fill, size: 38),
          const SizedBox(width: 8),
          Flexible(child: Text(m.mediaName ?? 'Video')),
        ]);
      case 'document':
        return Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.description, size: 34),
          const SizedBox(width: 8),
          Flexible(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(m.mediaName ?? 'Document',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const Text('Document', style: TextStyle(fontSize: 11.5)),
              ])),
        ]);
      case 'voice':
        return Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => _playVoice(m),
            icon: Icon(_playingId == m.id
                ? Icons.pause_circle_filled
                : Icons.play_circle_filled),
          ),
          // waveform-ish bars
          Row(children: [
            for (final h in [8.0, 14.0, 20.0, 12.0, 18.0, 9.0, 15.0, 11.0])
              Container(
                width: 3,
                height: h,
                margin: const EdgeInsets.symmetric(horizontal: 1.2),
                decoration: BoxDecoration(
                    color: m.mine ? Colors.white70 : AppColors.primary,
                    borderRadius: BorderRadius.circular(2)),
              ),
          ]),
          const SizedBox(width: 8),
          Text(formatDurationMs(m.durationMs ?? 0)),
          if (_playingId == m.id)
            SizedBox(
                width: 70,
                child: LinearProgressIndicator(
                    value: (m.durationMs ?? 0) == 0
                        ? 0
                        : (_playPos.inMilliseconds / m.durationMs!)
                            .clamp(0, 1)))
        ]);
      case 'location':
      case 'live_location':
        return InkWell(
          onTap: () => _openMapCard(m),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 220,
              height: 110,
              decoration: BoxDecoration(
                  color: AppColors.tint,
                  borderRadius: BorderRadius.circular(10)),
              child: const Icon(Icons.map, size: 44, color: AppColors.primary),
            ),
            const SizedBox(height: 5),
            Text(
                '${m.type == 'live_location' ? 'Live location' : 'Location'}: ${m.locationLabel ?? ''}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ]),
        );
      default:
        return Text(m.text,
            style: TextStyle(color: m.mine ? Colors.white : Colors.black87));
    }
  }

  Widget _bubble(_Msg m) {
    final fg = m.mine ? Colors.white : Colors.black87;
    return Align(
      alignment: m.mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: () => _messageActions(m),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.78),
          decoration: BoxDecoration(
            color: m.mine ? AppColors.primary : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: m.mine ? null : Border.all(color: AppColors.border),
          ),
          child: DefaultTextStyle(
            style: TextStyle(color: fg, fontSize: 14.5),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (m.replyToText != null && m.replyToText!.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                      color: m.mine ? Colors.white24 : AppColors.surface,
                      borderRadius: BorderRadius.circular(8)),
                  child: Text(m.replyToText!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12.5,
                          color:
                              m.mine ? Colors.white : AppColors.textSecondary)),
                ),
                const SizedBox(height: 5),
              ],
              _bubbleContent(m),
              const SizedBox(height: 3),
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (m.starred)
                  Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Icon(Icons.star,
                          size: 12,
                          color:
                              m.mine ? Colors.amberAccent : AppColors.accent)),
                if (m.isEdited)
                  const Text('edited  ',
                      style: TextStyle(
                          fontSize: 10.5, fontStyle: FontStyle.italic)),
                Text(formatChatTime(m.at, DateTime.now()),
                    style: TextStyle(
                        fontSize: 10.5,
                        color:
                            m.mine ? Colors.white70 : AppColors.textSecondary)),
                const SizedBox(width: 4),
                _ticks(m),
              ]),
              if (m.reactions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Wrap(spacing: 4, children: [
                    for (final e in m.reactions.values.toSet())
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                            color: m.mine ? Colors.white24 : AppColors.surface,
                            borderRadius: BorderRadius.circular(9)),
                        child: Text(e, style: const TextStyle(fontSize: 12)),
                      ),
                  ]),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _thread(List<_Msg> msgs) {
    if (msgs.isEmpty) {
      return const FriendlyEmpty(
        icon: Icons.chat_bubble_outline,
        title: 'Start the conversation',
        subtitle: 'Send a message to get started.',
      );
    }
    _scrollDown();
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(14),
      itemCount: msgs.length,
      itemBuilder: (_, i) => _bubble(msgs[i]),
    );
  }

  Widget _realThread() {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _chatRef.snapshots(),
      builder: (context, chatSnap) {
        if (chatSnap.hasError) {
          logLoadError('chat room', chatSnap.error!);
          if (_ensuring) {
            return const Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(),
              SizedBox(height: 12),
              Text('Opening chat…'),
            ]));
          }
          return FriendlyEmpty(
            icon: Icons.cloud_off_outlined,
            title: 'Chat could not be loaded',
            subtitle: _ensureError ?? chatErrorMessage(chatSnap.error!),
            actionLabel: widget.otherUid.isEmpty ? null : 'Try again',
            onAction: widget.otherUid.isEmpty ? null : _ensureRoom,
          );
        }
        final cm = chatSnap.data?.data();
        if (cm != null) {
          final me = _uid;
          _otherUid = ((cm['participants'] as List?) ?? const [])
              .firstWhere((p) => p != me, orElse: () => '') as String;
          final names = (cm['participantNames'] as Map?) ?? const {};
          final n = names[_otherUid] as String?;
          if (n != null && n.isNotEmpty) _otherName = n;
          final photos = (cm['participantPhotos'] as Map?) ?? const {};
          final op = photos[_otherUid] as String?;
          // That person's own photo only; cleared photo clears here.
          _otherPhoto = (op != null && op.isNotEmpty) ? op : null;
          // Refresh my own photo entry for the other side, and fall
          // back to the other side's public worker photo when the
          // chat document has none yet.
          final mine = LocalProfile.instance.photoDataFor(me) ?? '';
          if (me != null && photos[me] != mine) {
            _chatRef.update({'participantPhotos.$me': mine}).catchError((_) {});
          }
          if ((_otherPhoto == null || _otherPhoto!.isEmpty) &&
              !_otherPhotoTried &&
              _otherUid.isNotEmpty) {
            _otherPhotoTried = true;
            _db.collection('workers').doc(_otherUid).get().then((w) {
              final wp = w.data()?['photoData'] as String?;
              final wn = (w.data()?['name'] ?? w.data()?['fullName'])
                  as String?;
              if (mounted) {
                setState(() {
                  if (wp != null && wp.isNotEmpty) _otherPhoto = wp;
                  if ((_otherName.isEmpty || _otherName == 'Chat') &&
                      wn != null &&
                      wn.isNotEmpty) {
                    _otherName = wn;
                  }
                });
              }
            }).catchError((_) {});
          }
          _blocked = ((cm['blockedBy'] as List?) ?? const []).contains(me);
          final typing = (cm['typing'] as Map?) ?? const {};
          final otherTyping = typing[_otherUid] is Timestamp &&
              DateTime.now()
                      .difference((typing[_otherUid] as Timestamp).toDate())
                      .inSeconds <
                  8;
          final pres = (cm['presence'] as Map?)?[_otherUid];
          _presenceText = pres is Timestamp
              ? (DateTime.now().difference(pres.toDate()).inMinutes < 2
                  ? 'online'
                  : 'last seen ${formatChatTime(pres.toDate(), DateTime.now())}')
              : '';
          return Column(children: [
            if (otherTyping)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('typing…',
                    style: TextStyle(
                        color: AppColors.primary,
                        fontStyle: FontStyle.italic,
                        fontSize: 12.5)),
              ),
            Expanded(child: _messagesStream()),
          ]);
        }
        if (_ensuring) {
          return const Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('Opening chat…'),
          ]));
        }
        if (_ensureError != null) {
          return FriendlyEmpty(
            icon: Icons.cloud_off_outlined,
            title: 'Chat could not be opened',
            subtitle: _ensureError!,
            actionLabel: 'Try again',
            onAction: _ensureRoom,
          );
        }
        return _messagesStream();
      },
    );
  }

  Widget _messagesStream() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _chatRef
          .collection('messages')
          .orderBy('createdAt')
          .limitToLast(120)
          .snapshots(),
      builder: (context, snap) {
        if (snap.hasError) {
          logLoadError('chat messages', snap.error!);
          return FriendlyEmpty(
            icon: Icons.cloud_off_outlined,
            title: 'Messages could not be loaded',
            subtitle: chatErrorMessage(snap.error!),
          );
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final me = _uid;
        final msgs = snap.data!.docs
            .where((d) =>
                !(((d.data()['deletedFor'] as List?) ?? const []).contains(me)))
            .map((d) {
          final m = d.data();
          final ts = m['createdAt'];
          return _Msg(
            id: d.id,
            mine: m['senderId'] == me,
            type: m['type'] as String? ?? 'text',
            text: m['text'] as String? ?? '',
            at: ts is Timestamp ? ts.toDate() : DateTime.now(),
            mediaUrl: (m['mediaUrl'] ?? m['audioUrl']) as String?,
            mediaName: m['mediaName'] as String?,
            durationMs: (m['durationMs'] as num?)?.toInt(),
            lat: (m['lat'] as num?)?.toDouble(),
            lng: (m['lng'] as num?)?.toDouble(),
            locationLabel: m['locationLabel'] as String?,
            replyToText: m['replyToText'] as String?,
            reactions: ((m['reactions'] as Map?) ?? const {})
                .map((k, v) => MapEntry('$k', '$v')),
            starred: ((m['starredBy'] as List?) ?? const []).contains(me),
            deletedForEveryone: m['deletedForEveryone'] == true ||
                m['isDeletedForEveryone'] == true,
            isEdited: m['isEdited'] == true || m['editedAt'] != null,
            mediaData: m['mediaData'] as String?,
            tick: tickStateFor(
              hasServerTimestamp: ts is Timestamp,
              deliveredTo: (m['deliveredTo'] as List?) ?? const [],
              readBy: (m['readBy'] as List?) ?? const [],
              otherUid: _otherUid.isNotEmpty
                  ? _otherUid
                  : (m['receiverId'] as String? ?? ''),
            ),
            raw: m,
          );
        }).toList();
        // Mark newly arrived messages read while the room is open —
        // only when one is actually unread (no write loop).
        final unreadIncoming = snap.data!.docs.where((d) {
          final m = d.data();
          return m['senderId'] != me &&
              !(((m['readBy'] as List?) ?? const []).contains(me));
        }).toList();
        if (unreadIncoming.isNotEmpty) {
          final latestId = unreadIncoming.last.id;
          WidgetsBinding.instance.addPostFrameCallback(
              (_) => _markReadAndDelivered(latestIncomingId: latestId));
        }
        return _thread(msgs);
      },
    );
  }

  void _attachSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Wrap(children: [
          for (final (icon, label, action)
              in <(IconData, String, VoidCallback)>[
            (
              Icons.photo_library,
              'Gallery photo',
              () => _pickImage(ImageSource.gallery)
            ),
            (
              Icons.camera_alt,
              'Camera photo',
              () => _pickImage(ImageSource.camera)
            ),
            (Icons.videocam, 'Video', _pickVideo),
            (Icons.description, 'Document', _pickDocument),
            (Icons.location_on, 'Location pin', () => _shareLocation()),
            (
              Icons.my_location,
              'Live location',
              () => _shareLocation(live: true)
            ),
          ])
            SizedBox(
              width: MediaQuery.of(sheet).size.width / 3,
              child: InkWell(
                onTap: () {
                  Navigator.pop(sheet);
                  action();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Column(children: [
                    CircleAvatar(
                        radius: 26,
                        backgroundColor: AppColors.tint,
                        child: Icon(icon, color: AppColors.primary)),
                    const SizedBox(height: 6),
                    Text(label,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12.5)),
                  ]),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  void _emojiSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in [
              '😀',
              '😂',
              '😊',
              '😍',
              '🙏',
              '👍',
              '👏',
              '❤️',
              '🔥',
              '🎉',
              '😢',
              '😮',
              '🤝',
              '✅',
              '⏰',
              '📍',
              '🛠️',
              '💡',
              '⭐',
              '🙂'
            ])
              InkWell(
                onTap: () {
                  _ctrl.text = '${_ctrl.text}$e';
                  _ctrl.selection = TextSelection.fromPosition(
                      TextPosition(offset: _ctrl.text.length));
                  Navigator.pop(sheet);
                },
                child: Text(e, style: const TextStyle(fontSize: 28)),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _composer() {
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final item in _failedTexts)
          ListTile(
              dense: true,
              leading: const Icon(Icons.error_outline, color: AppColors.danger),
              title: Text(item['text'] as String,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: const Text('Not sent. Check connection.'),
              trailing: TextButton(
                  onPressed: () => _retryText(item),
                  child: const Text('Retry'))),
        if (_uploads.isNotEmpty)
          for (final q in _uploads)
            ListTile(
              dense: true,
              leading: Icon(q.type == 'image'
                  ? Icons.photo
                  : q.type == 'voice'
                      ? Icons.mic
                      : Icons.description),
              title: Text(q.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: q.failed
                  ? Text(q.error ?? 'Upload failed',
                      style: const TextStyle(color: AppColors.danger))
                  : LinearProgressIndicator(value: q.progress),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (q.failed)
                  IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: 'Upload again',
                      onPressed: () => _upload(q)),
                IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Cancel',
                    onPressed: () {
                      q.task?.cancel();
                      setState(() => _uploads.remove(q));
                    }),
              ]),
            ),
        if (_replyTo != null)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border)),
            child: Row(children: [
              const Icon(Icons.reply, size: 17, color: AppColors.primary),
              const SizedBox(width: 7),
              Expanded(
                  child: Text(
                      _replyTo!.text.isEmpty
                          ? messagePreview({'type': _replyTo!.type})
                          : _replyTo!.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis)),
              IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 17),
                  onPressed: () => setState(() => _replyTo = null)),
            ]),
          ),
        if (_blocked)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
                color: const Color(0xFFFDECEA),
                borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              const Expanded(child: Text('You have blocked this user.')),
              TextButton(onPressed: _toggleBlock, child: const Text('Unblock')),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
          child: Row(children: [
            IconButton(
                icon: const Icon(Icons.emoji_emotions_outlined),
                tooltip: 'Emoji',
                onPressed: _emojiSheet),
            IconButton(
                icon: const Icon(Icons.attach_file),
                tooltip: 'Photo, video, document, location',
                onPressed: _attachSheet),
            Expanded(
              child: TextField(
                controller: _ctrl,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onChanged: (v) {
                  _onTyping(v);
                  setState(() {});
                },
                onSubmitted: (_) => _sendText(),
                decoration: InputDecoration(
                  hintText: _recording
                      ? (_recordCancelArmed
                          ? 'Release to cancel'
                          : 'Recording… ${_recordSecs}s • slide up to cancel')
                      : 'Type a message',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 6),
            if (_ctrl.text.trim().isEmpty)
              GestureDetector(
                  onLongPressStart: (_) {
                    _recordDrag = 0;
                    _recordCancelArmed = false;
                    if (!_recording) _toggleRecord();
                  },
                  onLongPressMoveUpdate: (d) {
                    _recordDrag = d.localOffsetFromOrigin.dy;
                    _recordCancelArmed = _recordDrag < -70;
                    if (mounted) setState(() {});
                  },
                  onLongPressEnd: (_) async {
                    if (_recording) {
                      if (_recordCancelArmed) {
                        await _rec.cancel();
                        _recordTimer?.cancel();
                        if (mounted)
                          setState(() {
                            _recording = false;
                            _recordSecs = 0;
                          });
                        _snack(context, 'Voice note cancelled.');
                      } else {
                        _toggleRecord();
                      }
                    }
                  },
                  child: FilledButton(
                    onPressed: _toggleRecord,
                    style: FilledButton.styleFrom(
                        backgroundColor:
                            _recording ? AppColors.danger : AppColors.primary,
                        shape: const CircleBorder(),
                        padding: const EdgeInsets.all(14)),
                    child: Icon(_recording ? Icons.stop : Icons.mic, size: 19),
                  ))
            else
              FilledButton(
                onPressed: _sendText,
                style: FilledButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: const EdgeInsets.all(14)),
                child: const Icon(Icons.send, size: 19),
              ),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _otherName;
    return Scaffold(
      appBar: AppBar(
        leading: const AppBackButton(fallback: '/chats'),
        title: Row(children: [
          PhotoAvatar(
              name: title,
              photoData: _otherPhoto,
              radius: 17,
              backgroundColor: AppColors.tint,
              foregroundColor: AppColors.primaryPressed),
          const SizedBox(width: 9),
          Flexible(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                Text(title, overflow: TextOverflow.ellipsis),
                if (_presenceText.isNotEmpty)
                  Text(_presenceText,
                      style:
                          const TextStyle(fontSize: 11, color: Colors.white70)),
              ])),
        ]),
        actions: [
          IconButton(
              icon: const Icon(Icons.call_outlined),
              tooltip: 'Voice call',
              onPressed: () => _openCall(video: false)),
          IconButton(
              icon: const Icon(Icons.videocam_outlined),
              tooltip: 'Video call',
              onPressed: () => _openCall(video: true)),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'block') _toggleBlock();
              if (v == 'report') _report();
              if (v == 'media') {
                _snack(context,
                    'Shared media appears in this chat as photos and documents.');
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'media', child: Text('Shared media')),
              PopupMenuItem(
                  value: 'block', child: Text(_blocked ? 'Unblock' : 'Block')),
              const PopupMenuItem(value: 'report', child: Text('Report')),
            ],
          ),
        ],
      ),
      body: Column(children: [
        Expanded(child: _realThread()),
        _composer(),
      ]),
    );
  }
}

/// Call screen. Honest state: WebRTC media needs a TURN server + two
/// devices (SRS FR-CHAT-16); until that is deployed this screen says so
/// plainly instead of faking a connected call.
class _CallScreen extends StatefulWidget {
  const _CallScreen({required this.name, required this.video, this.photoData});
  final String name;
  final bool video;
  final String? photoData;
  @override
  State<_CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<_CallScreen> {
  bool _muted = false;
  bool _speaker = false;
  bool _cameraOff = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF0B3D24),
        body: SafeArea(
          child: Column(children: [
            const Spacer(),
            PhotoAvatar(
                name: widget.name,
                photoData: widget.photoData,
                radius: 52,
                backgroundColor: AppColors.tint,
                foregroundColor: AppColors.primaryPressed),
            const SizedBox(height: 16),
            Text(widget.name,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 23,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 34),
              child: Text(
                widget.video
                    ? 'Video calling setup (TURN server) is still pending, '
                        'so the call cannot connect. Please use chat '
                        'or a voice note for now.'
                    : 'Voice calling setup (TURN server) is still pending, '
                        'so the call cannot connect. Please use chat '
                        'or a voice note for now.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, height: 1.4),
              ),
            ),
            const Spacer(),
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              _callBtn(_muted ? Icons.mic_off : Icons.mic, 'Mute',
                  () => setState(() => _muted = !_muted)),
              _callBtn(Icons.call_end, 'End', () => Navigator.pop(context),
                  danger: true),
              _callBtn(_speaker ? Icons.volume_up : Icons.volume_down,
                  'Speaker', () => setState(() => _speaker = !_speaker)),
              if (widget.video)
                _callBtn(_cameraOff ? Icons.videocam_off : Icons.videocam,
                    'Camera', () => setState(() => _cameraOff = !_cameraOff)),
            ]),
            const SizedBox(height: 34),
          ]),
        ),
      );

  Widget _callBtn(IconData icon, String label, VoidCallback onTap,
          {bool danger = false}) =>
      Column(children: [
        FilledButton(
          onPressed: onTap,
          style: FilledButton.styleFrom(
              backgroundColor: danger ? AppColors.danger : Colors.white24,
              shape: const CircleBorder(),
              padding: const EdgeInsets.all(17)),
          child: Icon(icon, color: Colors.white),
        ),
        const SizedBox(height: 5),
        Text(label,
            style: const TextStyle(color: Colors.white70, fontSize: 12)),
      ]);
}
