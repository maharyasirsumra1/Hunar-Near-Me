// v5.1.8 workstream A: real data primary, demo only as a separated
// labelled section below the real empty/offline state, and an honest
// live-connection indicator.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hunar_near_me/core/data/providers.dart';
import 'package:hunar_near_me/core/models/models.dart';
import 'package:hunar_near_me/core/widgets/connection_status.dart';
import 'package:hunar_near_me/features/home/home_screens.dart';
import 'package:hunar_near_me/features/home/map_search_screen.dart';
import 'package:hunar_near_me/features/profile/profile_extras.dart';

void _phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Worker _real({
  String id = 'real_1',
  String name = 'Real Worker',
  String service = 'Electrician',
  bool available = true,
  double rating = 4.5,
  double lat = 31.4697,
  double lng = 74.2728,
  double radiusKm = 10,
}) =>
    Worker(
      id: id,
      name: name,
      service: service,
      areaLabel: 'Johar Town, Lahore',
      rating: rating,
      reviewCount: 12,
      baseFee: 600,
      lat: lat,
      lng: lng,
      radiusKm: radiusKm,
      available: available,
      verified: true,
    );

Widget _home({
  required List<Worker> workers,
  required ConnectionStatus connection,
  List<String> categories = const [],
  Object? workersError,
}) =>
    ProviderScope(
      overrides: [
        workersProvider.overrideWith((ref, category) => workersError != null
            ? Stream<List<Worker>>.error(workersError)
            : Stream.value(workers)),
        connectionStatusProvider.overrideWith((ref) => connection),
        categoriesProvider.overrideWith((ref) => Stream.value(categories)),
      ],
      child: const MaterialApp(home: HomeScreen()),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('connection probe (v5.1.8)', () {
    test('server answer means connected, with sign-in state kept', () async {
      final s = await probeConnection(signedIn: true, ping: () async {});
      expect(s.isConnected, isTrue);
      expect(s.headline, 'Connected to live server');
      expect(s.signedIn, isTrue);
    });

    test('timeout and unavailable mean offline, with the code kept', () async {
      final t = await probeConnection(
          signedIn: true, ping: () => throw TimeoutException('slow'));
      expect(t.isConnected, isFalse);
      expect(t.headline, 'Offline — showing demo');
      expect(t.detail, 'timeout');

      final u = await probeConnection(
          signedIn: false,
          ping: () => throw FirebaseException(
              plugin: 'cloud_firestore', code: 'unavailable'));
      expect(u.isConnected, isFalse);
      expect(u.detail, 'unavailable');
    });

    test('permission answer still proves the server responded', () async {
      final s = await probeConnection(
          signedIn: true,
          ping: () => throw FirebaseException(
              plugin: 'cloud_firestore', code: 'permission-denied'));
      expect(s.isConnected, isTrue);
      expect(s.detail, contains('permission-denied'));
    });

    test('Firebase never started is offline, never connected', () async {
      final s = await probeConnection(signedIn: false, ping: null);
      expect(s.isConnected, isFalse);
    });
  });

  group('worker filtering (v5.1.8)', () {
    test('approved but busy workers stay listed, available first', () {
      final list = filterWorkers(
        [
          _real(id: 'busy', name: 'Busy One', available: false, rating: 5),
          _real(id: 'free', name: 'Free One', available: true, rating: 4),
        ],
        category: 'All',
      );
      expect(list.map((w) => w.id), ['free', 'busy']);
    });

    test('category match ignores case and spaces', () {
      final list = filterWorkers([_real(service: ' electrician ')],
          category: 'Electrician');
      expect(list, hasLength(1));
    });

    test('workers outside their service radius are excluded', () {
      final list = filterWorkers(
        [_real(lat: 33.6844, lng: 73.0479, radiusKm: 5)],
        category: 'All',
        loc: const LocationPoint(lat: 31.4697, lng: 74.2728),
      );
      expect(list, isEmpty);
    });
  });

  group('connection indicator (v5.1.8)', () {
    testWidgets('connected state', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          connectionStatusProvider.overrideWith(
              (ref) => const ConnectionStatus.connected(signedIn: true)),
        ],
        child: const MaterialApp(home: Scaffold(body: ConnectionStatusCard())),
      ));
      await tester.pump();
      expect(find.text('Connected to live server'), findsOneWidget);
      expect(find.textContaining('come from the server'), findsOneWidget);
      expect(find.text('Offline — showing demo'), findsNothing);
    });

    testWidgets('offline state with reason', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          connectionStatusProvider.overrideWith((ref) =>
              const ConnectionStatus.offline(
                  signedIn: true, detail: 'timeout')),
        ],
        child: const MaterialApp(home: Scaffold(body: ConnectionStatusCard())),
      ));
      await tester.pump();
      expect(find.text('Offline — showing demo'), findsOneWidget);
      expect(find.text('timeout'), findsOneWidget);
    });

    testWidgets('settings shows the connection indicator', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          connectionStatusProvider.overrideWith(
              (ref) => const ConnectionStatus.connected(signedIn: true)),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ));
      await tester.pump();
      expect(find.text('Connected to live server'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('home real vs demo presentation (v5.1.8)', () {
    testWidgets('live but empty: real empty state first, demo below',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(_home(
        workers: const [],
        connection: const ConnectionStatus.connected(signedIn: true),
        categories: const ['Solar Panel', 'Electrician'],
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // Live categories from Firestore, not only the bundled list.
      expect(find.text('Solar Panel'), findsOneWidget);
      expect(find.text('No live workers yet'), findsOneWidget);
      expect(
          find.textContaining('connected to the live server'), findsOneWidget);
      expect(find.text('Post a request'), findsOneWidget);
      expect(find.text('Become a worker'), findsOneWidget);
      // The old misleading banner must not claim the server is unconfigured.
      expect(
          find.textContaining('until server setup is complete'), findsNothing);
      final emptyTop = tester.getTopLeft(find.text('No live workers yet')).dy;
      await tester.scrollUntilVisible(find.text('Demo workers'), 220,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      expect(find.text('Demo workers'), findsOneWidget);
      expect(find.text('Demo'), findsWidgets);
      expect(find.text('Bilal Hussain'), findsOneWidget);
      expect(emptyTop, lessThan(740));
      expect(tester.takeException(), isNull);
    });

    testWidgets('offline: offline state first, demo below', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(_home(
        workers: const [],
        connection:
            const ConnectionStatus.offline(signedIn: true, detail: 'timeout'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Live workers could not be loaded'), findsOneWidget);
      expect(find.textContaining('Could not reach the server'), findsOneWidget);
      expect(find.text('No live workers yet'), findsNothing);
      await tester.scrollUntilVisible(find.text('Demo workers'), 220,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      expect(find.text('Demo workers'), findsOneWidget);
      expect(find.text('Bilal Hussain'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('query error: named code, demo below, never mixed',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(_home(
        workers: const [],
        connection: const ConnectionStatus.connected(signedIn: true),
        workersError: FirebaseException(
            plugin: 'cloud_firestore', code: 'permission-denied'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Live workers could not be loaded'), findsOneWidget);
      expect(find.textContaining('do not have access'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Demo workers'), 220,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      expect(find.text('Demo workers'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('real workers: real only, busy worker visible, no demo',
        (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(_home(
        workers: [_real(name: 'Real Busy Worker', available: false)],
        connection: const ConnectionStatus.connected(signedIn: true),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.scrollUntilVisible(find.text('Real Busy Worker'), 220,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      expect(find.text('Real Busy Worker'), findsOneWidget);
      expect(find.text('Busy'), findsOneWidget);
      expect(find.text('Demo workers'), findsNothing);
      expect(find.text('Demo'), findsNothing);
      expect(find.text('No live workers yet'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('map real vs demo presentation (v5.1.8)', () {
    testWidgets('real workers on map: no demo anywhere', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          connectionStatusProvider.overrideWith(
              (ref) => const ConnectionStatus.connected(signedIn: true)),
        ],
        child: MaterialApp(
            home: MapSearchScreen(showTiles: false, debugWorkers: [_real()])),
      ));
      await tester.pump();
      expect(find.text('Real Worker'), findsOneWidget);
      expect(find.text('Demo'), findsNothing);
      expect(find.text('Demo workers'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'zero real workers: empty state above demo section, '
        'demo chat labelled', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          connectionStatusProvider.overrideWith(
              (ref) => const ConnectionStatus.connected(signedIn: true)),
        ],
        child: const MaterialApp(
            home: MapSearchScreen(showTiles: false, debugWorkers: [])),
      ));
      await tester.pump();
      // Expand the nearby sheet so the whole real/demo stack is built.
      await tester.drag(find.text('Nearby workers'), const Offset(0, -420));
      await tester.pumpAndSettle();
      expect(find.text('No live workers yet'), findsOneWidget);
      expect(find.text('Demo workers'), findsOneWidget);
      final emptyDy = tester.getTopLeft(find.text('No live workers yet')).dy;
      final demoDy = tester.getTopLeft(find.text('Demo workers')).dy;
      expect(emptyDy, lessThan(demoDy),
          reason: 'demo section must sit below the real empty state');
      // Demo chat is labelled as demo in the worker sheet.
      await tester.scrollUntilVisible(find.text('Bilal Hussain'), 200,
          scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Bilal Hussain'));
      await tester.pumpAndSettle();
      expect(find.text('Chat (Demo)'), findsOneWidget);
      expect(find.text('Send request'), findsOneWidget);
      expect(
          tester
              .getSize(find.widgetWithText(FilledButton, 'Send request'))
              .width,
          greaterThan(tester
              .getSize(find.widgetWithText(OutlinedButton, 'Chat (Demo)'))
              .width));
      expect(tester.takeException(), isNull);
    });
  });

  group('favourites separation (v5.1.8)', () {
    testWidgets('live and demo favourites in separate sections',
        (tester) async {
      _phoneSize(tester);
      LocalProfile.instance.favourites
        ..clear()
        ..addAll(['real_1', 'demo_w_bilal']);
      addTearDown(() => LocalProfile.instance.favourites.clear());
      await tester.pumpWidget(ProviderScope(
        overrides: [
          workersProvider
              .overrideWith((ref, category) => Stream.value([_real()])),
        ],
        child: const MaterialApp(home: FavouritesScreen()),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Live workers'), findsOneWidget);
      expect(find.text('Real Worker'), findsOneWidget);
      expect(find.text('Demo workers'), findsOneWidget);
      expect(find.text('Bilal Hussain'), findsOneWidget);
      final liveDy = tester.getTopLeft(find.text('Live workers')).dy;
      final demoDy = tester.getTopLeft(find.text('Demo workers')).dy;
      expect(liveDy, lessThan(demoDy));
      expect(tester.takeException(), isNull);
    });
  });
}
