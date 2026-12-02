import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../android.dart';
import '../store.dart';

/// Where the car is.
class CarPosition {
  const CarPosition(this.lat, this.lon, {this.speed = 0, this.bearing = -1});
  final double lat, lon;

  /// Metres a second, and degrees from north (-1 when unknown).
  final double speed, bearing;
}

/// A route Maps found: how long, how far, the line, and the main roads it follows.
class CarRoute {
  CarRoute(Map m)
    : distance = (m['distance'] as num).toDouble(),
      duration = (m['duration'] as num).toDouble(),
      line = _points(m['geometry']),
      via = [for (final v in (m['via'] as List? ?? const [])) '$v'];
  final double distance, duration;
  final List<(double lon, double lat)> line;
  final List<String> via;
}

List<(double, double)> _points(Object? flat) {
  final l = (flat as List?)?.cast<num>() ?? const <num>[];
  return [for (var i = 0; i + 1 < l.length; i += 2) (l[i].toDouble(), l[i + 1].toDouble())];
}

/// A turn: what kind (Ferrostar's maneuver type and modifier, e.g. TURN / SLIGHT_LEFT).
class Turn {
  const Turn(this.type, this.modifier);
  final String type, modifier;
}

/// What navigation shows while it runs.
class NavState {
  NavState(Map m)
    : active = m['active'] == true,
      arrived = m['arrived'] == true,
      destination = '${m['destination'] ?? ''}',
      next = '${m['next'] ?? ''}',
      nextTurn = Turn('${m['nextType'] ?? ''}', '${m['nextModifier'] ?? ''}'),
      nextIn = (m['nextIn'] as num?)?.toDouble() ?? 0,
      hasThen = m['hasThen'] == true,
      thenTurn = Turn('${m['thenType'] ?? ''}', '${m['thenModifier'] ?? ''}'),
      thenIn = (m['thenIn'] as num?)?.toDouble() ?? 0,
      distanceLeft = (m['distanceLeft'] as num?)?.toDouble() ?? 0,
      timeLeft = (m['timeLeft'] as num?)?.toDouble() ?? 0,
      rerouting = m['rerouting'] == true,
      line = _points(m['geometry']),
      at = m['lat'] is num ? CarPosition((m['lat'] as num).toDouble(), (m['lon'] as num).toDouble(), speed: (m['speed'] as num?)?.toDouble() ?? 0) : null;
  final bool active, arrived, hasThen, rerouting;
  final String destination, next;
  final Turn nextTurn, thenTurn;
  final double nextIn, thenIn, distanceLeft, timeLeft;
  final List<(double, double)> line;
  final CarPosition? at;

  DateTime get arrival => DateTime.now().add(Duration(seconds: timeLeft.round()));
}

/// Korie in a car: whether this is one, where it is, and navigation (KorieCar on Android).
class Car extends ChangeNotifier {
  Car._();
  static final instance = Car._();

  static const _ch = MethodChannel('korie/car');

  /// The device has GPS / a touchscreen / has been seen driving / can navigate (Android 7.1+).
  bool gps = false, touch = false, drove = false, canNavigate = false;
  bool _started = false;

  /// Where the car is (on the route while navigating), or null until known.
  final position = ValueNotifier<CarPosition?>(null);

  /// Navigation, while it runs (null otherwise).
  NavState? nav;

  @visibleForTesting
  static bool? testCar;

  /// Is Korie in a car? Settings › Car › Layout, or by itself: a device with GPS (TVs have none),
  /// or one that has been seen moving at driving speed.
  bool isCar(Store store) {
    if (testCar != null) return testCar!;
    return switch (store.layout) {
      'car' => true,
      'tv' => false,
      _ => gps || drove,
    };
  }

  Future<void> start() async {
    if (_started || !Android.on) return;
    _started = true;
    _ch.setMethodCallHandler((call) async {
      final a = call.arguments;
      if (call.method == 'location' && a is Map) {
        if (nav?.active == true) return;
        position.value = CarPosition(
          (a['lat'] as num).toDouble(),
          (a['lon'] as num).toDouble(),
          speed: (a['speed'] as num?)?.toDouble() ?? 0,
          bearing: (a['bearing'] as num?)?.toDouble() ?? -1,
        );
        if (!drove && position.value!.speed > 5.5) {
          // KorieCar remembers it once it has seen 5 seconds of it; ask again later.
          unawaited(_info());
        }
      } else if (call.method == 'nav' && a is Map) {
        final n = NavState(a);
        nav = n.active ? n : null;
        if (n.at != null) position.value = n.at;
        notifyListeners();
      }
    });
    try {
      if (valhallaUrl.isNotEmpty) await _ch.invokeMethod('config', {'valhalla': valhallaUrl});
    } catch (_) {}
    await _info();
  }

  /// KORIE_VALHALLA is only for testing against a local server (Android has the public one).
  static const valhallaUrl = String.fromEnvironment('KORIE_VALHALLA');

  Future<void> _info() async {
    try {
      final m = await _ch.invokeMethod<Map>('info');
      final wasCar = gps || drove;
      gps = m?['gps'] == true;
      touch = m?['touch'] == true;
      drove = m?['drove'] == true;
      canNavigate = m?['navigation'] == true;
      if (wasCar != (gps || drove)) notifyListeners();
    } catch (e) {
      debugPrint('korie: car: $e');
    }
  }

  /// Positions while the map is on screen; false without location access.
  Future<bool> watch() async {
    if (!Android.on) return false;
    try {
      return await _ch.invokeMethod<bool>('locationStart') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> unwatch() async {
    if (!Android.on || nav != null) return;
    try {
      await _ch.invokeMethod('locationStop');
    } catch (_) {}
  }

  /// Routes from here to a place: the routes, or a message saying why there are none.
  Future<({List<CarRoute> routes, String? error})> route(double lat, double lon) async {
    try {
      final m = await _ch.invokeMethod<Map>('route', {'lat': lat, 'lon': lon});
      if (m == null) return (routes: <CarRoute>[], error: 'No route');
      if (m['error'] != null) return (routes: <CarRoute>[], error: '${m['error']}');
      return (routes: [for (final r in (m['routes'] as List)) CarRoute(r as Map)], error: null);
    } catch (e) {
      return (routes: <CarRoute>[], error: '$e');
    }
  }

  Future<bool> go(int index, String name, {required bool voice}) async {
    try {
      await _ch.invokeMethod('voice', voice);
      return await _ch.invokeMethod<bool>('start', {'index': index, 'name': name}) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> end() async {
    nav = null;
    notifyListeners();
    try {
      await _ch.invokeMethod('end');
    } catch (_) {}
  }

  Future<void> setVoice(bool on) async {
    try {
      await _ch.invokeMethod('voice', on);
    } catch (_) {}
  }

  /// For tests: navigation as Android would send it.
  @visibleForTesting
  void debugNav(NavState? n) {
    nav = n;
    if (n?.at != null) position.value = n!.at;
    notifyListeners();
  }
}

/// "180 m", "1.4 km", "12 km".
String distanceText(double metres) {
  if (metres < 950) return '${(metres / 10).round() * 10} m';
  final km = metres / 1000;
  return km < 10 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km';
}

/// "6 min", "1 h 5 min".
String durationText(double seconds) {
  final m = (seconds / 60).round().clamp(1, 100000);
  return m < 60 ? '$m min' : '${m ~/ 60} h ${m % 60} min';
}

String clockText(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Straight-line distance in metres.
double metresBetween(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final h = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(h.toDouble()));
}
