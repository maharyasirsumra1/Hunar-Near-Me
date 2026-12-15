import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pakistan_places.dart';

/// Google-Maps-style location suggestions (v5.1.13), free, no API key.
///
/// Three layers, merged and deduped:
/// 1. Built-in Pakistan dataset (cities/areas/sectors/towns) — instant
///    suggestions from 2 characters, works offline.
/// 2. Nominatim (OpenStreetMap) worldwide search with full address
///    details (house number/street where mapped), biased — not limited —
///    to the map centre, so places in every country appear while nearby
///    and Pakistan results rank first.
/// 3. Photon (photon.komoot.io, free, no key) as a second source when
///    Nominatim returns few/no results or errors — it often has more
///    address-level matches.
///
/// Exactness: a suggestion carries its exact lat/lng; selecting it, tapping
/// the map, or dragging the pin saves exactly that point — never snapped
/// to a city/area centre.
///
/// Usage-policy compliance (Nominatim): debounced ~300 ms, in-memory cache,
/// stale responses discarded by the caller via generation counter, valid
/// User-Agent. Manual pin drop always remains available offline.

class PlaceSuggestion {
  const PlaceSuggestion({
    required this.name,
    required this.address,
    required this.point,
    this.type = '',
    this.distanceKm,
    this.source = '',
  });
  final String name, address, type, source;
  final LatLng point;
  final double? distanceKm;

  Map<String, dynamic> toJson() => {
        'name': name,
        'address': address,
        'lat': point.latitude,
        'lng': point.longitude,
        'type': type,
      };
  factory PlaceSuggestion.fromJson(Map<String, dynamic> j) => PlaceSuggestion(
        name: j['name'] as String? ?? '',
        address: j['address'] as String? ?? '',
        point:
            LatLng((j['lat'] as num).toDouble(), (j['lng'] as num).toDouble()),
        type: j['type'] as String? ?? '',
      );
}

typedef SuggestionFetcher = Future<String> Function(Uri uri);

Future<String> _defaultFetch(Uri uri) async {
  final res = await http.get(uri, headers: const {
    'User-Agent': 'HunarNearMe/5.1.13 (pk.hunarnearme.hunar_near_me)',
    'Accept-Language': 'en',
  }).timeout(const Duration(seconds: 8));
  if (res.statusCode != 200) {
    throw StateError('Geocoder HTTP ${res.statusCode}');
  }
  return res.body;
}

/// Lowercase, punctuation-free form for matching/dedupe ("F-10" == "f 10").
String normalizePlace(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ');

bool _inPakistan(LatLng p) =>
    p.latitude >= 23.5 &&
    p.latitude <= 37.2 &&
    p.longitude >= 60.8 &&
    p.longitude <= 77.9;

double _distKm(LatLng a, LatLng b) =>
    Geolocator.distanceBetween(a.latitude, a.longitude, b.latitude,
        b.longitude) /
    1000;

/// Instant local suggestions from the built-in Pakistan dataset.
/// Prefix matches rank above word-prefix, above contains, above
/// all-tokens-present; nearer and bigger places win ties.
List<PlaceSuggestion> searchLocalPlaces(String query, LatLng centre,
    {int limit = 6}) {
  final q = normalizePlace(query);
  if (q.length < 2) return const [];
  final tokens = q.split(' ');
  final scored = <(int, double, PlaceSuggestion)>[];
  for (final p in pakistanPlaces) {
    final name = normalizePlace(p.name);
    final full = normalizePlace('${p.name} ${p.city}');
    int? score;
    if (name.startsWith(q)) {
      score = 100;
    } else if (name.split(' ').any((w) => w.startsWith(q))) {
      score = 85;
    } else if (full.contains(q)) {
      score = 70;
    } else if (full.replaceAll(' ', '').contains(q.replaceAll(' ', ''))) {
      score = 65; // "f10 markaz" == "F-10 Markaz"
    } else if (tokens.every((t) => full.split(' ').any((w) => w.startsWith(t)))) {
      score = 60;
    } else if (tokens.every(full.contains)) {
      score = 50;
    }
    if (score == null) continue;
    final point = LatLng(p.lat, p.lng);
    final dist = _distKm(centre, point);
    scored.add((
      score + p.weight,
      dist,
      PlaceSuggestion(
        name: p.name,
        address: p.name == p.city ? 'Pakistan' : '${p.city}, Pakistan',
        point: point,
        type: 'place',
        distanceKm: dist,
        source: 'local',
      )
    ));
  }
  scored.sort((a, b) {
    final byScore = b.$1.compareTo(a.$1);
    if (byScore != 0) return byScore;
    return a.$2.compareTo(b.$2);
  });
  return scored.take(limit).map((e) => e.$3).toList();
}

/// Merge result lists, dropping duplicates (same place from two sources:
/// near-identical name within 1.5 km, or one name containing the other
/// within 1 km). Earlier lists win, so pass local first for instant rows
/// to keep their rank while online rows fill in below.
List<PlaceSuggestion> mergeSuggestions(
    List<List<PlaceSuggestion>> lists, LatLng centre,
    {int limit = 12}) {
  final out = <PlaceSuggestion>[];
  for (final list in lists) {
    for (final item in list) {
      final n = normalizePlace(item.name);
      final dup = out.any((e) {
        final en = normalizePlace(e.name);
        final d = _distKm(e.point, item.point);
        if (d < 0.05) return true;
        if (en == n && d < 1.5) return true;
        if ((en.contains(n) || n.contains(en)) && d < 1.0) return true;
        return false;
      });
      if (!dup) out.add(item);
      if (out.length >= limit) return out;
    }
  }
  return out;
}

class PlaceSuggestionService {
  PlaceSuggestionService({SuggestionFetcher? fetcher})
      : _fetch = fetcher ?? _defaultFetch;
  final SuggestionFetcher _fetch;
  final Map<String, List<PlaceSuggestion>> _cache = {};

  /// Worldwide Nominatim search, biased (viewbox, bounded=0) to the map
  /// centre. No country filter: every country's places can appear,
  /// including house-number addresses where OpenStreetMap has them.
  Uri buildUri(String query, LatLng centre) {
    const d = 0.6; // ~60 km bias box around the map centre
    return Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': query,
      'format': 'jsonv2',
      'addressdetails': '1',
      'namedetails': '0',
      'dedupe': '1',
      'limit': '10',
      'accept-language': 'en',
      'viewbox':
          '${centre.longitude - d},${centre.latitude + d},${centre.longitude + d},${centre.latitude - d}',
      'bounded': '0',
    });
  }

  /// Photon worldwide search, location-biased to the map centre.
  Uri buildPhotonUri(String query, LatLng centre) =>
      Uri.https('photon.komoot.io', '/api/', {
        'q': query,
        'limit': '10',
        'lang': 'en',
        'lat': '${centre.latitude}',
        'lon': '${centre.longitude}',
        'location_bias_scale': '0.4',
      });

  Uri buildReverseUri(LatLng point) =>
      Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': '${point.latitude}',
        'lon': '${point.longitude}',
        'format': 'jsonv2',
        'addressdetails': '1',
        'accept-language': 'en',
        'zoom': '18',
      });

  List<PlaceSuggestion> _parseNominatim(String body, LatLng centre) {
    final raw = jsonDecode(body) as List;
    final results = <PlaceSuggestion>[];
    for (final item in raw.whereType<Map>()) {
      final m = item.cast<String, dynamic>();
      final lat = double.tryParse('${m['lat']}');
      final lng = double.tryParse('${m['lon']}');
      if (lat == null || lng == null) continue;
      final display = (m['display_name'] as String? ?? '').trim();
      final addr = (m['address'] as Map?)?.cast<String, dynamic>() ?? const {};
      final house = '${addr['house_number'] ?? ''}'.trim();
      final road = '${addr['road'] ?? ''}'.trim();
      var name = (m['name'] as String?)?.trim() ?? '';
      if (name.isEmpty && house.isNotEmpty && road.isNotEmpty) {
        name = '$house $road'; // house-level result, like official maps
      }
      if (name.isEmpty) name = display.split(',').first.trim();
      final rest = display.contains(',')
          ? display.substring(display.indexOf(',') + 1).trim()
          : '';
      results.add(PlaceSuggestion(
        name: name,
        address: rest.isNotEmpty
            ? rest
            : [
                addr['suburb'] ?? addr['neighbourhood'],
                addr['city'] ?? addr['town'] ?? addr['village'],
                addr['state'],
                addr['country'],
              ].where((e) => e != null && '$e'.isNotEmpty).join(', '),
        point: LatLng(lat, lng),
        type: (m['type'] as String?) ?? (m['class'] as String?) ?? '',
        distanceKm: _distKm(centre, LatLng(lat, lng)),
        source: 'nominatim',
      ));
    }
    return results;
  }

  List<PlaceSuggestion> _parsePhoton(String body, LatLng centre) {
    final decoded = jsonDecode(body) as Map<String, dynamic>;
    final features = (decoded['features'] as List?) ?? const [];
    final results = <PlaceSuggestion>[];
    for (final f in features.whereType<Map>()) {
      final m = f.cast<String, dynamic>();
      final coords =
          ((m['geometry'] as Map?)?['coordinates'] as List?) ?? const [];
      if (coords.length < 2) continue;
      final lng = (coords[0] as num).toDouble();
      final lat = (coords[1] as num).toDouble();
      final p = (m['properties'] as Map?)?.cast<String, dynamic>() ?? const {};
      String s(String k) => '${p[k] ?? ''}'.trim();
      var name = s('name');
      if (name.isEmpty && s('housenumber').isNotEmpty) {
        name = '${s('housenumber')} ${s('street')}'.trim();
      }
      if (name.isEmpty) name = s('street').isNotEmpty ? s('street') : s('city');
      if (name.isEmpty) continue;
      final address = [
        if (s('housenumber').isNotEmpty && !name.contains(s('housenumber')))
          '${s('housenumber')} ${s('street')}',
        s('district'),
        s('city'),
        s('state'),
        s('country'),
      ].where((e) => e.isNotEmpty).join(', ');
      results.add(PlaceSuggestion(
        name: name,
        address: address,
        point: LatLng(lat, lng),
        type: s('type'),
        distanceKm: _distKm(centre, LatLng(lat, lng)),
        source: 'photon',
      ));
    }
    return results;
  }

  /// Pakistan/nearby results first, then the rest of the world in the
  /// geocoder's own relevance order.
  List<PlaceSuggestion> _rankWorldwide(List<PlaceSuggestion> results) {
    final pk = results.where((r) => _inPakistan(r.point)).toList();
    final rest = results.where((r) => !_inPakistan(r.point)).toList();
    return [...pk, ...rest];
  }

  /// Full search: local instant rows merged with Nominatim, plus Photon
  /// when Nominatim is thin (<5) or fails. Throws only when every online
  /// source failed AND there are no local matches, so the UI can show an
  /// honest error state; with local matches it returns those instead.
  Future<List<PlaceSuggestion>> search(String query, LatLng centre) async {
    final q = query.trim();
    final local = searchLocalPlaces(q, centre);
    if (q.length < 3) return local;
    final key =
        '${q.toLowerCase()}@${centre.latitude.toStringAsFixed(2)},${centre.longitude.toStringAsFixed(2)}';
    final cached = _cache[key];
    if (cached != null) return cached;

    List<PlaceSuggestion> online = const [];
    Object? error;
    try {
      online = _parseNominatim(await _fetch(buildUri(q, centre)), centre);
    } catch (e) {
      error = e;
    }
    if (online.length < 5) {
      try {
        final photon =
            _parsePhoton(await _fetch(buildPhotonUri(q, centre)), centre);
        online = mergeSuggestions([online, photon], centre, limit: 14);
        error = null;
      } catch (e) {
        error ??= e;
      }
    }
    if (online.isEmpty && error != null && local.isEmpty) throw error;
    final merged =
        mergeSuggestions([local, _rankWorldwide(online)], centre, limit: 12);
    _cache[key] = merged;
    return merged;
  }

  /// Reverse-geocode an exact point (pin drop/drag/tap) to its address,
  /// house-level where mapped. Returns null when no address exists; the
  /// caller then shows the exact coordinates as the label.
  Future<PlaceSuggestion?> reverse(LatLng point) async {
    try {
      final body = await _fetch(buildReverseUri(point));
      final m = (jsonDecode(body) as Map).cast<String, dynamic>();
      final display = (m['display_name'] as String? ?? '').trim();
      if (display.isEmpty) return null;
      final addr = (m['address'] as Map?)?.cast<String, dynamic>() ?? const {};
      final house = '${addr['house_number'] ?? ''}'.trim();
      final road = '${addr['road'] ?? ''}'.trim();
      final area = '${addr['suburb'] ?? addr['neighbourhood'] ?? addr['city'] ?? addr['town'] ?? addr['village'] ?? ''}'
          .trim();
      final name = (house.isNotEmpty && road.isNotEmpty)
          ? '$house $road'
          : display.split(',').first.trim();
      return PlaceSuggestion(
        name: name,
        address: display,
        point: point, // exact selected point, never the geocoder's snap
        type: area,
        source: 'reverse',
      );
    } catch (e) {
      debugPrint('Reverse geocode failed: $e');
      return null;
    }
  }
}

/// Human label for an exact point with no mapped address.
String coordinatesLabel(LatLng p) =>
    '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}';

/// Debounces typing and guarantees only the latest query's result is
/// delivered (stale responses are dropped).
class SuggestionDebouncer {
  SuggestionDebouncer({this.delay = const Duration(milliseconds: 300)});
  final Duration delay;
  Timer? _timer;
  int _generation = 0;

  void run(Future<void> Function(int generation) task) {
    _timer?.cancel();
    final gen = ++_generation;
    _timer = Timer(delay, () {
      if (gen == _generation) task(gen);
    });
  }

  bool isCurrent(int generation) => generation == _generation;
  void cancel() {
    _timer?.cancel();
    _generation++;
  }
}

/// Recent place searches, persisted on-phone (Google Maps "recent" rows).
class RecentPlaces {
  static const _key = 'hunar_recent_places_v1';
  static const _max = 8;

  static Future<List<PlaceSuggestion>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_key) ?? const [];
      return raw
          .map((e) => PlaceSuggestion.fromJson(
              (jsonDecode(e) as Map).cast<String, dynamic>()))
          .toList();
    } catch (e) {
      debugPrint('RecentPlaces load failed: $e');
      return const [];
    }
  }

  static Future<void> add(PlaceSuggestion place) async {
    try {
      final existing = await load();
      final next = [
        place,
        ...existing.where((p) =>
            p.name != place.name ||
            (p.point.latitude - place.point.latitude).abs() > 0.001),
      ].take(_max).toList();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
          _key, next.map((p) => jsonEncode(p.toJson())).toList());
    } catch (e) {
      debugPrint('RecentPlaces save failed: $e');
    }
  }
}

/// Great-circle helper kept for tests/callers that need raw metres.
double placeDistanceMeters(LatLng a, LatLng b) =>
    Geolocator.distanceBetween(
        a.latitude, a.longitude, b.latitude, b.longitude);

/// Smallest zoom that frames [km] around a point (map polish helper).
double zoomForRadiusKm(double km) =>
    (14 - math.log(math.max(km, 0.2)) / math.ln2).clamp(5, 18).toDouble();
