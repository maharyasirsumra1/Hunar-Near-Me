/// Strict input validation shared by registration and profile forms.
///
/// An e-mail is only accepted when it is properly formed, belongs to a
/// real (non-disposable, non-test) domain, and — for account creation —
/// the owner proves it with the 6-digit e-mail OTP code. Format alone
/// never creates an account.
class Validate {
  static const blockedDomains = {
    'example.com', 'example.org', 'example.net', 'test.com', 'test.org',
    'testing.com', 'fake.com', 'dummy.com', 'sample.com', 'invalid.com',
    'localhost', 'mailinator.com', 'guerrillamail.com', 'guerrillamail.net',
    '10minutemail.com', '10minutemail.net', 'tempmail.com', 'temp-mail.org',
    'throwaway.email', 'yopmail.com', 'getnada.com', 'nada.email',
    'sharklasers.com', 'trashmail.com', 'dispostable.com', 'maildrop.cc',
    'fakeinbox.com', 'mohmal.com', 'emailondeck.com', 'mintemail.com',
    'mytemp.email', 'tempinbox.com', 'burnermail.io', 'inboxkitten.com',
  };

  static final _email = RegExp(
      r"^[A-Za-z0-9][A-Za-z0-9._%+-]*@[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$");

  /// Specific English error for an e-mail, or null when acceptable.
  static String? emailError(String? value) {
    final e = (value ?? '').trim().toLowerCase();
    if (e.isEmpty) return 'Enter your e-mail address.';
    if (e.length > 254 || e.contains(' ') || e.contains('..')) {
      return 'Enter a valid e-mail address, for example name@gmail.com.';
    }
    if (!_email.hasMatch(e)) {
      return 'Enter a valid e-mail address, for example name@gmail.com.';
    }
    final local = e.split('@').first;
    final domain = e.split('@').last;
    final tld = domain.split('.').last;
    if (local.startsWith('.') || local.endsWith('.') || tld.length < 2) {
      return 'Enter a valid e-mail address, for example name@gmail.com.';
    }
    if (blockedDomains.contains(domain) ||
        domain.endsWith('.test') ||
        domain.endsWith('.invalid') ||
        domain.endsWith('.example') ||
        domain.endsWith('.local')) {
      return 'Use your real e-mail address. Test or temporary e-mails are not accepted.';
    }
    if (const {'test', 'fake', 'demo', 'dummy', 'sample', 'asdf', 'abc'}
        .contains(local)) {
      return 'Use your real e-mail address. Test or temporary e-mails are not accepted.';
    }
    return null;
  }

  static bool isEmail(String? value) => emailError(value) == null;

  /// Full name: letters (and spaces, hyphens, apostrophes), at least
  /// two words for a full name or 3 letters for a single name field.
  static String? nameError(String? value, {bool fullName = true}) {
    final n = (value ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    if (n.isEmpty) return 'Enter your name.';
    if (!RegExp(r"^[A-Za-z][A-Za-z '\-]*$").hasMatch(n)) {
      return 'Name can only contain letters.';
    }
    if (fullName && n.split(' ').length < 2) {
      return 'Enter your full name (first and last name).';
    }
    if (n.replaceAll(RegExp(r"[^A-Za-z]"), '').length < 3) {
      return 'Enter your full name.';
    }
    if (const {'test', 'fake', 'demo', 'asdf', 'abc', 'xyz'}
        .contains(n.toLowerCase())) {
      return 'Enter your real name.';
    }
    return null;
  }

  /// Password: 8+ chars, a letter, a number, no spaces.
  static String? passwordError(String? value) {
    final p = value ?? '';
    if (p.isEmpty) return 'Enter a password.';
    if (p.contains(' ')) return 'Password cannot contain spaces.';
    if (p.length < 8) return 'Password must be at least 8 characters.';
    if (!RegExp(r'[A-Za-z]').hasMatch(p)) {
      return 'Password must contain at least one letter.';
    }
    if (!RegExp(r'\d').hasMatch(p)) {
      return 'Password must contain at least one number.';
    }
    return null;
  }
}
