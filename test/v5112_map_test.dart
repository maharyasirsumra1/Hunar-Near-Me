import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hunar_near_me/core/location/pakistan_places.dart';
import 'package:hunar_near_me/core/location/place_suggestions.dart';
import 'package:hunar_near_me/core/location/suggestion_dropdown.dart';
import 'package:hunar_near_me/core/models/models.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _lahore = LatLng(31.4697, 74.2728);
const _islamabad = LatLng(33.7294, 73.0931);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Local Pakistan dataset', () {
    test('dataset is large and covers cities, sectors and small towns', () {
      expect(pakistanPlaces.length, greaterThan(300));
      final names = pakistanPlaces.map((p) => p.name).toSet();
      for (final n in [
        'F-10 Markaz',
        'G-9 Markaz Karachi Company',
        'DHA Phase 5 Lahore',
        'Gulshan-e-Iqbal Karachi',
        'Bahria Town Rawalpindi',
        'Chakwal',
        'Mardan',
        'Murree',
        'Gwadar',
      ]) {
        expect(names, contains(n), reason: n);
      }
    });

    test('instant prefix search from 2 chars, ranked', () {
      final r = searchLocalPlaces('jo', _lahore);
      expect(r, isNotEmpty);
      expect(r.first.name, contains('Johar'));
    });

    test('sector search ignores hyphen/space style', () {
      for (final q in ['f-10', 'F 10', 'f10 markaz']) {
        final r = searchLocalPlaces(q, _islamabad);
        expect(r.map((e) => e.name), contains('F-10 Markaz'), reason: q);
      }
    });

    test('contains and multi-token matching', () {
      expect(searchLocalPlaces('gulshan iqbal', _lahore).first.name,
          contains('Gulshan-e-Iqbal'));
      expect(searchLocalPlaces('dha phase 5', _lahore).first.name,
          'DHA Phase 5 Lahore');
      expect(searchLocalPlaces('bahria rawalpindi', _islamabad).first.name,
          contains('Bahria Town'));
      expect(searchLocalPlaces('chakwal', _islamabad).first.name, 'Chakwal');
      expect(searchLocalPlaces('zzzzqq', _lahore), isEmpty);
    });
  });

  group('Merge and dedupe', () {
    test('same place from local + online appears once', () {
      const local = PlaceSuggestion(
          name: 'Johar Town Lahore',
          address: 'Lahore, Pakistan',
          point: _lahore,
          source: 'local');
      const online = PlaceSuggestion(
          name: 'Johar Town',
          address: 'Lahore, Punjab, Pakistan',
          point: LatLng(31.4698, 74.2729),
          source: 'nominatim');
      const other = PlaceSuggestion(
          name: 'Johar Town Block H',
          address: 'Lahore, Pakistan',
          point: LatLng(31.4650, 74.2850),
          source: 'nominatim');
      final merged = mergeSuggestions([
        [local],
        [online, other]
      ], _lahore);
      expect(merged.length, 2);
      expect(merged.first.name, 'Johar Town Lahore');
    });
  });

  group('Worldwide online search', () {
    test('URI has no country filter, house-level params present', () {
      final uri = PlaceSuggestionService().buildUri('10 Downing Street', _lahore);
      expect(uri.queryParameters.containsKey('countrycodes'), isFalse);
      expect(uri.queryParameters['addressdetails'], '1');
      expect(uri.queryParameters['dedupe'], '1');
      expect(uri.queryParameters['limit'], '10');
      expect(uri.queryParameters['accept-language'], 'en');
      expect(uri.queryParameters['bounded'], '0');
    });

    test('non-Pakistan and house-number results parse and keep exact point',
        () async {
      final service = PlaceSuggestionService(fetcher: (uri) async {
        if (uri.host.contains('photon')) return '{"features":[]}';
        return '''[{"name":"","display_name":"10, Downing Street, London, United Kingdom",
        "lat":"51.5033635","lon":"-0.1276248","type":"house","class":"building",
        "address":{"house_number":"10","road":"Downing Street","city":"London","country":"United Kingdom"}}]''';
      });
      final r = await service.search('10 Downing Street London', _lahore);
      final hit = r.firstWhere((e) => e.name.contains('Downing'));
      expect(hit.name, '10 Downing Street');
      expect(hit.point.latitude, 51.5033635);
      expect(hit.point.longitude, -0.1276248);
    });

    test('Photon fallback fills in when Nominatim is empty', () async {
      final service = PlaceSuggestionService(fetcher: (uri) async {
        if (uri.host.contains('photon')) {
          return '''{"features":[{"geometry":{"coordinates":[55.274376,25.197197]},
          "properties":{"name":"Burj Khalifa","city":"Dubai","country":"United Arab Emirates","type":"house"}}]}''';
        }
        return '[]';
      });
      final r = await service.search('Burj Khalifa Dubai', _lahore);
      expect(r.first.name, 'Burj Khalifa');
      expect(r.first.point.latitude, 25.197197);
      expect(r.first.source, 'photon');
    });

    test('online failure still returns local rows; throws only if none',
        () async {
      final service = PlaceSuggestionService(
          fetcher: (_) async => throw StateError('offline'));
      final r = await service.search('johar town', _lahore);
      expect(r, isNotEmpty);
      expect(() => service.search('zzzzqq nowhere', _lahore),
          throwsStateError);
    });
  });

  group('Exact point preservation (select -> save)', () {
    test('reverse geocode returns address for the exact tapped point',
        () async {
      const tapped = LatLng(33.693123, 73.011456);
      final service = PlaceSuggestionService(fetcher: (uri) async {
        expect(uri.path, '/reverse');
        expect(uri.queryParameters['lat'], '${tapped.latitude}');
        expect(uri.queryParameters['lon'], '${tapped.longitude}');
        return '''{"display_name":"12, Street 5, F-10, Islamabad, Pakistan",
        "address":{"house_number":"12","road":"Street 5","suburb":"F-10","city":"Islamabad"}}''';
      });
      final r = await service.reverse(tapped);
      expect(r, isNotNull);
      expect(r!.name, '12 Street 5');
      // Geocoder must not move the pin: exact tapped coordinates kept.
      expect(r.point, tapped);
    });

    test('selected suggestion coordinates save exactly, no snapping', () {
      const picked = PlaceSuggestion(
          name: '12 Street 5',
          address: '12, Street 5, F-10, Islamabad, Pakistan',
          point: LatLng(33.693123, 73.011456));
      final saved = LocationPoint(
          lat: picked.point.latitude,
          lng: picked.point.longitude,
          address: picked.address,
          areaLabel: picked.name);
      expect(saved.lat, 33.693123);
      expect(saved.lng, 73.011456);
      final map = saved.toMap();
      final geo = map['geo'];
      expect(geo.latitude, 33.693123);
      expect(geo.longitude, 73.011456);
      expect(map['address'], picked.address);
    });

    test('coordinates label is exact', () {
      expect(coordinatesLabel(const LatLng(33.6931234, 73.0114567)),
          '33.693123, 73.011457');
    });
  });

  testWidgets('dropdown shows instant local rows while typing',
      (tester) async {
    PlaceSuggestion? picked;
    final service = PlaceSuggestionService(
        fetcher: (_) async => throw StateError('offline'));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SuggestionDropdown(
          query: 'f-10',
          centre: _islamabad,
          service: service,
          onPlace: (p) => picked = p,
          onCurrentLocation: () {},
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('F-10 Markaz'), findsOneWidget);
    await tester.tap(find.text('F-10 Markaz'));
    expect(picked?.name, 'F-10 Markaz');
    expect(picked?.point.latitude, closeTo(33.693, 0.01));
  });
}
