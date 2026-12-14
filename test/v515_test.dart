import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hunar_near_me/core/demo/demo_store.dart';
import 'package:hunar_near_me/features/home/home_screens.dart';
import 'package:hunar_near_me/features/home/map_search_screen.dart';
import 'package:hunar_near_me/features/journey/journey_screens.dart';
import 'package:hunar_near_me/features/profile/profile_extras.dart';

void _phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await DemoStore.instance.resetForTest();
    await LocalProfile.instance.resetForTest();
  });

  group('workers visible in any city (v5.1.5)', () {
    test('demo workers relocate near Islamabad centre', () {
      final near = demoWorkersNear(33.6844, 73.0479); // Islamabad
      expect(near.length, demoWorkers.length);
      for (final w in near) {
        expect((w.lat - 33.6844).abs(), lessThan(0.1));
        expect((w.lng - 73.0479).abs(), lessThan(0.1));
        expect(w.isDemo, isTrue);
      }
      // Near Lahore the original seeds stay.
      final lahore = demoWorkersNear(31.4697, 74.2728);
      expect(lahore.first.areaLabel, contains('Lahore'));
    });

    test('category filter is honest (no empty->all fallback)', () {
      expect(DemoStore.instance.workersFor('Electrician').length, 2);
      expect(DemoStore.instance.workersFor('All').length, demoWorkers.length);
      expect(DemoStore.instance.workersFor('NoSuchTrade'), isEmpty);
    });

    testWidgets('home shows demo workers with no backend', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: HomeScreen())));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(find.text('Top rated near you'), findsOneWidget);
      expect(find.text('Bilal Hussain'), findsOneWidget);
      expect(find.text('Demo'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('home request card opens the request flow', (tester) async {
      _phoneSize(tester);
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, __) => const HomeScreen()),
        GoRoute(
            path: '/request/new',
            builder: (_, __) =>
                const Scaffold(body: Center(child: Text('New request form')))),
      ]);
      await tester.pumpWidget(
          ProviderScope(child: MaterialApp.router(routerConfig: router)));
      await tester.pump();
      await tester.tap(find.text('Post a request and get offers'));
      await tester.pumpAndSettle();
      expect(find.text('New request form'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('map pins + sheet workers near centre, chat in card',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(
            home: MapSearchScreen(showTiles: false, debugWorkers: [])),
      ));
      await tester.pump();
      expect(find.textContaining('Rs. 500'), findsWidgets);
      expect(find.textContaining('Nearby workers'), findsOneWidget);
      expect(find.byIcon(Icons.people_outline), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('back navigation (v5.1.5)', () {
    testWidgets('chat thread has visible back button that pops',
        (tester) async {
      _phoneSize(tester);
      final router = GoRouter(routes: [
        GoRoute(
            path: '/',
            builder: (_, __) => Scaffold(
                  body: Center(
                    child: Builder(
                      builder: (context) => FilledButton(
                        onPressed: () => context.push('/chat/demo_chat_bilal'),
                        child: const Text('Open chat'),
                      ),
                    ),
                  ),
                )),
        GoRoute(
            path: '/chat/:id',
            builder: (_, s) => ChatRoomScreen(chatId: s.pathParameters['id']!)),
        GoRoute(path: '/chats', builder: (_, __) => const ChatInboxScreen()),
      ]);
      await tester.pumpWidget(
          ProviderScope(child: MaterialApp.router(routerConfig: router)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open chat'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatRoomScreen), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(find.text('Open chat'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('worker profile Chat opens thread, back returns',
        (tester) async {
      _phoneSize(tester);
      final router = GoRouter(routes: [
        GoRoute(
            path: '/',
            builder: (_, __) =>
                const WorkerProfileScreen(workerId: 'demo_w_bilal')),
        GoRoute(
            path: '/chat/:id',
            builder: (_, s) => ChatRoomScreen(chatId: s.pathParameters['id']!)),
        GoRoute(path: '/chats', builder: (_, __) => const ChatInboxScreen()),
        GoRoute(path: '/home', builder: (_, __) => const HomeScreen()),
        GoRoute(
            path: '/request/new',
            builder: (_, __) => const Scaffold(body: Text('Request'))),
      ]);
      await tester.pumpWidget(
          ProviderScope(child: MaterialApp.router(routerConfig: router)));
      await tester.pumpAndSettle();
      expect(find.text('Bilal Hussain'), findsWidgets);
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatRoomScreen), findsOneWidget);
      // Send a message; demo worker auto-replies.
      await tester.enterText(find.byType(TextField).last, 'Hello, I need help');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      expect(find.text('Hello, I need help'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1600));
      expect(find.textContaining('Demo reply'), findsWidgets);
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(find.byType(WorkerProfileScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('profile photo/edit/favourites/settings (v5.1.5)', () {
    testWidgets('edit profile saves name, bio, city and photo locally',
        (tester) async {
      _phoneSize(tester);
      // 1x1 transparent PNG.
      LocalProfile.instance.photoBase64 = base64Encode(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII='));
      await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: EditProfileScreen())));
      await tester.pumpAndSettle();
      expect(find.text('Add profile photo'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, 'Your name'), 'Muhammad Yasir');
      await tester.enterText(
          find.widgetWithText(
              TextField, 'For example: Looking for skilled help at home'),
          'BSSE student');
      await tester.enterText(
          find.widgetWithText(TextField, 'For example: Islamabad'),
          'Islamabad');
      await tester.tap(find.text('Save profile'));
      await tester.pumpAndSettle();
      expect(LocalProfile.instance.name, 'Muhammad Yasir');
      expect(LocalProfile.instance.city, 'Islamabad');
      expect(LocalProfile.instance.photoBytes, isNotNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('hunar_local_profile_v1'),
          contains('Muhammad Yasir'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('favourite toggle + favourites list', (tester) async {
      _phoneSize(tester);
      await LocalProfile.instance.toggleFavourite('demo_w_bilal');
      expect(LocalProfile.instance.isFavourite('demo_w_bilal'), isTrue);
      await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: FavouritesScreen())));
      await tester.pumpAndSettle();
      expect(find.text('Bilal Hussain'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
      await LocalProfile.instance.toggleFavourite('demo_w_bilal');
      await tester.pump();
      expect(find.textContaining('No favourite workers yet'), findsOneWidget);
    });

    testWidgets('saved addresses add + settings language/version',
        (tester) async {
      _phoneSize(tester);
      LocalProfile.instance.addresses
          .add({'label': 'Home', 'address': 'I-14, Islamabad'});
      await LocalProfile.instance.save();
      await tester.pumpWidget(const ProviderScope(
          child: MaterialApp(home: SavedAddressesScreen())));
      await tester.pumpAndSettle();
      expect(find.text('I-14, Islamabad'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);

      await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: SettingsScreen())));
      await tester.pumpAndSettle();
      // English only: language row is display-only, no Urdu option.
      expect(find.text('Language'), findsOneWidget);
      expect(find.text('English'), findsOneWidget);
      await tester.scrollUntilVisible(
          find.textContaining('Version 5.1.11'), 120);
      expect(find.textContaining('Version 5.1.11'), findsOneWidget);
      expect(LocalProfile.instance.language, 'en');
      expect(tester.takeException(), isNull);
    });
  });

  group('customer loop demo (v5.1.5)', () {
    test('request offers accept -> booking -> complete', () {
      final store = DemoStore.instance;
      final offer = store.offers().first;
      final booking = store.acceptOffer(offer);
      store.setBookingStatus(booking.id, 'completed');
      expect(store.bookingById(booking.id)?.status, 'completed');
      expect(store.requests().first.offerCount, 3);
    });

    test('every demo worker gets own chat thread, category offers match', () {
      final store = DemoStore.instance;
      final id = store.chatIdForWorker('demo_w_ahmed', 'Ahmed Raza',
          service: 'Electrician');
      expect(id, isNot('demo_chat_bilal'));
      expect(store.chatById(id)?.otherName, 'Ahmed Raza');
      final plumber = store.offers(category: 'Plumber');
      expect(plumber.every((o) => o.category == 'Plumber'), isTrue);
      store.addUserRequest(
          category: 'Plumber', description: 'Leakage', price: 800);
      expect(store.requests().first.category, 'Plumber');
      store.addReview('demo_booking_x', 5, 'Great work');
      expect(store.reviews.length, 1);
    });

    testWidgets('offers screen shows demo offers, chat button present',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(const ProviderScope(
          child: MaterialApp(home: OffersScreen(requestId: 'demo_request_1'))));
      await tester.pumpAndSettle();
      expect(find.text('Bilal Hussain'), findsWidgets);
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('goldens 360x740 (v5.1.5)', () {
    testWidgets('worker card highlights rating and availability',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: IntrinsicHeight(child: WorkerCard(w: demoWorkers.first)),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('4.9'), findsOneWidget);
      expect(find.text('Available now'), findsOneWidget);
      expect(find.textContaining('Rs. 500'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(find.byType(WorkerCard),
          matchesGoldenFile('goldens/v515_worker_card_360.png'));
    });

    testWidgets('home with workers', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: HomeScreen())));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await expectLater(find.byType(HomeScreen),
          matchesGoldenFile('goldens/v515_home_360.png'));
    });
    testWidgets('map with pins', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(
            home: MapSearchScreen(showTiles: false, debugWorkers: [])),
      ));
      await tester.pump();
      await expectLater(find.byType(MapSearchScreen),
          matchesGoldenFile('goldens/v515_map_360.png'));
    });
    testWidgets('worker profile', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(const ProviderScope(
          child: MaterialApp(
              home: WorkerProfileScreen(workerId: 'demo_w_bilal'))));
      await tester.pumpAndSettle();
      await expectLater(find.byType(WorkerProfileScreen),
          matchesGoldenFile('goldens/v515_worker_profile_360.png'));
    });
    testWidgets('chat thread with back button', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(const ProviderScope(
          child: MaterialApp(home: ChatRoomScreen(chatId: 'demo_chat_bilal'))));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ChatRoomScreen),
          matchesGoldenFile('goldens/v515_chat_360.png'));
    });
    testWidgets('edit profile', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: EditProfileScreen())));
      await tester.pumpAndSettle();
      await expectLater(find.byType(EditProfileScreen),
          matchesGoldenFile('goldens/v515_edit_profile_360.png'));
    });
  });
}
