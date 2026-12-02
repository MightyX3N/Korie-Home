import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'android.dart';
import 'ui/motion.dart';

class Profile {
  Profile(this.id, this.name, this.color, {this.pin, Map<String, Map<String, Object?>>? links}) : links = links ?? {};
  final String id;
  String name;
  int color;

  /// A 4-digit PIN asked when this profile is picked; null for none.
  String? pin;

  /// Accounts in add-ons that this profile is, by add-on id: {id, name, password}.
  /// Picking the profile signs these in (a Jellyfin user, for example).
  final Map<String, Map<String, Object?>> links;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'color': color, if (pin != null) 'pin': pin, if (links.isNotEmpty) 'links': links};

  static Profile fromJson(Map<String, dynamic> m) => Profile(
    m['id'] as String,
    m['name'] as String,
    m['color'] as int,
    pin: m['pin'] as String?,
    links: {
      for (final e in ((m['links'] as Map?) ?? const {}).entries)
        if (e.value is Map) '${e.key}': (e.value as Map).cast<String, Object?>(),
    },
  );
}

/// Everything Korie remembers. Each profile has its own app order, hidden apps, background and
/// top-shelf choices.
class Store extends ChangeNotifier {
  Store._(this._p);
  final SharedPreferences _p;
  static const maxProfiles = 8;
  static const settingsId = 'korie.settings';
  static const folderId = 'korie.folder';
  static const browserId = 'korie.browser';
  static const storeId = 'korie.store';
  static const radioId = 'korie.radio';
  static const mapsId = 'korie.maps';

  static Future<Store> open() async {
    final s = Store._(await SharedPreferences.getInstance());
    s._loadProfiles();
    return s;
  }

  // ------------------------------------------------------------- profiles

  final List<Profile> profiles = [];
  late String currentId;

  Profile get current => profiles.firstWhere((p) => p.id == currentId, orElse: () => profiles.first);

  void _loadProfiles() {
    final raw = _p.getString('profiles');
    if (raw != null) {
      for (final e in jsonDecode(raw) as List) {
        profiles.add(Profile.fromJson(e as Map<String, dynamic>));
      }
    }
    if (profiles.isEmpty) {
      profiles.add(Profile('p1', 'Me', 0));
      _saveProfiles();
    }
    currentId = _p.getString('current') ?? profiles.first.id;
    // Who's Watching "Off" from Korie 2.3/2.4 went straight into the last profile: now that is
    // "Start as" that profile.
    if (_p.getBool('ask.who') == false && !_p.containsKey('start.as')) _p.setString('start.as', currentId);
    _p.remove('ask.who');
  }

  void _saveProfiles() => _p.setString('profiles', jsonEncode(profiles.map((p) => p.toJson()).toList()));

  void choose(Profile p) {
    currentId = p.id;
    _p.setString('current', p.id);
    notifyListeners();
  }

  bool get canAddProfile => profiles.length < maxProfiles;

  Profile? addProfile(String name) {
    if (!canAddProfile || name.trim().isEmpty) return null;
    var n = 1;
    while (profiles.any((p) => p.id == 'p$n')) {
      n++;
    }
    final used = profiles.map((p) => p.color).toSet();
    var color = 0;
    while (used.contains(color) && color < 7) {
      color++;
    }
    final p = Profile('p$n', name.trim(), color);
    profiles.add(p);
    _saveProfiles();
    notifyListeners();
    return p;
  }

  void renameProfile(Profile p, String name) {
    if (name.trim().isEmpty) return;
    p.name = name.trim();
    _saveProfiles();
    notifyListeners();
  }

  void setPin(Profile p, String? pin) {
    p.pin = (pin == null || pin.isEmpty) ? null : pin;
    _saveProfiles();
    notifyListeners();
  }

  void setLink(Profile p, String addonId, Map<String, Object?>? user) {
    if (user == null) {
      p.links.remove(addonId);
    } else {
      p.links[addonId] = user;
    }
    _saveProfiles();
    notifyListeners();
  }

  /// Makes the profiles exactly [people] (setup's Link Profiles): a person whose name matches a
  /// profile keeps that profile, with its apps and order; the other profiles are removed.
  void replaceProfiles(List<({String name, Map<String, Map<String, Object?>> links})> people) {
    final keep = <Profile>[];
    for (final person in people.take(maxProfiles)) {
      final old = profiles.where((p) => p.name.toLowerCase() == person.name.toLowerCase() && !keep.contains(p)).firstOrNull;
      if (old != null) {
        old.links
          ..clear()
          ..addAll(person.links);
        keep.add(old);
        continue;
      }
      var n = 1;
      while (profiles.any((p) => p.id == 'p$n') || keep.any((p) => p.id == 'p$n')) {
        n++;
      }
      keep.add(Profile('p$n', person.name, keep.length % 8, links: person.links));
    }
    if (keep.isEmpty) return;
    for (final gone in profiles.where((p) => !keep.contains(p)).toList()) {
      for (final k in _p.getKeys().where((k) => k.startsWith('${gone.id}.')).toList()) {
        _p.remove(k);
      }
    }
    profiles
      ..clear()
      ..addAll(keep);
    if (!profiles.any((p) => p.id == currentId)) currentId = profiles.first.id;
    _p.setString('current', currentId);
    _saveProfiles();
    notifyListeners();
  }

  // ------------------------------------------------------------- setup and place

  /// Data of this profile's own (the browser's tabs and favourites), as JSON.
  Object? profileData(String key) {
    final raw = _p.getString(_k(key));
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  void setProfileData(String key, Object? value) => _p.setString(_k(key), jsonEncode(value));

  bool get setupDone => _p.getBool('setup.done') ?? false;

  /// Who's Watching when the TV wakes or starts: null asks, else the id of the profile Korie
  /// starts as (its PIN, if it has one, is still asked).
  String? get startAs {
    final id = _p.getString('start.as');
    return id != null && profiles.any((p) => p.id == id) ? id : null;
  }

  void setStartAs(String? id) {
    if (id == null) {
      _p.remove('start.as');
    } else {
      _p.setString('start.as', id);
    }
    notifyListeners();
  }

  Profile? get startProfile => profiles.where((p) => p.id == startAs).firstOrNull;

  /// Motion (Control Center): 0 Full, 1 Reduced, 2 Off. For the whole TV, not each profile.
  int get motion => _p.getInt('motion') ?? 0;
  void setMotion(int level) {
    _p.setInt('motion', level);
    Motion.level = level;
    notifyListeners();
  }

  /// Android's navigation sounds when the focus moves and OK is pressed (Control Center).
  bool get sounds => _p.getBool('sounds') ?? true;
  void setSounds(bool on) {
    _p.setBool('sounds', on);
    notifyListeners();
  }

  /// Should Who's Watching show now that the TV has woken up? Not when Korie starts as a set
  /// profile; else with several profiles, or with one that has a PIN (it locks again).
  bool get pickOnWake => startAs == null && (profiles.length > 1 || current.pin != null);
  void setSetupDone() => _p.setBool('setup.done', true);

  /// Where Korie is, for the weather, the map and local radio: {mode: device|city|ip, name, lat, lon}.
  Map<String, Object?> get location {
    final raw = _p.getString('location');
    return raw == null ? const {'mode': 'ip'} : (jsonDecode(raw) as Map).cast<String, Object?>();
  }

  void setLocation(Map<String, Object?> v) {
    _p.setString('location', jsonEncode(v));
    notifyListeners();
  }

  // ------------------------------------------------------------- in a car

  /// TV or car layout: auto (a car when the device has GPS or has been driven), car or tv.
  String get layout => _p.getString('car.layout') ?? 'auto';
  void setLayout(String v) {
    _p.setString('car.layout', v);
    notifyListeners();
  }

  /// The map behind the apps on Home: always, or only during a route.
  bool get mapAlways => _p.getBool('car.mapAlways') ?? true;
  void setMapAlways(bool v) {
    _p.setBool('car.mapAlways', v);
    notifyListeners();
  }

  /// Navigation reads out the turns.
  bool get voice => _p.getBool('car.voice') ?? true;
  void setVoice(bool v) {
    _p.setBool('car.voice', v);
    notifyListeners();
  }

  /// Android's navigation bar stays hidden (swipe up from the bottom edge to show it).
  bool get hideNavBar => _p.getBool('car.hideNavBar') ?? true;
  void setHideNavBar(bool v) {
    _p.setBool('car.hideNavBar', v);
    notifyListeners();
  }

  /// The map's colours: auto (dark after sunset, light in the day), dark or light.
  String get mapColours => _p.getString('car.mapColours') ?? 'auto';
  void setMapColours(String v) {
    _p.setString('car.mapColours', v);
    notifyListeners();
  }

  /// Maps' saved places: home and work, {name, detail, lat, lon}.
  Map<String, Object?>? savedPlace(String which) {
    final raw = _p.getString('car.place.$which');
    return raw == null ? null : (jsonDecode(raw) as Map).cast<String, Object?>();
  }

  void setSavedPlace(String which, Map<String, Object?>? v) {
    v == null ? _p.remove('car.place.$which') : _p.setString('car.place.$which', jsonEncode(v));
    notifyListeners();
  }

  /// Places navigated to, the latest first (at most 8).
  List<Map<String, Object?>> get recentPlaces => [
    for (final s in _p.getStringList('car.recent') ?? const <String>[]) (jsonDecode(s) as Map).cast<String, Object?>(),
  ];

  void addRecentPlace(Map<String, Object?> v) {
    final key = '${v['name']}|${v['lat']}|${v['lon']}';
    final list = recentPlaces.where((p) => '${p['name']}|${p['lat']}|${p['lon']}' != key).toList();
    _p.setStringList('car.recent', [jsonEncode(v), ...list.take(7).map(jsonEncode)]);
    notifyListeners();
  }

  void recolourProfile(Profile p) {
    p.color = (p.color + 1) % 8;
    _saveProfiles();
    notifyListeners();
  }

  void deleteProfile(Profile p) {
    if (profiles.length <= 1) return;
    profiles.removeWhere((x) => x.id == p.id);
    for (final k in _p.getKeys().where((k) => k.startsWith('${p.id}.')).toList()) {
      _p.remove(k);
    }
    if (currentId == p.id) currentId = profiles.first.id;
    _p.setString('current', currentId);
    _saveProfiles();
    notifyListeners();
  }

  String _k(String key) => '${current.id}.$key';

  // ------------------------------------------------------------- apps on Home

  /// The apps in Home order for this profile: saved order first, new apps at the end.
  List<String> order(List<App> apps) {
    final ids = apps.map((a) => a.id).toSet();
    // The Radio add-on's tile (Korie up to 2.14) is Korie's own Radio card now, in the same place.
    final saved = [for (final id in _p.getStringList(_k('order')) ?? const <String>[]) id == 'addon:radio' ? radioId : id].where(ids.contains).toList();
    final rest = apps.where((a) => !saved.contains(a.id)).toList()..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    // The Store starts as the first app in the dock; the user can move it anywhere after that.
    // In a car Maps and Radio start first instead.
    final car = rest.any((a) => a.id == mapsId);
    final front = car
        ? [for (final id in [mapsId, radioId]) if (rest.any((a) => a.id == id)) id]
        : (rest.any((a) => a.id == storeId) && !_p.containsKey(_k('order.store')) ? [storeId] : const <String>[]);
    return [...front, ...saved, ...rest.map((a) => a.id).where((id) => !front.contains(id))];
  }

  void saveOrder(List<String> ids) {
    _p.setStringList(_k('order'), ids);
    if (ids.contains(storeId)) _p.setBool(_k('order.store'), true);
    notifyListeners();
  }

  void resetLayout() {
    _p.remove(_k('order'));
    notifyListeners();
  }

  Set<String> get hidden => (_p.getStringList(_k('hidden')) ?? const []).toSet();

  void setHidden(String id, bool hide) {
    final h = hidden;
    hide ? h.add(id) : h.remove(id);
    _p.setStringList(_k('hidden'), h.toList());
    notifyListeners();
  }

  // ------------------------------------------------------------- top shelf and look

  bool get showContinue => _p.getBool(_k('shelf.continue')) ?? true;
  bool get showAppRows => _p.getBool(_k('shelf.apps')) ?? true;
  void setShowContinue(bool v) {
    _p.setBool(_k('shelf.continue'), v);
    notifyListeners();
  }

  void setShowAppRows(bool v) {
    _p.setBool(_k('shelf.apps'), v);
    notifyListeners();
  }

  /// Carousel items the user removed (Hold OK → Remove); they come back once watched again.
  Set<String> get removed => (_p.getStringList(_k('shelf.removed')) ?? const []).toSet();
  void removeItem(String key) {
    _p.setStringList(_k('shelf.removed'), [...removed, key]);
    notifyListeners();
  }

  static const wallpapers = ['Aurora', 'Midnight', 'Sunset', 'Ocean', 'Graphite'];
  String get wallpaper => _p.getString(_k('wallpaper')) ?? 'Aurora';
  void setWallpaper(String w) {
    _p.setString(_k('wallpaper'), w);
    notifyListeners();
  }
}
