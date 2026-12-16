import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hunar_near_me/features/chat/chat_models.dart';

void main() {
  test('legacy message shape keeps text, ticks lists and media URI', () {
    final full = messageDocShape(
      senderId: 'a', type: 'voice', clientId: '1',
      mediaUrl: 'data:audio/webm;base64,AAAA', durationMs: 3000);
    full['mediaData'] = 'data:audio/webm;base64,AAAA';
    final legacy = legacyMessageDocShape(full);
    expect(legacy['mediaUrl'], startsWith('data:audio'));
    expect(legacy.containsKey('mediaData'), isFalse);
    expect(legacy.containsKey('chatId'), isFalse);
    expect(legacy['deliveredTo'], isEmpty);
    expect(legacy['readBy'], isEmpty);
  });
  test('web-safe media paths in chat screen source', () {
    final src = File('lib/features/chat/chat_screens.dart').readAsStringSync();
    expect(src, contains('picked.readAsBytes()'));
    expect(src, contains('withData: true'));
    expect(src, contains('XFile(path).readAsBytes()'));
    expect(src, contains('AudioEncoder.opus'));
    expect(src, contains('legacyMessageDocShape(fullShape),\n      minimalMessageDocShape'));
    expect(src, isNot(contains('_queueMedia(File(picked.path)')));
  });
}
