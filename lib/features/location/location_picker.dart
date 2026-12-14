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
  bool _verified = true, _loading = false, _satellite = false;
  double? _accuracy;
  final _search = TextEditingController(), _note = TextEditingController();
  final _searchFocus = FocusNode();
  bool _showSuggestions = false;
  String _query = '';

  static const shortcuts = {
    'Johar Town': LatLng(31.4697, 74.2728),
    'DHA': LatLng(31.4800, 74.4000),
    'Gulberg': LatLng(31.5204, 74.3587),
    'F-7 Islamabad': LatLng(33.7215, 73.0540),
    'Clifton Karachi': LatLng(24.8138, 67.0300),
  };

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(() {
      if (mounted) setState(() => _showSuggestions = _searchFocus.hasFocus);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _reverse());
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
    _center = place.point;
    _map.move(place.point, 16);
  }

  Future<void> _reverse() async {
    if (mounted) setState(() => _loading = true);
    try {
      final p =
          (await placemarkFromCoordinates(_center.latitude, _center.longitude))
              .first;
      final parts = [p.street, p.subLocality, p.locality]
          .where((e) => e != null && e.isNotEmpty)
          .toList();
      _address = parts.join(', ');
      _area = p.subLocality?.isNotEmpty == true
          ? p.subLocality!
          : (p.locality ?? '');
      _verified = _address.isNotEmpty;
    } catch (_) {
      _address = '';
      _area = '';
      _verified = false; // rural / unmapped area
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _searchPlace(String q) async {
    if (q.trim().isEmpty) return;
    try {
      final r = await locationFromAddress('$q, Pakistan');
      if (r.isEmpty) throw StateError('not found');
      _move(LatLng(r.first.latitude, r.first.longitude));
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
    _center = ll;
    _map.move(ll, 16);
    _reverse();
  }

  Future<void> _confirm() async {
    if (_accuracy != null && _accuracy! > 100) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'GPS accuracy is low. Place the pin on the exact spot and confirm.')));
      _accuracy = null;
      return;
    }
    final point = LocationPoint(
        lat: _center.latitude,
        lng: _center.longitude,
        address: _address,
        areaLabel: _area,
        landmark: _note.text.trim(),
        verified: _verified);
    ref.read(selectedLocationProvider.notifier).state = point;
    // Persist so the choice survives app restarts (best effort; demo/offline
    // use still works because the point is kept in app state).
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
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
      }
    } catch (_) {}
    if (!mounted) return;
    // Return to the screen that opened the picker when possible so
    // the back stack (and form state) survives (v5.1.5).
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(widget.returnTo ?? '/home');
    }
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
                    initialCenter: _johar,
                    initialZoom: _zoom,
                    minZoom: 5,
                    maxZoom: 18,
                    cameraConstraint: CameraConstraint.contain(
                        bounds: LatLngBounds(const LatLng(23.5, 60.8),
                            const LatLng(37.2, 77.9))),
                    onPositionChanged: (camera, hasGesture) {
                      _center = camera.center;
                      _zoom = camera.zoom;
                    },
                    onMapEvent: (event) {
                      if (event is MapEventMoveEnd) _reverse();
                    },
                  ),
                  children: [
                    if (widget.showTiles)
                      TileLayer(
                        // Pale Google-Maps-like basemap, no API key:
                        // CARTO Voyager (OSM data), attribution below.
                        urlTemplate: _satellite
                            ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
                            : 'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png',
                        userAgentPackageName: 'pk.hunarnearme.hunar_near_me',
                        subdomains: const ['a', 'b', 'c', 'd'],
                        maxNativeZoom: 20,
                      )
                    else
                      const ColoredBox(color: Color(0xFFE8F0E9)),
                  ],
                ),
              ),
              // Centre pin: the map moves under it (Google Maps style).
              const IgnorePointer(
                child: Center(
                    child: Padding(
                        padding: EdgeInsets.only(bottom: 40),
                        child: Icon(Icons.location_on,
                            size: 48, color: AppColors.primary))),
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
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 36,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            children: [
                              for (final e in shortcuts.entries)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ActionChip(
                                      label: Text(e.key),
                                      backgroundColor: Colors.white,
                                      elevation: 2,
                                      onPressed: () => _move(e.value)),
                                ),
                            ],
                          ),
                        ),
                      ]),
                ),
              ),
              Positioned(
                right: 14,
                bottom: 96,
                child: Column(children: [
                  Material(
                    elevation: 3,
                    shape: const CircleBorder(),
                    color: Colors.white,
                    child: IconButton(
                        icon: Icon(_satellite
                            ? Icons.map_outlined
                            : Icons.layers_outlined),
                        tooltip: _satellite ? 'Map view' : 'Satellite view',
                        onPressed: () =>
                            setState(() => _satellite = !_satellite)),
                  ),
                  const SizedBox(height: 10),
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
                        _satellite
                            ? 'Imagery © Esri, Maxar, Earthstar Geographics'
                            : '© OpenStreetMap contributors © CARTO',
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
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: AppColors.tint,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(Icons.place_outlined,
                                color: AppColors.primary, size: 21),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('SELECTED LOCATION',
                                    style: TextStyle(
                                        color: AppColors.textSecondary,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.7)),
                                const SizedBox(height: 3),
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
                          if (!_loading) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 6),
                              decoration: BoxDecoration(
                                color: _verified
                                    ? AppColors.tint
                                    : const Color(0xFFFFF5E5),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _verified
                                          ? Icons.verified_outlined
                                          : Icons.info_outline,
                                      size: 14,
                                      color: _verified
                                          ? AppColors.primary
                                          : AppColors.warning,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(_verified ? 'Verified' : 'Unverified',
                                        style: TextStyle(
                                            color: _verified
                                                ? AppColors.primaryPressed
                                                : AppColors.warning,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700)),
                                  ]),
                            ),
                          ],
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
                        label: 'Confirm location', onPressed: _confirm),
                  ]),
            ),
          ),
        ]),
      );
}
