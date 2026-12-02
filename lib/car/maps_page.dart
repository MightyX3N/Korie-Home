import 'package:flutter/services.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../android.dart';
import '../geo.dart';
import '../store.dart';
import '../ui/ask.dart';
import '../ui/common.dart';
import 'car.dart';
import 'map.dart';
import 'search.dart';
import 'thumb.dart';
import 'widgets.dart';

/// Maps: search for a place (C4, C5), see the route to it (C6), drive there (C7).
class MapsPage extends StatefulWidget {
  const MapsPage({super.key, required this.store, this.capsule});
  final Store store;

  /// The top-right island, as on Home (built by Home).
  final Widget Function(Geo g)? capsule;
  @override
  State<MapsPage> createState() => _MapsPageState();
}

class _MapsPageState extends State<MapsPage> {
  Store get store => widget.store;
  Car get car => Car.instance;
  final control = MapControl();
  final _field = TextEditingController();
  final _fieldNode = FocusNode(debugLabel: 'maps.search');
  final _startNode = FocusNode(debugLabel: 'maps.start');
  final _voiceNode = FocusNode(debugLabel: 'maps.voice');
  int rowsSoFar = 0;
  final _firstNode = FocusNode(debugLabel: 'maps.first');
  Timer? _typing;
  int _asked = 0;

  List<MapPlace> results = const [];
  bool searching = false;
  String? searchError;

  /// The place being looked at (the route preview), its routes, or why there are none.
  MapPlace? place;
  List<CarRoute> routes = const [];
  String? routeError;
  bool routing = false;

  /// Choosing a place for Home or Work ('home', 'work'), or null.
  String? choosingFor;

  bool located = true;

  @override
  void initState() {
    super.initState();
    car.addListener(_changed);
    control.addListener(_changed);
    car.position.addListener(_changed);
    store.addListener(_changed);
    _watch();
  }

  Future<void> _watch() async {
    located = await car.watch();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    car.removeListener(_changed);
    control.removeListener(_changed);
    car.position.removeListener(_changed);
    store.removeListener(_changed);
    _typing?.cancel();
    _field.dispose();
    _fieldNode.dispose();
    _startNode.dispose();
    _voiceNode.dispose();
    _firstNode.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  bool get driving => car.nav != null;

  // ------------------------------------------------------------------ search

  /// Searches once typing has paused, so the search server gets one request, not one per letter.
  void _typed(String t) {
    _typing?.cancel();
    if (t.trim().isEmpty) {
      setState(() {
        results = const [];
        searchError = null;
        searching = false;
      });
      return;
    }
    setState(() => searching = true);
    _typing = Timer(const Duration(milliseconds: 450), () => _search(t));
  }

  Future<void> _search(String t) async {
    final n = ++_asked;
    final at = car.position.value;
    try {
      final r = await searchPlaces(t, lat: at?.lat, lon: at?.lon);
      if (!mounted || n != _asked) return;
      setState(() {
        results = r;
        searching = false;
        searchError = r.isEmpty ? 'Nothing found for “${t.trim()}”' : null;
      });
    } catch (_) {
      if (!mounted || n != _asked) return;
      setState(() {
        results = const [];
        searching = false;
        searchError = 'Can’t search right now. Is there internet?';
      });
    }
  }

  String _distanceTo(MapPlace p) {
    final at = car.position.value;
    return at == null ? '' : distanceText(metresBetween(at.lat, at.lon, p.lat, p.lon));
  }

  // ------------------------------------------------------------------ a place and its route

  Future<void> _open(MapPlace p) async {
    if (choosingFor != null) {
      store.setSavedPlace(choosingFor!, p.toJson());
      setState(() => choosingFor = null);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      place = p;
      routes = const [];
      routeError = null;
      routing = true;
    });
    final r = await car.route(p.lat, p.lon);
    if (!mounted || place != p) return;
    setState(() {
      routes = r.routes;
      routeError = r.routes.isEmpty ? (r.error ?? 'No route found') : null;
      routing = false;
    });
    // The search box that had focus is gone, so a remote lands on Start.
    if (r.routes.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => mounted && place == p ? _startNode.requestFocus() : null);
  }

  Future<void> _start() async {
    final p = place;
    if (p == null || routes.isEmpty) return;
    if (await car.go(0, p.name, voice: store.voice)) {
      store.addRecentPlace(p.toJson());
      setState(() {
        place = null;
        control.following = true;
      });
      control.recenter();
      // Start is gone; a remote lands on the voice button (not End, so one stray OK can't stop the route).
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _voiceNode.requestFocus() : null);
    } else if (mounted) {
      final o = Overlay.of(context);
      showToast(o, 'Navigation needs Android 7.1 or newer');
    }
  }

  Future<void> _save() async {
    final p = place;
    if (p == null) return;
    final i = await askChoice(context, title: 'Save ${p.name}', choices: const ['As Home', 'As Work']);
    if (i == null) return;
    store.setSavedPlace(i == 0 ? 'home' : 'work', p.toJson());
    if (mounted) showToast(Overlay.of(context), 'Saved as ${i == 0 ? 'Home' : 'Work'}');
  }

  void _back() {
    // While driving Back goes to Home (navigation keeps going there).
    if (driving) {
      Navigator.of(context).pop();
    } else if (choosingFor != null) {
      setState(() => choosingFor = null);
    } else if (place != null) {
      setState(() => place = null);
    } else if (_field.text.isNotEmpty) {
      _field.clear();
      _typed('');
    } else {
      Navigator.of(context).pop();
    }
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Material(
        color: const Color(0xFF3B4660),
        child: LayoutBuilder(
          builder: (context, c) {
            final g = Geo(c.maxWidth, c.maxHeight);
            return _page(g);
          },
        ),
      ),
    );
  }

  Widget _page(Geo g) {
    final s = mockScale(g.h);
    final nav = car.nav;
    final preview = place != null && !driving;
    final route = driving ? nav!.line : (preview && routes.isNotEmpty ? routes.first.line : const <(double, double)>[]);
    final dest = driving
        ? (nav!.line.isEmpty ? null : nav.line.last)
        : (preview ? (place!.lon, place!.lat) : null);
    final barH = g.dp(62);
    return Stack(
      children: [
        Positioned.fill(
          child: KorieMap(
            style: mapStyleFor(store.mapColours, car.position.value),
            control: control,
            scale: s,
            zoom: driving ? 16.6 : 15.2,
            route: route,
            destination: dest,
            fit: preview,
            // The car sits in the middle of the map left free of the panel (or under the turn card).
            insets: driving
                ? EdgeInsets.only(top: 200 * s, bottom: 120 * s)
                : EdgeInsets.only(left: g.dockOuter + g.dp(330) + 40 * s, top: g.dp(62), bottom: 40 * s, right: 40 * s),
          ),
        ),
        if (driving) ...[
          Positioned(left: g.dockOuter, top: g.dp(18), width: g.dp(360), child: TurnCard(nav: nav!, g: g, big: true)),
          Positioned(left: g.dockOuter, right: g.dockOuter, bottom: g.dockOuter, height: barH, child: _bar(g, nav)),
        ] else ...[
          Positioned(left: g.dockOuter - g.dp(6), top: g.dp(18), child: _backPill(g)),
          Positioned(
            left: g.dockOuter,
            top: g.dp(62),
            width: g.dp(330),
            height: preview ? g.dp(232) : g.h - g.dp(62) - g.dockOuter,
            child: Container(
              padding: EdgeInsets.all(g.dp(14)),
              decoration: darkGlass(g.dp(22)),
              child: preview ? _preview(g) : _searchPanel(g),
            ),
          ),
        ],
        Positioned(
          right: g.dockOuter + g.dp(2),
          top: g.dp(70),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _zoom(g),
              if (!control.following && !preview) ...[SizedBox(height: g.dp(10)), recenterPill(g, control.recenter)],
            ],
          ),
        ),
        Positioned(right: g.dockOuter + g.dp(4), bottom: driving ? g.dockOuter + barH + g.dp(8) : g.dp(10), child: mapCredit(g)),
        if (widget.capsule != null) Positioned(right: g.dockOuter + g.dp(2), top: g.dp(20), child: widget.capsule!(g)),
      ],
    );
  }

  Widget _backPill(Geo g) => Focusable(
    onTap: _back,
    builder: (context, f) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.chevron_left_rounded, size: g.dp(18), color: Colors.white, shadows: const [Shadow(color: Color(0x99000000), blurRadius: 4)]),
        Container(
          height: g.dp(32),
          padding: EdgeInsets.only(left: g.dp(4), right: g.dp(14)),
          decoration: f ? BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(g.dp(16))) : darkGlass(g.dp(16)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: g.dp(24),
                height: g.dp(24),
                decoration: BoxDecoration(shape: BoxShape.circle, color: f ? const Color(0x1F000000) : const Color(0x24FFFFFF)),
                child: Icon(Icons.map_outlined, size: g.dp(14), color: f ? const Color(0xFF111114) : Colors.white),
              ),
              SizedBox(width: g.dp(8)),
              Text(choosingFor == null ? 'Maps' : 'Choose ${choosingFor == 'home' ? 'Home' : 'Work'}', style: tx(g.dp(14), w: FontWeight.w700, color: f ? const Color(0xFF111114) : Colors.white)),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _zoom(Geo g) {
    Widget b(IconData i, VoidCallback t) => Focusable(
      onTap: t,
      builder: (context, f) => Container(
        width: g.dp(40),
        height: g.dp(40),
        decoration: BoxDecoration(shape: BoxShape.circle, color: f ? Colors.white : Colors.transparent),
        child: Icon(i, size: g.dp(18), color: f ? const Color(0xFF111114) : Colors.white),
      ),
    );
    return Container(
      width: g.dp(40),
      decoration: darkGlass(g.dp(20)),
      child: Column(
        children: [
          b(Icons.add_rounded, control.zoomIn),
          Container(width: g.dp(24), height: 1, color: const Color(0x29FFFFFF)),
          b(Icons.remove_rounded, control.zoomOut),
        ],
      ),
    );
  }

  Widget _label(Geo g, String t) => Padding(
    padding: EdgeInsets.only(left: g.dp(4), top: g.dp(4)),
    child: Text(t, style: tx(g.dp(11), w: FontWeight.w700, opacity: 0.55, spacing: 0.4)),
  );

  Widget _searchField(Geo g) => Container(
    height: g.dp(44),
    padding: EdgeInsets.symmetric(horizontal: g.dp(14)),
    decoration: BoxDecoration(color: const Color(0x1FFFFFFF), borderRadius: BorderRadius.circular(g.dp(14))),
    child: Row(
      children: [
        Icon(Icons.search_rounded, size: g.dp(18), color: Colors.white),
        SizedBox(width: g.dp(10)),
        Expanded(
          // A text field keeps Up/Down for its cursor; on a remote they must move to the rows.
          child: Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(TraversalDirection.down, ignoreTextFields: false),
              SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(TraversalDirection.up, ignoreTextFields: false),
            },
            child: TextField(
            controller: _field,
            focusNode: _fieldNode,
            autofocus: false,
            onChanged: _typed,
            onSubmitted: (t) {
              _typing?.cancel();
              _search(t);
            },
            textInputAction: TextInputAction.search,
            cursorColor: const Color(0xFF4C8DFF),
            style: tx(g.dp(16), w: FontWeight.w600),
            decoration: InputDecoration(
              isCollapsed: true,
              border: InputBorder.none,
              hintText: 'Search places or addresses',
              hintStyle: tx(g.dp(16), w: FontWeight.w600, opacity: 0.5),
            ),
          ),
          ),
        ),
        if (_field.text.isNotEmpty)
          GestureDetector(
            onTap: () {
              _field.clear();
              _typed('');
            },
            child: Icon(Icons.close_rounded, size: g.dp(16), color: Colors.white),
          )
        else
          Icon(Icons.close_rounded, size: g.dp(16), color: Colors.white),
      ],
    ),
  );

  Widget _row(Geo g, {required Widget leading, required String title, required List<String> lines, required VoidCallback onTap, VoidCallback? onHold, bool autofocus = false}) => HoldFocusable(
    autofocus: autofocus,
    focusNode: rowsSoFar++ == 0 ? _firstNode : null,
    onTap: onTap,
    onHold: onHold,
    builder: (context, f) {
      final c = f ? const Color(0xFF111114) : Colors.white;
      return Container(
        padding: EdgeInsets.all(g.dp(8)),
        decoration: BoxDecoration(color: f ? const Color(0xFFF2F2F4) : const Color(0x0FFFFFFF), borderRadius: BorderRadius.circular(g.dp(14))),
        child: Row(
          children: [
            leading,
            SizedBox(width: g.dp(12)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(15), w: FontWeight.w700, color: c)),
                  for (final (i, l) in lines.indexed)
                    if (l.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(top: g.dp(3)),
                        child: Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(11.5), w: i == 0 ? FontWeight.w500 : FontWeight.w600, opacity: i == 0 ? 0.7 : 0.85, color: c)),
                      ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _circle(Geo g, IconData i, Color c) => Container(
    width: g.dp(40),
    height: g.dp(40),
    decoration: BoxDecoration(shape: BoxShape.circle, color: c),
    child: Icon(i, size: g.dp(20), color: Colors.white),
  );

  Widget _searchPanel(Geo g) {
    final typed = _field.text.trim().isNotEmpty;
    final rows = <Widget>[];
    rowsSoFar = 0;
    if (!located) {
      rows.add(
        _row(
          g,
          leading: _circle(g, Icons.my_location_rounded, const Color(0xFFE5484D)),
          title: 'Allow Location',
          lines: const ['Maps needs to know where the car is'],
          autofocus: true,
          onTap: () async {
            await Android.askPreciseLocation();
            await _watch();
          },
        ),
      );
    }
    if (typed) {
      rows.add(_label(g, 'PLACES'));
      if (searching && results.isEmpty) rows.add(Padding(padding: EdgeInsets.all(g.dp(8)), child: Text('Searching…', style: tx(g.dp(13), opacity: 0.7))));
      if (searchError != null && !searching) rows.add(Padding(padding: EdgeInsets.all(g.dp(8)), child: Text(searchError!, style: tx(g.dp(13), opacity: 0.7))));
      for (final p in results) {
        rows.add(
          _row(
            g,
            leading: MapThumb(lat: p.lat, lon: p.lon, width: g.dp(96), height: g.dp(64), radius: g.dp(10), style: mapStyleFor(store.mapColours, car.position.value)),
            title: p.name,
            lines: [p.address, [if (p.kind.isNotEmpty) p.kind, _distanceTo(p)].where((x) => x.isNotEmpty).join(' · ')],
            onTap: () => _open(p),
          ),
        );
      }
    } else {
      rows.add(_label(g, 'SAVED'));
      for (final (which, icon, colour) in [('home', Icons.home_rounded, const Color(0xFF2F7BFF)), ('work', Icons.work_rounded, const Color(0xFF8A55F0))]) {
        final saved = store.savedPlace(which);
        final name = which == 'home' ? 'Home' : 'Work';
        rows.add(
          _row(
            g,
            leading: _circle(g, icon, colour),
            title: name,
            lines: [saved == null ? 'Hold to set' : '${saved['name']}'],
            autofocus: located && which == 'home',
            onTap: () => saved == null ? setState(() => choosingFor = which) : _open(MapPlace.fromJson(saved)),
            onHold: () async {
              if (saved == null) {
                setState(() => choosingFor = which);
                return;
              }
              final i = await askChoice(context, title: name, choices: const ['Change', 'Remove']);
              if (i == 0) setState(() => choosingFor = which);
              if (i == 1) store.setSavedPlace(which, null);
            },
          ),
        );
      }
      final recent = store.recentPlaces;
      if (recent.isNotEmpty) rows.add(_label(g, 'RECENT'));
      for (final r in recent.take(4)) {
        final p = MapPlace.fromJson(r);
        rows.add(_row(g, leading: _circle(g, Icons.schedule_rounded, const Color(0xFF5B5E68)), title: p.name, lines: [p.address], onTap: () => _open(p)));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _searchField(g),
        SizedBox(height: g.dp(10)),
        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              for (final r in rows) Padding(padding: EdgeInsets.only(bottom: g.dp(10)), child: r),
            ],
          ),
        ),
      ],
    );
  }

  Widget _preview(Geo g) {
    final p = place!;
    final r = routes.isEmpty ? null : routes.first;
    final arrive = r == null ? null : DateTime.now().add(Duration(seconds: r.duration.round()));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            MapThumb(lat: p.lat, lon: p.lon, width: g.dp(96), height: g.dp(64), radius: g.dp(10), style: mapStyleFor(store.mapColours, car.position.value)),
            SizedBox(width: g.dp(12)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(19), w: FontWeight.w800)),
                  SizedBox(height: g.dp(3)),
                  Text(p.address, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(11.5), opacity: 0.7)),
                ],
              ),
            ),
          ],
        ),
        Padding(padding: EdgeInsets.symmetric(vertical: g.dp(10)), child: Container(height: 1, color: const Color(0x24FFFFFF))),
        if (r != null) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(durationText(r.duration), style: tx(g.dp(34), w: FontWeight.w800, color: green, height: 1)),
              SizedBox(width: g.dp(10)),
              Text('${distanceText(r.distance)} · arrive ${clockText(arrive!)}', style: tx(g.dp(15), w: FontWeight.w600, opacity: 0.85)),
            ],
          ),
          SizedBox(height: g.dp(8)),
          if (r.via.isNotEmpty) Text('Via ${r.via.join(' and ')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(12), opacity: 0.7)),
        ] else
          Text(routing ? 'Finding the route…' : (routeError ?? ''), maxLines: 3, style: tx(g.dp(14), w: FontWeight.w600, opacity: 0.8)),
        const Spacer(),
        Row(
          children: [
            Expanded(child: _pill(g, 'Start', Icons.directions_rounded, r == null ? null : _start, white: true, node: _startNode)),
            SizedBox(width: g.dp(10)),
            _pill(g, 'Save', Icons.star_outline_rounded, _save),
          ],
        ),
      ],
    );
  }

  Widget _pill(Geo g, String label, IconData icon, VoidCallback? onTap, {bool white = false, bool red = false, bool autofocus = false, FocusNode? node}) => Focusable(
    onTap: onTap,
    autofocus: autofocus,
    focusNode: node,
    builder: (context, f) {
      final bg = white || f ? (white && !f ? const Color(0xFFF2F2F4) : Colors.white) : (red ? const Color(0xFFE5484D) : const Color(0x1FFFFFFF));
      final fg = (white || f) && !(red && !f) ? const Color(0xFF111114) : Colors.white;
      return AnimatedScale(
        scale: f ? 1.06 : 1,
        duration: const Duration(milliseconds: 120),
        child: Container(
          height: g.dp(46),
          padding: EdgeInsets.symmetric(horizontal: g.dp(20)),
          decoration: BoxDecoration(
            color: onTap == null ? bg.withValues(alpha: 0.4) : bg,
            borderRadius: BorderRadius.circular(g.dp(23)),
            border: f && white ? Border.all(color: const Color(0xFF3D8BFF), width: g.dp(3)) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: g.dp(18), color: fg),
              SizedBox(width: g.dp(8)),
              Text(label, style: tx(g.dp(15), w: FontWeight.w700, color: fg)),
            ],
          ),
        ),
      );
    },
  );

  Widget _bar(Geo g, NavState nav) => Container(
    padding: EdgeInsets.only(left: g.dp(26), right: g.dp(8)),
    decoration: darkGlass(g.dp(31)),
    child: Row(
      children: [
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(clockText(nav.arrival), style: tx(g.dp(26), w: FontWeight.w800, color: green)),
              SizedBox(width: g.dp(18)),
              Text(durationText(nav.timeLeft), style: tx(g.dp(18), w: FontWeight.w700)),
              SizedBox(width: g.dp(18)),
              Text(distanceText(nav.distanceLeft), style: tx(g.dp(18), w: FontWeight.w700, opacity: 0.8)),
              SizedBox(width: g.dp(18)),
              Flexible(child: Text('to ${nav.destination}', maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(13), w: FontWeight.w600, opacity: 0.6))),
            ],
          ),
        ),
        roundButton(g, store.voice ? Icons.volume_up_rounded : Icons.volume_off_rounded, g.dp(46), () {
          store.setVoice(!store.voice);
          car.setVoice(store.voice);
        }, focusNode: _voiceNode),
        SizedBox(width: g.dp(16)),
        _pill(g, 'End', Icons.close_rounded, () {
          car.end();
          // End is gone; a remote lands on the first row of the list.
          WidgetsBinding.instance.addPostFrameCallback((_) => mounted && _firstNode.context != null ? _firstNode.requestFocus() : null);
        }, red: true),
      ],
    ),
  );
}

/// Opens Maps over Home.
Future<void> openMaps(BuildContext context, Store store, {Widget Function(Geo g)? capsule}) =>
    Navigator.of(context).push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => MapsPage(store: store, capsule: capsule), transitionDuration: Duration.zero, reverseTransitionDuration: Duration.zero));
