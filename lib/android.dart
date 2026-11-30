import 'dart:io' show Platform;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class App {
  App({required this.id, required this.label, this.banner, this.icon, this.color = 0xFF2C2C30, this.system = false});
  final String id;
  final String label;
  final Uint8List? banner;
  final Uint8List? icon;
  final int color;
  final bool system;
}

/// One carousel item: Continue Watching from an app's Watch Next list, or an item from an app's own row.
class ShelfItem {
  ShelfItem(Map m)
    : kind = m['kind'] as String? ?? 'app',
      key = m['key'] as String? ?? '',
      pkg = m['pkg'] as String? ?? '',
      app = m['app'] as String? ?? '',
      appIcon = m['appIcon'] as Uint8List?,
      title = m['title'] as String? ?? '',
      episode = m['episode'] as String? ?? '',
      overview = m['overview'] as String? ?? '',
      tag = m['tag'] as String? ?? '',
      left = (m['left'] as num?)?.toInt() ?? -1,
      progress = (m['progress'] as num?)?.toDouble() ?? -1,
      link = m['link'] as String? ?? '',
      art = m['art'] as Uint8List?,
      addon = m['addon'] as String?,
      data = m['data'] as Map<String, Object?>?;
  final String kind, key, pkg, app, title, episode, overview, tag, link;
  final Uint8List? appIcon, art;

  /// For an add-on's item: the add-on, and the item table as the add-on gave it.
  final String? addon;
  final Map<String, Object?>? data;
  final int left;
  final double progress;

  bool get isContinue => kind == 'continue';

  /// "Jellyfin · S1 E2 Cat's in the Bag... · 14 min left"
  String get meta {
    final parts = <String>[app];
    if (tag.isNotEmpty) parts.add(tag);
    if (episode.isNotEmpty) parts.add(episode);
    if (left > 0) parts.add(left >= 60 ? '${left ~/ 60} h ${left % 60} min left' : '$left min left');
    return parts.join('  ·  ');
  }

  String get button => (isContinue || addon != null) && progress > 0 ? 'Resume' : (addon != null ? 'Play' : 'Open');
}

/// Talks to Android (Korie's MainActivity). On other systems the calls return nothing for now.
class Android {
  static const _ch = MethodChannel('korie/android');
  static bool get on => testOn ?? Platform.isAndroid;

  /// Tests: talk to a stand-in channel as if on Android.
  @visibleForTesting
  static bool? testOn;

  static final _listeners = <String, void Function()>{};
  static final _extra = <String, List<void Function()>>{};

  /// Android tells Flutter things: 'appsChanged'.
  static void listen(String event, void Function() f) {
    if (!on) return;
    _listeners[event] = f;
    _handle();
  }

  /// Like [listen], for a screen that hears it only while it is open (stop with [unlisten]).
  static void also(String event, void Function() f) {
    if (!on) return;
    (_extra[event] ??= []).add(f);
    _handle();
  }

  static void unlisten(String event, void Function() f) => _extra[event]?.remove(f);

  /// What Android sent with the last of each event (setupProgress: {key, ok}).
  static final lastArgs = <String, Object?>{};

  static void _handle() => _ch.setMethodCallHandler((call) async {
    lastArgs[call.method] = call.arguments;
    _listeners[call.method]?.call();
    for (final f in [...?_extra[call.method]]) {
      f();
    }
  });

  static void onAppsChanged(void Function() f) => listen('appsChanged', f);

  static Future<List<App>> apps() async {
    if (!on) return [];
    final list = await _ch.invokeListMethod<Map>('apps') ?? [];
    return [
      for (final m in list)
        App(
          id: m['id'] as String,
          label: m['label'] as String,
          banner: m['banner'] as Uint8List?,
          icon: m['icon'] as Uint8List?,
          color: (m['color'] as num?)?.toInt() ?? 0xFF2C2C30,
          system: m['system'] as bool? ?? false,
        ),
    ];
  }

  static Future<void> launch(String id) async => on ? await _ch.invokeMethod('launch', id) : null;
  static Future<void> appInfo(String id) async => on ? await _ch.invokeMethod('appInfo', id) : null;
  static Future<void> uninstall(String id) async => on ? await _ch.invokeMethod('uninstall', id) : null;
  static Future<void> tvSettings() async => on ? await _ch.invokeMethod('tvSettings') : null;
  static Future<bool> listingsSupported() async => on && (await _ch.invokeMethod<bool>('tvListingsSupported') ?? false);
  static Future<bool> listingsGranted() async => on && (await _ch.invokeMethod<bool>('tvListingsGranted') ?? false);
  static Future<bool> askListings() async => on && (await _ch.invokeMethod<bool>('askTvListings') ?? false);

  static Future<({bool granted, List<ShelfItem> items})> shelf() async {
    if (!on) return (granted: false, items: <ShelfItem>[]);
    final m = await _ch.invokeMapMethod<String, dynamic>('shelf');
    if (m == null) return (granted: false, items: <ShelfItem>[]);
    return (granted: m['granted'] == true, items: [for (final i in (m['items'] as List? ?? [])) ShelfItem(i as Map)]);
  }

  static Future<bool> openUrl(String url) async => on && (await _ch.invokeMethod<bool>('openUrl', url) ?? false);

  // ------------------------------------------------------------------ Setup › Allow Everything

  /// way ("wireless" or "network"), developer, debugging, cable (on a network cable), and status:
  /// each of the eight permissions Korie needs, allowed or not.
  static Future<Map<String, Object?>> setupInfo() async =>
      on ? ((await _ch.invokeMethod<Map>('setupInfo'))?.cast<String, Object?>() ?? const {}) : const {};
  static Future<bool> openDeveloper() async => on && (await _ch.invokeMethod<bool>('openDeveloper') ?? false);

  /// This TV's pairing screen, when it is open: {host, port}.
  static Future<Map<String, Object?>?> findPairing() async =>
      on ? (await _ch.invokeMethod<Map>('findPairing'))?.cast<String, Object?>() : null;
  static Future<String> pairHere(String host, int port, String code) async =>
      on ? (await _ch.invokeMethod<String>('pairHere', {'host': host, 'port': port, 'code': code}) ?? 'failed') : 'failed';

  /// "ok", "pair" (needs pairing first) or "failed: …".
  static Future<String> connectHere() async => on ? (await _ch.invokeMethod<String>('connectHere') ?? 'failed') : 'failed';

  /// Gives Korie everything; Android reports each one through the "setupProgress" call.
  static Future<Map<String, Object?>> allowEverything() async =>
      on ? ((await _ch.invokeMethod<Map>('allowEverything'))?.cast<String, Object?>() ?? const {}) : const {};
  static Future<void> debuggingOff() async => on ? await _ch.invokeMethod('debuggingOff') : null;

  // ------------------------------------------------------------------ Control Center

  /// What Control Center shows: memory (0 to 1 used), network, precise (may Korie read the
  /// Wi-Fi name), dnd, dndAccess, audio, sleepLeft (minutes), canSleep, sleepWay
  /// ("admin", "accessibility" or "none").
  static Future<Map<String, Object?>> controls() async =>
      on ? ((await _ch.invokeMethod<Map>('controls'))?.cast<String, Object?>() ?? const {}) : const {};
  static Future<bool> sleepNow() async => on && (await _ch.invokeMethod<bool>('sleepNow') ?? false);
  static Future<bool> askSleep() async => on && (await _ch.invokeMethod<bool>('askSleep') ?? false);
  static Future<void> sleepTimer(int minutes) async => on ? await _ch.invokeMethod('sleepTimer', minutes) : null;

  /// Closes the apps opened from Korie since the last time: {apps, freed (MB)}.
  static Future<Map<String, Object?>> cleanMemory() async =>
      on ? ((await _ch.invokeMethod<Map>('cleanMemory'))?.cast<String, Object?>() ?? const {}) : const {};

  /// False when Korie has no notification access, which Android needs for it.
  static Future<bool> toggleDnd() async => on && (await _ch.invokeMethod<bool>('toggleDnd') ?? false);
  static Future<bool> askPreciseLocation() async => on && (await _ch.invokeMethod<bool>('askPreciseLocation') ?? false);

  /// Opens one of Android's settings screens by its action ("android.settings.WIFI_SETTINGS").
  static Future<bool> openSetting(String action) async => on && (await _ch.invokeMethod<bool>('openSetting', action) ?? false);
  /// Bluetooth: Android's Bluetooth settings, or on Google TV its "Pair remote or accessory" screen.
  static Future<bool> openBluetooth() async => on && (await _ch.invokeMethod<bool>('openBluetooth') ?? false);
  static Future<bool> search() async => on && (await _ch.invokeMethod<bool>('search') ?? false);

  /// Android's own navigation sound: "up", "down", "left", "right" or "select".
  static Future<void> sound(String kind) async => on ? await _ch.invokeMethod('sound', kind) : null;

  static Future<bool> notifAccess() async => on && (await _ch.invokeMethod<bool>('notifAccess') ?? false);
  static Future<bool> askNotifAccess() async => on && (await _ch.invokeMethod<bool>('askNotifAccess') ?? false);
  /// Whether Korie holds Android's home app role (null: this TV has no such role).
  static Future<bool?> homeRole() async => on ? await _ch.invokeMethod<bool>('homeRole') : null;

  /// The last Korie update Android would not install ({status, message}), once.
  static Future<Map?> installFailure() async => on ? await _ch.invokeMethod<Map>('installFailure') : null;

  /// Opened by the Home button (as the TV's home screen), not as an app.
  static Future<bool> openedAsHome() async => on && (await _ch.invokeMethod<bool>('openedAsHome') ?? false);
  static Future<bool> isDefaultHome() async => on && (await _ch.invokeMethod<bool>('isDefaultHome') ?? false);
  static Future<bool> askDefaultHome() async => on && (await _ch.invokeMethod<bool>('askDefaultHome') ?? false);
  static Future<bool> locationGranted() async => on && (await _ch.invokeMethod<bool>('locationGranted') ?? false);
  static Future<bool> askLocation() async => on && (await _ch.invokeMethod<bool>('askLocation') ?? false);
  static Future<({double lat, double lon})?> deviceLocation() async {
    if (!on) return null;
    final m = await _ch.invokeMethod<Map>('deviceLocation');
    return m == null ? null : (lat: (m['lat'] as num).toDouble(), lon: (m['lon'] as num).toDouble());
  }

  /// What other apps play or have paused; null without notification access.
  static Future<List<Map<String, Object?>>?> media() async {
    if (!on) return null;
    final l = await _ch.invokeMethod<List>('media');
    return l?.map((m) => (m as Map).cast<String, Object?>()).toList();
  }

  /// toggle (play/pause), stop or open, for another app's media.
  static Future<void> mediaAction(String pkg, String action) async => on ? await _ch.invokeMethod('mediaAction', {'pkg': pkg, 'action': action}) : null;

  /// The installed version of another app, or null when it is not installed.
  static Future<({int code, String name})?> packageInfo(String pkg) async {
    if (!on) return null;
    final m = await _ch.invokeMethod<Map>('packageInfo', pkg);
    if (m == null) return null;
    return (code: (m['code'] as num?)?.toInt() ?? 0, name: '${m['name'] ?? ''}');
  }

  /// The TV's time zone ("Europe/Copenhagen"), or '' when not known.
  static Future<String> timeZone() async => on ? (await _ch.invokeMethod<String>('timeZone') ?? '') : '';

  static Future<int> versionCode() async => on ? (await _ch.invokeMethod<int>('versionCode') ?? 0) : 0;


  /// Whether the TV has slept or restarted since this was last asked (then Who's Watching shows).
  static Future<bool> wokeUp() async => on && (await _ch.invokeMethod<bool>('wokeUp') ?? false);

  /// The TV's total memory (bytes) and whether Android calls it a low-memory device.
  static Future<({int total, bool low})> memoryInfo() async {
    if (!on) return (total: 0, low: false);
    final m = await _ch.invokeMethod<Map>('memoryInfo');
    return (total: (m?['total'] as num?)?.toInt() ?? 0, low: m?['low'] == true);
  }

  static Future<String> versionName() async => on ? (await _ch.invokeMethod<String>('versionName') ?? '') : '';

  /// How far the update being installed has downloaded: 0 to 100, or -1 when not known.
  static Future<int> installProgress() async => on ? (await _ch.invokeMethod<int>('installProgress') ?? 0) : 0;

  /// Korie's own version ("2.2"), read once at start.
  static String version = '';

  /// Downloads and installs a new Korie: 'ok', 'allow' (allow installing first) or an error.
  static Future<String> installApk(String url) async => on ? (await _ch.invokeMethod<String>('installApk', url) ?? 'failed') : 'not Android';

  /// Waits until Korie is in front again, after sending the viewer to a system settings screen.
  static Future<void> untilBack({Duration max = const Duration(minutes: 10)}) {
    if (!on) return Future.value();
    final c = Completer<void>();
    var left = false;
    late final AppLifecycleListener l;
    l = AppLifecycleListener(
      onStateChange: (s) {
        if (s != AppLifecycleState.resumed) {
          left = true;
        } else if (left && !c.isCompleted) {
          c.complete();
        }
      },
    );
    return c.future.timeout(max, onTimeout: () {}).whenComplete(l.dispose);
  }

  static Future<void> openItem(ShelfItem it) async => on ? await _ch.invokeMethod('openItem', {'link': it.link, 'pkg': it.pkg}) : null;
}
