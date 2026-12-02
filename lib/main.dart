import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:path_provider/path_provider.dart';

import 'android.dart';
import 'desktop/your_tvs.dart';
import 'home_cache.dart';
import 'island.dart';
import 'player/player.dart';
import 'radio/radio.dart';
import 'screens/home.dart';
import 'screens/profiles.dart';
import 'screens/setup.dart';
import 'store.dart';
import 'ui/motion.dart';
import 'ui/perf.dart';
import 'ui/sounds.dart';
import 'ui/ask.dart';

/// The Android libraries Korie's setup uses (not Dart packages, so Flutter doesn't list them).
void _androidLicences() {
  LicenseRegistry.addLicense(() async* {
    Future<String> t(String f) => rootBundle.loadString('assets/licenses/$f');
    yield LicenseEntryWithLineBreaks(['libadb-android'],
        'Copyright 2021 Muntashir Al-Islam. Used under the Apache License 2.0 (dual licensed GPL-3.0-or-later or Apache-2.0).\n\n${await t('Apache-2.0.txt')}');
    yield LicenseEntryWithLineBreaks(['spake2-java'],
        'Copyright 2021 Muntashir Al-Islam. GNU Lesser General Public License 3.0; source: https://github.com/MuntashirAkon/spake2-java. Korie\'s source (https://github.com/MightyX3N/Korie-Home) can be rebuilt with a changed version of it.\n\n${await t('LGPL-3.0.txt')}\n\n${await t('GPL-3.0.txt')}');
    yield LicenseEntryWithLineBreaks(['Conscrypt'], 'Copyright The Android Open Source Project. Apache License 2.0.\n\n${await t('Apache-2.0.txt')}');
    yield LicenseEntryWithLineBreaks(['Bouncy Castle'], await t('BouncyCastle.txt'));
    // In a car: navigation and the map.
    yield LicenseEntryWithLineBreaks(['Ferrostar'], await t('Ferrostar-BSD-3.txt'));
    yield LicenseEntryWithLineBreaks(['MapLibre Native'], await t('MapLibre-Native-BSD-2.txt'));
    yield LicenseEntryWithLineBreaks(['JNA'], 'Java Native Access, used under the Apache License 2.0 (dual licensed Apache-2.0 or LGPL-2.1-or-later).\n\n${await t('Apache-2.0.txt')}');
    yield LicenseEntryWithLineBreaks(['OkHttp', 'kotlinx.coroutines', 'kotlinx.serialization', 'kotlinx-datetime', 'AndroidX'], 'Apache License 2.0.\n\n${await t('Apache-2.0.txt')}');
    yield const LicenseEntryWithLineBreaks(['OpenFreeMap', 'OpenMapTiles', 'OpenStreetMap'],
        'Map tiles: OpenFreeMap (openfreemap.org). Map data: © OpenMapTiles, © OpenStreetMap contributors (ODbL). Routes: Valhalla on the server of FOSSGIS e.V. (valhalla1.openstreetmap.de). Place search: Photon by komoot (photon.komoot.io).');
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // On a PC Korie is Korie desktop: Your TVs.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks(['Inter'], await rootBundle.loadString('assets/fonts/Inter-OFL.txt'));
    });
    runApp(const KorieDesktop());
    return;
  }
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  _androidLicences();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Inter'], await rootBundle.loadString('assets/fonts/Inter-OFL.txt'));
  });
  final store = await Store.open();
  debugPrint('korie: store');
  // Who's Watching only when the TV has slept or restarted, not when Android starts Korie again
  // after closing it in the background (pressing Home then showed it at random).
  var woke = false;
  try {
    woke = store.setupDone && await Android.wokeUp();
    Android.version = await Android.versionName();
  } catch (e) {
    debugPrint('korie: $e');
  }
  debugPrint('korie: woke $woke');
  // Home's apps and carousel: last time's at once, fresh ones loading from now on, so they are
  // there by the time a profile is picked.
  final support = await getApplicationSupportDirectory();
  final cache = HomeCache.instance;
  await cache.open(support);
  debugPrint('korie: cache ${cache.apps.length} apps');
  if (store.setupDone) {
    cache.refreshApps();
    cache.refreshDevice();
  }
  // The Home button while Korie is already open: back to the first app in the dock.
  const MethodChannel('korie/home').setMethodCallHandler((call) async {
    if (call.method == 'home') Home.homeKey.currentState?.homePressed();
  });
  // After sleeping or a restart: straight into the profile Who's Watching starts as (its PIN
  // is asked on Home), or Who's Watching itself.
  final start = store.startProfile;
  if (woke && start != null) {
    store.choose(start);
    Home.unlockAtStart = true;
  }
  runApp(Korie(store: store, pick: woke && store.pickOnWake));
  debugPrint('korie: running');
  await startServices(store);
}

/// The navigator of the whole app: messages and the player's pages open on top of whatever is open.
final korieNavigator = GlobalKey<NavigatorState>();

/// What runs beside the screens: Radio (and its player) and the island's updates.
Future<void> startServices(Store store) async {
  KoriePlayer.instance.navigator = korieNavigator;
  Motion.level = store.motion;
  try {
    final mem = await Android.memoryInfo();
    await Perf.start(totalMemory: mem.total, lowRamDevice: mem.low);
  } catch (e) {
    debugPrint('korie: perf: $e');
  }
  NavSounds.start(store);
  // Korie had add-ons up to 2.14 (films came from them; Radio was one): they and their data go.
  final base = await getApplicationSupportDirectory();
  await KorieRadio.instance.adoptAddon(Directory('${base.path}/addon-data'));
  for (final name in ['addons', 'addon-data']) {
    final d = Directory('${base.path}/$name');
    try {
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (_) {}
  }
  await KorieRadio.instance.start(store);
  Island.instance
    ..say = (t) {
      final o = korieNavigator.currentState?.overlay;
      if (o != null) showToast(o, t);
    }
    ..start();
}

final _okKeys = {LogicalKeyboardKey.select, LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter, LogicalKeyboardKey.gameButtonA};

class Korie extends StatelessWidget {
  const Korie({super.key, required this.store, this.pick = false});
  final Store store;
  final bool pick;
  @override
  // A change of look (Settings › Look, or Auto deciding) redraws everything once.
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(valueListenable: Perf.light, builder: (context, _, _) => _app());

  Widget _app() => MaterialApp(
    navigatorKey: korieNavigator,
    title: 'Korie',
    debugShowCheckedModeBanner: false,
    // Holding OK on the remote sends the press again and again; Flutter's buttons would act on
    // every one of them. One press is one action: the repeats stop here (a hold that opens
    // options is seen by its own button first, so that still works).
    builder: (context, child) => Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, e) => e is KeyRepeatEvent && _okKeys.contains(e.logicalKey) ? KeyEventResult.handled : KeyEventResult.ignored,
      child: child!,
    ),
    theme: ThemeData(
      brightness: Brightness.dark,
      fontFamily: 'Inter',
      colorScheme: const ColorScheme.dark(primary: Colors.white),
    ),
    home: !store.setupDone
        ? Setup(store: store)
        : pick
        ? Profiles(store: store, atStart: true)
        : Home(key: Home.homeKey, store: store),
  );
}
