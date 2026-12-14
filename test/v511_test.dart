import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hunar_near_me/core/demo/demo_store.dart';
import 'package:hunar_near_me/core/location/place_suggestions.dart';
import 'package:hunar_near_me/core/location/suggestion_dropdown.dart';
import 'package:hunar_near_me/features/home/map_search_screen.dart';
import 'package:hunar_near_me/features/journey/journey_screens.dart';

void _phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

const _nominatimJson = '''
[{"name":"Johar Town","display_name":"Johar Town, Lahore, Punjab, Pakistan",
"lat":"31.4697","lon":"74.2728","type":"suburb","class":"place",
"address":{"suburb":"Johar Town","city":"Lahore","state":"Punjab"}},
{"name":"Johar Town Block H","display_name":"Johar Town Block H, Lahore, Punjab, Pakistan",
"lat":"31.4650","lon":"74.2850","type":"neighbourhood","class":"place",
"address":{"city":"Lahore"}}]
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await DemoStore.instance.resetForTest();
  });

  group('DemoStore persistence', () {
    test('accepting a demo offer creates a persisted booking', () async {
      final store = DemoStore.instance;
      final offer = store.offers().first;
      final booking = store.acceptOffer(offer);
      expect(booking.workerName, offer.workerName);
      expect(store.bookingById(booking.id), isNotNull);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('hunar_demo_state_v1');
      expect(raw, isNotNull);
      expect(raw, contains(booking.id));
      // Counter persists too.
      store.counterOffer(store.offers().last, 400);
      final reloaded = store.offers().last;
      expect(reloaded.status, 'countered');
      expect(reloaded.counterPrice, 400);
    });
  });

  group('Place suggestions service', () {
    test('Pakistan-biased URI, parsing, distance and cache', () async {
      var calls = 0;
      final service = PlaceSuggestionService(fetcher: (uri) async {
        calls++;
        if (uri.host.contains('photon')) return '{"features":[]}';
        // v5.1.12: worldwide search, no country filter, centre bias only.
        expect(uri.queryParameters.containsKey('countrycodes'), isFalse);
        expect(uri.queryParameters['addressdetails'], '1');
        expect(uri.queryParameters['dedupe'], '1');
        expect(uri.queryParameters['limit'], '10');
        expect(uri.queryParameters['viewbox'], isNotNull);
        return _nominatimJson;
      });
      const centre = LatLng(31.4697, 74.2728);
      final first = await service.search('johar', centre);
      expect(first.first.name, contains('Johar Town'));
      expect(first.first.address, contains('Lahore'));
      expect(first.first.distanceKm, lessThan(0.1));
      final callsAfterFirst = calls;
      final second = await service.search('johar', centre);
      expect(second.length, first.length);
      expect(calls, callsAfterFirst, reason: 'repeat query served from cache');
      final localOnly = await service.search('jo', centre);
      expect(localOnly, isNotEmpty,
          reason: '2 chars: instant local dataset, no API call');
      expect(calls, callsAfterFirst);
    });

    test('debouncer drops stale tasks, only latest runs', () async {
      final debouncer =
          SuggestionDebouncer(delay: const Duration(milliseconds: 30));
      final ran = <int>[];
      debouncer.run((gen) async => ran.add(1));
      debouncer.run((gen) async => ran.add(2));
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(ran, [2]);
    });
  });

  testWidgets('Suggestion dropdown: typing shows rows, tap selects place',
      (tester) async {
    _phoneSize(tester);
    PlaceSuggestion? picked;
    final service =
        PlaceSuggestionService(fetcher: (uri) async => uri.host.contains('photon') ? '{"features":[]}' : _nominatimJson);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SuggestionDropdown(
          query: 'johar',
          centre: const LatLng(31.4697, 74.2728),
          service: service,
          onPlace: (p) => picked = p,
          onCurrentLocation: () {},
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.textContaining('Johar Town'), findsWidgets);
    expect(find.textContaining('Lahore'), findsWidgets);
    await tester.tap(find.textContaining('Johar Town').first);
    expect(picked?.name, contains('Johar Town'));
    // Exact selected coordinates preserved (no city-centre snapping).
    expect(picked?.point.latitude, closeTo(31.4697, 0.001));
    expect(picked?.point.longitude, closeTo(74.2728, 0.001));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Suggestion dropdown: service rows + no-results row',
      (tester) async {
    _phoneSize(tester);
    String? servicePicked;
    final service = PlaceSuggestionService(fetcher: (uri) async => uri.host.contains('photon') ? '{"features":[]}' : '[]');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SuggestionDropdown(
          query: 'electrician',
          centre: const LatLng(31.4697, 74.2728),
          service: service,
          onPlace: (_) {},
          onCurrentLocation: () {},
          onService: (s) => servicePicked = s,
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.text('Electrician'), findsOneWidget);
    expect(find.textContaining('No place found'), findsOneWidget);
    await tester.tap(find.text('Electrician'));
    expect(servicePicked, 'Electrician');
  });

  testWidgets(
      'Suggestion dropdown: empty query shows current location, '
      'recents and popular areas', (tester) async {
    _phoneSize(tester);
    await RecentPlaces.add(const PlaceSuggestion(
        name: 'Gulberg',
        address: 'Gulberg, Lahore',
        point: LatLng(31.5204, 74.3587)));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SuggestionDropdown(
          query: '',
          centre: const LatLng(31.4697, 74.2728),
          onPlace: (_) {},
          onCurrentLocation: () {},
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('Use my current location'), findsOneWidget);
    expect(find.text('Gulberg'), findsWidgets);
    expect(find.text('Johar Town, Lahore'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Offers screen: backend unavailable -> labelled demo offers, '
      'accept creates booking', (tester) async {
    _phoneSize(tester);
    final router = GoRouter(routes: [
      GoRoute(
          path: '/',
          builder: (_, __) => const OffersScreen(requestId: 'real_req_1')),
      GoRoute(
          path: '/booking/:id',
          builder: (_, s) =>
              Scaffold(body: Text('Booking ${s.pathParameters['id']}'))),
      GoRoute(
          path: '/chat/:id',
          builder: (_, __) => const Scaffold(body: Text('Chat'))),
    ]);
    await tester.pumpWidget(
        ProviderScope(child: MaterialApp.router(routerConfig: router)));
    await tester.pump();
    expect(find.textContaining('Demo mode'), findsOneWidget);
    expect(find.text('Bilal Hussain'), findsOneWidget);
    expect(find.text('Accept'), findsWidgets);
    await tester.tap(find.text('Accept').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Booking demo_booking_'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Chats: empty/error path shows demo chats, thread send + reply',
      (tester) async {
    _phoneSize(tester);
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const ChatInboxScreen()),
      GoRoute(
          path: '/chat/:id',
          builder: (_, s) => ChatRoomScreen(chatId: s.pathParameters['id']!)),
      GoRoute(
          path: '/search',
          builder: (_, __) => const Scaffold(body: Text('Search'))),
      GoRoute(
          path: '/login',
          builder: (_, __) => const Scaffold(body: Text('Login'))),
    ]);
    await tester.pumpWidget(
        ProviderScope(child: MaterialApp.router(routerConfig: router)));
    await tester.pump();
    // Backend unavailable in test: labelled demo chats show directly
    // (signed-out real app offers the demo preview button first).
    if (find.text('View demo chats').evaluate().isNotEmpty) {
      await tester.tap(find.text('View demo chats'));
      await tester.pump();
    }
    expect(find.text('Bilal Hussain'), findsOneWidget);
    await tester.tap(find.text('Bilal Hussain'));
    await tester.pumpAndSettle();
    expect(find.textContaining('I am Bilal'), findsOneWidget);
    await tester.enterText(
        find.byType(TextField).last, 'Can you come tomorrow?');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    expect(find.text('Can you come tomorrow?'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1400));
    expect(find.textContaining('Demo reply'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Map screen at 360x740: search pill, chips, pins, sheet, '
      'demo fallback when no real workers', (tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(
          home: MapSearchScreen(showTiles: false, debugWorkers: [])),
    ));
    await tester.pump();
    expect(find.text('Search here — area or service'), findsOneWidget);
    expect(find.text('Set home'), findsOneWidget);
    expect(find.text('Electrician'), findsWidgets);
    expect(find.textContaining('Nearby workers'), findsOneWidget);
    expect(find.text('Demo'), findsWidgets);
    // Price/rating pins render on the map.
    expect(find.textContaining('Rs. 500'), findsWidgets);
    expect(find.byIcon(Icons.layers_outlined), findsOneWidget);
    expect(find.byIcon(Icons.explore_outlined), findsOneWidget);
    expect(find.byIcon(Icons.directions), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Golden: map screen 360x740', (tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(
          home: MapSearchScreen(showTiles: false, debugWorkers: [])),
    ));
    await tester.pump();
    await expectLater(find.byType(MapSearchScreen),
        matchesGoldenFile('goldens/v511_map_360.png'));
  });

  testWidgets('Golden: offers demo fallback 360x740', (tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: OffersScreen(requestId: 'demo_request_1')),
    ));
    await tester.pump();
    await expectLater(find.byType(OffersScreen),
        matchesGoldenFile('goldens/v511_offers_360.png'));
  });

  testWidgets('Golden: chats demo fallback 360x740', (tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: ChatRoomScreen(chatId: 'demo_chat_bilal')),
    ));
    await tester.pump();
    await expectLater(find.byType(ChatRoomScreen),
        matchesGoldenFile('goldens/v511_chat_360.png'));
  });

  test('demo seed workers cover categories with Lahore coordinates', () {
    expect(demoWorkers.length, greaterThanOrEqualTo(12));
    expect(demoWorkers.every((w) => w.isDemo), isTrue);
    expect(
        demoWorkers.map((w) => w.service).toSet(),
        containsAll(
            ['Electrician', 'Plumber', 'AC Repair', 'Mechanic', 'Tutor']));
    final encoded = jsonEncode(demoWorkers.first.id);
    expect(encoded, contains('demo_'));
  });
}
