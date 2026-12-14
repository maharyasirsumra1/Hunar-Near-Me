import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../core/data/providers.dart';
import '../../core/location/place_suggestions.dart';
import '../../core/location/suggestion_dropdown.dart';
import '../../core/models/models.dart';
import '../../core/profile_photo.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import '../chat/chat_screens.dart' show openChat;
import '../profile/local_profile.dart';
import 'home_screens.dart' show CustomerNav, WorkerCard;

/// Google-Maps-style search screen (v5.1.1).
///
/// Full-screen real map that renders on the phone WITHOUT a Google API key:
/// OpenStreetMap tiles via flutter_map (satellite layer: Esri World Imagery,
/// with attribution). Floating rounded search bar, category chips, worker
/// pins with price labels, tap-a-pin bottom-sheet card, draggable nearby
/// list synced with the markers, my-location button and zoom controls.
///
/// Data: real approved workers from Firestore only. When there are
/// none yet, or the server cannot be reached, a clean empty state
/// with next actions is shown.
class MapSearchScreen extends ConsumerStatefulWidget {
  const MapSearchScreen({super.key, this.debugWorkers, this.showTiles = true});

  /// Test hook: render these workers instead of querying Firestore.
  final List<Worker>? debugWorkers;

  /// Test hook: skip network tiles (markers/UI still render).
  final bool showTiles;

  @override
  ConsumerState<MapSearchScreen> createState() => _MapSearchState();
}

/// Pale Google-Maps-like basemap without an API key: CARTO Voyager raster
/// tiles (OpenStreetMap data). Attribution "© OpenStreetMap contributors
/// © CARTO" is shown on the map, per CARTO basemap terms; satellite layer
/// is Esri World Imagery with its own attribution.
const _osmTiles =
    'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}{r}.png';
const _esriTiles =
    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
const _defaultCentre = LatLng(31.4697, 74.2728); // Johar Town, Lahore

class _MapSearchState extends ConsumerState<MapSearchScreen> {
  final _map = MapController();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  bool _showSuggestions = false;
  String _cat = 'All';
  String _query = '';
  bool _satellite = false;
  String? _selectedId;
  PlaceSuggestion? _selectedPlace; // exact searched place, pinned as-is
  final _geocoder = PlaceSuggestionService();
  LatLng _centre = _defaultCentre;
  double _zoom = 13.5;
  bool _catInit = false;

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(() {
      if (mounted) setState(() => _showSuggestions = _searchFocus.hasFocus);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _goToPlace(PlaceSuggestion place) {
    _searchFocus.unfocus();
    setState(() {
      _showSuggestions = false;
      _centre = place.point; // exact selected coordinates, no snapping
      _selectedPlace = place;
      _query = '';
      _search.clear();
    });
    _map.move(place.point, 16);
  }

  List<Worker> _filter(List<Worker> all) {
    var list =
        _cat == 'All' ? [...all] : all.where((w) => w.service == _cat).toList();
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((w) =>
              w.name.toLowerCase().contains(q) ||
              w.service.toLowerCase().contains(q))
          .toList();
    }
    for (final w in list) {
      w.distanceKm = (w.lat == 0 && w.lng == 0)
          ? null
          : Geolocator.distanceBetween(
                  _centre.latitude, _centre.longitude, w.lat, w.lng) /
              1000;
    }
    list.sort((a, b) => (a.distanceKm ?? 999).compareTo(b.distanceKm ?? 999));
    return list;
  }

  Future<void> _myLocation() async {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Location permission is off. Search for an area on the map instead.')));
      }
      return;
    }
    try {
      final pos = await Geolocator.getCurrentPosition(
          locationSettings:
              const LocationSettings(accuracy: LocationAccuracy.high));
      final ll = LatLng(pos.latitude, pos.longitude);
      setState(() => _centre = ll);
      _map.move(ll, 15);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('GPS location not found. Move the map to look around.')));
      }
    }
  }

  Future<void> _searchPlace(String q) async {
    if (q.trim().isEmpty) return;
    try {
      final r = await _geocoder.search(q.trim(), _centre);
      if (r.isEmpty) return;
      _goToPlace(r.first);
    } catch (_) {
      // Worker-name/service filtering already applied live; a failed place
      // lookup is not an error state.
    }
  }

  void _openWorkerCard(Worker w) {
    setState(() => _selectedId = w.id);
    if (w.lat != 0 || w.lng != 0) _map.move(LatLng(w.lat, w.lng), 15);
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(3))),
            const SizedBox(height: 12),
            WorkerCard(w: w),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                  child: OutlineButtonX(
                      label: 'Chat',
                      icon: Icons.chat_bubble_outline,
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        openChat(context, w.id, otherName: w.name);
                      })),
              const SizedBox(width: 10),
              Expanded(
                  child: OutlineButtonX(
                      label: 'View profile',
                      icon: Icons.person_outline,
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        context.push('/worker-profile/${w.id}');
                      })),
            ]),
            const SizedBox(height: 10),
            PrimaryButton(
                label: 'Send request',
                trailing: Icons.arrow_forward_rounded,
                onPressed: () {
                  Navigator.pop(sheetContext);
                  ref.read(selectedCategoryProvider.notifier).state = w.service;
                  ref.read(requestDraftProvider.notifier).state = ref
                      .read(requestDraftProvider)
                      .copyWith(category: w.service, targetWorkerId: w.id);
                  context.push('/request/new');
                }),
          ]),
        ),
      ),
    );
  }

  Widget _marker(Worker w) {
    final selected = w.id == _selectedId;
    return GestureDetector(
      onTap: () => _openWorkerCard(w),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border:
                Border.all(color: AppColors.primary, width: selected ? 2 : 1.2),
            boxShadow: const [
              BoxShadow(blurRadius: 5, color: Color(0x33000000))
            ],
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.star,
                  size: 11, color: selected ? Colors.white : AppColors.accent),
              const SizedBox(width: 2),
              Text('${w.rating.toStringAsFixed(1)} · ${pkr(w.baseFee)}',
                  maxLines: 1,
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: selected ? Colors.white : AppColors.text)),
            ]),
          ),
        ),
        Icon(Icons.location_on,
            size: selected ? 34 : 28,
            color: w.available ? AppColors.primary : Colors.grey),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_catInit) {
      _catInit = true;
      final fromHome = ref.read(selectedCategoryProvider);
      if (fromHome.isNotEmpty) _cat = fromHome;
      final loc = ref.read(selectedLocationProvider);
      if (loc != null) _centre = LatLng(loc.lat, loc.lng);
    }
    ref.listen(selectedLocationProvider, (_, loc) {
      if (loc == null) return;
      final ll = LatLng(loc.lat, loc.lng);
      setState(() => _centre = ll);
      _map.move(ll, 14.5);
    });
    final async =
        widget.debugWorkers != null ? null : ref.watch(workersProvider('All'));
    final connection = ref.watch(connectionStatusProvider);
    final real = widget.debugWorkers ?? async?.valueOrNull ?? const <Worker>[];
    final loading = async?.isLoading ?? false;
    final showEmpty = !loading && real.isEmpty;
    if (async?.hasError == true) {
      logLoadError('map workers', async!.error!);
    }
    final realWorkers = _filter(real);
    final workers = realWorkers;
    final connected = async?.hasError == true
        ? false
        : (connection.valueOrNull?.isConnected ?? false);
    final loadErrorLabel = async?.hasError == true
        ? describeLoadError(async!.error!)
        : (!connected && (connection.valueOrNull?.detail.isNotEmpty ?? false)
            ? 'Code: ${connection.valueOrNull!.detail}'
            : null);
    final height = MediaQuery.of(context).size.height;

    return Scaffold(
      body: Stack(children: [
        Positioned.fill(
          child: FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: _centre,
              initialZoom: _zoom,
              minZoom: 5,
              maxZoom: 18,
              onPositionChanged: (camera, _) {
                _centre = camera.center;
                _zoom = camera.zoom;
              },
              onTap: (tapPosition, point) {
                // Tap drops the exact pin there and shows its address.
                _searchFocus.unfocus();
                setState(() {
                  _showSuggestions = false;
                  _centre = point;
                  _selectedPlace = PlaceSuggestion(
                      name: coordinatesLabel(point),
                      address: 'Finding address…',
                      point: point);
                });
                _geocoder.reverse(point).then((r) {
                  if (mounted && _selectedPlace?.point == point) {
                    setState(() => _selectedPlace = r ??
                        PlaceSuggestion(
                            name: coordinatesLabel(point),
                            address: 'Exact pinned location',
                            point: point));
                  }
                });
              },
            ),
            children: [
              if (widget.showTiles)
                TileLayer(
                  urlTemplate: _satellite ? _esriTiles : _osmTiles,
                  userAgentPackageName: 'pk.hunarnearme.hunar_near_me',
                  subdomains: const ['a', 'b', 'c', 'd'],
                  retinaMode: !_satellite,
                  maxNativeZoom: 20,
                )
              else
                const ColoredBox(color: Color(0xFFE8F0E9)),
              CircleLayer(circles: [
                CircleMarker(
                    point: _centre,
                    radius: 2500,
                    useRadiusInMeter: true,
                    color: AppColors.primary.withValues(alpha: 0.08),
                    borderColor: AppColors.primary.withValues(alpha: 0.35),
                    borderStrokeWidth: 1.5),
              ]),
              MarkerLayer(markers: [
                // Blue my-location dot with white ring + soft accuracy halo
                // (reference layout), no Google branding.
                Marker(
                  point: _centre,
                  width: 76,
                  height: 76,
                  child: Stack(alignment: Alignment.center, children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(colors: [
                          const Color(0xFF1A73E8).withValues(alpha: 0.28),
                          const Color(0xFF1A73E8).withValues(alpha: 0.05),
                        ]),
                      ),
                    ),
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                          color: const Color(0xFF1A73E8),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 3),
                          boxShadow: const [
                            BoxShadow(blurRadius: 6, color: Color(0x44000000))
                          ]),
                    ),
                  ]),
                ),
                if (_selectedPlace != null)
                  Marker(
                    point: _selectedPlace!.point,
                    width: 48,
                    height: 48,
                    alignment: Alignment.topCenter,
                    child: GestureDetector(
                      onPanUpdate: (details) {
                        final camera = _map.camera;
                        final offset =
                            camera.latLngToScreenPoint(_selectedPlace!.point);
                        final moved = camera.pointToLatLng(math.Point(
                            offset.x + details.delta.dx,
                            offset.y + details.delta.dy));
                        setState(() {
                          _centre = moved;
                          _selectedPlace = PlaceSuggestion(
                              name: coordinatesLabel(moved),
                              address: 'Finding address…',
                              point: moved);
                        });
                      },
                      onPanEnd: (_) {
                        final point = _selectedPlace!.point;
                        _map.move(point, _zoom);
                        _geocoder.reverse(point).then((r) {
                          if (mounted && _selectedPlace?.point == point) {
                            setState(() => _selectedPlace = r ??
                                PlaceSuggestion(
                                    name: coordinatesLabel(point),
                                    address: 'Exact pinned location',
                                    point: point));
                          }
                        });
                      },
                      child: const Icon(Icons.location_on,
                          size: 48, color: Color(0xFFD93025)),
                    ),
                  ),
                for (final w in workers)
                  if (w.lat != 0 || w.lng != 0)
                    Marker(
                        point: LatLng(w.lat, w.lng),
                        width: 118,
                        height: 58,
                        alignment: Alignment.topCenter,
                        child: _marker(w)),
              ]),
            ],
          ),
        ),
        // Floating search bar (Google Maps style)
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            child: Column(children: [
              Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(28),
                child: TextField(
                  controller: _search,
                  focusNode: _searchFocus,
                  textInputAction: TextInputAction.search,
                  onChanged: (v) => setState(() => _query = v),
                  onSubmitted: _searchPlace,
                  decoration: InputDecoration(
                    hintText: 'Search here — area or service',
                    hintStyle: const TextStyle(fontSize: 14),
                    prefixIcon: const Icon(Icons.location_on,
                        color: AppColors.primary, size: 26),
                    suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        icon: Icon(_query.isEmpty ? Icons.search : Icons.close,
                            color: AppColors.textSecondary),
                        tooltip: _query.isEmpty ? 'Search' : 'Clear search',
                        onPressed: () {
                          if (_query.isEmpty) {
                            _searchPlace(_search.text);
                          } else {
                            _search.clear();
                            setState(() => _query = '');
                          }
                        },
                      ),
                      GestureDetector(
                        onTap: () => context.go('/profile'),
                        child: Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: ListenableBuilder(
                            listenable: LocalProfile.instance,
                            builder: (_, __) => PhotoAvatar(
                                name: LocalProfile.instance.name,
                                photoBytes: LocalProfile.instance.photoBytes,
                                photoUrl: LocalProfile.instance.photoUrl,
                                radius: 16,
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white),
                          ),
                        ),
                      ),
                    ]),
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    border: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(28)),
                        borderSide: BorderSide.none),
                    enabledBorder: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(28)),
                        borderSide: BorderSide.none),
                    focusedBorder: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(28)),
                        borderSide:
                            BorderSide(color: AppColors.primary, width: 1.6)),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 38,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Material(
                        elevation: 2,
                        borderRadius: BorderRadius.circular(19),
                        color: Colors.white,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(19),
                          onTap: () =>
                              context.push('/location-picker?returnTo=/search'),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 14),
                            child: Row(children: [
                              Icon(Icons.home_outlined, size: 18),
                              SizedBox(width: 6),
                              Text('Set home',
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600)),
                            ]),
                          ),
                        ),
                      ),
                    ),
                    for (final (name, icon) in const [
                      ('All', Icons.grid_view),
                      ('Electrician', Icons.electric_bolt_outlined),
                      ('Plumber', Icons.plumbing_outlined),
                      ('AC Repair', Icons.ac_unit_outlined),
                      ('Mechanic', Icons.car_repair_outlined),
                      ('Painter', Icons.format_paint_outlined),
                      ('Carpenter', Icons.handyman_outlined),
                      ('Cleaning', Icons.cleaning_services_outlined),
                      ('Tutor', Icons.school_outlined),
                      ('More', Icons.more_horiz),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Material(
                          elevation: 2,
                          borderRadius: BorderRadius.circular(19),
                          color: _cat == name ? AppColors.tint : Colors.white,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(19),
                            onTap: () {
                              if (name == 'More') {
                                context.push('/categories');
                                return;
                              }
                              setState(() {
                                _cat = name;
                                if (name != 'All') {
                                  ref
                                      .read(selectedCategoryProvider.notifier)
                                      .state = name;
                                }
                              });
                            },
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                              child: Row(children: [
                                Icon(icon,
                                    size: 18,
                                    color: _cat == name
                                        ? AppColors.primary
                                        : AppColors.text),
                                const SizedBox(width: 6),
                                Text(name,
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: _cat == name
                                            ? AppColors.primaryPressed
                                            : AppColors.text)),
                              ]),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ]),
          ),
        ),
        // Layers: white circular button top-right below the chips
        // (reference layout), zoom card under it.
        Positioned(
          right: 14,
          top: MediaQuery.of(context).padding.top + 122,
          child: Column(children: [
            Material(
              elevation: 3,
              shape: const CircleBorder(),
              color: Colors.white,
              child: IconButton(
                  icon: Icon(
                      _satellite ? Icons.map_outlined : Icons.layers_outlined,
                      color: AppColors.text),
                  tooltip: _satellite ? 'Map view' : 'Satellite view',
                  onPressed: () => setState(() => _satellite = !_satellite)),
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
                        _map.move(_centre, (_zoom + 1).clamp(5, 18))),
                const Divider(height: 1, indent: 8, endIndent: 8),
                IconButton(
                    icon: const Icon(Icons.remove),
                    tooltip: 'Zoom out',
                    onPressed: () =>
                        _map.move(_centre, (_zoom - 1).clamp(5, 18))),
              ]),
            ),
          ]),
        ),
        // Right FAB stack above the sheet peek (reference layout): white
        // compass/re-centre rounded square, larger teal directions-style
        // action below it (Hunar: request a service).
        Positioned(
          right: 14,
          bottom: height * 0.22 + 16,
          child: Column(children: [
            Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(16),
              color: Colors.white,
              child: IconButton(
                iconSize: 28,
                icon: const Icon(Icons.explore_outlined, color: AppColors.text),
                tooltip: 'My location · Re-centre',
                onPressed: _myLocation,
              ),
            ),
            const SizedBox(height: 12),
            Material(
              elevation: 5,
              borderRadius: BorderRadius.circular(18),
              color: const Color(0xFF0B7A75),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => context.push('/request/new'),
                child: const SizedBox(
                  width: 64,
                  height: 64,
                  child: Icon(Icons.directions, color: Colors.white, size: 32),
                ),
              ),
            ),
          ]),
        ),
        Positioned(
          left: 10,
          bottom: height * 0.22 + 6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(6)),
            child: Text(
                _satellite
                    ? 'Imagery © Esri, Maxar, Earthstar Geographics'
                    : '© OpenStreetMap contributors © CARTO',
                style: const TextStyle(
                    fontSize: 10, color: AppColors.textSecondary)),
          ),
        ),
        if (_selectedPlace != null && !_showSuggestions)
          Positioned(
            left: 14,
            right: 86,
            top: MediaQuery.of(context).padding.top + 76,
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(14),
              color: Colors.white,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(children: [
                  const Icon(Icons.location_on,
                      color: Color(0xFFD93025), size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_selectedPlace!.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 13.5)),
                          Text(
                              _selectedPlace!.address.isEmpty
                                  ? coordinatesLabel(_selectedPlace!.point)
                                  : _selectedPlace!.address,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary)),
                        ]),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    tooltip: 'Clear pin',
                    onPressed: () => setState(() => _selectedPlace = null),
                  ),
                ]),
              ),
            ),
          ),
        if (_showSuggestions)
          Positioned(
            left: 14,
            right: 14,
            top: MediaQuery.of(context).padding.top + 76,
            child: SuggestionDropdown(
              query: _query,
              centre: _centre,
              onPlace: _goToPlace,
              onCurrentLocation: () {
                _searchFocus.unfocus();
                setState(() => _showSuggestions = false);
                _myLocation();
              },
              onService: (name) {
                _searchFocus.unfocus();
                setState(() {
                  _showSuggestions = false;
                  _cat = name;
                  _query = '';
                  _search.clear();
                });
                ref.read(selectedCategoryProvider.notifier).state = name;
              },
            ),
          ),
        // Draggable nearby-workers sheet, synced with the markers.
        DraggableScrollableSheet(
          initialChildSize: 0.34,
          minChildSize: 0.14,
          maxChildSize: 0.82,
          builder: (context, scrollController) => Container(
            decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
                boxShadow: [
                  BoxShadow(blurRadius: 18, color: Color(0x26000000))
                ]),
            child: ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              children: [
                Center(
                    child: Container(
                        width: 44,
                        height: 5,
                        decoration: BoxDecoration(
                            color: AppColors.border,
                            borderRadius: BorderRadius.circular(3)))),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: Text(
                        _cat == 'All' ? 'Nearby workers' : '$_cat near you',
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.tint,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.people_outline,
                          size: 15, color: AppColors.primary),
                      const SizedBox(width: 5),
                      Text('${workers.length}',
                          style: const TextStyle(
                              color: AppColors.primaryPressed,
                              fontSize: 12,
                              fontWeight: FontWeight.w800)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 10),
                if (loading)
                  const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()))
                else if (showEmpty)
                  _NoWorkersCard(
                    connected: connected,
                    category: _cat,
                    errorLabel: loadErrorLabel,
                    onPostRequest: () => context.push('/request/new'),
                    onBecomeWorker: () => context.push('/worker/profile'),
                    onRefresh: () {
                      ref.invalidate(connectionStatusProvider);
                      ref.invalidate(workersProvider('All'));
                    },
                  )
                else if (realWorkers.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                        'No workers match this search. Try another name or service.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.textSecondary)),
                  )
                else
                  for (final w in realWorkers)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child:
                          WorkerCard(w: w, onRequest: () => _openWorkerCard(w)),
                    ),
                const SizedBox(height: 4),
                PrimaryButton(
                    label: 'Post a request',
                    onPressed: () {
                      if (_cat != 'All') {
                        ref.read(selectedCategoryProvider.notifier).state =
                            _cat;
                      }
                      context.push('/request/new');
                    }),
              ],
            ),
          ),
        ),
      ]),
      bottomNavigationBar: const CustomerNav(index: 1),
    );
  }
}

/// Clean empty state when no approved workers are listed yet, or
/// the server could not be reached. Real next actions only.
class _NoWorkersCard extends StatelessWidget {
  const _NoWorkersCard({
    required this.connected,
    required this.category,
    required this.onPostRequest,
    required this.onBecomeWorker,
    required this.onRefresh,
    this.errorLabel,
  });
  final bool connected;
  final String category;
  final String? errorLabel;
  final VoidCallback onPostRequest, onBecomeWorker, onRefresh;

  @override
  Widget build(BuildContext context) {
    final scope = category == 'All' ? '' : ' for $category';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(connected ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
              size: 22, color: AppColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
                connected
                    ? 'No workers listed yet'
                    : 'Workers could not be loaded',
                style: const TextStyle(
                    fontSize: 15.5, fontWeight: FontWeight.w700)),
          ),
        ]),
        const SizedBox(height: 8),
        Text(
          connected
              ? 'You are connected, but no approved workers are listed'
                  '$scope near you yet. Post a request and workers can '
                  'send you offers, or join as a worker yourself.'
              : 'The server could not be reached, so workers cannot be '
                  'shown right now. Check your internet connection and '
                  'refresh.',
          style: const TextStyle(
              color: AppColors.textSecondary, fontSize: 13, height: 1.45),
        ),
        if (errorLabel != null) ...[
          const SizedBox(height: 6),
          Text(errorLabel!,
              style: const TextStyle(
                  color: AppColors.textSecondary, fontSize: 12)),
        ],
        const SizedBox(height: 14),
        Wrap(spacing: 10, runSpacing: 10, children: [
          FilledButton.icon(
              onPressed: onPostRequest,
              icon: const Icon(Icons.post_add_outlined, size: 18),
              label: const Text('Post a request')),
          OutlinedButton.icon(
              onPressed: onBecomeWorker,
              icon: const Icon(Icons.handyman_outlined, size: 18),
              label: const Text('Become a worker')),
          TextButton.icon(
              onPressed: onRefresh,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Refresh')),
        ]),
      ]),
    );
  }
}
