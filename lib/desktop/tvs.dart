import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_ask.dart';
import 'helper.dart';

const korie = 'io.github.mightyx3n.korie';

/// The TV's own home apps, which keep Home from opening Korie on most TVs: Google TV's setup app
/// (which turns Google TV Home back on if it is left on), Google TV Home, and Android TV's launcher
/// (the Shield's too). In this order: the setup app goes off first, so nothing is left to turn the
/// launcher back on. Korie's Home step turns off the ones a TV has; Restore turns them back on.
const stockHome = [
  'com.google.android.tungsten.setupwraith',
  'com.google.android.apps.tv.launcherx',
  'com.google.android.tvlauncher',
];

/// What each of [stockHome] is called on the TV.
const stockHomeNames = {
  'com.google.android.apps.tv.launcherx': 'Google TV Home',
  'com.google.android.tungsten.setupwraith': 'Google TV setup',
  'com.google.android.tvlauncher': 'Android TV Home',
};

/// Set Korie as Home first, and only if that worked turn the TV's own home apps off (the other way
/// round the TV is left with no home screen at all): every one the TV has, then twice more after a
/// moment, for any that something turned straight back on.
final homeCommand = 'cmd package set-home-activity $korie/.MainActivity && { '
    'for p in ${stockHome.join(' ')}; do pm path \$p >/dev/null 2>&1 && pm disable-user --user 0 \$p; done; '
    'for i in 1 2; do sleep 2; for p in ${stockHome.join(' ')}; do '
    'pm list packages -e --user 0 | grep -qx "package:\$p" && echo "\$p was on again" && pm disable-user --user 0 \$p; done; done; }; true';

/// Turns the TV's own home apps back on: the launcher first, then the setup app.
final restoreHomeCommand = 'for p in ${stockHome.reversed.join(' ')}; do pm path \$p >/dev/null 2>&1 && pm enable --user 0 \$p; done; true';

/// The eight permissions, in the order the desktop shows them (mockup 7).
const desktopPermissions = [
  ('restricted', 'Restricted settings'),
  ('secure', 'Protected settings'),
  ('accessibility', 'Accessibility switch'),
  ('home', 'Korie as Home'),
  ('notifications', 'Notification access'),
  ('location', 'Precise location'),
  ('listings', 'TV listings'),
  ('install', 'Install apps'),
];

/// [found]: seen on the network, not connected to yet (connecting makes the TV ask "Allow debugging?").
enum TvState { found, checking, unreachable, needsPairing, waitingForAllow, noKorie, ready, busy }

/// One TV on the network, as Korie desktop sees it.
class Tv {
  Tv(this.host);
  final String host;

  /// Wireless debugging's port (it changes when the setting is switched), or 5555 for Network/USB debugging.
  int? port;

  /// The port "Pair device with pairing code" listens on while it is open.
  int? pairingPort;

  String? name, model, version;
  int? code;
  int sdk = 0;
  Map<String, bool> status = const {};
  TvState state = TvState.found;

  /// Connected to on purpose (Connect, Add by Address, or earlier): only these are checked by
  /// themselves. A TV only found on the network is left alone, so it isn't asked anything.
  bool connected = false;
  String? problem;

  /// Busy doing something: what, for the button.
  String? doing;

  /// The accessibility services already on, kept when Korie's is added.
  String accessibilityNow = '';

  /// The TV's own home apps ([stockHome]) it has, still on and turned off, for the TV's main user
/// (where Korie is). Without --user, Android lists an app as on while any other profile has it on.
  List<String> stockOn = const [], stockOff = const [];

  /// What the last Install App did ("Installed …" or why not), shown on the card until the next one.
  String? installNote;
  bool installFailed = false;

  /// What the TV's Home button opens now.
  String? homeNow;

  String get target => '$host:${port ?? 5555}';
  /// Another home screen app chosen as Home on purpose (Install App › Set as Home): Korie isn't
  /// Home, and that isn't counted as missing. Updating Korie (or Allow Everything) makes Korie Home again.
  String? get otherHome {
    final h = homeNow;
    if (h == null || h.startsWith('$korie/') || stockOn.isNotEmpty) return null;
    if (h.startsWith('android/') || h.contains('FallbackHome') || h.contains('ResolverActivity')) return null;
    return h.split('/').first;
  }

  int get missing => status.entries.where((e) => !e.value && !(e.key == 'home' && otherHome != null)).length;
}

/// Korie desktop's list of TVs: found on the network or added by address, checked over adb.
class Tvs extends ChangeNotifier {
  Tvs({TvLink? link}) : _link = link; // ignore: prefer_initializing_formals
  TvLink? _link;
  final list = <Tv>[];
  Timer? _look;
  bool _looking = false;

  /// The newest Korie for TVs: {version, code, apk}.
  Map<String, Object?>? latest;

  Future<TvLink> get helper async => _link ??= await Helper.get();

  /// Where saved TVs are kept (Korie desktop and Korie on a TV keep their own lists).
  String prefsKey = 'desktop.tvs';

  /// The newest Korie is known already (on a TV: its own); nothing to fetch.
  bool fetchLatest = true;

  Future<void> start() async {
    final p = await SharedPreferences.getInstance();
    for (final a in p.getStringList(prefsKey) ?? const <String>[]) {
      final at = a.split(':');
      list.add(Tv(at[0])
        ..port = at.length > 1 ? int.tryParse(at[1]) : null
        ..connected = true);
    }
    notifyListeners();
    // Once at start, the TVs connected to before (they know this PC: nothing is asked).
    for (final t in [...list]) {
      refresh(t);
    }
    if (fetchLatest) _latest();
    _discover();
    _scan();
    var tick = 0;
    _look = Timer.periodic(const Duration(seconds: 10), (_) {
      _discover();
      if (++tick % 6 == 0) _scan();
    });
  }

  @override
  void dispose() {
    _look?.cancel();
    super.dispose();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(prefsKey, [for (final t in list) if (t.connected) '${t.host}:${t.port ?? 5555}']);
  }

  Tv _tv(String host) => list.firstWhere((t) => t.host == host, orElse: () {
        final t = Tv(host);
        list.add(t);
        return t;
      });

  Future<void> _discover() async {
    if (_looking) return;
    _looking = true;
    try {
      final found = await (await helper).discover();
      for (final f in found) {
        final host = f['host'] as String?;
        final port = (f['port'] as num?)?.toInt();
        if (host == null || port == null || f['self'] == true) continue;
        final t = _tv(host);
        switch (f['kind']) {
          case 'pairing':
            t.pairingPort = port;
          case 'connect':
          case 'network':
            // A TV that works keeps its port; a found one learns it. Only a connected TV that
            // can't be reached is tried again, once, when it announces a new port.
            if (t.state == TvState.ready || t.doing != null || t.port == port) break;
            final retry = t.connected && t.state == TvState.unreachable && t.port != null;
            t.port = port;
            if (retry) refresh(t);
        }
      }
      notifyListeners();
    } catch (e) {
      debugPrint('korie desktop: discover: $e');
    } finally {
      _looking = false;
    }
  }

  bool _scanning = false;

  /// Looks on this computer's networks for TVs with USB or Network debugging on (port 5555): they
  /// don't announce themselves, and this works whether the PC is on Wi-Fi or a cable.
  Future<void> _scan() async {
    if (_scanning || !scanNetwork) return;
    _scanning = true;
    try {
      final hosts = <String>{};
      final mine = <String>{};
      for (final n in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in n.addresses) {
          if (a.isLoopback || a.isLinkLocal) continue;
          mine.add(a.address);
          final prefix = a.address.substring(0, a.address.lastIndexOf('.'));
          for (var i = 1; i < 255; i++) {
            hosts.add('$prefix.$i');
          }
        }
      }
      hosts.removeAll(mine);
      final found = <String>[];
      final all = hosts.toList();
      for (var i = 0; i < all.length; i += 64) {
        await Future.wait([
          for (final h in all.skip(i).take(64))
            Socket.connect(h, 5555, timeout: const Duration(milliseconds: 500)).then((s) {
              s.destroy();
              found.add(h);
            }, onError: (_) {}),
        ]);
      }
      for (final h in found) {
        final isNew = !list.any((t) => t.host == h);
        final t = _tv(h);
        if (isNew) t.port = 5555;
      }
      notifyListeners();
    } catch (e) {
      debugPrint('korie desktop: scan: $e');
    } finally {
      _scanning = false;
    }
  }

  /// Off in tests.
  bool scanNetwork = true;

  /// Connects to a found TV (it asks "Allow debugging?" the first time) and remembers it.
  Future<void> connect(Tv t) async {
    t.connected = true;
    await refresh(t);
  }

  /// A TV by its address ("192.168.1.40" or "192.168.1.40:5555").
  Future<void> add(String address) async {
    final at = address.trim().split(':');
    if (at.first.isEmpty) return;
    // Exactly what was typed: its port, or 5555 (USB and Network debugging), even for a TV already listed.
    final t = _tv(at.first)
      ..port = at.length > 1 ? int.tryParse(at[1]) ?? 5555 : 5555
      ..connected = true;
    notifyListeners();
    await refresh(t);
  }

  @visibleForTesting
  static String get statusCommand => _statusCommand;

  static final _statusCommand = '''
echo "model=\$(getprop ro.product.model)"
echo "name=\$(settings get global device_name)"
echo "sdk=\$(getprop ro.build.version.sdk)"
D=\$(dumpsys package $korie 2>/dev/null)
echo "version=\$(echo "\$D" | grep -m1 versionName= | sed 's/.*versionName=//')"
echo "code=\$(echo "\$D" | grep -m1 versionCode= | sed 's/.*versionCode=\\([0-9]*\\).*/\\1/')"
echo "perms=\$(echo "\$D" | grep -E 'ACCESS_FINE_LOCATION: granted=true|READ_TV_LISTINGS: granted=true|WRITE_SECURE_SETTINGS: granted=true' | tr -d ' ' | sort -u | tr '\\n' ' ')"
echo "acc=\$(settings get secure enabled_accessibility_services)"
echo "lis=\$(settings get secure enabled_notification_listeners)"
echo "home=\$(cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME 2>/dev/null | tail -n1)"
echo "install=\$(appops get $korie REQUEST_INSTALL_PACKAGES 2>/dev/null)"
echo "restricted=\$(appops get $korie ACCESS_RESTRICTED_SETTINGS 2>/dev/null)"
echo "stockon=\$(pm list packages -e --user 0 2>/dev/null | sed 's/^package://' | grep -xE '${stockHome.join('|').replaceAll('.', r'\.')}' | tr '\\n' ' ')"
echo "stockoff=\$(pm list packages -d --user 0 2>/dev/null | sed 's/^package://' | grep -xE '${stockHome.join('|').replaceAll('.', r'\.')}' | tr '\\n' ' ')"
''';

  /// Reads the TV's name, Korie's version and the eight permissions.
  Future<void> refresh(Tv t) async {
    if (t.doing == null) t.state = TvState.checking;
    notifyListeners();
    try {
      String out;
      try {
        out = await (await helper).shell(t.target, _statusCommand);
      } on HelperError catch (e) {
        // The announced Wireless debugging port didn't answer: USB and Network debugging use 5555.
        if (e.needsPairing || e.notAllowed || t.port == 5555) rethrow;
        try {
          out = await (await helper).shell('${t.host}:5555', _statusCommand);
          t.port = 5555;
        } on HelperError catch (e2) {
          if (e2.needsPairing || e2.notAllowed) rethrow;
          throw HelperError('port ${t.port}: ${e.message}; port 5555: ${e2.message}');
        }
      }
      _read(t, out);
      t.problem = null;
      _save();
    } on HelperError catch (e) {
      t.state = e.needsPairing ? TvState.needsPairing : (e.notAllowed ? TvState.waitingForAllow : TvState.unreachable);
      t.problem = e.message;
    } catch (e) {
      t.state = TvState.unreachable;
      t.problem = '$e';
    }
    notifyListeners();
  }

  @visibleForTesting
  static Map<String, String> parse(String out) => {
        for (final l in const LineSplitter().convert(out))
          if (l.contains('=')) l.substring(0, l.indexOf('=')): l.substring(l.indexOf('=') + 1).trim(),
      };

  void _read(Tv t, String out) {
    final v = parse(out);
    t.model = v['model'];
    final name = v['name'];
    t.name = name == null || name.isEmpty || name == 'null' ? null : name;
    t.sdk = int.tryParse(v['sdk'] ?? '') ?? 0;
    t.version = (v['version'] ?? '').isEmpty ? null : v['version'];
    t.code = int.tryParse(v['code'] ?? '');
    if (t.version == null) {
      t.state = TvState.noKorie;
      t.status = const {};
      return;
    }
    List<String> words(String? x) => (x ?? '').split(' ').where((w) => w.isNotEmpty).toList();
    t.stockOn = words(v['stockon']);
    t.stockOff = words(v['stockoff']);
    t.homeNow = (v['home'] ?? '').isEmpty ? null : v['home'];
    final perms = v['perms'] ?? '';
    final restricted = v['restricted'] ?? '';
    t.status = {
      'restricted': t.sdk < 33 || !RegExp(r'ACCESS_RESTRICTED_SETTINGS: (deny|ignore|errored)').hasMatch(restricted),
      'secure': perms.contains('WRITE_SECURE_SETTINGS:granted=true'),
      'accessibility': (v['acc'] ?? '').split(':').any((s) => s.startsWith('$korie/')),
      // Home opens Korie only once the TV's own home apps are off as well.
      // Home opens Korie only once all of the TV's own home apps are off.
      'home': (v['home'] ?? '').startsWith('$korie/') && t.stockOn.isEmpty,
      'notifications': (v['lis'] ?? '').split(':').any((s) => s.startsWith('$korie/')),
      'location': perms.contains('ACCESS_FINE_LOCATION:granted=true'),
      'listings': perms.contains('READ_TV_LISTINGS:granted=true'),
      'install': (v['install'] ?? '').contains(': allow'),
    };
    t.accessibilityNow = v['acc'] ?? '';
    if (t.doing == null) t.state = TvState.ready;
  }

  /// Pairs with the code from "Pair device with pairing code" (Wireless debugging).
  Future<String?> pair(Tv t, String code) async {
    final port = t.pairingPort;
    if (port == null) return 'Open Pair device with pairing code on the TV first. Korie finds it by itself.';
    t.doing = 'Pairing…';
    notifyListeners();
    try {
      await (await helper).pair('${t.host}:$port', code);
      t.pairingPort = null;
      t.doing = null;
      await refresh(t);
      return null;
    } on HelperError catch (e) {
      t.doing = null;
      notifyListeners();
      return e.message.contains('six digits') ? 'The pairing code is six digits.' : 'That code didn\'t work. Check the code on the TV and try again.';
    }
  }

  /// The same commands Korie's own setup runs on the TV, one permission at a time.
  Future<void> allowEverything(Tv t) async {
    t.doing = 'Allowing…';
    t.state = TvState.busy;
    notifyListeners();
    final power = '$korie/$korie.KoriePower';
    final others = t.accessibilityNow.split(':').where((s) => s.isNotEmpty && s != 'null' && !s.startsWith('$korie/'));
    final steps = {
      'restricted': 'appops set $korie ACCESS_RESTRICTED_SETTINGS allow',
      'secure': 'pm grant $korie android.permission.WRITE_SECURE_SETTINGS',
      'accessibility': "settings put secure enabled_accessibility_services '${[...others, power].join(':')}'; settings put secure accessibility_enabled 1",
      'home': homeCommand,
      'notifications': 'cmd notification allow_listener $korie/$korie.KorieNotifications',
      'location': 'pm grant $korie android.permission.ACCESS_FINE_LOCATION; pm grant $korie android.permission.ACCESS_COARSE_LOCATION; pm grant $korie android.permission.BLUETOOTH_CONNECT 2>/dev/null',
      'listings': 'pm grant $korie android.permission.READ_TV_LISTINGS',
      'install': 'appops set $korie REQUEST_INSTALL_PACKAGES allow',
    };
    // What Android answered, for anything it then still refuses.
    final said = <String, String>{};
    String? failed;
    try {
      for (final s in steps.entries) {
        final out = (await (await helper).shell(t.target, s.value)).trim();
        // All of it: the Home step's "Success" (Korie as Home) comes before what Android said about
        // turning the TV's own home screen off.
        if (out.isNotEmpty) said[s.key] = out.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).join(' · ');
      }
    } on HelperError catch (e) {
      failed = e.message;
    }
    t.doing = null;
    await refresh(t);
    if (t.state == TvState.ready && t.missing > 0) {
      final no = [for (final (k, n) in desktopPermissions) if (t.status[k] == false) n];
      final why = {for (final (k, _) in desktopPermissions) if (t.status[k] == false && said[k] != null) said[k]!}.join(' ');
      final stillOn = [for (final p in t.stockOn) stockHomeNames[p] ?? p];
      t.problem = 'Android said no to ${no.join(', ')}.'
          '${t.status['home'] == false && stillOn.isNotEmpty ? ' Still on: ${stillOn.join(', ')}.' : ''}'
          '${t.status['home'] == false && stillOn.isEmpty && t.homeNow != null ? ' Home opens ${t.homeNow}.' : ''}'
          '${outdated(t) ? ' This TV has an older Korie: Update Korie first.' : ''}'
          '${why.isEmpty ? '' : ' ($why)'}${failed == null ? '' : ' ($failed)'}';
      notifyListeners();
    }
  }

  /// Asks which permissions to give an installed app (and whether to make it Home); true to give
  /// what's ticked. Korie desktop shows a dialog; without one, nothing is given.
  Future<bool> Function(Tv tv, AppAsk ask)? ask;

  /// The files Install App takes: apps and split-app bundles.
  static const appFiles = ['apk', 'apks', 'xapk', 'apkm'];

  /// Installs an app from files on this PC (see [TvLink.installApp]): one app per call, so a split
  /// app's .apk files go together; bundles and single .apk files are installed one after another.
  Future<void> installApps(Tv t, List<String> files) async {
    files = [for (final f in files) if (appFiles.contains(f.split('.').last.toLowerCase())) f];
    if (files.isEmpty) {
      t.installNote = 'Choose an app: an .apk, .apks, .xapk or .apkm file.';
      t.installFailed = true;
      notifyListeners();
      return;
    }
    // Several .apk files at once are one split app if one of them looks like a split part
    // (split_…, config.…); otherwise each is its own app.
    final apks = [for (final f in files) if (f.toLowerCase().endsWith('.apk')) f];
    String base(String f) => f.split(RegExp(r'[\\/]')).last;
    final split = apks.length > 1 && apks.any((f) => RegExp(r'^(split_|config\.)|\.config\.', caseSensitive: false).hasMatch(base(f)));
    final jobs = [
      if (split) apks else for (final f in apks) [f],
      for (final f in files) if (!f.toLowerCase().endsWith('.apk')) [f],
    ];
    final done = <String>[], failed = <String>[];
    t.installNote = null;
    for (final (i, job) in jobs.indexed) {
      t.doing = jobs.length == 1 ? 'Installing…' : 'Installing ${i + 1} of ${jobs.length}…';
      t.state = TvState.busy;
      notifyListeners();
      final name = jobs.length == 1 && job.length > 1 ? '${base(job.first)} and ${job.length - 1} more' : base(job.first);
      try {
        final r = await (await helper).installApp(t.target, job);
        final package = r['installed'] as String?;
        var said = package ?? name;
        if (package != null && ask != null) {
          // Nothing was granted by the install: read what it asks for, and ask.
          final info = AppAsk.parse(package, await (await helper).shell(t.target, AppAsk.command(package)));
          if (!info.empty && await ask!(t, info)) {
            final cmd = info.grantCommand();
            if (cmd.isNotEmpty) await (await helper).shell(t.target, cmd);
            final n = info.permissions.where((p) => p.allow).length;
            said = '$package${n > 0 ? ' (allowed $n)' : ''}${info.makeHome ? ', now Home' : ''}';
          }
        }
        done.add(said);
      } on HelperError catch (e) {
        failed.add('$name: ${installProblem(e.message)}');
      } catch (e) {
        failed.add('$name: $e');
      }
    }
    t.doing = null;
    t.installFailed = failed.isNotEmpty;
    t.installNote = [
      if (done.isNotEmpty) 'Installed ${done.join(', ')}.',
      ...failed,
    ].join(' ');
    await refresh(t);
  }

  /// What Android's install errors mean, in words.
  @visibleForTesting
  static String installProblem(String said) {
    const words = {
      'INSTALL_FAILED_VERSION_DOWNGRADE': 'this TV already has a newer version of that app.',
      'INSTALL_FAILED_UPDATE_INCOMPATIBLE': 'that app is on the TV already, signed by someone else. Uninstall it on the TV first.',
      'INSTALL_FAILED_NO_MATCHING_ABIS': 'that app isn\'t made for this TV\'s processor.',
      'INSTALL_FAILED_OLDER_SDK': 'that app needs a newer Android than this TV has.',
      'INSTALL_FAILED_INSUFFICIENT_STORAGE': 'there isn\'t enough space on the TV.',
      'INSTALL_FAILED_MISSING_SPLIT': 'that app comes in several parts. Choose all its .apk files at once, or its .apks or .xapk bundle.',
      'INSTALL_PARSE_FAILED_NO_CERTIFICATES': 'that file isn\'t a signed app.',
      'INSTALL_PARSE_FAILED_NOT_APK': 'that file isn\'t an app.',
      'INSTALL_FAILED_INVALID_APK': 'Android says that app is broken or incomplete.',
      'INSTALL_FAILED_USER_RESTRICTED': 'the TV doesn\'t allow installing apps this way.',
      'not an app or app bundle': 'that file isn\'t an app or an app bundle.',
      'no app (.apk) in that file': 'there\'s no app (.apk) in that file.',
      'that bundle is encrypted': 'that bundle is encrypted. Download it again (new .apkm files are not), or use its .apk files.',
      'No such file or directory': 'that file couldn\'t be found. Was it moved or deleted?',
      'os error': 'that file couldn\'t be read.',
    };
    for (final w in words.entries) {
      if (said.contains(w.key)) return w.value;
    }
    return said.replaceFirst(RegExp(r'^install: '), 'Android said: ');
  }

  /// Turns the TV's own home screen back on (Korie stays installed): the way back when Korie is
  /// broken or unwanted on that TV.
  Future<void> restoreHome(Tv t) async {
    t.doing = 'Restoring…';
    t.state = TvState.busy;
    notifyListeners();
    try {
      await (await helper).shell(t.target, restoreHomeCommand);
      t.problem = null;
    } on HelperError catch (e) {
      t.problem = e.message;
    }
    t.doing = null;
    await refresh(t);
  }

  Future<void> _latest() async {
    try {
      final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      final rq = await c.getUrl(Uri.parse(updateUrl));
      final rs = await rq.close();
      latest = (jsonDecode(await rs.transform(utf8.decoder).join()) as Map).cast<String, Object?>();
      c.close();
      notifyListeners();
    } catch (e) {
      debugPrint('korie desktop: latest: $e');
    }
  }

  static const updateUrl = String.fromEnvironment('KORIE_UPDATE_URL', defaultValue: 'https://raw.githubusercontent.com/MightyX3N/Korie-Home/main/update.json');

  /// The newest Korie is newer than the TV's.
  bool outdated(Tv t) {
    final code = (latest?['code'] as num?)?.toInt();
    return code != null && t.code != null && code > t.code!;
  }

  /// Downloads the newest Korie (once) and installs it on the TV, keeping its settings.
  Future<void> installKorie(Tv t) async {
    t.doing = t.version == null ? 'Installing…' : 'Updating…';
    t.state = TvState.busy;
    notifyListeners();
    try {
      if (latest == null && fetchLatest) await _latest();
      final url = latest?['apk'] as String?;
      if (url == null) throw HelperError('Couldn\'t find the newest Korie.');
      if (url == 'self') {
        // On a TV: this TV's own Korie goes onto the other one.
        await (await helper).install(t.target, 'self');
        t.problem = null;
        t.doing = null;
        await refresh(t);
        if (t.state == TvState.ready && (t.missing > 0 || t.otherHome != null)) await allowEverything(t);
        return;
      }
      final dir = await getApplicationSupportDirectory();
      final apk = File('${dir.path}${Platform.pathSeparator}korie-${latest!['code']}.apk');
      if (!await apk.exists()) {
        final c = HttpClient();
        final rs = await (await c.getUrl(Uri.parse(url))).close();
        if (rs.statusCode != 200) throw HelperError('Download failed (${rs.statusCode}).');
        final part = File('${apk.path}.part');
        await rs.pipe(part.openWrite());
        await part.rename(apk.path);
        c.close();
      }
      await (await helper).install(t.target, apk.path);
      t.problem = null;
    } on HelperError catch (e) {
      t.problem = e.message;
    } catch (e) {
      t.problem = '$e';
    }
    t.doing = null;
    await refresh(t);
    // Installed or updated: straight on to allowing everything (which makes Korie Home again if
    // another app was made Home).
    if (t.state == TvState.ready && (t.missing > 0 || t.otherHome != null)) await allowEverything(t);
  }
}
