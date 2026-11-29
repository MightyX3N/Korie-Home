import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:path_provider/path_provider.dart';

import 'android.dart';
import 'home_cache.dart';
import 'island.dart';
import 'player/player.dart';
import 'radio/radio.dart';
import 'screens/home.dart';
import 'screens/profiles.dart';
import 'screens/setup.dart';
import 'store.dart';
import 'ui/motion.dart';
import 'ui/sounds.dart';
import 'ui/ask.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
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
  Widget build(BuildContext context) => MaterialApp(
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
