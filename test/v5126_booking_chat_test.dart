import 'package:flutter_test/flutter_test.dart';
import 'package:hunar_near_me/features/chat/chat_models.dart';

void main() {
  test('legacy chat shape strips fields old rules reject, keeps participants', () {
    final full = chatDocShape(
        me: 'worker1', otherUid: 'cust1', customerId: 'cust1', workerId: 'worker1');
    final legacy = legacyChatDocShape(full);
    expect(legacy.containsKey('presence'), isFalse);
    expect(legacy.containsKey('participantIds'), isFalse);
    expect(legacy.containsKey('participantPhotos'), isFalse);
    expect(legacy['participants'], ['cust1', 'worker1']);
    expect(legacy['customerId'], 'cust1');
    expect(legacy['workerId'], 'worker1');
  });
}
