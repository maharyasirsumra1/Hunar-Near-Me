import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hunar_near_me/core/demo/demo_store.dart';
import 'package:hunar_near_me/features/chat/chat_models.dart';
import 'package:hunar_near_me/features/chat/chat_screens.dart';
import 'package:hunar_near_me/features/journey/journey_screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await DemoStore.instance.resetForTest();
  });

  group('chat room identity (FR-CHAT-01)', () {
    test('deterministic id is same from both sides, no duplicates', () {
      expect(chatIdForPair('cust1', 'work9'), 'cust1_work9');
      expect(chatIdForPair('work9', 'cust1'), 'cust1_work9');
    });

    test('chat doc shape matches rules contract', () {
      final d = chatDocShape(
          me: 'work9', otherUid: 'cust1', otherName: 'Ali', bookingId: 'b1');
      expect(d['participants'], ['cust1', 'work9']);
      expect(d['participantIds'], ['cust1', 'work9']);
      expect(d['customerId'], 'work9');
      expect(d['workerId'], 'cust1');
      expect(d['bookingId'], 'b1');
      for (final k in [
        'participantNames',
        'participantPhotos',
        'lastMessage',
        'lastSenderId',
        'unreadCounts',
        'typing',
        'pinnedBy',
        'mutedBy',
        'archivedBy',
        'blockedBy',
      ]) {
        expect(d.containsKey(k), isTrue, reason: k);
      }
    });

    test('message shape: types, reply, media, caps text at 4000', () {
      final m = messageDocShape(
          senderId: 'u1',
          type: 'image',
          text: 'x' * 5000,
          mediaUrl: 'https://x/y.jpg',
          replyToId: 'm0',
          replyToText: 'hello',
          clientId: 'c1');
      expect((m['text'] as String).length, 4000);
      expect(m['type'], 'image');
      expect(m['replyToText'], 'hello');
      expect(m['deletedForEveryone'], isFalse);
      expect(m['reactions'], isEmpty);
    });
  });

  group('ticks and windows (FR-CHAT-02/05/13)', () {
    test('queued -> sent -> delivered -> read', () {
      expect(
          tickStateFor(
              hasServerTimestamp: false,
              deliveredTo: const [],
              readBy: const [],
              otherUid: 'b'),
          TickState.queued);
      expect(
          tickStateFor(
              hasServerTimestamp: true,
              deliveredTo: const [],
              readBy: const [],
              otherUid: 'b'),
          TickState.sent);
      expect(
          tickStateFor(
              hasServerTimestamp: true,
              deliveredTo: const ['b'],
              readBy: const [],
              otherUid: 'b'),
          TickState.delivered);
      expect(
          tickStateFor(
              hasServerTimestamp: true,
              deliveredTo: const ['b'],
              readBy: const ['b'],
              otherUid: 'b'),
          TickState.read);
    });

    test('delete-for-everyone 60 min, edit 5 min', () {
      final t = DateTime(2026, 12, 13, 10);
      expect(
          canDeleteForEveryone(t, t.add(const Duration(minutes: 59))), isTrue);
      expect(
          canDeleteForEveryone(t, t.add(const Duration(minutes: 61))), isFalse);
      expect(canEditMessage(t, t.add(const Duration(minutes: 4))), isTrue);
      expect(canEditMessage(t, t.add(const Duration(minutes: 6))), isFalse);
    });

    test('media limits per FR-CHAT-06', () {
      expect(mediaLimitBytes('image'), 10 * 1024 * 1024);
      expect(mediaLimitBytes('video'), 50 * 1024 * 1024);
      expect(mediaLimitBytes('document'), 25 * 1024 * 1024);
    });

    test('specific English errors, no raw code', () {
      final e = chatErrorMessage(
          Exception('[cloud_firestore/permission-denied] denied'));
      expect(e, isNot(contains('Code:')));
      expect(e, contains('Firestore rules'));
      expect(
          chatErrorMessage(Exception('unavailable')), contains('No internet'));
    });

    test('previews label media', () {
      expect(messagePreview({'type': 'image'}), contains('Photo'));
      expect(messagePreview({'type': 'voice'}), contains('Voice'));
      expect(messagePreview({'type': 'text', 'text': 'hello'}), 'hello');
      expect(messagePreview({'type': 'text', 'deletedForEveryone': true}),
          contains('delete'));
    });
  });

  group('demo thread actions', () {
    test('send + reply + react + star + delete persist in store', () async {
      final store = DemoStore.instance;
      store.sendDemoMessage('demo_chat_bilal', 'The fan needs repairing',
          replyToText: 'Hello');
      final chat = store.chatById('demo_chat_bilal')!;
      final mine = chat.messages.last;
      expect(mine.text, 'The fan needs repairing');
      expect(mine.replyToText, 'Hello');
      store.mutateDemoMessage('demo_chat_bilal', mine, (d) {
        d.reactions['me'] = '❤️';
        d.starred = true;
      });
      expect(store.chatById('demo_chat_bilal')!.messages.last.starred, isTrue);
      store.mutateDemoMessage(
          'demo_chat_bilal', mine, (d) => d.deletedForEveryone = true);
      expect(
          store.chatById('demo_chat_bilal')!.messages.last.deletedForEveryone,
          isTrue);
    });

    test('pin/mute/archive/block/unread', () {
      final store = DemoStore.instance;
      expect(store.demoUnread('demo_chat_nadeem'), greaterThan(0));
      store.markDemoChatRead('demo_chat_nadeem');
      expect(store.demoUnread('demo_chat_nadeem'), 0);
      store.togglePinChat('demo_chat_bilal');
      store.toggleMuteChat('demo_chat_bilal');
      store.toggleArchiveChat('demo_chat_sana');
      store.toggleBlockChat('demo_chat_sana');
      expect(store.isPinnedChat('demo_chat_bilal'), isTrue);
      expect(store.isMutedChat('demo_chat_bilal'), isTrue);
      expect(store.isArchivedChat('demo_chat_sana'), isTrue);
      expect(store.isBlockedChat('demo_chat_sana'), isTrue);
    });
  });

  Future<void> pumpAt(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: child));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('360x740 chat inbox renders, no overflow', (tester) async {
    await pumpAt(tester, const ChatInboxScreen());
    expect(find.text('Chats'), findsWidgets);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(ChatInboxScreen),
        matchesGoldenFile('goldens/chat_inbox_360.png'));
  });

  testWidgets('360x740 demo chat thread: send message, auto-reply arrives',
      (tester) async {
    await pumpAt(tester, const ChatRoomScreen(chatId: 'demo_chat_bilal'));
    expect(find.text('Bilal Hussain'), findsWidgets);
    await tester.enterText(
        find.byType(TextField).last, 'Can you come tomorrow?');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Can you come tomorrow?'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1800));
    expect(find.textContaining('Demo reply'), findsWidgets);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(ChatRoomScreen),
        matchesGoldenFile('goldens/chat_thread_360.png'));
  });

  testWidgets('tap Chat on worker profile opens a working thread',
      (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final router = GoRouter(routes: [
      GoRoute(
          path: '/',
          builder: (_, __) =>
              const WorkerProfileScreen(workerId: 'demo_w_bilal')),
      GoRoute(
          path: '/chat/:id',
          builder: (_, s) => ChatRoomScreen(chatId: s.pathParameters['id']!)),
      GoRoute(path: '/request/new', builder: (_, __) => const Scaffold()),
    ]);
    await tester.pumpWidget(
        ProviderScope(child: MaterialApp.router(routerConfig: router)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byIcon(Icons.chat_bubble_outline));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byType(ChatRoomScreen), findsOneWidget);
    expect(find.text('Bilal Hussain'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long-press message opens actions with react/reply/delete',
      (tester) async {
    await pumpAt(tester, const ChatRoomScreen(chatId: 'demo_chat_bilal'));
    await tester.longPress(find.textContaining('electrician').first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Delete for me'), findsOneWidget);
    expect(find.text('❤️'), findsOneWidget);
  });
}
