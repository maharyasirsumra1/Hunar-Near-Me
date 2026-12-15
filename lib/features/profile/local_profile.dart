import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/data/journey_logic.dart';
import '../../core/data/providers.dart' show firebaseReady;
import '../../core/profile_photo.dart';

/// On-phone profile extras (v5.1.5): profile photo, bio/city,
/// favourite workers, saved addresses and notification preferences.
/// Stored locally first so everything works immediately on the phone
/// (photo shows at once and survives restart), then synced to
/// Firestore.
///
/// Profile photo (v5.1.11): compressed on the phone to a capped JPEG
/// and stored as a base64 data URI in `users/{uid}.photoData`, so it
/// follows the account to any device — customer, worker and the
/// owner Admin account alike — with no Firebase Storage (Blaze)
/// needed. It is mirrored to `workers/{uid}.photoData` so the public
/// worker card/profile shows the same photo. A photo that only ever
/// existed on one phone (pre-v5.1.11 local copy) is compressed and
/// uploaded on the next sign-in sync.
class LocalProfile extends ChangeNotifier {
  LocalProfile._();
  static final LocalProfile instance = LocalProfile._();
  static const _key = 'hunar_local_profile_v1';
  bool _loaded = false;

  /// Account that owns everything cached here (photo included).
  /// Strictly per-user (v5.1.16): a photo cached for one account is
  /// never shown for, or uploaded to, another account on the same
  /// phone/browser.
  String? ownerUid;

  String name = '';
  String bio = '';
  String city = '';

  /// App language. English only; any stored value from older
  /// versions (e.g. 'ur') is ignored and forced back to 'en'.
  String language = 'en';

  /// Base64 of the compressed JPEG bytes, for instant local display.
  String? photoBase64;

  /// Synced form: `data:image/jpeg;base64,...` (see profile_photo.dart).
  String? photoData;

  /// Legacy Storage URL from older versions; only a fallback now.
  String? photoUrl;
  final Set<String> favourites = {};
  final List<Map<String, String>> addresses = [];
  bool notifyOffers = true;
  bool notifyChat = true;
  bool notifyBookings = true;

  /// How this account entered the app ('customer' or 'worker').
  /// Persisted per account so a worker who entered as a worker
  /// reads "Worker" on every screen (profile, chats, nav) and a
  /// customer reads "Customer", even for dual-role accounts and
  /// after relogin (v5.1.22).
  String activeMode = 'customer';

  Uint8List? get photoBytes {
    final fromData = decodePhotoData(photoData);
    if (fromData != null) return fromData;
    if (photoBase64 == null) return null;
    try {
      return base64Decode(photoBase64!);
    } catch (_) {
      return null;
    }
  }

  bool get hasPhoto => photoBytes != null || (photoUrl?.startsWith('http') ?? false);

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        ownerUid = j['ownerUid'] as String?;
        name = j['name'] as String? ?? '';
        bio = j['bio'] as String? ?? '';
        city = j['city'] as String? ?? '';
        language = 'en'; // English only; ignore stored value
        photoBase64 = j['photoBase64'] as String?;
        photoData = j['photoData'] as String?;
        photoUrl = j['photoUrl'] as String?;
        favourites
            .addAll(((j['favourites'] as List?) ?? const []).map((e) => '$e'));
        addresses.addAll(((j['addresses'] as List?) ?? const [])
            .whereType<Map>()
            .map((m) => m.map((k, v) => MapEntry('$k', '$v'))));
        notifyOffers = j['notifyOffers'] != false;
        notifyChat = j['notifyChat'] != false;
        notifyBookings = j['notifyBookings'] != false;
        activeMode = j['activeMode'] == 'worker' ? 'worker' : 'customer';
      }
    } catch (e) {
      debugPrint('LocalProfile load failed: $e');
    }
    notifyListeners();
  }

  Future<void> save() async {
    language = 'en'; // English only
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _key,
          jsonEncode({
            'ownerUid': ownerUid,
            'name': name,
            'bio': bio,
            'city': city,
            'language': language,
            'photoBase64': photoBase64,
            'photoData': photoData,
            'photoUrl': photoUrl,
            'favourites': favourites.toList(),
            'addresses': addresses,
            'notifyOffers': notifyOffers,
            'notifyChat': notifyChat,
            'notifyBookings': notifyBookings,
            'activeMode': activeMode,
          }));
    } catch (e) {
      debugPrint('LocalProfile save failed: $e');
    }
  }

  bool isFavourite(String workerId) => favourites.contains(workerId);

  /// Record the entry mode for the signed-in account and persist it.
  Future<void> setActiveMode(String mode) async {
    final m = mode == 'worker' ? 'worker' : 'customer';
    if (activeMode == m) return;
    activeMode = m;
    await save();
  }

  /// True only when the cached photo belongs to [uid].
  bool photoBelongsTo(String? uid) => uid != null && ownerUid == uid;

  /// This account's own photoData, or null for anyone else.
  String? photoDataFor(String? uid) =>
      photoBelongsTo(uid) ? photoData : null;

  void _clearIdentity() {
    name = bio = city = '';
    photoBase64 = photoData = photoUrl = null;
    favourites.clear();
    addresses.clear();
    activeMode = 'customer';
  }

  /// Sign-out: nothing of this account (photo included) stays cached
  /// for the next person who signs in on this device.
  Future<void> resetForSignOut() async {
    _clearIdentity();
    ownerUid = null;
    _loaded = true;
    _syncedForUid = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }

  /// Compresses a freshly picked photo and keeps it locally. Returns
  /// false when the picked file is not a readable image. Call
  /// [pushPhotoToFirestore] (Edit profile Save does) to sync it.
  Future<bool> setPhotoFromBytes(Uint8List raw) async {
    final jpeg = compressProfilePhoto(raw);
    if (jpeg == null) return false;
    photoBase64 = base64Encode(jpeg);
    photoData = photoDataUri(jpeg);
    photoUrl = null;
    ownerUid = firebaseReady
        ? FirebaseAuth.instance.currentUser?.uid
        : ownerUid;
    await save();
    return true;
  }

  Future<void> clearPhoto() async {
    photoBase64 = null;
    photoData = null;
    photoUrl = null;
    await save();
  }

  /// Adopts the server photo when it differs from the local copy
  /// (changed or removed on another device). A cleared server photo
  /// is stored as '' so removal also travels between devices.
  /// Returns true when the local copy changed.
  bool adoptRemotePhotoData(Object? remote) {
    if (remote is String && remote.isNotEmpty && isValidPhotoData(remote)) {
      if (remote == photoData) return false;
      photoData = remote;
      photoBase64 = remote.substring(photoDataPrefix.length);
      photoUrl = null;
      save();
      return true;
    }
    if (remote == '' && hasPhoto) {
      photoBase64 = null;
      photoData = null;
      photoUrl = null;
      save();
      return true;
    }
    return false;
  }

  /// Writes profile-extra fields to users/{uid} with update() only:
  /// a merge-set here could create a partial profile document that
  /// then blocks real registration. When the profile document does
  /// not exist yet the local cache keeps the data and
  /// [syncWithFirestore] pushes it after registration completes.
  Future<bool> _pushToFirestore(Map<String, dynamic> fields) async {
    if (!firebaseReady) return false;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .update(fields);
      return true;
    } catch (e) {
      debugPrint('LocalProfile Firestore sync pending: $e');
      return false;
    }
  }

  /// Mirrors the photo onto the public worker document when one
  /// exists, so worker cards/profiles show it. A missing worker
  /// document (customer/Admin account) is not an error.
  Future<void> mirrorPhotoToWorkerDoc() async {
    if (!firebaseReady) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || !photoBelongsTo(uid)) return;
    try {
      await FirebaseFirestore.instance.collection('workers').doc(uid).update({
        'photoData': photoData ?? '',
        'photoUrl': photoUrl ?? '',
      });
    } catch (e) {
      debugPrint('LocalProfile worker photo mirror pending: $e');
    }
  }

  /// Uploads the current photo state (set or cleared) to
  /// users/{uid}.photoData and mirrors it to the worker document.
  /// Returns null on success, otherwise the error code to show.
  Future<String?> pushPhotoToFirestore() async {
    if (!firebaseReady) return 'firebase-not-ready';
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return 'not-signed-in';
    if (!photoBelongsTo(uid)) return 'photo-owner-mismatch';
    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).update({
        'photoData': photoData ?? '',
        'photoUrl': photoUrl ?? '',
      });
    } on FirebaseException catch (e) {
      return e.code;
    } catch (e) {
      return 'unknown';
    }
    await mirrorPhotoToWorkerDoc();
    return null;
  }

  Future<void> toggleFavourite(String workerId) async {
    favourites.contains(workerId)
        ? favourites.remove(workerId)
        : favourites.add(workerId);
    await save();
    await _pushToFirestore({'favouriteWorkerIds': favourites.toList()});
  }

  Future<void> syncAddresses() async {
    await save();
    await _pushToFirestore({'savedAddresses': addressesToFirestore(addresses)});
  }

  Future<void> syncNotificationPrefs() async {
    await save();
    await _pushToFirestore({
      'notifyOffers': notifyOffers,
      'notifyChat': notifyChat,
      'notifyBookings': notifyBookings,
    });
  }

  bool _syncing = false;
  String? _syncedForUid;

  /// Firestore is the source when signed in (v5.1.8): pull
  /// favourites/addresses/preferences from users/{uid}, merge with
  /// anything added locally (offline or before sign-in), then push
  /// the merged result back so both sides agree.
  ///
  /// Photo (v5.1.11): the server photo wins when present (it may
  /// have been changed on another device); a cleared server photo
  /// ('') clears this phone too; when the server has no photo yet, a
  /// local-only photo from an older version is compressed and
  /// uploaded so it starts syncing from this sign-in.
  Future<void> syncWithFirestore() async {
    if (_syncing || !firebaseReady) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      _syncedForUid = null; // next sign-in syncs again, same account too
      return;
    }
    if (_syncedForUid == uid) return;
    _syncing = true;
    try {
      await ensureLoaded();
      if (ownerUid != uid) {
        // Different account on this device (or an unowned legacy
        // cache): drop the previous person's photo/profile instead
        // of showing or uploading it for this account. This
        // account's own photo is then adopted from Firestore below.
        _clearIdentity();
        ownerUid = uid;
        await save();
      }
      final doc =
          await FirebaseFirestore.instance.collection('users').doc(uid).get();
      final m = doc.data();
      if (m == null) return; // profile not created yet; local cache holds
      final mergedFavourites =
          mergeFavourites(favourites, m['favouriteWorkerIds']);
      final mergedAddresses = mergeAddresses(
          addresses, addressesFromFirestore(m['savedAddresses']));
      favourites
        ..clear()
        ..addAll(mergedFavourites);
      addresses
        ..clear()
        ..addAll(mergedAddresses);
      if (m['notifyOffers'] is bool) notifyOffers = m['notifyOffers'] as bool;
      if (m['notifyChat'] is bool) notifyChat = m['notifyChat'] as bool;
      if (m['notifyBookings'] is bool) {
        notifyBookings = m['notifyBookings'] as bool;
      }
      // Fill identity fields from the account on a fresh device.
      if (m['name'] is String) name = m['name'] as String;
      if (m['bio'] is String) bio = m['bio'] as String;
      if (m['city'] is String) city = m['city'] as String;

      var photoChangedLocally = false;
      var photoNeedsUpload = false;
      if (m.containsKey('photoData')) {
        photoChangedLocally = adoptRemotePhotoData(m['photoData']);
        // A corrupt/oversized server value never replaces a good
        // local photo; upload the local one over it instead.
        if (!photoChangedLocally &&
            m['photoData'] is String &&
            (m['photoData'] as String).isNotEmpty &&
            !isValidPhotoData(m['photoData'] as String) &&
            isValidPhotoData(photoData)) {
          photoNeedsUpload = true;
        }
      } else if (isValidPhotoData(photoData)) {
        photoNeedsUpload = true; // local photo, server has none yet
      } else if (photoBytes != null) {
        // Pre-v5.1.11 local-only photo: compress and start syncing.
        final jpeg = compressProfilePhoto(photoBytes!);
        if (jpeg != null) {
          photoBase64 = base64Encode(jpeg);
          photoData = photoDataUri(jpeg);
          photoUrl = null;
          photoChangedLocally = true;
          photoNeedsUpload = true;
        }
      } else if (m['photoUrl'] is String &&
          (m['photoUrl'] as String).startsWith('http')) {
        photoUrl = m['photoUrl'] as String; // legacy Storage photo
        photoChangedLocally = true;
      }

      await save();
      await _pushToFirestore({
        'favouriteWorkerIds': favourites.toList(),
        'savedAddresses': addressesToFirestore(addresses),
        'notifyOffers': notifyOffers,
        'notifyChat': notifyChat,
        'notifyBookings': notifyBookings,
      });
      if (photoNeedsUpload) {
        await pushPhotoToFirestore();
      } else if (photoChangedLocally) {
        // Keep the public worker card in step with the adopted photo.
        await mirrorPhotoToWorkerDoc();
      }
      _syncedForUid = uid;
    } catch (e) {
      debugPrint('LocalProfile syncWithFirestore pending: $e');
    } finally {
      _syncing = false;
    }
  }

  Future<void> resetForTest() async {
    ownerUid = null;
    name = bio = city = '';
    language = 'en';
    photoBase64 = photoData = photoUrl = null;
    favourites.clear();
    addresses.clear();
    activeMode = 'customer';
    _loaded = true;
    _syncedForUid = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
    notifyListeners();
  }
}

/// Avatar that shows the user's own synced photo or initial.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({
    super.key,
    required this.name,
    this.radius = 34,
    this.onDark = false,
  });
  final String name;
  final double radius;

  /// True on the green profile/home headers (white initial).
  final bool onDark;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: LocalProfile.instance,
        builder: (_, __) {
          // Strictly this account's own photo; a previous account's
          // cached photo on this device is never shown.
          final uid = firebaseReady
              ? FirebaseAuth.instance.currentUser?.uid
              : null;
          final own = LocalProfile.instance.photoBelongsTo(uid);
          return PhotoAvatar(
          name: name,
          photoBytes: own ? LocalProfile.instance.photoBytes : null,
          photoUrl: own ? LocalProfile.instance.photoUrl : null,
          radius: radius,
          backgroundColor: onDark ? Colors.white24 : null,
          foregroundColor: onDark ? Colors.white : null,
          );
        },
      );
}
