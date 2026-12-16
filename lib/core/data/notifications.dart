import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;

import 'journey_logic.dart';
import 'providers.dart' show firebaseReady;

/// Notifications (v5.1.12), Spark-plan honest design:
///
/// * The acting user's client writes the other party's in-app
///   notification document directly (rules validate the shape and
///   that the sender is the signed-in user). A new request therefore
///   notifies exactly the category-matched workers in
///   `notifiedWorkerIds`, a chat message notifies the other
///   participant, and so on.
/// * [NotificationService] listens to my `notifications` documents
///   live and presents each new one as an in-app banner while the
///   app is open (foreground or backgrounded-but-alive), and stores
///   this device's FCM token on `users/{uid}` (`fcmToken` +
///   `fcmTokens`) so a server can push to it.
/// * FCM foreground messages (`onMessage`) are presented the same
///   way; tapping a push (`onMessageOpenedApp` / initial message)
///   routes to the related screen.
/// * Closed-app push: every notification below also calls the push
///   backend (`push-backend/` in this repo, deployed on Vercel),
///   which verifies the caller's ID token and sends FCM to the
///   recipients' stored tokens server-side. Until that backend is
///   deployed the call simply fails quietly and the live listener +
///   notification centre remain the channel.
/// Push backend (FCM sender on Vercel, see `push-backend/`). The
/// default is the live deployment name; override at build time if it
/// ever moves:
///   flutter build apk --dart-define=PUSH_BACKEND_URL=https://<host>
const String kPushBackendUrl = String.fromEnvironment('PUSH_BACKEND_URL',
    defaultValue: 'https://hunar-push.vercel.app');

/// Ask the push backend to FCM-push [userIds] so the notification
/// reaches a fully closed app too. Fire-and-forget best effort: the
/// in-app notification document is already saved, and a backend that
/// is not deployed yet must never break request/offer/chat flows.
void sendPushBestEffort(
  Iterable<String> userIds, {
  required String type,
  required String title,
  required String body,
  String? requestId,
  String? bookingId,
  String? chatId,
  String? announcementId,
}) {
  final targets = userIds.where((id) => id.isNotEmpty).toSet().toList();
  if (targets.isEmpty || !firebaseReady) return;
  unawaited(() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final idToken = await user.getIdToken();
      if (idToken == null || idToken.isEmpty) return;
      await http
          .post(
            Uri.parse('$kPushBackendUrl/send-push'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $idToken',
            },
            body: jsonEncode({
              'userIds': targets,
              'type': type,
              'title': title,
              'body': body,
              if (requestId != null) 'requestId': requestId,
              if (bookingId != null) 'bookingId': bookingId,
              if (chatId != null) 'chatId': chatId,
              if (announcementId != null) 'announcementId': announcementId,
            }),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      // Push backend unreachable/not deployed yet: in-app channel
      // already delivered the notification.
    }
  }());
}

Future<void> sendNotification({
  required String userId,
  required String type,
  required String title,
  required String body,
  String? requestId,
  String? bookingId,
  String? chatId,
}) async {
  if (!firebaseReady) return;
  final me = FirebaseAuth.instance.currentUser?.uid;
  if (me == null || userId.isEmpty || userId == me) return;
  // Rules cap title/body; an over-long chat preview was denied and
  // the notification silently never arrived.
  title = title.length > 120 ? title.substring(0, 120) : title;
  body = body.length > 900 ? body.substring(0, 900) : body;
  try {
    await FirebaseFirestore.instance.collection('notifications').add(
          notificationDocShape(
            userId: userId,
            senderId: me,
            type: type,
            title: title,
            body: body,
            requestId: requestId,
            bookingId: bookingId,
            chatId: chatId,
            createdAt: FieldValue.serverTimestamp(),
          ),
        );
  } catch (_) {
    // Best effort: the request/offer/booking/message itself saved.
  }
  sendPushBestEffort(
    [userId],
    type: type,
    title: title,
    body: body,
    requestId: requestId,
    bookingId: bookingId,
    chatId: chatId,
  );
}

/// Fan-out variant (new request to category-matched workers,
/// announcement).
Future<void> sendNotifications(
  Iterable<String> userIds, {
  required String type,
  required String title,
  required String body,
  String? requestId,
  String? bookingId,
  String? announcementId,
}) async {
  if (!firebaseReady) return;
  final me = FirebaseAuth.instance.currentUser?.uid;
  if (me == null) return;
  final targets = userIds.where((id) => id.isNotEmpty && id != me).toSet();
  if (targets.isEmpty) return;
  title = title.length > 120 ? title.substring(0, 120) : title;
  body = body.length > 900 ? body.substring(0, 900) : body;
  try {
    final db = FirebaseFirestore.instance;
    // Firestore batches cap at 500 writes; chunk well under it.
    final list = targets.toList();
    for (var i = 0; i < list.length; i += 400) {
      final batch = db.batch();
      for (final userId in list.skip(i).take(400)) {
        batch.set(
          db.collection('notifications').doc(),
          notificationDocShape(
            userId: userId,
            senderId: me,
            type: type,
            title: title,
            body: body,
            requestId: requestId,
            bookingId: bookingId,
            announcementId: announcementId,
            createdAt: FieldValue.serverTimestamp(),
          ),
        );
      }
      await batch.commit();
    }
  } catch (_) {
    // Best effort, as above.
  }
  sendPushBestEffort(
    targets,
    type: type,
    title: title,
    body: body,
    requestId: requestId,
    bookingId: bookingId,
    announcementId: announcementId,
  );
}

/// Route a notification (document fields or FCM data) points at.
String notificationRoute(Map<String, dynamic> data) {
  final type = '${data['type'] ?? ''}';
  final chatId = '${data['chatId'] ?? ''}';
  final bookingId = '${data['bookingId'] ?? ''}';
  final requestId = '${data['requestId'] ?? ''}';
  if (type == 'new_request') return '/worker/requests';
  if (chatId.isNotEmpty) return '/chat/$chatId';
  if (bookingId.isNotEmpty) return '/booking/$bookingId';
  if (requestId.isNotEmpty) return '/request/$requestId/offers';
  return '/notifications';
}

/// Background/terminated FCM handler. Must be registered from
/// main() before runApp:
/// `FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);`
/// A notification-payload push is shown by the system tray itself;
/// data-only pushes have nothing to render without a local
/// notifications plugin, so this only ensures Firebase is up.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Already initialised in this isolate.
  }
}

class InAppNotificationBanner {
  const InAppNotificationBanner(this.title, this.body, this.route);
  final String title;
  final String body;
  final String route;
}

/// Live notification presenter + FCM token keeper. Start once via
/// [NotificationHost] (mounted in the customer/worker nav bars);
/// sign-in/sign-out is followed automatically.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  bool _started = false;
  String? _uid;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _docsSub;
  final Set<String> _seenDocIds = {};
  bool _baselineDone = false;
  final Map<String, DateTime> _recentBanners = {};
  void Function(InAppNotificationBanner banner)? _presenter;
  Timer? _tokenRetry;
  Timer? _presenceTimer;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _chatsSub;
  String? _token;

  void registerPresenter(
      void Function(InAppNotificationBanner banner)? presenter) {
    _presenter = presenter;
  }

  void start() {
    if (_started || !firebaseReady) return;
    _started = true;
    FirebaseAuth.instance.authStateChanges().listen((user) {
      if (user?.uid == _uid) return;
      _uid = user?.uid;
      _docsSub?.cancel();
      _chatsSub?.cancel();
      _presenceTimer?.cancel();
      _seenDocIds.clear();
      _baselineDone = false;
      if (_uid != null) {
        _listenToMyNotifications(_uid!);
        _registerFcmToken();
        _startPresence(_uid!);
        _markDeliveredLive(_uid!);
      }
    });
    try {
      final messaging = FirebaseMessaging.instance;
      FirebaseMessaging.onMessage.listen((message) {
        final n = message.notification;
        final title = n?.title ?? '${message.data['title'] ?? ''}';
        final body = n?.body ?? '${message.data['body'] ?? ''}';
        if (title.isEmpty && body.isEmpty) return;
        _show(InAppNotificationBanner(
            title.isEmpty ? 'Notification' : title,
            body,
            notificationRoute(message.data.map((k, v) => MapEntry(k, '$v')))));
      });
      FirebaseMessaging.onMessageOpenedApp.listen((message) {
        _show(
            InAppNotificationBanner(
                '',
                '',
                notificationRoute(
                    message.data.map((k, v) => MapEntry(k, '$v')))),
            navigateOnly: true);
      });
      messaging.getInitialMessage().then((message) {
        if (message == null) return;
        _show(
            InAppNotificationBanner(
                '',
                '',
                notificationRoute(
                    message.data.map((k, v) => MapEntry(k, '$v')))),
            navigateOnly: true);
      }).catchError((_) {});
      messaging.onTokenRefresh.listen((_) => _saveToken());
    } catch (e) {
      if (kDebugMode) debugPrint('FCM unavailable: $e');
    }
  }

  void _listenToMyNotifications(String uid) {
    _docsSub = FirebaseFirestore.instance
        .collection('notifications')
        .where('userId', isEqualTo: uid)
        .limit(50)
        .snapshots()
        .listen((snap) {
      for (final change in snap.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final id = change.doc.id;
        if (!_seenDocIds.add(id)) continue;
        // First snapshot is history, not news: never banner it.
        if (!_baselineDone) continue;
        final data = change.doc.data() ?? const <String, dynamic>{};
        if (data['read'] == true) continue;
        _show(InAppNotificationBanner(
          '${data['title'] ?? 'Notification'}',
          '${data['body'] ?? ''}',
          notificationRoute(data),
        ));
      }
      _baselineDone = true;
    }, onError: (Object e) {
      if (kDebugMode) debugPrint('notifications listener: $e');
    });
  }

  void _show(InAppNotificationBanner banner, {bool navigateOnly = false}) {
    if (!navigateOnly) {
      // The same event can arrive as an FCM message and as a
      // notification document; banner it once.
      final key = '${banner.title}|${banner.body}|${banner.route}';
      final now = DateTime.now();
      _recentBanners.removeWhere(
          (_, at) => now.difference(at) > const Duration(seconds: 15));
      if (_recentBanners.containsKey(key)) return;
      _recentBanners[key] = now;
    }
    _presenter?.call(banner);
  }

  Future<void> _registerFcmToken() async {
    try {
      // Android 13+ / iOS notification permission; a refusal simply
      // means no tray pushes — in-app banners still work.
      await FirebaseMessaging.instance.requestPermission();
      await FirebaseMessaging.instance
          .setForegroundNotificationPresentationOptions(
              alert: true, badge: true, sound: true);
    } catch (_) {}
    await _saveToken();
  }

  /// Stores this device's FCM token on my profile document so a
  /// server can push to it. Only updates an existing profile (never
  /// creates a partial one); retries quietly while profile sync is
  /// still landing.
  Future<void> _saveToken({int attempt = 0}) async {
    final uid = _uid;
    if (uid == null || !firebaseReady) return;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      _token = token;
      if (token == null || token.isEmpty) return;
      final ref = FirebaseFirestore.instance.collection('users').doc(uid);
      final snap = await ref.get();
      if (!snap.exists) {
        // Admin accounts may have no users/{uid} profile, so the
        // token update had nowhere to land and admin push never
        // arrived. Create a minimal own-profile stub (rules allow
        // own create with token-matching e-mail), then save token.
        try {
          final email = FirebaseAuth.instance.currentUser?.email ?? '';
          await ref.set({
            if (email.isNotEmpty) 'email': email,
            'roles': <String>[],
            'status': 'active',
            'fcmToken': token,
            'fcmTokens': [token],
            'fcmTokenUpdatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
          return;
        } catch (_) {
          if (attempt < 5) {
            _tokenRetry?.cancel();
            _tokenRetry = Timer(const Duration(seconds: 20),
                () => _saveToken(attempt: attempt + 1));
          }
          return;
        }
      }
      await ref.update({
        'fcmToken': token,
        'fcmTokens': FieldValue.arrayUnion([token]),
        'fcmTokenUpdatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (kDebugMode) debugPrint('FCM token save: $e');
    }
  }
}

/// Invisible host that presents live notifications as a banner with
/// an Open action. Mount once per shell (customer/worker nav).
class NotificationHost extends StatefulWidget {
  const NotificationHost({super.key});
  @override
  State<NotificationHost> createState() => _NotificationHostState();
}

class _NotificationHostState extends State<NotificationHost> {
  @override
  void initState() {
    super.initState();
    NotificationService.instance.registerPresenter(_present);
    NotificationService.instance.start();
  }

  @override
  void dispose() {
    NotificationService.instance.registerPresenter(null);
    super.dispose();
  }

  void _present(InAppNotificationBanner banner) {
    if (!mounted) return;
    if (banner.title.isEmpty && banner.body.isEmpty) {
      context.push(banner.route);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(banner.body.isEmpty
          ? banner.title
          : '${banner.title}\n${banner.body}'),
      duration: const Duration(seconds: 6),
      action: SnackBarAction(
        label: 'Open',
        onPressed: () {
          if (mounted) context.push(banner.route);
        },
      ),
    ));
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

extension NotificationServiceExtras on NotificationService {
  Future<void> removeMyToken() async {
    final uid = _uid;
    if (uid == null) return;
    try {
      final token = _token ?? await FirebaseMessaging.instance.getToken();
      await FirebaseFirestore.instance.collection('users').doc(uid).update({
        'online': false,
        'lastSeen': FieldValue.serverTimestamp(),
        if (token != null) 'fcmTokens': FieldValue.arrayRemove([token]),
        'fcmToken': FieldValue.delete(),
      });
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
  }

  void _startPresence(String uid) {
    Future<void> beat() async {
      try {
        await FirebaseFirestore.instance.collection('users').doc(uid).update({
          'online': true,
          'lastSeen': FieldValue.serverTimestamp(),
        });
      } catch (_) {}
    }

    beat();
    _presenceTimer = Timer.periodic(const Duration(seconds: 45), (_) => beat());
  }

  /// Receiver-device delivery: while signed in, incoming messages in
  /// any of my chats are marked delivered (not read) in real time.
  void _markDeliveredLive(String uid) {
    _chatsSub = FirebaseFirestore.instance
        .collection('chats')
        .where('participants', arrayContains: uid)
        .snapshots()
        .listen((snap) async {
      for (final chat in snap.docs) {
        final pres = (chat.data()['presence'] as Map?)?[uid];
        if (pres is! Timestamp ||
            DateTime.now().difference(pres.toDate()).inSeconds > 50) {
          chat.reference.update({
            'presence.$uid': FieldValue.serverTimestamp()
          }).catchError((_) {});
        }
        final unread =
            ((chat.data()['unreadCounts'] as Map?)?[uid] as num?)?.toInt() ?? 0;
        if (unread <= 0) continue;
        try {
          final msgs = await chat.reference
              .collection('messages')
              .orderBy('createdAt', descending: true)
              .limit(30)
              .get();
          final batch = FirebaseFirestore.instance.batch();
          var dirty = false;
          for (final d in msgs.docs) {
            final m = d.data();
            if (m['senderId'] == uid) continue;
            if (!(((m['deliveredTo'] as List?) ?? const []).contains(uid))) {
              batch.update(d.reference, {
                'deliveredTo': FieldValue.arrayUnion([uid]),
              });
              dirty = true;
            }
          }
          if (dirty) await batch.commit();
        } catch (_) {}
      }
    }, onError: (_) {});
  }
}
