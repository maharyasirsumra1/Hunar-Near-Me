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

  /// Pakistani mobile: 03XXXXXXXXX (11 digits).
  static String? mobileError(String? value) {
    final m = (value ?? '').trim().replaceAll(RegExp(r'[\s-]'), '');
    if (m.isEmpty) return 'Enter your mobile number.';
    if (!RegExp(r'^03\d{9}$').hasMatch(m)) {
      return 'Enter a valid mobile number, for example 03001234567.';
    }
    return null;
  }

  /// Whole-rupee amount within [min]..[max].
  static String? priceError(String? value,
      {int min = 1, int max = 1000000, String label = 'price'}) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return 'Enter the $label.';
    final n = int.tryParse(v);
    if (n == null) return 'The $label must be a whole number of rupees.';
    if (n < min) return 'The $label must be at least Rs. $min.';
    if (n > max) return 'The $label must be Rs. $max or less.';
    return null;
  }

  /// Whole number within [min]..[max] (ETA minutes, years, km).
  static String? wholeNumberError(String? value,
      {required int min, required int max, required String label}) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return 'Enter $label.';
    final n = int.tryParse(v);
    if (n == null) return '$label must be a whole number.';
    if (n < min || n > max) return '$label must be between $min and $max.';
    return null;
  }

  /// Free text with a real minimum and a sane maximum.
  static String? textError(String? value,
      {required String label, int minLength = 3, int maxLength = 500}) {
    final t = (value ?? '').trim();
    if (t.length < minLength) {
      return 'Enter $label (at least $minLength characters).';
    }
    if (t.length > maxLength) return '$label is too long.';
    return null;
  }

  /// Payment reference / TID: letters, digits and dashes only.
  static String? referenceError(String? value) {
    final r = (value ?? '').trim();
    if (r.length < 4) {
      return 'Enter the payment reference from your transfer.';
    }
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9\-]*$').hasMatch(r)) {
      return 'Payment reference can only contain letters, numbers and dashes.';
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
