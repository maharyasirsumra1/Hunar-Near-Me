import 'package:flutter_test/flutter_test.dart';
import 'package:hunar_near_me/core/data/journey_logic.dart';
import 'package:hunar_near_me/core/validation.dart';

void main() {
  group('role label follows entry (v5.1.22)', () {
    test('worker-only reads Worker on any screen/mode', () {
      expect(profileRoleLabel(roles: ['worker'], mode: 'customer'), 'Worker');
      expect(profileRoleLabel(roles: ['worker']), 'Worker');
    });
    test('customer-only reads Customer on any screen/mode', () {
      expect(profileRoleLabel(roles: ['customer'], mode: 'worker'),
          'Customer');
    });
    test('dual-role follows persisted entry mode', () {
      expect(
          profileRoleLabel(roles: ['customer', 'worker'], mode: 'worker'),
          'Worker');
      expect(
          profileRoleLabel(roles: ['customer', 'worker'], mode: 'customer'),
          'Customer');
    });
  });

  group('nav badges', () {
    test('worker badge counts unread new requests only', () {
      final docs = [
        {'type': 'new_request', 'read': false},
        {'type': 'new_request', 'read': true},
        {'type': 'new_offer', 'read': false},
        {'type': 'offer_countered', 'read': false},
      ];
      expect(
          unreadNotificationCount(docs, {'new_request', 'offer_countered'}), 2);
    });
    test('chat badge sums my unread counts', () {
      final chats = [
        {'unreadCounts': {'me': 2, 'other': 5}},
        {'unreadCounts': {'me': 3}},
        <String, dynamic>{},
      ];
      expect(chatUnreadTotal(chats, 'me'), 5);
    });
  });

  group('validation everywhere', () {
    test('mobile', () {
      expect(Validate.mobileError('03001234567'), isNull);
      expect(Validate.mobileError('12345'), isNotNull);
      expect(Validate.mobileError(''), isNotNull);
    });
    test('price / eta / radius / experience', () {
      expect(Validate.priceError('500', label: 'offer price'), isNull);
      expect(Validate.priceError('0', label: 'offer price'), isNotNull);
      expect(Validate.priceError('abc', label: 'offer price'), isNotNull);
      expect(
          Validate.wholeNumberError('30',
              min: 5, max: 1440, label: 'Arrival time (minutes)'),
          isNull);
      expect(
          Validate.wholeNumberError('2',
              min: 5, max: 1440, label: 'Arrival time (minutes)'),
          isNotNull);
      expect(
          Validate.wholeNumberError('500',
              min: 1, max: 100, label: 'Service radius (km)'),
          isNotNull);
    });
    test('description and reference', () {
      expect(
          Validate.textError('Fan is not working',
              label: 'the problem description', minLength: 5, maxLength: 500),
          isNull);
      expect(
          Validate.textError('bad',
              label: 'the problem description', minLength: 5, maxLength: 500),
          isNotNull);
      expect(Validate.referenceError('TXN-12345'), isNull);
      expect(Validate.referenceError('!!'), isNotNull);
    });
  });
}
