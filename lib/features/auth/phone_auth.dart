import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

/// Pakistani mobile number handling for Firebase Phone Auth.
///
/// Any valid Pakistani mobile number the user types is accepted and
/// normalised to E.164 (+92 3XX XXXXXXX) before it is handed to
/// FirebaseAuth.verifyPhoneNumber, which sends the real SMS. There is no
/// list of allowed numbers and no code is ever shown or logged by the app.
class PhoneNumbers {
  static final RegExp _validE164 = RegExp(r'^\+923\d{9}$');

  /// Accepts 03XX XXXXXXX, 3XX XXXXXXX, 92 3XX XXXXXXX, +92 3XX XXXXXXX
  /// and 0092 3XX XXXXXXX (spaces, dashes and brackets are ignored).
  /// Throws [FormatException] for anything that is not a Pakistani mobile.
  static String toE164(String input) {
    var d = input.replaceAll(RegExp(r'[\s\-()]'), '');
    if (d.startsWith('0092')) d = '+92${d.substring(4)}';
    if (d.startsWith('+')) {
      // already international; keep as-is for validation below
    } else if (d.startsWith('92') && d.length == 12) {
      d = '+$d';
    } else if (d.startsWith('0') && d.length == 11) {
      d = '+92${d.substring(1)}';
    } else if (d.startsWith('3') && d.length == 10) {
      d = '+92$d';
    }
    if (!_validE164.hasMatch(d)) {
      throw const FormatException(
          'Enter a valid Pakistani mobile number, for example 03XX XXXXXXX.');
    }
    return d;
  }

  static bool isValid(String input) {
    try {
      toE164(input);
      return true;
    } on FormatException {
      return false;
    }
  }

  /// Digits only, e.g. 923XXXXXXXXX. Used for the synthetic login e-mail.
  static String digits(String input) => toE164(input).substring(1);

  /// Masked form for display, e.g. +92 3•• ••• ••67.
  static String masked(String input) {
    final e = toE164(input);
    return '+92 3•• ••• ••${e.substring(e.length - 2)}';
  }
}

/// Honest, plain-English messages for Firebase Auth failures.
/// The raw code/message is never shown with any verification code in it.
String mapAuthError(String? code, [String? message]) {
  final m = (message ?? '').toUpperCase();
  if (m.contains('BILLING_NOT_ENABLED') || code == 'billing-not-enabled') {
    return 'Phone verification is not set up yet: SMS billing is not enabled '
        'on the Firebase project, so no code was sent. Please contact support.';
  }
  switch (code) {
    case 'invalid-phone-number':
    case 'missing-phone-number':
      return 'This mobile number is not valid. Check it and try again.';
    case 'invalid-verification-code':
      return 'The code you entered is wrong. Check the SMS and try again.';
    case 'session-expired':
    case 'invalid-verification-id':
      return 'This code has expired. Tap Resend to get a new code.';
    case 'quota-exceeded':
      return 'SMS limit for today is finished. Please try again later.';
    case 'too-many-requests':
      return 'Too many attempts. Wait a few minutes and try again.';
    case 'operation-not-allowed':
      return 'Phone verification is not set up yet: Phone sign-in is switched '
          'off for this app, so no code was sent. Please contact support.';
    case 'app-not-authorized':
    case 'invalid-app-credential':
    case 'missing-app-credential':
      return 'Phone verification is not set up yet for this app build '
          '(app signature not registered), so no code was sent. '
          'Please contact support.';
    case 'network-request-failed':
      return 'No internet connection. Check your connection and try again.';
    case 'captcha-check-failed':
      return 'Verification check failed. Please try again.';
    case 'user-disabled':
      return 'This account has been suspended. Please contact support.';
    case 'wrong-password':
    case 'invalid-credential':
    case 'user-not-found':
      return 'Wrong mobile number / e-mail or password.';
    case 'weak-password':
      return 'Password is too weak. Use at least 8 characters with a letter '
          'and a number.';
    case 'email-already-in-use':
    case 'credential-already-in-use':
      return 'This number already has an account. Please log in.';
    case 'popup-closed-by-user':
    case 'cancelled-popup-request':
      return 'Sign-in was cancelled. Please try again.';
    case 'popup-blocked':
      return 'Your browser blocked the sign-in window. Allow popups '
          'for this site and try again.';
    case 'account-exists-with-different-credential':
      return 'An account already exists with this email using a '
          'different sign-in method. Please sign in instead.';
    case 'unauthorized-domain':
      return 'Sign-in is not allowed from this website address yet. '
          'Please contact support.';
    case 'provider-already-linked':
      return 'This sign-in method is already linked to your account.';
    case 'invalid-email':
      return 'This e-mail address is not valid. Check it and try again.';
    case 'firebase-not-ready':
      return 'Phone verification is not set up yet. The app could not connect '
          'to its server, so no code was sent.';
    default:
      return 'Something went wrong. Please try again.';
  }
}

/// Messages for linking a mobile number to an existing (e-mail) account.
String mapPhoneLinkError(String? code, [String? message]) {
  switch (code) {
    case 'credential-already-in-use':
    case 'account-exists-with-different-credential':
      return 'This mobile number is already linked to another account. '
          'Log in with that account, or use a different number.';
    case 'provider-already-linked':
      return 'A mobile number is already linked to your account.';
    default:
      return mapAuthError(code, message);
  }
}

/// Seam between the app and Firebase Phone Auth, so tests can prove that
/// every entered number is normalised and passed through, without Firebase.
abstract class PhoneAuthGateway {
  Future<void> verifyPhoneNumber({
    required String e164,
    int? forceResendingToken,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(Object credential) onAutoVerified,
    required void Function(String code, String? message) onFailed,
    required void Function(String verificationId) onAutoRetrievalTimeout,
  });

  /// Signs in with the SMS code the user typed. Returns the user id.
  Future<String> signInWithSmsCode(String verificationId, String smsCode);

  /// Signs in with an auto-retrieved / instant-verification credential.
  Future<String> signInWithAutoCredential(Object credential);

  /// Builds the credential for linking this number to the signed-in
  /// account (no sign-in happens).
  Object smsCredential(String verificationId, String smsCode);
}

class FirebasePhoneAuthGateway implements PhoneAuthGateway {
  FirebaseAuth get _auth => FirebaseAuth.instance;

  @override
  Future<void> verifyPhoneNumber({
    required String e164,
    int? forceResendingToken,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(Object credential) onAutoVerified,
    required void Function(String code, String? message) onFailed,
    required void Function(String verificationId) onAutoRetrievalTimeout,
  }) async {
    if (Firebase.apps.isEmpty) {
      onFailed('firebase-not-ready', null);
      return;
    }
    await _auth.verifyPhoneNumber(
      phoneNumber: e164,
      timeout: const Duration(seconds: 60),
      forceResendingToken: forceResendingToken,
      // Android auto-retrieval / instant verification: Firebase verified the
      // number itself, no code entry needed.
      verificationCompleted: (credential) => onAutoVerified(credential),
      verificationFailed: (e) => onFailed(e.code, e.message),
      codeSent: onCodeSent,
      codeAutoRetrievalTimeout: onAutoRetrievalTimeout,
    );
  }

  @override
  Future<String> signInWithSmsCode(
      String verificationId, String smsCode) async {
    final cred = PhoneAuthProvider.credential(
        verificationId: verificationId, smsCode: smsCode);
    final result = await _auth.signInWithCredential(cred);
    return result.user!.uid;
  }

  @override
  Future<String> signInWithAutoCredential(Object credential) async {
    final result =
        await _auth.signInWithCredential(credential as PhoneAuthCredential);
    return result.user!.uid;
  }

  @override
  Object smsCredential(String verificationId, String smsCode) =>
      PhoneAuthProvider.credential(
          verificationId: verificationId, smsCode: smsCode);
}
