import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/data/journey_logic.dart';
import '../../core/data/notifications.dart';
import '../../core/models/models.dart';
import 'email_verification.dart';
import '../profile/local_profile.dart';
import 'phone_auth.dart';
import 'profile_sync.dart';

final authRepoProvider = Provider((ref) => AuthRepository());

enum SignupResult { created, alreadyRegistered }

/// Outcome of mobile sign-up. When the user also gave an e-mail,
/// [emailSent] tells the verify screen to mail a 6-digit OTP code to
/// it right away; [emailErrorCode] carries any problem recording the
/// address so the verify screen can offer a different one. Neither
/// ever fails registration.
class SignupOutcome {
  const SignupOutcome(this.result,
      {this.emailSent = false,
      this.emailErrorCode,
      this.profileQueued = false,
      this.profileErrorCode});
  final SignupResult result;
  final bool emailSent;
  final String? emailErrorCode;

  /// Profile could not be written to Firestore yet (e.g. rules not
  /// deployed) and is queued on the phone; the user still enters.
  final bool profileQueued;
  final String? profileErrorCode;
}

enum ProfileCreateOutcome { created, alreadyExists, queued }

/// Seam for profile-document writes, so tests can assert the exact
/// fields (authMethods, verified flags) without Firestore.
abstract class ProfileStore {
  Future<Map<String, dynamic>?> fetchUser(String uid);
  Future<void> createUser(String uid, Map<String, dynamic> fields);
  Future<void> updateUser(String uid, Map<String, dynamic> fields);
  Future<void> createWorkerIfAbsent(String uid, Map<String, dynamic> fields);
}

class FirestoreProfileStore implements ProfileStore {
  FirebaseFirestore get _db => FirebaseFirestore.instance;

  @override
  Future<Map<String, dynamic>?> fetchUser(String uid) async =>
      (await _db.collection('users').doc(uid).get()).data();

  @override
  Future<void> createUser(String uid, Map<String, dynamic> fields) =>
      _db.collection('users').doc(uid).set(fields, SetOptions(merge: true));

  @override
  Future<void> updateUser(String uid, Map<String, dynamic> fields) =>
      _db.collection('users').doc(uid).update(fields);

  @override
  Future<void> createWorkerIfAbsent(
      String uid, Map<String, dynamic> fields) async {
    final ref = _db.collection('workers').doc(uid);
    if (!(await ref.get()).exists) await ref.set(fields);
  }
}

/// Dual verification (user change request, 12 Dec 2026): register, log
/// in and verify by e-mail OTP code OR mobile-number SMS OTP, both
/// linkable on one account. Google Sign-In is a third option.
///
/// Mobile path: SMS OTP verifies the number (any valid Pakistani
/// mobile, real SMS via Firebase), then the password is linked through
/// a synthetic e-mail so "mobile + password" login works. Adding a
/// real e-mail later is proved with the 6-digit code from the OTP
/// backend and recorded on the profile (`pendingEmail` +
/// `emailOtpVerified`); the account e-mail is not swapped, so mobile
/// login keeps working. E-mail path: account created with e-mail +
/// password, a 6-digit code is mailed, and the Firestore profile is
/// created only once that code is verified; a mobile number can be
/// linked later from Profile.
class AuthRepository {
  AuthRepository({
    PhoneAuthGateway? gateway,
    EmailVerificationService? emailService,
    ProfileStore? profileStore,
    PendingProfileStore? pendingStore,
  })  : _gateway = gateway ?? FirebasePhoneAuthGateway(),
        _emailService = emailService ?? EmailVerificationService(),
        _profiles = profileStore ?? FirestoreProfileStore(),
        _pending = pendingStore ?? SharedPrefsPendingProfileStore();

  final PhoneAuthGateway _gateway;
  final EmailVerificationService _emailService;
  final ProfileStore _profiles;
  final PendingProfileStore _pending;
  String? _verificationId;
  int? _resendToken;
  bool _autoVerified = false;

  EmailVerificationService get emailService => _emailService;

  static String normalize(String phone) => PhoneNumbers.digits(phone);
  static String emailFor(String phone) =>
      '${PhoneNumbers.digits(phone)}@users.hunarnearme.app';

  bool get hasPendingVerification => _verificationId != null;

  // ---------------------------------------------------------------- OTP

  /// Sends the SMS code to [phone] (any valid Pakistani mobile, any
  /// format). [onAutoVerified] fires when Android auto-retrieval /
  /// instant verification completes without the user typing a code; the
  /// caller then finishes sign-up with [completeSignupAfterAutoVerify].
  Future<void> sendOtp(
    String phone, {
    required void Function() onSent,
    required void Function(String message) onError,
    void Function()? onAutoVerified,
  }) =>
      _sendOtp(phone, onSent: onSent, onError: onError,
          onAutoCredential: (credential) async {
        try {
          await _gateway.signInWithAutoCredential(credential);
          _autoVerified = true;
          if (onAutoVerified != null) {
            onAutoVerified();
          } else {
            onSent();
          }
        } on FirebaseAuthException catch (e) {
          onError(mapAuthError(e.code, e.message));
        } catch (e) {
          onError(describeProfileError(e));
        }
      });

  /// Sends the SMS code for linking this number to the signed-in
  /// (e-mail) account. Auto-verified credentials are handed to
  /// [onAutoCredential] for linking — no sign-in happens, so the
  /// current account is never switched.
  Future<void> sendOtpForLink(
    String phone, {
    required void Function() onSent,
    required void Function(String message) onError,
    required void Function(Object credential) onAutoCredential,
  }) =>
      _sendOtp(phone,
          onSent: onSent, onError: onError, onAutoCredential: onAutoCredential);

  Future<void> _sendOtp(
    String phone, {
    required void Function() onSent,
    required void Function(String message) onError,
    required void Function(Object credential) onAutoCredential,
  }) async {
    final String e164;
    try {
      e164 = PhoneNumbers.toE164(phone);
    } on FormatException catch (e) {
      onError(e.message);
      return;
    }
    _autoVerified = false;
    try {
      await _gateway.verifyPhoneNumber(
        e164: e164,
        forceResendingToken: _resendToken,
        onCodeSent: (id, token) {
          _verificationId = id;
          _resendToken = token;
          onSent();
        },
        onAutoVerified: onAutoCredential,
        onFailed: (code, message) => onError(mapAuthError(code, message)),
        onAutoRetrievalTimeout: (id) => _verificationId = id,
      );
    } on FirebaseAuthException catch (e) {
      onError(mapAuthError(e.code, e.message));
    } catch (e) {
      onError(describeProfileError(e));
    }
  }

  // ------------------------------------------------------- registration

  /// E-mail-first registration: create the account. The verify screen
  /// mails the 6-digit OTP code; profile creation waits for the code.
  Future<void> registerWithEmail(SignupData d) =>
      _emailService.registerWithEmail(d.email ?? '', d.password);

  /// Verifies the typed 6-digit code and creates the profile
  /// (mobile-first registration).
  Future<SignupOutcome> verifyAndCreate(String code, SignupData d) async {
    if (_autoVerified && _emailService.uid != null) {
      return _completeProfile(d);
    }
    if (_verificationId == null) {
      throw FirebaseAuthException(code: 'session-expired');
    }
    await _gateway.signInWithSmsCode(_verificationId!, code.trim());
    return _completeProfile(d);
  }

  /// Finishes mobile sign-up after auto-retrieval/instant verification.
  Future<SignupOutcome> completeSignupAfterAutoVerify(SignupData d) =>
      _completeProfile(d);

  Future<SignupOutcome> _completeProfile(SignupData d) async {
    final uid = _emailService.uid!;
    if (await _profiles.fetchUser(uid) != null) {
      await _emailService.signOut();
      _clear();
      return const SignupOutcome(SignupResult.alreadyRegistered);
    }
    try {
      await _emailService.linkEmailCredential(emailFor(d.phone), d.password);
    } on FirebaseAuthException catch (e) {
      if (e.code == 'credential-already-in-use' ||
          e.code == 'email-already-in-use') {
        await _emailService.signOut();
        _clear();
        return const SignupOutcome(SignupResult.alreadyRegistered);
      }
      if (e.code != 'provider-already-linked') rethrow;
    }
    final profileOutcome =
        await createOrQueueProfile(name: d.name, role: d.role, trade: d.trade);
    // Optional e-mail on the mobile path: record it as pending now
    // that the account and profile exist; the verify screen mails the
    // OTP code. Any failure is reported, never fatal — the account
    // works fully with the mobile number.
    var emailSent = false;
    String? emailErrorCode;
    final email = (d.email ?? '').trim();
    if (email.isNotEmpty) {
      try {
        await _emailService.addOrChangeEmail(email);
        emailSent = true;
      } on FirebaseAuthException catch (e) {
        emailErrorCode = e.code;
      } catch (_) {
        emailErrorCode = 'unknown';
      }
    }
    _clear();
    return SignupOutcome(SignupResult.created,
        emailSent: emailSent,
        emailErrorCode: emailErrorCode,
        profileQueued: profileOutcome == ProfileCreateOutcome.queued,
        profileErrorCode: lastProfileErrorCode);
  }

  /// Creates the Firestore profile for the signed-in account from
  /// whatever is verified on it right now: `authMethods` lists the
  /// verified methods ('email' and/or 'phone'), with matching
  /// `emailVerified` / `phoneVerified` flags, `email`, and `mobile`
  /// (E.164, empty until a number is linked). Returns false when a
  /// profile already exists.
  ///
  /// NOTE (rules): profile creation for an e-mail-verified account with
  /// no phone claim needs the coordinator's firestore.rules update —
  /// allow create when the phone claim matches `mobile` OR the
  /// email_verified claim is true and `email` matches the token e-mail.
  /// Last profile-write error code (support line in the UI).
  String? lastProfileErrorCode;

  Future<bool> createProfileForCurrentUser({
    required String name,
    required String role,
    String? trade,
  }) async {
    final outcome =
        await _createProfileOnce(name: name, role: role, trade: trade);
    return outcome == ProfileCreateOutcome.created;
  }

  /// Creates the profile, or queues it on the phone when Firestore
  /// refuses (rules not deployed, stale token, offline). A verified
  /// user ALWAYS proceeds into the app; [retryPendingProfile] syncs
  /// later. Never throws for a profile-write failure.
  Future<ProfileCreateOutcome> createOrQueueProfile({
    required String name,
    required String role,
    String? trade,
    bool emailOtpVerified = false,
  }) async {
    try {
      final outcome = await _createProfileOnce(
          name: name,
          role: role,
          trade: trade,
          emailOtpVerified: emailOtpVerified);
      lastProfileErrorCode = null;
      if (outcome != ProfileCreateOutcome.queued) {
        await _pending.clear();
      }
      return outcome;
    } catch (e) {
      lastProfileErrorCode = errorCodeOf(e);
      final uid = _emailService.uid;
      if (uid != null) {
        await _pending.save(PendingProfile(
            uid: uid,
            name: name,
            role: role,
            trade: trade,
            errorCode: lastProfileErrorCode));
      }
      return ProfileCreateOutcome.queued;
    }
  }

  Future<PendingProfile?> pendingProfile() => _pending.load();

  /// Retries a queued profile for the signed-in user. Returns true
  /// when nothing is pending anymore (synced or already existed).
  Future<bool> retryPendingProfile() async {
    final pending = await _pending.load();
    if (pending == null) return true;
    if (_emailService.uid == null || _emailService.uid != pending.uid) {
      return false;
    }
    final outcome = await createOrQueueProfile(
        name: pending.name, role: pending.role, trade: pending.trade);
    return outcome != ProfileCreateOutcome.queued;
  }

  Future<ProfileCreateOutcome> _createProfileOnce({
    required String name,
    required String role,
    String? trade,
    bool emailOtpVerified = false,
  }) async {
    final uid = _emailService.uid!;
    // Fresh token first: rules read email_verified / phone_number
    // claims, which can be stale right after a provider change.
    await _emailService.refreshIdToken();
    try {
      return await _writeProfile(uid,
          name: name,
          role: role,
          trade: trade,
          emailOtpVerified: emailOtpVerified);
    } catch (e) {
      if (errorCodeOf(e) != 'permission-denied') rethrow;
      await _emailService.refreshIdToken();
      return _writeProfile(uid,
          name: name,
          role: role,
          trade: trade,
          emailOtpVerified: emailOtpVerified);
    }
  }

  /// Queues a name for Complete Profile prefill (Google login with no
  /// profile yet: the user still chooses customer/worker there).
  Future<void> queuePendingProfile({required String name}) async {
    final uid = _emailService.uid;
    if (uid == null) return;
    await _pending.save(PendingProfile(uid: uid, name: name, role: 'customer'));
  }

  Future<ProfileCreateOutcome> _writeProfile(
    String uid, {
    required String name,
    required String role,
    String? trade,
    bool emailOtpVerified = false,
  }) async {
    final existing = await _profiles.fetchUser(uid);
    if (existing != null) {
      // Repair an incomplete document (e.g. a partial merge-write
      // from an older build) instead of treating it as a finished
      // profile: fill only the missing name/roles/status/createdAt.
      if (profileNeedsRepair(existing)) {
        final fields = profileRepairFields(existing,
            name: name, role: role, createdAt: FieldValue.serverTimestamp());
        if (fields.isNotEmpty) await _profiles.updateUser(uid, fields);
      }
      if (role == 'worker') await _ensureWorker(uid, name, trade);
      return ProfileCreateOutcome.alreadyExists;
    }
    final email = _emailService.realAccountEmail;
    final emailVerified = email != null && _emailService.accountEmailVerified;
    final phone = _emailService.accountPhone;
    // Google accounts arrive with a token-verified e-mail, a display
    // name and a photo; record the method and photo on first sign-in.
    final authUser = FirebaseAuth.instance.currentUser;
    final isGoogle = authUser?.providerData
            .any((p) => p.providerId == GoogleAuthProvider.PROVIDER_ID) ??
        false;
    final photoUrl = authUser?.photoURL;
    await _profiles.createUser(uid, {
      'name': name,
      'mobile': phone ?? '',
      if (email != null && emailVerified) 'email': email,
      if (email != null && !emailVerified) 'pendingEmail': email,
      'emailVerified': emailVerified,
      if (emailOtpVerified) 'emailOtpVerified': true,
      if (emailOtpVerified) 'emailOtpVerifiedAt': FieldValue.serverTimestamp(),
      'phoneVerified': phone != null,
      if (isGoogle && photoUrl != null && photoUrl.startsWith('http'))
        'photoUrl': photoUrl,
      'authMethods': [
        if (emailVerified || emailOtpVerified) 'email',
        if (phone != null) 'phone',
        if (isGoogle) 'google',
      ],
      'language': 'en',
      'roles': [role],
      'status': 'active',
      'termsAcceptedAt': FieldValue.serverTimestamp(),
      'termsVersion': '1.2',
      'createdAt': FieldValue.serverTimestamp(),
    });
    if (role == 'worker') await _ensureWorker(uid, name, trade);
    return ProfileCreateOutcome.created;
  }

  Future<void> _ensureWorker(String uid, String name, String? trade) =>
      _profiles.createWorkerIfAbsent(uid, {
        'displayName': name,
        'mainTrade': trade ?? '',
        'status': 'draft',
        'available': false,
        'ratingAvg': 0,
        'reviewCount': 0,
        'baseFee': 0,
        'radiusKm': 10,
        'areaLabel': '',
        'bio': '',
        'feeStatus': 'unpaid',
        'createdAt': FieldValue.serverTimestamp(),
      });

  /// The signed-in user's profile document, or null when registration
  /// has not finished (e.g. e-mail not verified yet).
  Future<Map<String, dynamic>?> fetchMyProfile() async {
    final uid = _emailService.uid;
    if (uid == null) return null;
    return _profiles.fetchUser(uid);
  }

  /// Login-time profile repair: an existing but incomplete profile
  /// (missing status/createdAt/language) is completed in place when
  /// name + role already exist, so the account lands in the app
  /// instead of a half-registered state. Returns the profile after
  /// repair; a profile still missing name/role is returned as-is so
  /// the caller routes to Complete Profile. Never throws.
  Future<Map<String, dynamic>?> ensureProfileRepaired() async {
    final uid = _emailService.uid;
    if (uid == null) return null;
    try {
      final existing = await _profiles.fetchUser(uid);
      if (existing == null || !profileNeedsRepair(existing)) return existing;
      if (!profileRepairableWithoutInput(existing)) return existing;
      final roles = (existing['roles'] as List).cast<String>();
      final fields = profileRepairFields(existing,
          name: existing['name'] as String,
          role: roles.first,
          createdAt: FieldValue.serverTimestamp());
      if (fields.isNotEmpty) await _profiles.updateUser(uid, fields);
      return {...existing, ...fields};
    } catch (e) {
      lastProfileErrorCode = errorCodeOf(e);
      return fetchMyProfile().catchError((_) => null);
    }
  }

  // ------------------------------------------------------------ linking

  /// Links the OTP-verified number to the signed-in account using the
  /// typed SMS code.
  Future<void> linkPhoneWithCode(String code, String phone) async {
    if (_verificationId == null) {
      throw FirebaseAuthException(code: 'session-expired');
    }
    final credential = _gateway.smsCredential(_verificationId!, code.trim());
    await linkPhoneWithCredential(credential, phone);
  }

  Future<void> linkPhoneWithCredential(Object credential, String phone) async {
    await _emailService.linkPhone(credential, PhoneNumbers.toE164(phone));
    _clear();
  }

  void _clear() {
    _verificationId = null;
    _resendToken = null;
    _autoVerified = false;
  }

  // ------------------------------------------------------ login / reset

  /// Login option 1: e-mail + password (e-mail-first and Google
  /// accounts with a password set).
  Future<void> loginWithEmail(String email, String password) =>
      _emailService.signInWithEmail(email, password);

  /// Login option 2: mobile number + password, via the synthetic login
  /// e-mail linked at mobile sign-up.
  Future<void> loginWithMobile(String phone, String password) =>
      _emailService.signInWithEmail(emailFor(phone), password);

  /// Forgot password by SMS: verify the code, then set a new password.
  Future<void> resetPasswordWithCode(String code, String newPassword) async {
    if (_verificationId == null && !_autoVerified) {
      throw FirebaseAuthException(code: 'session-expired');
    }
    if (!_autoVerified) {
      await _gateway.signInWithSmsCode(_verificationId!, code.trim());
    }
    try {
      await _emailService.updatePassword(newPassword);
    } on FirebaseAuthException catch (e) {
      if (e.code == 'requires-recent-login') rethrow;
      final phone = _emailService.accountPhone;
      if (phone == null) rethrow;
      await _emailService.linkEmailCredential(emailFor(phone), newPassword);
    }
    _clear();
  }

  Future<void> logout() async {
    _clear();
    await NotificationService.instance.removeMyToken();
    await LocalProfile.instance.resetForSignOut();
    await _emailService.signOut();
  }
}
