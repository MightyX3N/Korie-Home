import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'net.dart';
import 'android.dart';

/// One thing the top-right island can show.
class IslandItem {
  IslandItem({
    required this.key,
    required this.title,
    this.sub = '',
    this.art,
    this.image,
    this.icon,
    this.playing,
    this.onOk,
    this.onHold,
    this.onToggle,
    this.onNext,
    this.rank = 0,
  });

  final String key, title, sub;
  final Uint8List? art;
  final String? image; // a web address or a file
  final IconData? icon;

  /// true: playing (bars, OK on them pauses); false: paused; null: not media.
  final bool? playing;
  final Future<void> Function()? onOk, onHold, onToggle;

  /// The next song or station (the car's Home shows a button for it).
  final Future<void> Function()? onNext;

  /// Higher shows first: updates 40 (so one is never hidden behind what plays; what plays is
  /// then a small icon beside it), Korie's own player 30, an add-on playing 25, a page running in
  /// the background 22, other apps playing 20, add-ons 10, paused media 8.
  final int rank;
}

/// The top-right "island": what plays in other apps (notification access), Korie's own player
/// (Radio), and updates.
class Island extends ChangeNotifier {
  Island._();
  static final instance = Island._();

  final _sources = <String, List<IslandItem>>{};
  Timer? _poll;
  bool _started = false;

  /// Everything there is to show, the most important first.
  List<IslandItem> get items {
    final all = [for (final l in _sources.values) ...l];
    all.sort((a, b) {
      final r = b.rank.compareTo(a.rank);
      if (r != 0) return r;
      return (b.playing == true ? 1 : 0).compareTo(a.playing == true ? 1 : 0);
    });
    return all;
  }

  /// When each app's media was last seen playing: paused media leaves the island after a while.
  final Map<String, DateTime> _lastPlaying = {};
  static const pausedFor = Duration(minutes: 10);

  /// What to show now, or null for just the time, settings and profile.
  IslandItem? get top {
    IslandItem? best;
    for (final l in _sources.values) {
      for (final i in l) {
        if (best == null || i.rank > best.rank || (i.rank == best.rank && i.playing == true && best.playing != true)) best = i;
      }
    }
    return best;
  }

  /// Korie's own parts (the player) set their item here.
  void set(String source, List<IslandItem> items) {
    _sources[source] = items;
    notifyListeners();
  }

  void start() {
    if (_started) return;
    _started = true;
    Android.listen('mediaChanged', refreshMedia);
    refreshAll();
    // Media sessions announce themselves; this catches access given later and missed changes.
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => refreshAll());
    // An update found before shows at once; then a fresh check right away (and every 3 hours,
    // and when the TV wakes: [woke]).
    _loadFound().then((_) => checkUpdates());
    Timer.periodic(const Duration(hours: 3), (_) => checkUpdates());
  }

  /// The TV woke up: look for updates now, so one shows as soon as the TV is on.
  void woke() {
    _retries = 0; // a few tries again: the network may still be waking up
    checkUpdates();
  }

  static const _foundKey = 'update.found';
  int _retries = 0;

  /// What the last check found, kept so it shows the moment Korie starts.
  Future<void> _loadFound() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_foundKey);
      if (raw == null) return;
      final j = jsonDecode(raw) as Map;
      final a = j['app'];
      if (a is Map && ((a['code'] as num?)?.toInt() ?? 0) > await Android.versionCode()) {
        newApp = (version: '${a['version']}', apk: '${a['apk']}');
      }
      if (hasUpdate) _showUpdate();
    } catch (_) {}
  }

  Future<void> _saveFound(int code) async {
    try {
      final app = newApp;
      await (await SharedPreferences.getInstance()).setString(
        _foundKey,
        jsonEncode({
          if (app != null) 'app': {'version': app.version, 'apk': app.apk, 'code': code},
        }),
      );
    } catch (_) {}
  }

  Future<void> refreshAll() async {
    await refreshMedia();
  }

  Future<void> refreshMedia() async {
    final list = await Android.media();
    final now = DateTime.now();
    for (final m in list ?? const <Map<String, Object?>>[]) {
      // Media seen for the first time counts as just played, so a paused song stays a while.
      if (m['playing'] == true || !_lastPlaying.containsKey('${m['pkg']}')) _lastPlaying['${m['pkg']}'] = now;
    }
    _sources['media'] = [
      for (final m in list ?? const <Map<String, Object?>>[])
        // Paused for a long time: the app has most likely been left; don't keep showing it.
        if (m['playing'] == true || now.difference(_lastPlaying['${m['pkg']}']!) < pausedFor)
        IslandItem(
          key: 'media:${m['pkg']}',
          title: '${m['title']}',
          sub: '${m['sub'] ?? ''}',
          art: m['art'] as Uint8List?,
          playing: m['playing'] == true,
          rank: m['playing'] == true ? 20 : 8,
          onOk: () => Android.mediaAction('${m['pkg']}', 'open'),
          onToggle: () async {
            await Android.mediaAction('${m['pkg']}', 'toggle');
            await Future<void>.delayed(const Duration(milliseconds: 400));
            await refreshMedia();
          },
          onHold: () => Android.mediaAction('${m['pkg']}', 'stop'),
          onNext: () async {
            await Android.mediaAction('${m['pkg']}', 'next');
            await Future<void>.delayed(const Duration(milliseconds: 400));
            await refreshMedia();
          },
        ),
    ];
    notifyListeners();
  }

  /// KORIE_UPDATE_URL is only for testing against a local server.
  static const updateUrl = String.fromEnvironment('KORIE_UPDATE_URL', defaultValue: 'https://raw.githubusercontent.com/MightyX3N/Korie-Home/main/update.json');

  /// A newer Korie, as the last check found it.
  ({String version, String apk})? newApp;
  bool get hasUpdate => newApp != null;

  /// While updating: what is happening ("Downloading Korie 2.3 · 34%"), else null.
  String? updating;

  /// When the last check was made, and whether it could reach the update list.
  DateTime? checkedAt;
  bool checkFailed = false;

  /// A newer Korie (update.json in the repository).
  Future<void> checkUpdates() async {
    if (updating != null) return;
    // What could not be reached keeps what was found before (a found update never vanishes
    // because the network was not up yet).
    var appReached = true;
    var code = 0;
    try {
      final j = jsonDecode(utf8.decode(await download(updateUrl))) as Map;
      code = (j['code'] as num?)?.toInt() ?? 0;
      newApp = code > await Android.versionCode() && j['apk'] is String ? (version: '${j['version']}', apk: j['apk'] as String) : null;
    } catch (_) {
      appReached = false;
    }
    final failed = !appReached;
    checkedAt = DateTime.now();
    checkFailed = failed;
    // Just after the TV wakes the network may not be up yet: try again a few times.
    if (!appReached && _retries < 3) {
      _retries++;
      Timer(const Duration(seconds: 30), checkUpdates);
    } else if (appReached) {
      _retries = 0;
    }
    if (appReached) _saveFound(code);
    debugPrint('korie: update check: ${appReached ? (newApp?.version ?? 'up to date') : 'not reached'}');
    _showUpdate();
  }

  void _showUpdate() {
    final app = newApp;
    _sources['updates'] = [
      if (hasUpdate || updating != null)
        IslandItem(
          key: 'updates',
          title: updating == null ? 'Update ready' : 'Updating',
          sub: updating ?? (app != null ? 'Korie ${app.version}' : ''),
          icon: Icons.arrow_upward_rounded,
          rank: 40,
          onOk: installUpdates,
        ),
    ];
    notifyListeners();
  }

  void _status(String? s) {
    updating = s;
    _showUpdate();
  }

  /// Installs the Korie that [checkUpdates] found (Android closes Korie while it installs).
  /// The island shows how far it is, so a slow download does not look like nothing happening.
  Future<void> installUpdates() async {
    if (updating != null) return;
    try {
      final app = newApp;
      if (app != null) await _install('Korie', app.version, app.apk);
    } finally {
      updating = null;
    }
    await checkUpdates();
  }

  /// The app being installed, for what Android answers later (Play Protect, no space…).
  String _installing = 'Korie';

  /// Downloads an APK and hands it to Android's installer, showing how far it is in the island;
  /// first asks to allow Korie to install apps when that is needed. True when Android has it.
  Future<bool> _install(String name, String version, String apk) async {
    _installing = name;
    Future<String> run() async {
      _status('Downloading $name $version');
      final ticker = Timer.periodic(const Duration(milliseconds: 700), (_) async {
        final p = await Android.installProgress();
        if (updating != null && updating!.startsWith('Downloading')) {
          _status(p >= 100 ? 'Installing $name $version' : (p >= 0 ? 'Downloading $name $version · $p%' : 'Downloading $name $version'));
        }
      });
      try {
        return await Android.installApk(apk);
      } finally {
        ticker.cancel();
      }
    }

    var r = await run();
    if (r == 'allow') {
      // Android's screen to allow it is open; carry on when the viewer comes back.
      _status('Allow Korie to install apps');
      await Android.untilBack();
      r = await run();
    }
    if (r != 'ok') _say?.call(r == 'allow' ? 'Allow Korie to install apps, then try again' : '$name could not be installed: $r');
    return r == 'ok';
  }

  /// Installs or updates another app (the Korie Store's Get and Update). One at a time.
  Future<bool> installApp(String name, String version, String apk) async {
    if (updating != null) {
      _say?.call('Wait until ${_installing == 'Korie' ? 'the update' : _installing} has finished');
      return false;
    }
    try {
      return await _install(name, version, apk);
    } finally {
      _status(null);
    }
  }

  void Function(String)? _say;
  set say(void Function(String) f) {
    _say = f;
    Android.listen('installFailed', _installFailed);
  }

  /// Android did not install Korie's update after all (it reports later than the download).
  Future<void> _installFailed() async {
    final f = await Android.installFailure();
    if (f == null) return;
    _say?.call(installFailureText(f['status'] as int? ?? 1, '${f['message'] ?? ''}', _installing));
  }

  /// What to tell the person, by Android's installer status.
  static String installFailureText(int status, String message, [String name = 'Korie']) {
    final what = name == 'Korie' ? "Korie's update" : name;
    return switch (status) {
      // STATUS_FAILURE_BLOCKED: Play Protect (or a device policy) stopped it.
      2 =>
        "Play Protect stopped $what. In the Play Store, open Play Protect's settings and turn off scanning apps, try again in Korie, then turn scanning back on.",
      3 => 'Installing $name was cancelled', // STATUS_FAILURE_ABORTED
      6 => 'Not enough space for $name', // STATUS_FAILURE_STORAGE
      4 => 'The download of $name was broken; try again', // STATUS_FAILURE_INVALID
      _ => '$name could not be installed${message.isEmpty ? '' : ': $message'}',
    };
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }
}
