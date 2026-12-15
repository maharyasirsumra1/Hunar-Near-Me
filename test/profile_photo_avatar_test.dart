import 'package:flutter_test/flutter_test.dart';
import 'package:hunar_near_me/core/profile_photo.dart';

void main() {
  test('initials are per person (first + last)', () {
    expect(initialsOf('Muhammad Yasir'), 'MY');
    expect(initialsOf('Ali Raza'), 'AR');
    expect(initialsOf('Fatima'), 'F');
    expect(initialsOf(''), '?');
  });
  test('avatar colour is stable per person and differs by name', () {
    expect(avatarColorFor('Muhammad Yasir'),
        avatarColorFor('muhammad yasir'));
    final colours = {
      avatarColorFor('Muhammad Yasir'),
      avatarColorFor('Ali Raza'),
      avatarColorFor('Fatima Noor'),
      avatarColorFor('Ahmed Khan'),
      avatarColorFor('Ayesha Malik'),
      avatarColorFor('Usman Tariq'),
    };
    expect(colours.length, greaterThan(3));
  });
}
