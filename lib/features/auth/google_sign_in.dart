import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../core/theme/app_colors.dart';
import 'auth_repository.dart';

/// Google Sign-In (v5.1.12).
///
/// Android uses the google_sign_in plugin and exchanges its tokens for
/// a Firebase credential. Web uses Firebase's own Google popup
/// (`signInWithPopup` with [GoogleAuthProvider]), which needs no
/// client-id meta tag. Both need the Google provider enabled in the
/// Firebase console; Android additionally needs the app SHA-1/SHA-256
/// fingerprints registered there (which puts an OAuth client into
/// google-services.json), and web needs the site domain listed under
/// Firebase Auth authorized domains. Until then the button fails with
/// a specific, honest error — it never pretends to have signed in.

/// The official multicolor Google "G", drawn inline so no asset or
/// network image is needed.
const String _googleGsvg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">
<path fill="#FFC107" d="M43.611 20.083H42V20H24v8h11.303c-1.649 4.657-6.08 8-11.303 8-6.627 0-12-5.373-12-12s5.373-12 12-12c3.059 0 5.842 1.154 7.961 3.039l5.657-5.657C34.046 6.053 29.268 4 24 4 12.955 4 4 12.955 4 24s8.955 20 20 20 20-8.955 20-20c0-1.341-.138-2.65-.389-3.917z"/>
<path fill="#FF3D00" d="M6.306 14.691l6.571 4.819C14.655 15.108 18.961 12 24 12c3.059 0 5.842 1.154 7.961 3.039l5.657-5.657C34.046 6.053 29.268 4 24 4 16.318 4 9.656 8.337 6.306 14.691z"/>
<path fill="#4CAF50" d="M24 44c5.166 0 9.86-1.977 13.409-5.192l-6.19-5.238C29.211 35.091 26.715 36 24 36c-5.202 0-9.619-3.317-11.283-7.946l-6.522 5.025C9.505 39.556 16.227 44 24 44z"/>
<path fill="#1976D2" d="M43.611 20.083H42V20H24v8h11.303c-.792 2.237-2.231 4.166-4.087 5.571l6.19 5.238C36.971 39.205 44 34 44 24c0-1.341-.138-2.65-.389-3.917z"/>
</svg>''';

class GoogleLogo extends StatelessWidget {
  const GoogleLogo({super.key, this.size = 22});
  final double size;
  @override
  Widget build(BuildContext context) =>
      SvgPicture.string(_googleGsvg, width: size, height: size);
}

/// White "Continue with Google" button with the multicolor G.
class GoogleSignInButton extends StatelessWidget {
  const GoogleSignInButton({
    super.key,
    required this.onPressed,
    this.loading = false,
    this.label = 'Continue with Google',
  });
  final VoidCallback? onPressed;
  final bool loading;
  final String label;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 54,
        width: double.infinity,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: const Color(0xFF1F2937),
            side: const BorderSide(color: AppColors.border, width: 1.2),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: loading ? null : onPressed,
          child: loading
              ? const SizedBox(
                  height: 22,
                  width: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5))
              : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const GoogleLogo(),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                ]),
        ),
      );
}

/// Thrown when the user closes the Google account picker / popup.
/// Callers show a quiet "cancelled" note, not an error.
class GoogleSignInCancelled implements Exception {
  const GoogleSignInCancelled();
}

class GoogleAuthService {
  GoogleAuthService({GoogleSignIn? googleSignIn})
      : _googleSignIn =
            googleSignIn ?? GoogleSignIn(scopes: const ['email', 'profile']);

  final GoogleSignIn _googleSignIn;

  /// Signs in with Google and returns the Firebase user. Throws
  /// [GoogleSignInCancelled] on user cancel, [FirebaseAuthException]
  /// or [PlatformException] on setup/network failure.
  Future<User> signIn() async {
    if (kIsWeb) {
      // Firebase popup flow: no google_sign_in web client id needed.
      try {
        final cred =
            await FirebaseAuth.instance.signInWithPopup(GoogleAuthProvider());
        final user = cred.user;
        if (user == null) {
          throw FirebaseAuthException(code: 'user-not-found');
        }
        return user;
      } on FirebaseAuthException catch (e) {
        if (e.code == 'popup-closed-by-user' ||
            e.code == 'cancelled-popup-request' ||
            e.code == 'user-cancelled') {
          throw const GoogleSignInCancelled();
        }
        rethrow;
      }
    }
    final account = await _googleSignIn.signIn();
    if (account == null) throw const GoogleSignInCancelled();
    final auth = await account.authentication;
    if (auth.idToken == null && auth.accessToken == null) {
      throw FirebaseAuthException(
        code: 'operation-not-allowed',
        message: 'Google did not return a sign-in token.',
      );
    }
    final credential = GoogleAuthProvider.credential(
      idToken: auth.idToken,
      accessToken: auth.accessToken,
    );
    final cred = await FirebaseAuth.instance.signInWithCredential(credential);
    final user = cred.user;
    if (user == null) throw FirebaseAuthException(code: 'user-not-found');
    return user;
  }
}

final googleAuthServiceProvider = Provider((ref) => GoogleAuthService());

/// Plain-English, specific Google sign-in errors, always with a Code
/// line so setup problems are diagnosable from a screenshot.
String mapGoogleSignInError(Object e) {
  if (e is FirebaseAuthException) {
    switch (e.code) {
      case 'operation-not-allowed':
        return 'Google Sign-In is not switched on for this app yet. '
            'Please use email or mobile sign-in for now.\n'
            'Code: operation-not-allowed';
      case 'unauthorized-domain':
        return 'Google Sign-In is not allowed from this website address '
            'yet. Please use email or mobile sign-in for now.\n'
            'Code: unauthorized-domain';
      case 'popup-blocked':
        return 'Your browser blocked the Google sign-in window. Allow '
            'popups for this site and try again.\nCode: popup-blocked';
      case 'account-exists-with-different-credential':
        return 'An account already exists with this email using a '
            'different sign-in method. Log in with your email and '
            'password instead.\n'
            'Code: account-exists-with-different-credential';
      case 'network-request-failed':
        return 'No internet connection. Check your connection and try '
            'again.\nCode: network-request-failed';
      case 'user-disabled':
        return 'This account has been suspended. Please contact '
            'support.\nCode: user-disabled';
      case 'invalid-credential':
      case 'invalid-idp-response':
        return 'Google sign-in could not be verified. Please try '
            'again.\nCode: ${e.code}';
      default:
        return 'Google sign-in failed. Please try again, or use email '
            'or mobile sign-in.\nCode: ${e.code}';
    }
  }
  if (e is PlatformException) {
    final detail = '${e.code} ${e.message ?? ''}';
    // ApiException 10 = DEVELOPER_ERROR: SHA fingerprint / OAuth
    // client not registered for this build in the Firebase console.
    // 12500 = SIGN_IN_FAILED, commonly the same setup gap.
    if (detail.contains('sign_in_failed') ||
        detail.contains('ApiException: 10') ||
        detail.contains('ApiException: 12500') ||
        detail.contains('12501')) {
      return 'Google Sign-In is not set up for this app build yet. '
          'Please use email or mobile sign-in for now.\n'
          'Code: google-not-configured';
    }
    if (detail.contains('network_error') || detail.contains('7')) {
      return 'No internet connection. Check your connection and try '
          'again.\nCode: network-request-failed';
    }
    return 'Google sign-in failed. Please try again, or use email or '
        'mobile sign-in.\nCode: ${e.code}';
  }
  return 'Google sign-in failed. Please try again, or use email or '
      'mobile sign-in.\nCode: internal';
}

/// Shared login/register Google flow.
///
/// With [role] set (register screens) a first-time Google user gets a
/// profile document created for that role (name from [name] if typed,
/// otherwise the Google account name; [trade] for workers) and lands
/// on the role's next step. Without [role] (login) a first-time user
/// is sent to Complete Profile to choose customer/worker, with their
/// Google name prefilled via the pending-profile queue. Returning
/// users land on their dashboard/home by their saved roles.
Future<void> handleGoogleSignIn(
  BuildContext context,
  WidgetRef ref, {
  String? role,
  String? name,
  String? trade,
  required void Function(bool busy) setBusy,
}) async {
  setBusy(true);
  try {
    final user = await ref.read(googleAuthServiceProvider).signIn();
    final repo = ref.read(authRepoProvider);
    final profile = await repo.fetchMyProfile();
    if (!context.mounted) return;
    if (profile != null &&
        (profile['name'] as String? ?? '').trim().length >= 3) {
      final roles = (profile['roles'] as List?) ?? const [];
      context.go(roles.contains('worker') && !roles.contains('customer')
          ? '/worker'
          : '/home');
      return;
    }
    final displayName = (name ?? '').trim().length >= 3
        ? name!.trim()
        : (user.displayName ?? '').trim();
    if (role == null) {
      // Login with no profile yet: let them pick customer/worker.
      if (displayName.length >= 3) {
        await repo.queuePendingProfile(name: displayName);
      }
      if (context.mounted) context.go('/complete-profile');
      return;
    }
    final outcome = await repo.createOrQueueProfile(
      name: displayName.length >= 3 ? displayName : 'Hunar User',
      role: role,
      trade: trade,
    );
    if (!context.mounted) return;
    if (outcome == ProfileCreateOutcome.queued) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Signed in with Google. Profile sync is pending'
              '${repo.lastProfileErrorCode == null ? '' : ' (Code: ${repo.lastProfileErrorCode})'}'
              '')));
      context.go('/home');
      return;
    }
    context.go(role == 'worker' ? '/worker/profile' : '/location-picker');
  } on GoogleSignInCancelled {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Google sign-in cancelled.')));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(mapGoogleSignInError(e))));
    }
  } finally {
    if (context.mounted) setBusy(false);
  }
}
