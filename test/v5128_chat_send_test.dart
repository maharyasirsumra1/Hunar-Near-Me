import 'package:flutter_test/flutter_test.dart';
import 'package:hunar_near_me/features/chat/chat_models.dart';

// v5.1.28: chat opened but every message was "Not sent" under the
// older deployed Firestore rules. Root cause: the room fallback
// shapes stripped participantIds, which those rules REQUIRE to
// equal participants, so the room never existed. These tests pin
// the shapes to what the deployed rules accept.
void main() {
  test('legacy room shape keeps participantIds, drops only presence', () {
    final full = chatDocShape(
        me: 'worker1', otherUid: 'cust1',
        customerId: 'cust1', workerId: 'worker1')
      ..['presence'] = <String, dynamic>{};
    final legacy = legacyChatDocShape(full);
    expect(legacy.containsKey('presence'), isFalse);
    expect(legacy['participants'], ['cust1', 'worker1']);
    expect(legacy['participantIds'], legacy['participants']);
    expect(legacy['customerId'], 'cust1');
    expect(legacy['workerId'], 'worker1');
  });

  test('minimal room shape still carries participantIds', () {
    final full = chatDocShape(me: 'cust1', otherUid: 'worker1');
    final minimal = minimalChatDocShape(full);
    expect(minimal['participants'], ['cust1', 'worker1']);
    expect(minimal['participantIds'], minimal['participants']);
    expect(minimal.containsKey('presence'), isFalse);
    expect(minimal.containsKey('participantNames'), isFalse);
  });

  test('legacy message shape drops only fields old rules reject', () {
    final full = messageDocShape(
        senderId: 'a', type: 'text', text: 'hello', clientId: '1',
        chatId: 'a_b', receiverId: 'b');
    final legacy = legacyMessageDocShape(full);
    for (final k in [
      'chatId', 'receiverId', 'status', 'isEdited',
      'isDeletedForEveryone', 'audioUrl', 'duration', 'mediaData',
    ]) {
      expect(legacy.containsKey(k), isFalse, reason: k);
    }
    expect(legacy['senderId'], 'a');
    expect(legacy['text'], 'hello');
    expect(legacy['deliveredTo'], isEmpty);
    expect(legacy['readBy'], isEmpty);
  });

  test('minimal voice shape keeps playable mediaUrl data URI', () {
    final full = messageDocShape(
        senderId: 'a', type: 'voice', clientId: '2',
        mediaUrl: 'data:audio/mp4;base64,AA==', durationMs: 3000)
      ..['mediaData'] = 'data:audio/mp4;base64,AA==';
    final minimal = minimalMessageDocShape(full);
    expect(minimal['mediaUrl'], 'data:audio/mp4;base64,AA==');
    expect(minimal['durationMs'], 3000);
    expect(minimal.containsKey('mediaData'), isFalse);
    expect(minimal.containsKey('chatId'), isFalse);
  });
}
