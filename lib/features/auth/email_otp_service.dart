import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'email_verification.dart';

/// Email OTP (v5.1.9, code-only since v5.1.12): a 6-digit code is
/// mailed to the user's address by the OTP backend (which holds the
/// mail provider key server-side; no API key ever ships in the app).
/// This code is the ONLY email verification method in the app.
///
/// The live backend is the default so every build (Android and web)
/// can send codes; override at build time if it ever moves, e.g.:
///   flutter build apk --dart-define=OTP_BACKEND_URL=https://<host>
const String kOtpBackendUrl = String.fromEnvironment('OTP_BACKEND_URL',
    defaultValue: 'https://hunar-otp-backend.vercel.app');

/// One HTTP response from the OTP backend, abstracted for tests.
class EmailOtpHttpResponse {
  const EmailOtpHttpResponse(this.statusCode, this.body);
  final int statusCode;
  final String body;
}

/// Injectable transport: POST [body] as JSON to [uri], giving up after
/// [timeout]. Tests pass a fake; production uses package:http.
typedef EmailOtpTransport = Future<EmailOtpHttpResponse> Function(
    Uri uri, Map<String, dynamic> body, Duration timeout);

Future<EmailOtpHttpResponse> _httpTransport(
    Uri uri, Map<String, dynamic> body, Duration timeout) async {
  final response = await http
      .post(uri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(body))
      .timeout(timeout);
  return EmailOtpHttpResponse(response.statusCode, response.body);
}

/// Typed failure from the OTP backend. [code] is the backend error code
/// (or a local one: not-configured / network / timeout / server-error);
/// [message] is the friendly English text shown to the user.
class EmailOtpException implements Exception {
  const EmailOtpException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => 'EmailOtpException($code): $message';
}

/// Plain-English messages for OTP backend error codes.
String mapEmailOtpError(String? code) {
  // Backend uses snake_case codes; normalise so both spellings map.
  switch (code?.replaceAll('_', '-')) {
    case 'not-configured':
      return 'The email code service is not set up yet, so no code was '
          'sent. Please try again later, or verify with your mobile '
          'number instead.';
    case 'invalid-email':
      return 'This email address is not valid. Check it and try again.';
    case 'invalid-code':
    case 'invalid-code-format':
    case 'wrong-code':
    case 'incorrect-code':
      return 'That code is not correct. Check the code in your email '
          'and try again.';
    case 'expired-code':
    case 'code-expired':
      return 'That code has expired. Tap Resend code to get a new one.';
    case 'invalid-token':
    case 'no-code':
    case 'no-active-code':
    case 'code-not-found':
    case 'not-found':
      return 'No active code for this email. Tap Resend code to get '
          'a new one.';
    case 'too-many-attempts':
      return 'Too many wrong attempts. Wait a few minutes, then request '
          'a new code.';
    case 'too-many-requests':
    case 'rate-limited':
    case 'rate-limited-email':
    case 'rate-limited-ip':
    case 'resend-cooldown':
    case 'resend-too-soon':
    case 'cooldown':
      return 'Please wait a minute before requesting another code.';
    case 'email-send-failed':
    case 'send-failed':
      return 'The code email could not be sent. Check the address and '
          'try again.';
    case 'timeout':
      return 'The code server took too long to respond. Check your '
          'connection and try again.';
    case 'network':
    case 'unreachable':
      return 'Could not reach the code server. Check your internet '
          'connection and try again.';
    default:
      return 'Something went wrong with the email code. Please try '
          'again.';
  }
}

class EmailOtpService {
  EmailOtpService({
    String baseUrl = kOtpBackendUrl,
    EmailOtpTransport? transport,
    this.sendTimeout = const Duration(seconds: 60),
    this.verifyTimeout = const Duration(seconds: 30),
    this.wakingAfter = const Duration(seconds: 4),
  })  : _baseUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        _transport = transport ?? _httpTransport;

  final String _baseUrl;
  final EmailOtpTransport _transport;

  /// Signed challenge token returned by the stateless Vercel backend.
  /// It contains a keyed digest, never the code itself, and is kept only
  /// in memory for the matching email until verification succeeds.
  String? _pendingToken;
  String? _pendingEmail;
  int _failedVerifyAttempts = 0;

  /// Serverless backends can cold-start,
  /// so sending gets a generous timeout; [onWaking] lets the UI say so.
  final Duration sendTimeout;
  final Duration verifyTimeout;

  /// How long a send may take before [sendEmailOtp]'s onWaking fires.
  final Duration wakingAfter;

  bool get isConfigured => _baseUrl.isNotEmpty;

  /// Mails a 6-digit code to [rawEmail]. Throws [EmailOtpException] on
  /// any failure — success is only reported when the backend confirms.
  Future<void> sendEmailOtp(String rawEmail,
      {void Function()? onWaking}) async {
    final email = Emails.normalize(rawEmail);
    if (!Emails.isValid(email)) {
      throw EmailOtpException(
          'invalid-email', mapEmailOtpError('invalid-email'));
    }
    final json = await _post('/send-email-otp', {'email': email},
        timeout: sendTimeout, onWaking: onWaking);
    final token = json?['token'];
    if (token is! String || token.isEmpty) {
      _clearPending();
      throw EmailOtpException(
          'invalid-token', mapEmailOtpError('invalid-token'));
    }
    _pendingEmail = email;
    _pendingToken = token;
    _failedVerifyAttempts = 0;
  }

  /// Checks [code] for [rawEmail] with the backend. Throws
  /// [EmailOtpException] (wrong/expired code, too many attempts, ...)
  /// unless the backend confirms the code.
  Future<void> verifyEmailOtp(String rawEmail, String code) async {
    final email = Emails.normalize(rawEmail);
    final trimmed = code.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(trimmed)) {
      throw EmailOtpException('invalid-code', mapEmailOtpError('invalid-code'));
    }
    final token = _pendingToken;
    if (token == null || _pendingEmail != email) {
      throw EmailOtpException(
          'no-active-code', mapEmailOtpError('no-active-code'));
    }
    try {
      await _post('/verify-email-otp',
          {'email': email, 'code': trimmed, 'token': token},
          timeout: verifyTimeout);
    } on EmailOtpException catch (e) {
      if (e.code == 'invalid-code' || e.code == 'invalid_code') {
        _failedVerifyAttempts += 1;
        if (_failedVerifyAttempts >= 5) {
          _clearPending();
          throw EmailOtpException(
              'too-many-attempts', mapEmailOtpError('too-many-attempts'));
        }
      } else if (e.code == 'code-expired' ||
          e.code == 'code_expired' ||
          e.code == 'invalid-token' ||
          e.code == 'invalid_token') {
        _clearPending();
      }
      rethrow;
    }
    _clearPending();
  }

  void _clearPending() {
    _pendingToken = null;
    _pendingEmail = null;
    _failedVerifyAttempts = 0;
  }

  Future<Map<String, dynamic>?> _post(String path, Map<String, dynamic> body,
      {required Duration timeout, void Function()? onWaking}) async {
    if (!isConfigured) {
      throw EmailOtpException(
          'not-configured', mapEmailOtpError('not-configured'));
    }
    Timer? wakingTimer;
    if (onWaking != null) {
      wakingTimer = Timer(wakingAfter, onWaking);
    }
    final EmailOtpHttpResponse response;
    try {
      response = await _transport(Uri.parse('$_baseUrl$path'), body, timeout);
    } on TimeoutException {
      throw EmailOtpException('timeout', mapEmailOtpError('timeout'));
    } catch (_) {
      // Socket/HTTP client failures: server unreachable or offline.
      throw EmailOtpException('network', mapEmailOtpError('network'));
    } finally {
      wakingTimer?.cancel();
    }
    return _throwIfFailed(response);
  }

  /// Backend contract: JSON `{ok: true}` on success, `{ok: false,
  /// error: "<code>"}` (error may also be `{code, message}`) on failure.
  Map<String, dynamic>? _throwIfFailed(EmailOtpHttpResponse response) {
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      json = null;
    }
    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        json?['ok'] == true) {
      return json;
    }
    var code = _errorCodeOf(json);
    code ??= switch (response.statusCode) {
      400 => 'invalid-code',
      404 => 'no-code',
      410 => 'expired-code',
      429 => 'too-many-requests',
      _ => 'server-error',
    };
    throw EmailOtpException(code, mapEmailOtpError(code));
  }

  String? _errorCodeOf(Map<String, dynamic>? json) {
    final error = json?['error'] ?? json?['code'];
    if (error is String && error.isNotEmpty) return error;
    if (error is Map && error['code'] is String) {
      return error['code'] as String;
    }
    return null;
  }
}

/// Records a successful email-code verification on the profile document.
/// This is separate from Firebase Auth's emailVerified flag, which a
/// code checked by the OTP backend does not change — the app never
/// claims otherwise. An existing profile is updated; when no profile
/// document exists yet (email-first registration) nothing is written
/// here, because profile creation records the code verification with
/// the rest of the profile fields.
abstract class EmailOtpProfileWriter {
  Future<void> markEmailOtpVerified(String uid);
}

class FirestoreEmailOtpProfileWriter implements EmailOtpProfileWriter {
  @override
  Future<void> markEmailOtpVerified(String uid) async {
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    if (!(await ref.get()).exists) return;
    await ref.update({
      'emailOtpVerified': true,
      'emailOtpVerifiedAt': FieldValue.serverTimestamp(),
    });
  }
}

final emailOtpServiceProvider = Provider((ref) => EmailOtpService());
final emailOtpProfileWriterProvider =
    Provider<EmailOtpProfileWriter>((ref) => FirestoreEmailOtpProfileWriter());
