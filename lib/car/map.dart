import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import 'car.dart';

/// OpenFreeMap: free map tiles from OpenStreetMap, no key and no limits; the attribution must show.
const mapStyles = String.fromEnvironment('KORIE_MAP_STYLES', defaultValue: 'https://tiles.openfreemap.org/styles/');
const mapAttribution = 'OpenFreeMap © OpenMapTiles Data from OpenStreetMap';

/// Is the sun up at this place now? (NOAA's simple formula; good to a few minutes.)
bool sunIsUp(double lat, double lon, DateTime when) {
  final t = when.toUtc();
  final day = t.difference(DateTime.utc(t.year)).inMinutes / 1440.0;
  final g = 2 * math.pi / 365 * (day + (t.hour - 12) / 24);
  final decl = 0.006918 - 0.399912 * math.cos(g) + 0.070257 * math.sin(g) - 0.006758 * math.cos(2 * g) + 0.000907 * math.sin(2 * g);
  final eqTime = 229.18 * (0.000075 + 0.001868 * math.cos(g) - 0.032077 * math.sin(g) - 0.014615 * math.cos(2 * g) - 0.040849 * math.sin(2 * g));
  final minutes = t.hour * 60 + t.minute + eqTime + 4 * lon;
  final ha = (minutes / 4 - 180) * math.pi / 180;
  final la = lat * math.pi / 180;
  final cosZenith = math.sin(la) * math.sin(decl) + math.cos(la) * math.cos(decl) * math.cos(ha);
  // The sun's centre 0.833° below the horizon: sunrise and sunset.
  return cosZenith > math.cos(90.833 * math.pi / 180);
}

/// The map's style: fiord (dark blue, as in the mockups) at night, liberty in the day.
String mapStyleFor(String colours, CarPosition? at) {
  final dark = switch (colours) {
    'dark' => true,
    'light' => false,
    _ => at == null || !sunIsUp(at.lat, at.lon, DateTime.now()),
  };
  return '$mapStyles${dark ? 'fiord' : 'liberty'}';
}

/// Controls a [KorieMap] from outside: zoom, back to the car, and whether it follows the car.
class MapControl extends ChangeNotifier {
  bool _following = true;
  bool get following => _following;
  set following(bool v) {
    if (v == _following) return;
    _following = v;
    notifyListeners();
  }

  _KorieMapState? _map;
  void zoomIn() => _map?._zoom(1);
  void zoomOut() => _map?._zoom(-1);
  /// Back to the car at the normal zoom.
  void recenter() {
    following = true;
    _map?._follow(animate: true, zoom: _map?.widget.zoom);
  }
}

/// The map: north up, the car as a blue dot, a route in blue and the destination in red. A finger
/// moves and zooms it (it then stops following the car until [MapControl.recenter]).
class KorieMap extends StatefulWidget {
  const KorieMap({
    super.key,
    required this.style,
    required this.control,
    required this.scale,
    this.insets = EdgeInsets.zero,
    this.zoom = 16,
    this.route = const [],
    this.destination,
    this.fit = false,
    this.interactive = true,
  });

  final String style;
  final MapControl control;

  /// Sizes of the route and the dots are those of the mockups at 1280×720, times [scale].
  final double scale;

  /// Where on the screen the car sits: the middle of what these leave.
  final EdgeInsets insets;
  final double zoom;
  final List<(double, double)> route;
  final (double lon, double lat)? destination;

  /// Show the whole route (the route preview) instead of following the car.
  final bool fit;
  final bool interactive;

  @override
  State<KorieMap> createState() => _KorieMapState();
}

class _KorieMapState extends State<KorieMap> {
  MapLibreMapController? _c;
  bool _ready = false;
  CarPosition? get _pos => Car.instance.position.value;

  @override
  void initState() {
    super.initState();
    widget.control._map = this;
    Car.instance.position.addListener(_moved);
  }

  @override
  void didUpdateWidget(KorieMap old) {
    super.didUpdateWidget(old);
    widget.control._map = this;
    if (!_ready) return;
    if (old.insets != widget.insets) {
      _c?.updateContentInsets(widget.insets);
      if (widget.control.following && !widget.fit) _follow();
    }
    if (!listEquals(old.route, widget.route) || old.destination != widget.destination) _drawRoute();
    if (widget.fit && (!old.fit || !listEquals(old.route, widget.route))) _fit();
    if (!widget.fit && old.fit) _follow(animate: true, zoom: widget.zoom);
  }

  @override
  void dispose() {
    Car.instance.position.removeListener(_moved);
    if (widget.control._map == this) widget.control._map = null;
    super.dispose();
  }

  Map<String, dynamic> _point(double lon, double lat) => {
    'type': 'FeatureCollection',
    'features': [
      {
        'type': 'Feature',
        'properties': <String, dynamic>{},
        'geometry': {
          'type': 'Point',
          'coordinates': [lon, lat],
        },
      },
    ],
  };

  static const _empty = {'type': 'FeatureCollection', 'features': <Object>[]};

  Map<String, dynamic> _line(List<(double, double)> l) => l.length < 2
      ? _empty
      : {
          'type': 'FeatureCollection',
          'features': [
            {
              'type': 'Feature',
              'properties': <String, dynamic>{},
              'geometry': {
                'type': 'LineString',
                'coordinates': [for (final p in l) [p.$1, p.$2]],
              },
            },
          ],
        };

  Future<void> _styleLoaded() async {
    final c = _c;
    if (c == null) return;
    final s = widget.scale;
    try {
      await c.addGeoJsonSource('korie-route', _line(widget.route));
      await c.addLineLayer('korie-route', 'korie-route-casing', LineLayerProperties(lineColor: '#0B3E8A', lineWidth: 13 * s, lineCap: 'round', lineJoin: 'round'));
      await c.addLineLayer('korie-route', 'korie-route-line', LineLayerProperties(lineColor: '#3D8BFF', lineWidth: 8 * s, lineCap: 'round', lineJoin: 'round'));
      final d = widget.destination;
      await c.addGeoJsonSource('korie-dest', d == null ? _empty : _point(d.$1, d.$2));
      await c.addCircleLayer('korie-dest', 'korie-dest-ring', CircleLayerProperties(circleRadius: 11 * s, circleColor: '#FFFFFF'));
      await c.addCircleLayer('korie-dest', 'korie-dest-dot', CircleLayerProperties(circleRadius: 7 * s, circleColor: '#FF4D4D'));
      final p = _pos;
      await c.addGeoJsonSource('korie-pos', p == null ? _empty : _point(p.lon, p.lat));
      await c.addCircleLayer('korie-pos', 'korie-pos-halo', CircleLayerProperties(circleRadius: 26 * s, circleColor: 'rgba(61,139,255,0.22)'));
      await c.addCircleLayer('korie-pos', 'korie-pos-ring', CircleLayerProperties(circleRadius: 11 * s, circleColor: '#FFFFFF'));
      await c.addCircleLayer('korie-pos', 'korie-pos-dot', CircleLayerProperties(circleRadius: 8 * s, circleColor: '#3D8BFF'));
      await c.updateContentInsets(widget.insets);
      _ready = true;
      widget.fit ? _fit() : _follow();
    } catch (e) {
      debugPrint('korie: map: $e');
    }
  }

  void _moved() {
    final p = _pos;
    if (!_ready || p == null) return;
    _c?.setGeoJsonSource('korie-pos', _point(p.lon, p.lat)).catchError((_) {});
    if (widget.control.following && !widget.fit) _follow(animate: true);
  }

  void _drawRoute() {
    final d = widget.destination;
    _c?.setGeoJsonSource('korie-route', _line(widget.route)).catchError((_) {});
    _c?.setGeoJsonSource('korie-dest', d == null ? _empty : _point(d.$1, d.$2)).catchError((_) {});
  }

  bool _placed = false;

  void _follow({bool animate = false, double? zoom}) {
    final p = _pos;
    final c = _c;
    if (p == null || c == null) return;
    // The first time the car is found, go to the usual zoom (the map starts out showing the world).
    zoom ??= _placed ? (c.cameraPosition?.zoom ?? widget.zoom) : widget.zoom;
    _placed = true;
    final u = CameraUpdate.newCameraPosition(CameraPosition(target: LatLng(p.lat, p.lon), zoom: zoom, bearing: 0));
    animate ? c.animateCamera(u, duration: const Duration(milliseconds: 600)) : c.moveCamera(u);
  }

  void _fit() {
    final c = _c;
    final me = _pos;
    final pts = [...widget.route, if (widget.destination != null) widget.destination!, if (me != null) (me.lon, me.lat)];
    if (c == null || pts.length < 2) return;
    var s = pts.first.$2, n = s, w = pts.first.$1, e = w;
    for (final p in pts) {
      s = math.min(s, p.$2);
      n = math.max(n, p.$2);
      w = math.min(w, p.$1);
      e = math.max(e, p.$1);
    }
    c.moveCamera(CameraUpdate.newLatLngBounds(LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e)), left: 40 * widget.scale, top: 40 * widget.scale, right: 40 * widget.scale, bottom: 40 * widget.scale));
  }

  void _zoom(int by) => _c?.animateCamera(by > 0 ? CameraUpdate.zoomIn() : CameraUpdate.zoomOut());

  @override
  Widget build(BuildContext context) {
    final p = _pos;
    // The map never takes the remote's focus (a touch on it used to leave the arrows there).
    return ExcludeFocus(
      child: MapLibreMap(
      styleString: widget.style,
      initialCameraPosition: CameraPosition(target: p == null ? const LatLng(55.6761, 12.5683) : LatLng(p.lat, p.lon), zoom: widget.zoom),
      onMapCreated: (c) => _c = c,
      onStyleLoadedCallback: _styleLoaded,
      onCameraMoveStarted: (reason) {
        if (reason == CameraMoveReason.gesture) widget.control.following = false;
      },
      // North is always up; the map is turned by nobody.
      compassEnabled: false,
      rotateGesturesEnabled: false,
      tiltGesturesEnabled: false,
      scrollGesturesEnabled: widget.interactive,
      zoomGesturesEnabled: widget.interactive,
      doubleClickZoomEnabled: widget.interactive,
      trackCameraPosition: true,
      // Korie writes the attribution itself, where the mockups put it.
      attributionEnabled: false,
      logoEnabled: false,
      gestureRecognizers: widget.interactive ? {Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer())} : null,
      foregroundLoadColor: const Color(0xFF3B4660),
      // A TextureView: the map is drawn into Flutter's own picture, so it moves with every
      // frame on every device (with a SurfaceView some boxes showed only the first frame).
      androidView: const AndroidMapView(surface: AndroidMapSurface.textureView),
      ),
    );
  }
}

/// Sizes of the mockups (drawn at 1280×720) on this screen.
double mockScale(double height) => height / 720;
