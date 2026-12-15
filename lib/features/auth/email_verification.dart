import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../core/validation.dart';
import 'phone_auth.dart';
import 'profile_sync.dart';

/// Dual verification (user change request, 12 Dec 2026, superseding the
/// SRS v5.1 mobile-only registration): register / log in / verify by
/// e-mail OTP code OR by mobile-number SMS OTP — the user's choice —
/// with both methods linkable on one account from Profile. Google
/// Sign-In is a third option (see google_sign_in.dart).
///
/// How it fits the existing account shape: mobile sign-up links the
/// password through a synthetic e-mail (`<digits>@users.hunarnearme.app`),
/// so the account already has Firebase's single e-mail/password
/// provider. Adding a real e-mail is proved with the 6-digit code from
/// the OTP backend (email_otp_service.dart) and recorded on the profile
/// as `pendingEmail` + `emailOtpVerified`; the Firebase Auth account
/// e-mail itself is not swapped, so mobile + password login keeps
/// working exactly as before. E-mail-first accounts are created with
/// the real e-mail + password and proved with the same code before the
/// profile is created.
class Emails {
  static const syntheticDomain = 'users.hunarnearme.app';

  static String normalize(String input) => input.trim().toLowerCase();

  static bool isSynthetic(String? email) =>
      email != null && normalize(email).endsWith('@$syntheticDomain');

  /// Format check for a user-typed address. The synthetic domain is
  /// reserved for internal login identifiers, never a real mailbox.
  static bool isValid(String input) =>
      Validate.isEmail(input) && !isSynthetic(input);

  /// Specific error message for the field, or null when acceptable.
  static String? errorFor(String? value) {
    if (isSynthetic(value)) {
      return 'Use your real e-mail address.';
    }
    return Validate.emailError(value);
  }

  /// Validator for the optional registration field: empty is fine.
  static String? optionalValidator(String? value) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return null;
    final err = errorFor(v);
    return err == null ? null : '$err Or leave it empty.';
  }

  /// Masked form for display, e.g. mu•••@gmail.com.
  static String masked(String email) {
    final e = normalize(email);
    final at = e.indexOf('@');
    if (at <= 0) return e;
    final name = e.substring(0, at);
    final shown = name.length <= 2 ? name[0] : name.substring(0, 2);
    return '$shown•••${e.substring(at)}';
  }
}

/// Plain-English messages for e-mail flows. [mapAuthError] stays the phone /
/// login mapper; codes whose meaning differs here (operation-not-allowed,
/// email-already-in-use) are translated for the e-mail context.
String mapEmailError(String? code, [String? message]) {
  switch (code) {
    case 'invalid-email':
    case 'missing-email':
      return 'This e-mail address is not valid. Check it and try again.';
    case 'email-already-in-use':
    case 'credential-already-in-use':
      return 'This e-mail is already used by another account. '
          'Use a different e-mail.';
    case 'provider-already-linked':
      return 'An e-mail is already linked to this account.';
    case 'requires-recent-login':
      return 'For your safety, enter your password to continue.';
    case 'operation-not-allowed':
      return 'E-mail sign-in is not set up yet for this app, so this '
          'could not be completed. Please contact support.';
    case 'too-many-requests':
      return 'Too many attempts. Wait a few minutes and try again.';
    case 'network-request-failed':
      return 'No internet connection. Check your connection and try again.';
    case 'weak-password':
      return 'Password is too weak. Use at least 8 characters with a letter '
          'and a number.';
    case 'wrong-password':
    case 'invalid-credential':
    case 'user-not-found':
      // Generic on purpose: never reveal whether the account exists.
      return 'Wrong e-mail / mobile number or password.';
    case 'user-disabled':
      return 'This account has been suspended. Please contact support.';
    default:
      return mapAuthError(code, message);
  }
}

/// Seam between the app and Firebase Auth / Firestore for e-mail
/// verification, so tests can drive every state without Firebase.
abstract class EmailAuthGateway {
  String? get uid;

  /// Current account e-mail (synthetic until a real one is verified).
  String? get accountEmail;
  bool get accountEmailVerified;

  /// Verified mobile on the account (E.164), if the phone provider is
  /// linked.
  String? get accountPhone;
  bool get hasPasswordProvider;

  /// E-mail-first registration: creates the account; the caller then
  /// mails a 6-digit OTP code and gates profile creation on it.
  Future<void> createEmailAccount(String email, String password);

  Future<void> signInWithEmailPassword(String email, String password);
  Future<void> signOut();

  /// Links a phone credential (from SMS OTP) to the signed-in account,
  /// or replaces the linked number when one is already linked.
  Future<void> linkPhoneCredential(Object credential);

  /// Links an e-mail + password credential (the synthetic login
  /// e-mail at mobile sign-up).
  Future<void> linkEmailCredential(String email, String password);

  /// Refreshes the account from Firebase (picks up provider changes
  /// such as a Google sign-in on another device).
  Future<void> reloadAccount();

  /// Forces a fresh ID token so Firestore rules see current claims
  /// (email_verified / phone_number) instead of stale ones.
  Future<void> refreshIdToken();

  /// Re-authenticates with the account password (requires-recent-login).
  Future<void> reauthenticate(String password);

  Future<void> sendPasswordResetEmail(String email);
  Future<void> updatePassword(String newPassword);

  /// Writes `email` / `emailVerified` on the signed-in user's profile
  /// document. Returns false (no throw) when the profile document
  /// does not exist yet — the e-mail-first path creates it after
  /// verification, and Firestore update() on a missing document was
  /// the v5.1.3 "Something went wrong" dead end.
  Future<bool> writeProfileEmail(String email, {required bool verified});

  /// Records a pending (not yet verified) e-mail as `pendingEmail`.
  /// Writing it into `email` would be denied by the rules, which only
  /// allow the e-mail field to change to a token-verified address.
  /// Returns false when there is no profile document yet.
  Future<bool> writePendingEmail(String email);

  /// Records a newly linked verified mobile on the profile document
  /// (`mobile` E.164, `phoneVerified`, `authMethods`). Returns false
  /// when there is no profile document yet.
  Future<bool> writeProfilePhone(String e164);
}

class FirebaseEmailAuthGateway implements EmailAuthGateway {
  User get _user => FirebaseAuth.instance.currentUser!;

  @override
  String? get uid => FirebaseAuth.instance.currentUser?.uid;

  @override
  String? get accountPhone => FirebaseAuth.instance.currentUser?.phoneNumber;

  @override
  Future<void> createEmailAccount(String email, String password) =>
      FirebaseAuth.instance
          .createUserWithEmailAndPassword(email: email, password: password);

  @override
  Future<void> signInWithEmailPassword(String email, String password) =>
      FirebaseAuth.instance
          .signInWithEmailAndPassword(email: email, password: password);

  @override
  Future<void> signOut() => FirebaseAuth.instance.signOut();

  @override
  Future<void> linkPhoneCredential(Object credential) {
    final cred = credential as PhoneAuthCredential;
    final hasPhone = _user.providerData
        .any((p) => p.providerId == PhoneAuthProvider.PROVIDER_ID);
    // Already linked: updatePhoneNumber swaps the number after OTP;
    // otherwise link the phone provider to this same account.
    return hasPhone
        ? _user.updatePhoneNumber(cred)
        : _user.linkWithCredential(cred);
  }

  @override
  String? get accountEmail => FirebaseAuth.instance.currentUser?.email;

  @override
  bool get accountEmailVerified =>
      FirebaseAuth.instance.currentUser?.emailVerified ?? false;

  @override
  bool get hasPasswordProvider =>
      FirebaseAuth.instance.currentUser?.providerData
          .any((p) => p.providerId == EmailAuthProvider.PROVIDER_ID) ??
      false;

  @override
  Future<void> linkEmailCredential(String email, String password) =>
      _user.linkWithCredential(
          EmailAuthProvider.credential(email: email, password: password));

  @override
  Future<void> reloadAccount() => _user.reload();

  @override
  Future<void> refreshIdToken() async {
    await _user.getIdToken(true);
  }

  @override
  Future<void> reauthenticate(String password) {
    final email = _user.email;
    if (email == null) {
      throw FirebaseAuthException(code: 'requires-recent-login');
    }
    return _user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: password));
  }

  @override
  Future<void> sendPasswordResetEmail(String email) =>
      FirebaseAuth.instance.sendPasswordResetEmail(email: email);

  @override
  Future<void> updatePassword(String newPassword) =>
      _user.updatePassword(newPassword);

  Future<bool> _updateProfileIfExists(Map<String, dynamic> fields) async {
    final ref = FirebaseFirestore.instance.collection('users').doc(_user.uid);
    if (!(await ref.get()).exists) return false;
    await ref.update(fields);
    return true;
  }

  @override
  Future<bool> writeProfileEmail(String email, {required bool verified}) =>
      _updateProfileIfExists({
        'email': email,
        'emailVerified': verified,
        if (verified) 'pendingEmail': FieldValue.delete(),
        if (verified) 'emailVerifiedAt': FieldValue.serverTimestamp(),
        if (verified) 'authMethods': FieldValue.arrayUnion(['email']),
      });

  @override
  Future<bool> writePendingEmail(String email) =>
      _updateProfileIfExists({'pendingEmail': email});

  @override
  Future<bool> writeProfilePhone(String e164) => _updateProfileIfExists({
        'mobile': e164,
        'phoneVerified': true,
        'authMethods': FieldValue.arrayUnion(['phone']),
      });
}

enum EmailCheckResult { verified, verifiedSyncPending, notYet }

class EmailVerificationService {
  EmailVerificationService({EmailAuthGateway? gateway})
      : _gateway = gateway ?? FirebaseEmailAuthGateway();

  final EmailAuthGateway _gateway;

  /// Last profile-sync error code after a successful verification
  /// (e.g. permission-denied when rules are not deployed yet). The
  /// verification itself still counts; the UI shows this code.
  String? lastSyncErrorCode;

  Future<void> refreshIdToken() => _gateway.refreshIdToken();

  String? get uid => _gateway.uid;
  String? get accountEmail => _gateway.accountEmail;
  bool get accountEmailVerified => _gateway.accountEmailVerified;
  String? get accountPhone => _gateway.accountPhone;

  /// E-mail-first registration: create the account only. The caller
  /// then mails a 6-digit OTP code (email_otp_service.dart) and the
  /// Firestore profile is created only after that code is verified.
  Future<void> registerWithEmail(String rawEmail, String password) async {
    final email = Emails.normalize(rawEmail);
    if (!Emails.isValid(email)) {
      throw FirebaseAuthException(code: 'invalid-email');
    }
    await _gateway.createEmailAccount(email, password);
  }

  Future<void> signInWithEmail(String rawEmail, String password) =>
      _gateway.signInWithEmailPassword(Emails.normalize(rawEmail), password);

  Future<void> signOut() => _gateway.signOut();

  /// Links an e-mail + password credential directly (the synthetic
  /// login e-mail at mobile sign-up).
  Future<void> linkEmailCredential(String email, String password) =>
      _gateway.linkEmailCredential(email, password);

  Future<void> updatePassword(String newPassword) =>
      _gateway.updatePassword(newPassword);

  /// Links an OTP-verified mobile number to this account and records it
  /// on the profile. Throws FirebaseAuthException (e.g.
  /// credential-already-in-use when the number belongs to another
  /// account) — map with mapPhoneLinkError.
  Future<void> linkPhone(Object credential, String e164) async {
    await _gateway.linkPhoneCredential(credential);
    await _gateway.refreshIdToken();
    try {
      await _gateway.writeProfilePhone(e164);
    } catch (e) {
      // Number is linked and verified on the account; profile sync is
      // retried later and must not fail the linking the user just did.
      lastSyncErrorCode = errorCodeOf(e);
    }
  }

  /// The real e-mail on the account, or null while it is still the
  /// synthetic login identifier.
  String? get realAccountEmail {
    final e = _gateway.accountEmail;
    return (e == null || Emails.isSynthetic(e)) ? null : e;
  }

  /// Records an e-mail the user is about to prove with an OTP code.
  /// The address is stored as `pendingEmail` (never as the verified
  /// `email` field, which the rules reserve for token-verified
  /// addresses); after the code checks out, the profile writer marks
  /// `emailOtpVerified`. Best-effort: no profile document yet, or
  /// rules not deployed, must not block sending the code.
  Future<void> addOrChangeEmail(String rawEmail, {String? password}) async {
    final email = Emails.normalize(rawEmail);
    if (!Emails.isValid(email)) {
      throw FirebaseAuthException(code: 'invalid-email');
    }
    try {
      await _gateway.writePendingEmail(email);
      lastSyncErrorCode = null;
    } catch (e) {
      lastSyncErrorCode = errorCodeOf(e);
    }
  }

  /// Reloads the account; if Firebase now reports a verified real e-mail,
  /// the profile document is updated to match and
  /// [EmailCheckResult.verified] is returned. Otherwise nothing changes.
  Future<EmailCheckResult> checkVerified() async {
    await _gateway.reloadAccount();
    final email = realAccountEmail;
    if (email == null || !_gateway.accountEmailVerified) {
      return EmailCheckResult.notYet;
    }
    // Fresh token BEFORE any Firestore write, so the rules see
    // email_verified=true (stale claim was a v5.1.3 root cause).
    await _gateway.refreshIdToken();
    try {
      await _gateway.writeProfileEmail(email, verified: true);
      lastSyncErrorCode = null;
      return EmailCheckResult.verified;
    } catch (e) {
      if (errorCodeOf(e) == 'permission-denied') {
        // One retry after another forced refresh (claim propagation).
        try {
          await _gateway.refreshIdToken();
          await _gateway.writeProfileEmail(email, verified: true);
          lastSyncErrorCode = null;
          return EmailCheckResult.verified;
        } catch (e2) {
          lastSyncErrorCode = errorCodeOf(e2);
        }
      } else {
        lastSyncErrorCode = errorCodeOf(e);
      }
      // Verified is verified: never dead-end the user because the
      // profile document could not be synced yet.
      return EmailCheckResult.verifiedSyncPending;
    }
  }

  /// Best-effort profile sync for accounts whose e-mail became
  /// verified outside the verify screen (e.g. Google sign-in): if the account e-mail is real and verified but
  /// the profile document still says otherwise, fix the document.
  /// Returns true when a write happened. Never throws.
  Future<bool> syncProfileFromAccount({
    required String? profileEmail,
    required bool profileVerified,
  }) async {
    final email = realAccountEmail;
    if (email == null || !_gateway.accountEmailVerified) return false;
    if (profileEmail == email && profileVerified) return false;
    try {
      await _gateway.refreshIdToken();
      await _gateway.writeProfileEmail(email, verified: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Password reset by mail. Callers must show the generic
  /// "if this e-mail is registered..." message either way, so this never
  /// reveals whether an account exists for the address.
  Future<void> sendPasswordReset(String rawEmail) =>
      _gateway.sendPasswordResetEmail(Emails.normalize(rawEmail));
}
