import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../data/categories.dart';
import '../theme/app_colors.dart';
import '../widgets/states.dart';
import 'place_suggestions.dart';

/// Google-Maps-style suggestion dropdown shown directly under the floating
/// search pill (v5.1.1).
///
/// - Empty query: "Use my current location", saved/popular areas, recents.
/// - Typing (>=3 chars): debounced Nominatim place rows (pin icon, bold
///   name, grey address, distance right) plus visually distinct service
///   rows when the text matches a category (e.g. "electrician").
/// - No results / offline: one plain row; manual pin drop always works.
class SuggestionDropdown extends StatefulWidget {
  const SuggestionDropdown({
    super.key,
    required this.query,
    required this.centre,
    required this.onPlace,
    required this.onCurrentLocation,
    this.onService,
    this.service,
    this.popularAreas = const {
      'Johar Town, Lahore': LatLng(31.4697, 74.2728),
      'Gulberg, Lahore': LatLng(31.5204, 74.3587),
      'DHA, Lahore': LatLng(31.4800, 74.4000),
      'F-7, Islamabad': LatLng(33.7215, 73.0540),
      'Clifton, Karachi': LatLng(24.8138, 67.0300),
    },
  });

  final String query;
  final LatLng centre;
  final void Function(PlaceSuggestion place) onPlace;
  final VoidCallback onCurrentLocation;
  final void Function(String category)? onService;

  /// Injectable for tests (mock HTTP; never hammer the live API in tests).
  final PlaceSuggestionService? service;
  final Map<String, LatLng> popularAreas;

  @override
  State<SuggestionDropdown> createState() => _SuggestionDropdownState();
}

class _SuggestionDropdownState extends State<SuggestionDropdown> {
  late final PlaceSuggestionService _service =
      widget.service ?? PlaceSuggestionService();
  final _debouncer = SuggestionDebouncer();
  List<PlaceSuggestion> _results = const [];
  List<PlaceSuggestion> _recents = const [];
  bool _loading = false;
  bool _failed = false;
  bool _searched = false;

  @override
  void initState() {
    super.initState();
    RecentPlaces.load().then((r) {
      if (mounted) setState(() => _recents = r);
    });
    _schedule();
  }

  @override
  void didUpdateWidget(SuggestionDropdown old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _schedule();
  }

  @override
  void dispose() {
    _debouncer.cancel();
    super.dispose();
  }

  void _schedule() {
    final q = widget.query.trim();
    if (q.length < 2) {
      _debouncer.cancel();
      setState(() {
        _results = const [];
        _loading = false;
        _failed = false;
        _searched = false;
      });
      return;
    }
    // Instant built-in Pakistan places while the online search runs.
    setState(() {
      _results = searchLocalPlaces(q, widget.centre);
      _loading = q.length >= 3;
      _failed = false;
      _searched = false;
    });
    if (q.length < 3) return;
    _debouncer.run((generation) async {
      try {
        final results = await _service.search(q, widget.centre);
        if (!mounted || !_debouncer.isCurrent(generation)) return;
        setState(() {
          _results = results;
          _loading = false;
          _failed = false;
          _searched = true;
        });
      } catch (e) {
        logLoadError('place suggestions', e);
        if (!mounted || !_debouncer.isCurrent(generation)) return;
        setState(() {
          // Keep instant local rows; error row shows only if none.
          _failed = _results.isEmpty;
          _loading = false;
          _searched = true;
        });
      }
    });
  }

  List<String> get _serviceMatches {
    final q = widget.query.trim().toLowerCase();
    if (q.length < 3 || widget.onService == null) return const [];
    return fallbackCategories
        .where((c) => c.name != 'More' && c.name.toLowerCase().contains(q))
        .map((c) => c.name)
        .toList();
  }

  Widget _row({
    required IconData icon,
    required Color iconColor,
    required String title,
    String? subtitle,
    String? trailing,
    required VoidCallback onTap,
  }) =>
      InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.12),
                  shape: BoxShape.circle),
              child: Icon(icon, size: 19, color: iconColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 14.5)),
                    if (subtitle != null && subtitle.isNotEmpty)
                      Text(subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12.5, color: AppColors.textSecondary)),
                  ]),
            ),
            if (trailing != null)
              Text(trailing,
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.textSecondary)),
          ]),
        ),
      );

  String _distance(double? km) {
    if (km == null) return '';
    return km < 1 ? '${(km * 1000).round()} m' : '${km.toStringAsFixed(1)} km';
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.query.trim();
    final maxHeight = MediaQuery.of(context).size.height * 0.48;
    final rows = <Widget>[];

    if (q.length < 2) {
      rows.add(_row(
        icon: Icons.my_location,
        iconColor: const Color(0xFF1A73E8),
        title: 'Use my current location',
        subtitle: 'GPS location',
        onTap: widget.onCurrentLocation,
      ));
      for (final r in _recents) {
        rows.add(const Divider(height: 1, indent: 64));
        rows.add(_row(
          icon: Icons.history,
          iconColor: AppColors.textSecondary,
          title: r.name,
          subtitle: r.address,
          onTap: () => widget.onPlace(r),
        ));
      }
      for (final e in widget.popularAreas.entries) {
        rows.add(const Divider(height: 1, indent: 64));
        rows.add(_row(
          icon: Icons.place_outlined,
          iconColor: AppColors.primary,
          title: e.key,
          subtitle: 'Popular area',
          onTap: () => widget.onPlace(PlaceSuggestion(
              name: e.key.split(',').first, address: e.key, point: e.value)),
        ));
      }
    } else {
      for (final name in _serviceMatches) {
        rows.add(_row(
          icon: Icons.handyman_outlined,
          iconColor: AppColors.primary,
          title: name,
          subtitle: 'Service · View workers for this service',
          onTap: () => widget.onService!(name),
        ));
        rows.add(const Divider(height: 1, indent: 64));
      }
      if (_results.isNotEmpty) {
        for (var i = 0; i < _results.length; i++) {
          final r = _results[i];
          if (i > 0) rows.add(const Divider(height: 1, indent: 64));
          rows.add(_row(
            icon: Icons.place,
            iconColor: const Color(0xFF5F6368),
            title: r.name,
            subtitle: r.address,
            trailing: _distance(r.distanceKm),
            onTap: () {
              RecentPlaces.add(r);
              widget.onPlace(r);
            },
          ));
        }
        if (_loading) rows.add(const Divider(height: 1, indent: 64));
      }
      if (_loading) {
        rows.add(const Padding(
          padding: EdgeInsets.all(18),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2.5)),
            SizedBox(width: 10),
            Flexible(
              child: Text('Searching for places…',
                  style: TextStyle(color: AppColors.textSecondary)),
            ),
          ]),
        ));
      } else if (_results.isEmpty && _searched) {
        rows.add(Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            const Icon(Icons.location_off_outlined,
                color: AppColors.textSecondary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _failed
                    ? 'Could not load places. Check internet, or drop the pin on the exact spot on the map.'
                    : 'No place found for this search. Try the city name too, or drop the pin on the exact spot on the map.',
                style: const TextStyle(
                    color: AppColors.textSecondary, height: 1.35),
              ),
            ),
          ]),
        ));
      }
    }

    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(18),
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SizedBox(
          width: double.infinity,
          child: SingleChildScrollView(child: Column(children: rows)),
        ),
      ),
    );
  }
}
