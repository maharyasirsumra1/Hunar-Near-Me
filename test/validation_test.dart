import 'package:flutter_test/flutter_test.dart';
import 'package:hunar_near_me/core/validation.dart';

void main() {
  test('real emails accepted, fake/test/disposable rejected', () {
    expect(Validate.isEmail('muhammad.yasir@gmail.com'), isTrue);
    expect(Validate.isEmail('66384@students.riphah.edu.pk'), isTrue);
    expect(Validate.isEmail('you@example.com'), isFalse);
    expect(Validate.isEmail('a@test.com'), isFalse);
    expect(Validate.isEmail('a@mailinator.com'), isFalse);
    expect(Validate.isEmail('not-an-email'), isFalse);
    expect(Validate.isEmail('a@gmail'), isFalse);
    expect(Validate.isEmail('a..b@gmail.com'), isFalse);
    expect(Validate.emailError('a@test.com'), contains('real e-mail'));
  });
  test('name and password rules', () {
    expect(Validate.nameError('Muhammad Yasir'), isNull);
    expect(Validate.nameError('Yasir123'), isNotNull);
    expect(Validate.nameError('Yasir'), isNotNull);
    expect(Validate.passwordError('pass1234'), isNull);
    expect(Validate.passwordError('password'), isNotNull);
    expect(Validate.passwordError('pass 1234'), isNotNull);
  });
}
