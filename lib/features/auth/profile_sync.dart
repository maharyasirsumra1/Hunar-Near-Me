import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// v5.1.3 — profile sync that can never dead-end a verified user.
///
/// Field report (13 Dec 2026): e-mail verification worked, but the
/// app showed a
/// generic "Something went wrong" and would not let the user in.
/// Causes found in code: (1) checkVerified() wrote to a profile
/// document that does not exist yet on the e-mail-first path
/// (Firestore update() -> not-found, not an Auth exception, so it fell
/// into the generic catch); (2) no ID-token refresh after reload(), so
/// Firestore rules still saw email_verified=false in the stale token
/// and denied profile creation; (3) every failure was masked as the
/// same generic message with no code to diagnose from a screenshot.
///
/// Fixes live across email_verification.dart (token refresh, missing
/// document tolerated, pending e-mail stored separately),
/// auth_repository.dart (refresh + one permission-denied retry, local
/// pending-profile queue), firestore.rules (e-mail-code accounts:
/// the code backend never sets Firebase's email_verified claim, so
/// the rules accept the recorded emailOtpVerified flag matched
/// against the token e-mail) and the screens (specific plain-English
/// errors with a support code line, verified users always enter).
/// Sync is silent (v5.1.12): no pending banner, no retry button.

/// Extracts a stable error code from any Firebase / Dart error so the
/// UI can show "Code: permission-denied" under the friendly message.
String errorCodeOf(Object? e) {
  if (e is FirebaseAuthException) return e.code;
  if (e is FirebaseException) return e.code;
  return 'unknown';
}

/// Specific plain-English messages for profile / Firestore failures.
/// Never the generic catch-all for a known code.
String mapProfileError(String? code) {
  switch (code) {
    case 'permission-denied':
      return 'Your account is verified, but your profile could not be '
          'saved yet. You can use the app; it will sync automatically.';
    case 'not-found':
      return 'Your profile was not found on the server yet. Tap Continue '
          'and it will be created.';
    case 'unavailable':
    case 'network-request-failed':
    case 'deadline-exceeded':
      return 'No internet connection to the server. Check your '
          'connection and try again.';
    case 'unauthenticated':
      return 'Your session has expired. Please log in again.';
    case 'resource-exhausted':
      return 'Server limit reached for today. Please try again later.';
    case 'failed-precondition':
      return 'Server setup is incomplete (a database index or rule is '
          'missing). Please contact support.';
    default:
      return 'Something went wrong. Please try again.';
  }
}

/// Friendly message + small support code line, e.g.
/// "…\nCode: permission-denied". Screenshots become diagnosable.
String describeProfileError(Object e) =>
    '${mapProfileError(errorCodeOf(e))}\nCode: ${errorCodeOf(e)}';

/// A profile that still has to be written to Firestore. Saved on the
/// phone so a verified user can enter the app immediately and sync
/// silently later (app start / resume, with backoff).
class PendingProfile {
  const PendingProfile({
    required this.uid,
    required this.name,
    required this.role,
    this.trade,
    this.errorCode,
  });

  final String uid;
  final String name;
  final String role; // customer | worker
  final String? trade;
  final String? errorCode;

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'name': name,
        'role': role,
        if (trade != null) 'trade': trade,
        if (errorCode != null) 'errorCode': errorCode,
      };

  static PendingProfile? fromJson(Map<String, dynamic> j) {
    final uid = j['uid'] as String?;
    final name = j['name'] as String?;
    final role = j['role'] as String?;
    if (uid == null || name == null || role == null) return null;
    return PendingProfile(
      uid: uid,
      name: name,
      role: role,
      trade: j['trade'] as String?,
      errorCode: j['errorCode'] as String?,
    );
  }
}

abstract class PendingProfileStore {
  Future<void> save(PendingProfile p);
  Future<PendingProfile?> load();
  Future<void> clear();
}

class SharedPrefsPendingProfileStore implements PendingProfileStore {
  static const _key = 'pending_profile_v1';

  @override
  Future<void> save(PendingProfile p) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(p.toJson()));
  }

  @override
  Future<PendingProfile?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return null;
    try {
      return PendingProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}

/// In-memory store for tests.
class MemoryPendingProfileStore implements PendingProfileStore {
  PendingProfile? value;
  @override
  Future<void> save(PendingProfile p) async => value = p;
  @override
  Future<PendingProfile?> load() async => value;
  @override
  Future<void> clear() async => value = null;
}
