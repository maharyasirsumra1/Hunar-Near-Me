import 'package:flutter_test/flutter_test.dart';
import 'package:hunar_near_me/features/chat/chat_models.dart';
import 'package:hunar_near_me/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  test('edit window 15m, delete 60m, ticks', () {
    final t = DateTime(2026);
    expect(canEditMessage(t, t.add(const Duration(minutes: 14))), isTrue);
    expect(canEditMessage(t, t.add(const Duration(minutes: 16))), isFalse);
    expect(canDeleteForEveryone(t, t.add(const Duration(minutes: 59))), isTrue);
    expect(tickStateFor(hasServerTimestamp: true, deliveredTo: ['b'], readBy: [], otherUid: 'b'), TickState.delivered);
    expect(tickStateFor(hasServerTimestamp: true, deliveredTo: ['b'], readBy: ['b'], otherUid: 'b'), TickState.read);
  });
  test('message model spec fields', () {
    final m = messageDocShape(senderId: 'a', receiverId: 'b', chatId: 'a_b', type: 'voice', mediaUrl: 'data:audio/mp4;base64,AA==', durationMs: 3000, clientId: '1');
    expect(m['chatId'], 'a_b'); expect(m['receiverId'], 'b');
    expect(m['audioUrl'], isNotNull); expect(m['duration'], 3);
    expect(m['status'], 'sent'); expect(m['isEdited'], false);
  });
  testWidgets('splash shows logo loading', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: SplashScreen())));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Skilled help near you'), findsOneWidget);
  });
}
