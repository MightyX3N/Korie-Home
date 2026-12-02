import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../android.dart';
import '../net.dart';
import '../player/player.dart';
import '../store.dart';

/// A station from the Radio Browser directory.
class Station {
  const Station({required this.id, required this.name, required this.url, this.favicon = '', this.tags = const [], this.country = ''});
  final String id, name, url, favicon, country;
  final List<String> tags;

  static Station? fromApi(Object? s) {
    if (s is! Map) return null;
    final name = '${s['name'] ?? ''}'.trim();
    final url = '${s['url_resolved'] ?? ''}'.trim();
    if (name.isEmpty || url.isEmpty || s['stationuuid'] is! String) return null;
    return Station(
      id: s['stationuuid'] as String,
      name: name,
      url: url,
      favicon: '${s['favicon'] ?? ''}'.trim(),
      country: '${s['countrycode'] ?? ''}',
      tags: [for (final t in '${s['tags'] ?? ''}'.split(',')) if (t.trim().isNotEmpty) t.trim().toLowerCase()],
    );
  }

  static Station? fromJson(Object? j) => j is Map && j['id'] is String
      ? Station(
          id: j['id'] as String,
          name: '${j['name']}',
          url: '${j['url']}',
          favicon: '${j['favicon'] ?? ''}',
          country: '${j['country'] ?? ''}',
          tags: [for (final t in (j['tags'] as List? ?? const [])) '$t'],
        )
      : null;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'url': url, 'favicon': favicon, 'country': country, 'tags': tags};
}

/// A row on the Radio page.
class StationRow {
  const StationRow(this.title, this.stations);
  final String title;
  final List<Station> stations;
}

/// Korie's radio: stations of one country (and near Korie's location) from Radio Browser
/// (https://www.radio-browser.info, a free community directory whose API any software may use).
/// The list is kept on the device, so the page and Search have stations at once, also offline.
class KorieRadio extends ChangeNotifier {
  KorieRadio._();
  static final instance = KorieRadio._();

  /// A separate one, for tests.
  KorieRadio.forTest();

  static const api = String.fromEnvironment('KORIE_RADIO_API', defaultValue: 'https://all.api.radio-browser.info');

  static const countries = [
    ('DK', 'Denmark'),
    ('SE', 'Sweden'),
    ('NO', 'Norway'),
    ('FI', 'Finland'),
    ('IS', 'Iceland'),
    ('DE', 'Germany'),
    ('NL', 'Netherlands'),
    ('BE', 'Belgium'),
    ('GB', 'United Kingdom'),
    ('IE', 'Ireland'),
    ('FR', 'France'),
    ('ES', 'Spain'),
    ('PT', 'Portugal'),
    ('IT', 'Italy'),
    ('CH', 'Switzerland'),
    ('AT', 'Austria'),
    ('PL', 'Poland'),
    ('CZ', 'Czechia'),
    ('GR', 'Greece'),
    ('TR', 'Turkey'),
    ('US', 'United States'),
    ('CA', 'Canada'),
    ('MX', 'Mexico'),
    ('BR', 'Brazil'),
    ('AR', 'Argentina'),
    ('AU', 'Australia'),
    ('NZ', 'New Zealand'),
    ('JP', 'Japan'),
    ('KR', 'South Korea'),
    ('IN', 'India'),
    ('ZA', 'South Africa')
,
  ];

  Store? _store;
  SharedPreferences? _p;
  File? _file;

  List<Station> stations = const [];
  List<Station> nearby = const [];

  /// While loading the lists; [error] when the last try failed (the kept lists stay).
  bool loading = false;
  String? error;

  /// The country picked in Radio's settings, or '' for automatic.
  String get countryChoice => _p?.getString('radio.country') ?? '';

  /// The country whose stations are shown: the one picked, else where Korie is, else the TV's
  /// time zone (Europe/Copenhagen: DK; a TV set to English is often not in an English-speaking
  /// country), else its language region (da_DK: DK), else the United States.
  String get country {
    final c = countryChoice;
    if (c.isNotEmpty) return c;
    final near = nearby.isEmpty ? '' : nearby.first.country;
    if (near.isNotEmpty) return near;
    final z = countryOfZone(_zone);
    if (z != null) return z;
    final m = RegExp(r'[_-]([A-Za-z]{2})\b').firstMatch(Platform.localeName);
    return m == null ? 'US' : m.group(1)!.toUpperCase();
  }

  String _zone = '';

  /// The country of a time zone, for the countries Radio offers.
  static String? countryOfZone(String zone) {
    if (zone.isEmpty) return null;
    const exact = {
      'Europe/Copenhagen': 'DK', 'Europe/Stockholm': 'SE', 'Europe/Oslo': 'NO', 'Europe/Helsinki': 'FI',
      'Atlantic/Reykjavik': 'IS', 'Europe/Berlin': 'DE', 'Europe/Amsterdam': 'NL', 'Europe/Brussels': 'BE',
      'Europe/London': 'GB', 'Europe/Dublin': 'IE', 'Europe/Paris': 'FR', 'Europe/Madrid': 'ES',
      'Europe/Lisbon': 'PT', 'Europe/Rome': 'IT', 'Europe/Zurich': 'CH', 'Europe/Vienna': 'AT',
      'Europe/Warsaw': 'PL', 'Europe/Prague': 'CZ', 'Europe/Athens': 'GR', 'Europe/Istanbul': 'TR',
      'America/Mexico_City': 'MX', 'America/Sao_Paulo': 'BR', 'America/Argentina/Buenos_Aires': 'AR',
      'Pacific/Auckland': 'NZ', 'Asia/Tokyo': 'JP', 'Asia/Seoul': 'KR', 'Asia/Kolkata': 'IN',
      'Asia/Calcutta': 'IN', 'Africa/Johannesburg': 'ZA', 'Pacific/Honolulu': 'US',
    };
    if (exact[zone] case final c?) return c;
    const canada = {'Toronto', 'Vancouver', 'Edmonton', 'Winnipeg', 'Halifax', 'St_Johns', 'Regina', 'Montreal'};
    if (zone.startsWith('America/')) {
      final city = zone.substring(8);
      if (canada.contains(city)) return 'CA';
      const us = {'New_York', 'Chicago', 'Denver', 'Los_Angeles', 'Phoenix', 'Anchorage', 'Detroit', 'Boise', 'Indiana/Indianapolis'};
      if (us.contains(city)) return 'US';
    }
    if (zone.startsWith('Australia/')) return 'AU';
    return null;
  }

  /// Takes over what the Radio add-on (Korie up to 2.14) had: the country picked there, whether
  /// to start the last station, and the last station. Only what Radio does not have yet.
  Future<void> adoptAddon(Directory addonData) async {
    final p = _p ??= await SharedPreferences.getInstance();
    try {
      final settings = _decode(File('${addonData.path}/radio/settings.json').readAsStringSync());
      if (settings is Map) {
        final c = settings['country'];
        if (c is String && c.isNotEmpty && p.getString('radio.country') == null) await p.setString('radio.country', c);
        if (settings['autostart'] == true && p.getBool('radio.autostart') == null) await p.setBool('radio.autostart', true);
      }
    } catch (_) {}
    try {
      final store = _decode(File('${addonData.path}/radio/store.json').readAsStringSync());
      final last = store is Map ? store['last'] : null;
      if (last is Map && last['url'] is String && p.getString('radio.last') == null) {
        await p.setString('radio.last', jsonEncode(Station(id: '${last['id'] ?? ''}', name: '${last['title'] ?? ''}', url: last['url'] as String).toJson()));
      }
    } catch (_) {}
  }

  String countryName(String code) => countries.where((c) => c.$1 == code).map((c) => c.$2).firstOrNull ?? code;

  bool get autostart => _p?.getBool('radio.autostart') ?? false;

  Station? get last => Station.fromJson(_decode(_p?.getString('radio.last')));

  static Object? _decode(String? s) {
    if (s == null) return null;
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  /// Reads the kept lists, freshens them, and starts the last station when that is set.
  Future<void> start(Store store) async {
    _store = store;
    KoriePlayer.instance.audio.onNext = next;
    _p ??= await SharedPreferences.getInstance();
    _zone = await Android.timeZone();
    try {
      _file = File('${(await getApplicationSupportDirectory()).path}/radio.json');
      final j = _decode(await _file!.readAsString());
      if (j is Map) {
        stations = [for (final s in (j['stations'] as List? ?? const [])) ?Station.fromJson(s)];
        nearby = [for (final s in (j['nearby'] as List? ?? const [])) ?Station.fromJson(s)];
      }
    } catch (_) {}
    notifyListeners();
    unawaited(refresh());
    if (autostart) unawaited(_startLast());
  }

  /// Where Korie is, when it knows: a city picked in setup, or the device's own location.
  Future<({double lat, double lon})?> _where() async {
    final l = _store?.location ?? const {};
    if (l['lat'] is num && l['lon'] is num) return (lat: (l['lat'] as num).toDouble(), lon: (l['lon'] as num).toDouble());
    if (l['mode'] == 'device') return Android.deviceLocation();
    return null;
  }

  /// Stations whose name has [name] in it, most listened first (Search).
  Future<List<Station>> searchByName(String name, {int limit = 12}) => _search({'name': name, 'limit': '$limit'});

  Future<List<Station>> _search(Map<String, String> q) async {
    final uri = Uri.parse('$api/json/stations/search').replace(queryParameters: {'hidebroken': 'true', 'order': 'clickcount', 'reverse': 'true', ...q});
    final list = jsonDecode(utf8.decode(await download(uri.toString(), timeout: const Duration(seconds: 15)))) as List;
    final seen = <String>{};
    // The directory has many copies of the big stations: one of each name.
    return [for (final s in list) if (Station.fromApi(s) case final st? when seen.add(st.name.toLowerCase())) st];
  }

  /// Fetches the stations near Korie and of the country.
  Future<void> refresh() async {
    if (loading) return;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final here = await _where();
      if (here != null) {
        nearby = await _search({'geo_lat': '${here.lat}', 'geo_long': '${here.lon}', 'geo_distance': '60000', 'limit': '40'});
      }
      stations = await _search({'countrycode': country, 'limit': '300'});
      await _file?.writeAsString(jsonEncode({'stations': [for (final s in stations) s.toJson()], 'nearby': [for (final s in nearby) s.toJson()]}));
    } catch (e) {
      debugPrint('korie: radio list not reached: $e');
      error = 'The station list could not be reached';
    }
    loading = false;
    notifyListeners();
  }

  /// The page's rows: near you, the most listened, then the biggest kinds of music.
  List<StationRow> get rows {
    final out = <StationRow>[];
    if (nearby.isNotEmpty) out.add(StationRow('Near You', nearby.take(20).toList()));
    if (stations.isNotEmpty) out.add(StationRow('Most Listened in ${countryName(country)}', stations.take(20).toList()));
    final byTag = <String, List<Station>>{};
    for (final s in stations) {
      for (final t in s.tags) {
        (byTag[t] ??= []).add(s);
      }
    }
    final tags = byTag.keys.where((t) => byTag[t]!.length >= 4).toList()..sort((a, b) => byTag[b]!.length.compareTo(byTag[a]!.length));
    for (final t in tags.take(8)) {
      out.add(StationRow(t[0].toUpperCase() + t.substring(1), byTag[t]!.take(20).toList()));
    }
    return out;
  }

  Future<void> play(Station s) async {
    await _p?.setString('radio.last', jsonEncode(s.toJson()));
    notifyListeners();
    await KoriePlayer.instance.audio.play(Track(url: s.url, title: s.name, image: s.favicon, source: 'Radio'));
    // The directory asks players to count a click when a station is started.
    unawaited(download('$api/json/url/${s.id}').then((_) {}, onError: (_) {}));
  }

  /// The next station after the one playing: in the list it is in (the country's stations, or
  /// those nearby), round to the start.
  Future<void> next() async {
    final now = KoriePlayer.instance.audio.now;
    for (final list in [stations, nearby]) {
      final i = list.indexWhere((s) => now != null && s.url == now.url && s.name == now.title);
      if (i >= 0 && list.length > 1) return play(list[(i + 1) % list.length]);
    }
    if (stations.isNotEmpty) return play(stations.first);
  }

  bool isPlaying(Station s) {
    final now = KoriePlayer.instance.audio.now;
    return now != null && now.source == 'Radio' && now.url == s.url && now.title == s.name;
  }

  Future<void> setCountry(String code) async {
    await _p?.setString('radio.country', code);
    stations = const [];
    notifyListeners();
    await refresh();
  }

  Future<void> setAutostart(bool on) async {
    await _p?.setBool('radio.autostart', on);
    notifyListeners();
  }

  /// "Start the last station when Korie starts": some devices (car boxes) take a minute to get
  /// online, so it tries every 5 seconds for up to 3 minutes.
  Future<void> _startLast() async {
    final s = last;
    if (s == null) return;
    for (var i = 0; i < 36; i++) {
      try {
        await download('$api/json/stats', timeout: const Duration(seconds: 4));
        await play(s);
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 5));
      }
    }
  }
}
