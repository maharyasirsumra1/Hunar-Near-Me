import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import '../models/models.dart';

bool get firebaseReady => Firebase.apps.isNotEmpty;

final authStateProvider = StreamProvider<User?>((ref) => firebaseReady
    ? FirebaseAuth.instance.authStateChanges()
    : Stream.value(null));

/// The location the customer picked on the map (SRS FR-LOC).
final selectedLocationProvider = StateProvider<LocationPoint?>((ref) => null);
final requestDraftProvider =
    StateProvider<RequestDraft>((ref) => const RequestDraft());
final selectedCategoryProvider = StateProvider<String>((ref) => 'All');

// ---------------------------------------------------------------------------
// Live connection status (v5.1.8)
//
// Empty collections, query errors, rules refusals and plain offline
// must not collapse into one vague state. This probe separates them:
// it makes one small server-only Firestore read (`categories`,
// readable signed-out) so the UI can honestly say "Connected to live
// server" only when the server actually answered, and "Offline" when
// it did not. Only real registered users/workers are ever shown.

enum ConnectionKind { connected, offline }

class ConnectionStatus {
  const ConnectionStatus({
    required this.kind,
    required this.signedIn,
    this.detail = '',
  });

  const ConnectionStatus.connected({required bool signedIn, String detail = ''})
      : this(
            kind: ConnectionKind.connected, signedIn: signedIn, detail: detail);

  const ConnectionStatus.offline({required bool signedIn, String detail = ''})
      : this(kind: ConnectionKind.offline, signedIn: signedIn, detail: detail);

  final ConnectionKind kind;
  final bool signedIn;

  /// Short machine-readable reason, e.g. an error code. Shown as a
  /// secondary line so a failure is never hidden behind one generic text.
  final String detail;

  bool get isConnected => kind == ConnectionKind.connected;

  String get headline => isConnected ? 'Connected to live server' : 'Offline';

  String get subtitle {
    if (isConnected) {
      return signedIn
          ? 'Live workers, requests and chats come from the server.'
          : 'The server is reachable. Sign in to send requests and chat.';
    }
    return 'The live server could not be reached. Workers, requests '
        'and chats will update when the connection returns.';
  }
}

/// Runs the reachability probe. [ping] is injectable for tests; when it is
/// null Firebase never started, which is offline by definition. A
/// permission/unauthenticated answer still proves the server responded, so
/// it counts as connected (the failing screen shows its own named error).
Future<ConnectionStatus> probeConnection({
  required bool signedIn,
  required Future<void> Function()? ping,
}) async {
  if (ping == null) {
    return ConnectionStatus.offline(
        signedIn: signedIn, detail: 'Firebase is not started');
  }
  try {
    await ping();
    return ConnectionStatus.connected(signedIn: signedIn);
  } on FirebaseException catch (e) {
    if (e.code == 'permission-denied' || e.code == 'unauthenticated') {
      return ConnectionStatus.connected(
          signedIn: signedIn, detail: 'Server answered: ${e.code}');
    }
    return ConnectionStatus.offline(signedIn: signedIn, detail: e.code);
  } on TimeoutException {
    return ConnectionStatus.offline(signedIn: signedIn, detail: 'timeout');
  } catch (e) {
    return ConnectionStatus.offline(signedIn: signedIn, detail: '$e');
  }
}

/// Actual Firestore reachability + auth state. Re-probes when the signed-in
/// user changes; invalidate it to probe again.
final connectionStatusProvider = FutureProvider<ConnectionStatus>((ref) {
  final user = ref.watch(authStateProvider).valueOrNull;
  final signedIn = user != null ||
      (firebaseReady && FirebaseAuth.instance.currentUser != null);
  return probeConnection(
    signedIn: signedIn,
    ping: firebaseReady
        ? () async {
            await FirebaseFirestore.instance
                .collection('categories')
                .limit(1)
                .get(const GetOptions(source: Source.server))
                .timeout(const Duration(seconds: 6));
          }
        : null,
  );
});

// ---------------------------------------------------------------------------
// Live workers

/// Pure filtering/ranking for approved workers, split out for tests.
///
/// Approved workers are listed even when their availability toggle is off
/// (the card shows "Busy"): hiding them made a live server with real but
/// busy workers look exactly like an empty backend, because a worker
/// document starts `available: false` and stays that way until the worker
/// flips the toggle after approval. Available workers rank first, then
/// nearest, then best rated. Category matching ignores case and stray
/// spaces so an admin-typed category still matches the worker's trade.
List<Worker> filterWorkers(
  List<Worker> all, {
  required String category,
  LocationPoint? loc,
}) {
  final wanted = category.trim().toLowerCase();
  final list = all
      .where((w) => wanted == 'all' || w.service.trim().toLowerCase() == wanted)
      .toList();
  if (loc != null) {
    for (final w in list) {
      w.distanceKm = (w.lat == 0 && w.lng == 0)
          ? null
          : Geolocator.distanceBetween(loc.lat, loc.lng, w.lat, w.lng) / 1000;
    }
    // SRS eligibility: the worker's service radius must contain the point.
    // Workers without coordinates stay listed (distance unknown).
    list.removeWhere((w) => w.distanceKm != null && w.distanceKm! > w.radiusKm);
  }
  list.sort((a, b) {
    if (a.available != b.available) return a.available ? -1 : 1;
    final byDistance = (a.distanceKm ?? 999).compareTo(b.distanceKm ?? 999);
    if (byDistance != 0) return byDistance;
    return b.rating.compareTo(a.rating);
  });
  return list;
}

/// Live approved workers from Firestore (SRS FR-SRCH-01..03).
///
/// A stream, not a one-shot fetch: a worker approved while the app is open
/// appears without restarting or re-entering the screen. Single-field query
/// + client-side filtering/sort: no composite index is required, so a
/// freshly deployed backend does not fail this list with
/// FAILED_PRECONDITION. The rules allow reading approved workers, so this
/// query is permitted signed-in or signed-out.
///
/// An empty first snapshot from the local cache is held briefly for the
/// server snapshot, so a live list does not flash its empty state on
/// every cold start; if the server never answers (genuinely offline)
/// the empty list is emitted and the UI shows its offline state.
/// Cached real workers are emitted at once — they are real data.
final workersProvider =
    StreamProvider.family<List<Worker>, String>((ref, category) {
  if (!firebaseReady) return Stream.value(const []);
  final loc = ref.watch(selectedLocationProvider);
  final controller = StreamController<List<Worker>>();
  var serverConfirmed = false;
  Timer? holdEmpty;
  final sub = FirebaseFirestore.instance
      .collection('workers')
      .where('status', isEqualTo: 'approved')
      .limit(200)
      .snapshots(includeMetadataChanges: true)
      .listen(
    (snap) {
      final workers = filterWorkers(snap.docs.map(Worker.fromDoc).toList(),
          category: category, loc: loc);
      if (!snap.metadata.isFromCache) {
        serverConfirmed = true;
        holdEmpty?.cancel();
        if (!controller.isClosed) controller.add(workers);
      } else if (workers.isNotEmpty || serverConfirmed) {
        if (!controller.isClosed) controller.add(workers);
      } else {
        holdEmpty ??= Timer(const Duration(seconds: 5), () {
          if (!controller.isClosed) controller.add(const []);
        });
      }
    },
    onError: (Object e, StackTrace s) {
      holdEmpty?.cancel();
      if (!controller.isClosed) controller.addError(e, s);
    },
  );
  ref.onDispose(() {
    holdEmpty?.cancel();
    sub.cancel();
    controller.close();
  });
  return controller.stream;
});

/// Live category names from Firestore `categories` (admin editable, SRS
/// FR-CAT-02); empty when none are seeded yet, callers fall back to the
/// bundled list. Ordered by the admin `sortOrder` field when present.
final categoriesProvider = StreamProvider<List<String>>((ref) {
  if (!firebaseReady) return Stream.value(const []);
  return FirebaseFirestore.instance
      .collection('categories')
      .where('active', isEqualTo: true)
      .snapshots()
      .map((s) {
    final rows = s.docs
        .map((d) => (
              name: ((d.data()['name'] as String?) ?? '').trim(),
              order: (d.data()['sortOrder'] as num?)?.toInt() ?? 999,
            ))
        .where((r) => r.name.isNotEmpty)
        .toList()
      ..sort((a, b) {
        final byOrder = a.order.compareTo(b.order);
        return byOrder != 0 ? byOrder : a.name.compareTo(b.name);
      });
    return rows.map((r) => r.name).toList();
  });
});

/// Signed-in user's profile document (`users/{uid}`), live.
final myProfileProvider = StreamProvider<Map<String, dynamic>?>((ref) {
  final user = ref.watch(authStateProvider).valueOrNull;
  if (!firebaseReady || user == null) return Stream.value(null);
  return FirebaseFirestore.instance
      .collection('users')
      .doc(user.uid)
      .snapshots()
      .map((d) => d.data());
});

/// Admin role comes from a Firebase custom claim set by Cloud Functions, never from the client.
final adminClaimsProvider = FutureProvider<Map<String, dynamic>?>((ref) async {
  if (!firebaseReady) return null;
  final u = FirebaseAuth.instance.currentUser;
  if (u == null) return null;
  final t = await u.getIdTokenResult(true);
  return t.claims;
});
