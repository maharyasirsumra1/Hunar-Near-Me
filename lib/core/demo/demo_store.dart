import 'package:flutter/foundation.dart';

import '../models/models.dart';

/// Compatibility stub (v5.1.12): sample content was removed from the
/// app — only real registered users and workers are shown, in clean
/// empty states when the server has none. These types/methods remain
/// only so older call sites outside this scope (admin/request/map,
/// main) still compile until they are cleaned up; every list is
/// empty, every action is a no-op, and there are no auto-replies.
/// Nothing here is user-facing and no sample strings are compiled in.

/// Legacy sample ids are no longer recognised; such an id simply
/// resolves against the real backend and lands on a clean
/// not-found/empty state.
bool isDemoId(String? id) => false;

class DemoOffer {
  DemoOffer({
    required this.id,
    required this.workerId,
    required this.workerName,
    required this.category,
    required this.price,
    required this.message,
    required this.etaMinutes,
    this.status = 'pending',
    this.counterPrice,
  });
  final String id, workerId, workerName, category, message;
  final int price, etaMinutes;
  String status;
  int? counterPrice;
}

class DemoMessage {
  DemoMessage({
    required this.text,
    required this.mine,
    required this.at,
    this.id = '',
    this.type = 'text',
    this.mediaName,
    this.durationMs,
    this.lat,
    this.lng,
    this.locationLabel,
    this.replyToText,
    Map<String, String>? reactions,
    this.starred = false,
    this.deletedForEveryone = false,
    this.deletedForMe = false,
    this.read = false,
  }) : reactions = reactions ?? {};
  String text;
  final bool mine;
  final DateTime at;
  final String id;
  final String type;
  final String? mediaName;
  final int? durationMs;
  final double? lat, lng;
  final String? locationLabel;
  final String? replyToText;
  final Map<String, String> reactions;
  bool starred;
  bool deletedForEveryone;
  bool deletedForMe;
  bool read;
}

class DemoChat {
  DemoChat(
      {required this.id,
      required this.otherName,
      required this.service,
      required this.messages});
  final String id, otherName, service;
  final List<DemoMessage> messages;
  String get lastMessage => messages.isEmpty ? '' : messages.last.text;
}

class DemoRequest {
  const DemoRequest({
    required this.id,
    required this.category,
    required this.description,
    required this.price,
    required this.offerCount,
    required this.status,
    this.areaLabel = '',
  });
  final String id, category, description, status, areaLabel;
  final int price, offerCount;
}

class DemoBooking {
  DemoBooking({
    required this.id,
    required this.category,
    required this.workerName,
    required this.price,
    this.status = 'booked',
  });
  final String id, category, workerName;
  final int price;
  String status;
}

class DemoNotification {
  const DemoNotification(this.title, this.body);
  final String title, body;
}

final demoWorkers = <Worker>[];

List<Worker> demoWorkersNear(double lat, double lng) => const [];

Worker? demoWorkerById(String id) => null;

const demoReviews = <(String, int, String)>[];

class DemoStore extends ChangeNotifier {
  DemoStore._();
  static final DemoStore instance = DemoStore._();

  /// In-memory queue decisions only (admin screens filter decided
  /// rows within a session); nothing is seeded or persisted.
  final Map<String, String> _queueDecisions = {};

  Future<void> ensureLoaded() async {}

  String? queueDecision(String queue, String itemId) =>
      _queueDecisions['$queue:$itemId'];

  bool isQueueDecided(String queue, String itemId) =>
      _queueDecisions.containsKey('$queue:$itemId');

  void decideQueueItem(String queue, String itemId, String decision) {
    _queueDecisions['$queue:$itemId'] = decision;
    notifyListeners();
  }

  void clearQueueDecision(String queue, String itemId) {
    if (_queueDecisions.remove('$queue:$itemId') != null) {
      notifyListeners();
    }
  }

  List<Worker> workersFor(String category) => const [];

  List<DemoOffer> offers({String? category}) => const [];

  List<DemoOffer> pendingOffers({String? category}) => const [];

  void declineOffer(DemoOffer offer) {}

  DemoBooking acceptOffer(DemoOffer offer) => DemoBooking(
      id: offer.id,
      category: offer.category,
      workerName: offer.workerName,
      price: offer.price);

  void counterOffer(DemoOffer offer, int price) {}

  void addUserRequest(
      {required String category,
      required String description,
      required int price,
      String areaLabel = ''}) {}

  void addReview(String bookingId, int rating, String text) {}

  List<Map<String, dynamic>> get reviews => const [];

  List<DemoRequest> requests() => const [];

  static const workerRequestQueue = 'workerRequest';

  List<DemoRequest> workerRequests() => const [];

  void declineWorkerRequest(String requestId) =>
      decideQueueItem(workerRequestQueue, requestId, 'declined');

  DemoBooking acceptWorkerRequest(DemoRequest request) => DemoBooking(
      id: request.id,
      category: request.category,
      workerName: '',
      price: request.price);

  List<DemoBooking> bookings() => const [];

  DemoBooking? bookingById(String id) => null;

  void setBookingStatus(String id, String status) {}

  List<DemoChat> chats() => const [];

  String chatIdForWorker(String workerId, String name, {String service = ''}) =>
      workerId;

  DemoChat? chatById(String id) => null;

  bool isPinnedChat(String id) => false;
  bool isMutedChat(String id) => false;
  bool isArchivedChat(String id) => false;
  bool isBlockedChat(String id) => false;
  int demoUnread(String id) => 0;

  void togglePinChat(String id) {}
  void toggleMuteChat(String id) {}
  void toggleArchiveChat(String id) {}
  void toggleBlockChat(String id) {}
  void markDemoChatRead(String id) {}

  /// No-op: messages only ever go to the real backend, and nobody
  /// auto-replies.
  void sendDemoMessage(String chatId, String text,
      {String type = 'text',
      String? mediaName,
      int? durationMs,
      double? lat,
      double? lng,
      String? locationLabel,
      String? replyToText}) {}

  void mutateDemoMessage(
      String chatId, DemoMessage msg, void Function(DemoMessage) fn) {}

  List<DemoNotification> notifications() => const [];

  Future<void> resetForTest() async {
    _queueDecisions.clear();
    notifyListeners();
  }

  Future<void> reloadForTest() async {}
}
