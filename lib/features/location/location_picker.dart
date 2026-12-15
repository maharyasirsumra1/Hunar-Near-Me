import 'dart:async';
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import '../../core/data/providers.dart';
import '../../core/location/place_suggestions.dart';
import '../../core/location/suggestion_dropdown.dart';
import '../../core/models/models.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/widgets.dart';

/// SCR-023 Location picker (open map-based selection, SRS CR-01 / FR-LOC-01..09).
///
/// v5.1.1: real map tiles that render without a Google API key —
/// OpenStreetMap via flutter_map (satellite: Esri World Imagery), Google-
/// Maps-style floating search bar, centre pin (map moves under it), zoom and
/// my-location controls. Any point in Pakistan can be chosen. If no address
/// exists (village), the pin is kept and flagged "address unverified"
/// (FR-LOC-06).
class LocationPickerScreen extends ConsumerStatefulWidget {
  const LocationPickerScreen(
      {super.key, this.returnTo, this.purpose, this.showTiles = true});
  final String? returnTo;

  /// 'workerBase' saves the point as the worker's base point.
  final String? purpose;

  /// Test hook: skip network tiles.
  final bool showTiles;
  @override
  ConsumerState<LocationPickerScreen> createState() => _LocationPickerState();
}

class _LocationPickerState extends ConsumerState<LocationPickerScreen> {
  static const _johar = LatLng(31.4697, 74.2728); // default Lahore, Johar Town
  final _map = MapController();
  LatLng _center = _johar;
  double _zoom = 15;
  String _address = '', _area = '';
  bool _verified = true, _loading = false;
  double? _accuracy;
  final _search = TextEditingController(), _note = TextEditingController();
  final _searchFocus = FocusNode();
  bool _showSuggestions = false;
  String _query = '';

  /// One confirm, one pop. Without this guard a second tap (or a
  /// back tap) while the save was still in flight popped the picker
  /// AND the screen underneath it, so posting a request appeared to
  /// go back by itself after choosing a location.
  bool _confirming = false;

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(() {
      if (mounted) setState(() => _showSuggestions = _searchFocus.hasFocus);
    });
    // Reopen on the exact point already chosen, with its address,
    // instead of resetting the pin to the default area.
    final saved = ref.read(selectedLocationProvider);
    if (saved != null) {
      _center = LatLng(saved.lat, saved.lng);
      _zoom = 17;
      _address = saved.address;
      _area = saved.areaLabel;
      _verified = saved.verified;
      _note.text = saved.landmark;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_address.isEmpty) _reverse();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _note.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _goToPlace(PlaceSuggestion place) {
    _searchFocus.unfocus();
    setState(() {
      _showSuggestions = false;
      _query = '';
      _search.clear();
      _address = place.address.isEmpty
          ? place.name
          : '${place.name}, ${place.address}';
      _area = place.name;
      _verified = true;
    });
    _center = place.point; // exact selected coordinates, no snapping
    _map.move(place.point, 17);
    // An online result already carries its exact (often house-level)
    // address: keep it. Reverse-geocoding it again could replace it
    // with a neighbouring address. Built-in area rows still get a
    // reverse lookup for the street address of the exact pin.
    if (place.source == 'local') _reverse();
  }

  final _geocoder = PlaceSuggestionService();
  int _reverseGen = 0;

  /// Address of the EXACT selected point. Device geocoder first, then
  /// Nominatim reverse (house-level where mapped); if neither knows it,
  /// the exact coordinates are the label. The point itself never moves.
  Future<void> _reverse() async {
    final gen = ++_reverseGen;
    final point = _center;
    if (mounted) setState(() => _loading = true);
    var address = '', area = '';
    // OpenStreetMap reverse at building zoom first: it returns the
    // house number and street for the exact pin where that data
    // exists. The device geocoder is the offline fallback.
    final r = await _geocoder.reverse(point);
    if (r != null) {
      address = r.address;
      area = r.type.isNotEmpty ? r.type : r.name;
    }
    if (address.isEmpty) {
      try {
        final p =
            (await placemarkFromCoordinates(point.latitude, point.longitude))
                .first;
        final parts = [
          p.name,
          p.street,
          p.subLocality,
          p.locality,
          p.administrativeArea,
          p.country
        ].where((e) => e != null && e.isNotEmpty).toSet().toList();
        address = parts.join(', ');
        area = p.subLocality?.isNotEmpty == true
            ? p.subLocality!
            : (p.locality ?? '');
      } catch (_) {}
    }
    if (!mounted || gen != _reverseGen || point != _center) return;
    setState(() {
      _address = address;
      _area = area;
      _verified = address.isNotEmpty;
      _loading = false;
    });
  }

  Future<void> _searchPlace(String q) async {
    if (q.trim().isEmpty) return;
    try {
      final r = await _geocoder.search(q.trim(), _center);
      if (r.isEmpty) throw StateError('not found');
      _goToPlace(r.first);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Place not found. Move the pin on the map to choose a location.')));
      }
    }
  }

  Future<void> _useGps() async {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Location permission is off. Search for a place or move the pin.')));
      }
      return;
    }
    try {
      final pos = await Geolocator.getCurrentPosition(
          locationSettings:
              const LocationSettings(accuracy: LocationAccuracy.high));
      _accuracy = pos.accuracy;
      _move(LatLng(pos.latitude, pos.longitude));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('GPS location not found. Move the pin to choose.')));
      }
    }
  }

  void _move(LatLng ll) {
    setState(() => _center = ll);
    _map.move(ll, 16);
    _reverse();
  }

  Future<void> _confirm() async {
    if (_confirming) return;
    if (_accuracy != null && _accuracy! > 100) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'GPS accuracy is low. Place the pin on the exact spot and confirm.')));
      _accuracy = null;
      return;
    }
    _confirming = true;
    final point = LocationPoint(
        lat: _center.latitude,
        lng: _center.longitude,
        address: _address,
        areaLabel: _area,
        landmark: _note.text.trim(),
        verified: _verified);
    ref.read(selectedLocationProvider.notifier).state = point;
    // Save in the background and leave at once. Waiting for the
    // server write before popping left this screen live for
    // seconds: a second Confirm tap, or Back followed by Continue
    // on the form underneath, then popped that form too, so the
    // request flow went back by itself. The point is already in
    // app state and is also returned as the pop result.
    unawaited(_persist(point));
    if (!mounted) return;
    if (context.canPop()) {
      context.pop(point);
    } else {
      context.go(widget.returnTo ?? '/home');
    }
  }

  /// Best-effort server save of the confirmed point, so the choice
  /// survives app restarts. Never blocks leaving the picker.
  Future<void> _persist(LocationPoint point) async {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return;
      if (widget.purpose == 'workerBase') {
        final ref = FirebaseFirestore.instance.collection('workers').doc(uid);
        if ((await ref.get()).exists) {
          await ref.update({
            'base': GeoPoint(point.lat, point.lng),
            if (point.areaLabel.isNotEmpty) 'areaLabel': point.areaLabel,
          });
        } else {
          // First save happens here for become-a-worker users:
          // create a valid draft (rules shape) so the base point
          // is not silently lost.
          await ref.set({
            'displayName': '',
            'mainTrade': '',
            'status': 'draft',
            'available': false,
            'ratingAvg': 0,
            'reviewCount': 0,
            'baseFee': 0,
            'radiusKm': 10,
            'areaLabel': point.areaLabel,
            'base': GeoPoint(point.lat, point.lng),
            'bio': '',
            'feeStatus': 'unpaid',
            'createdAt': FieldValue.serverTimestamp(),
          });
        }
      } else {
        // update() only: a merge-set could create a partial
        // profile document and block registration (v5.1.8).
        await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .update({'savedLocation': point.toMap()});
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          Expanded(
            child: Stack(children: [
              Positioned.fill(
                child: FlutterMap(
                  mapController: _map,
                  options: MapOptions(
                    initialCenter: _center,
                    initialZoom: _zoom,
                    minZoom: 5,
                    maxZoom: 18,
                    // Worldwide map (Pakistan is the home bias, not a limit).
                    onTap: (tapPosition, point) {
                      // Tap drops the pin on the exact tapped spot.
                      _searchFocus.unfocus();
                      setState(() => _showSuggestions = false);
                      _center = point;
                      _map.move(point, _zoom);
                      _reverse();
                    },
                    onPositionChanged: (camera, hasGesture) {
                      // Rebuild so the pin stays on the exact centre
                      // point while the map moves under it.
                      if (camera.center != _center || camera.zoom != _zoom) {
                        setState(() {
                          _center = camera.center;
                          _zoom = camera.zoom;
                        });
                      }
                    },
                    onMapEvent: (event) {
                      if (event is MapEventMoveEnd) _reverse();
                    },
                  ),
                  children: [
                    if (widget.showTiles)
                      TileLayer(
                        // Pale Google-Maps-like basemap, no API key:
                        // OpenStreetMap, same tiles on every map screen.
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'pk.hunarnearme.hunar_near_me',
                        maxNativeZoom: 20,
                      )
                    else
                      const ColoredBox(color: Color(0xFFE8F0E9)),
                    // Exact selected pin: drag to fine-tune, address
                    // updates for the exact dropped point.
                    MarkerLayer(markers: [
                      Marker(
                        point: _center,
                        width: 48,
                        height: 48,
                        alignment: Alignment.topCenter,
                        child: GestureDetector(
                          onPanUpdate: (details) {
                            final camera = _map.camera;
                            final offset = camera.latLngToScreenPoint(_center);
                            final moved = camera.pointToLatLng(math.Point(
                                offset.x + details.delta.dx,
                                offset.y + details.delta.dy));
                            setState(() => _center = moved);
                          },
                          onPanEnd: (_) {
                            _map.move(_center, _zoom);
                            _reverse();
                          },
                          child: const Icon(Icons.location_on,
                              size: 48, color: AppColors.primary),
                        ),
                      ),
                    ]),
                  ],
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          const Material(
                            elevation: 4,
                            shape: CircleBorder(),
                            color: Colors.white,
                            child: AppBackButton(fallback: '/home'),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Material(
                              elevation: 4,
                              borderRadius: BorderRadius.circular(28),
                              child: TextField(
                                controller: _search,
                                focusNode: _searchFocus,
                                textInputAction: TextInputAction.search,
                                onChanged: (v) => setState(() => _query = v),
                                onSubmitted: _searchPlace,
                                decoration: InputDecoration(
                                    hintText: 'Search here — find a place',
                                    hintStyle: const TextStyle(fontSize: 13.5),
                                    prefixIcon: const Icon(Icons.location_on,
                                        color: AppColors.primary, size: 26),
                                    filled: true,
                                    fillColor: Colors.white,
                                    border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(28),
                                        borderSide: BorderSide.none),
                                    enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(28),
                                        borderSide: BorderSide.none),
                                    focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(28),
                                        borderSide: const BorderSide(
                                            color: AppColors.primary,
                                            width: 1.6))),
                              ),
                            ),
                          ),
                        ]),
                      ]),
                ),
              ),
              Positioned(
                right: 14,
                bottom: 92,
                child: Column(children: [
                  Material(
                    elevation: 3,
                    borderRadius: BorderRadius.circular(12),
                    color: Colors.white,
                    child: Column(children: [
                      IconButton(
                          icon: const Icon(Icons.add),
                          tooltip: 'Zoom in',
                          onPressed: () =>
                              _map.move(_center, (_zoom + 1).clamp(5, 18))),
                      const Divider(height: 1, indent: 8, endIndent: 8),
                      IconButton(
                          icon: const Icon(Icons.remove),
                          tooltip: 'Zoom out',
                          onPressed: () =>
                              _map.move(_center, (_zoom - 1).clamp(5, 18))),
                    ]),
                  ),
                ]),
              ),
              Positioned(
                  right: 14,
                  bottom: 16,
                  child: FloatingActionButton(
                      heroTag: 'pickerMyLocation',
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF1A73E8),
                      tooltip: 'My location',
                      onPressed: _useGps,
                      child: const Icon(Icons.my_location))),
              Positioned(
                  left: 8,
                  bottom: 6,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(6)),
                    child: Text(
                        '© OpenStreetMap contributors',
                        style: const TextStyle(
                            fontSize: 10, color: AppColors.textSecondary)),
                  )),
              if (_showSuggestions)
                Positioned(
                  left: 12,
                  right: 12,
                  top: MediaQuery.of(context).padding.top + 76,
                  child: SuggestionDropdown(
                    query: _query,
                    centre: _center,
                    onPlace: _goToPlace,
                    onCurrentLocation: () {
                      _searchFocus.unfocus();
                      setState(() => _showSuggestions = false);
                      _useGps();
                    },
                  ),
                ),
            ]),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                boxShadow: [
                  BoxShadow(blurRadius: 16, color: Color(0x1F000000))
                ]),
            child: SafeArea(
              top: false,
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          const Icon(Icons.place_outlined,
                              color: AppColors.primary, size: 24),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                    _loading
                                        ? 'Finding address…'
                                        : (_address.isEmpty
                                            ? 'The pinned location will be saved. '
                                                'Address not found.'
                                            : _address),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14)),
                              ],
                            ),
                          ),
                        ]),
                    if (!_verified && !_loading)
                      const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Text(
                              'The address will be marked unverified, but the request will still go through.',
                              style: TextStyle(
                                  fontSize: 12, color: AppColors.warning))),
                    if (_accuracy != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('GPS accuracy: ${_accuracy!.round()} m',
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary))),
                    const SizedBox(height: 10),
                    TextField(
                        controller: _note,
                        decoration: const InputDecoration(
                            hintText: 'Landmark note (optional)')),
                    const SizedBox(height: 12),
                    PrimaryButton(
                        label: 'Confirm location',
                        loading: _confirming,
                        onPressed: _confirming ? null : _confirm),
                  ]),
            ),
          ),
        ]),
      );
}
