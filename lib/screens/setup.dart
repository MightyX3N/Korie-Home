import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../android.dart';
import '../car/car.dart';
import '../places.dart';
import '../store.dart';
import '../ui/ask.dart';
import '../ui/common.dart';
import 'home.dart';
import 'profiles.dart';
import 'setup_page.dart';
import 'signin.dart';

/// What one page of setup shows.
class _Spec {
  _Spec(this.dot, this.title, this.rows, {this.message, this.background, this.focusId, this.titleWidget});
  final int dot;
  final String title;
  final String? message;
  final List<SetupRow> rows;
  final Gradient? background;
  final String? focusId;
  final Widget? titleWidget;
}

/// Korie's setup: Welcome, your profile, a look, the home screen's permissions, the location,
/// Korie as Home, done. Every page is a [SetupPage].
class Setup extends StatefulWidget {
  const Setup({super.key, required this.store, this.again = false});
  final Store store;

  /// Opened from Settings: Back on the first page leaves, and Done goes back there.
  final bool again;
  @override
  State<Setup> createState() => _SetupState();
}

const _back = '\u0000back';
const _dots = 8;

class _SetupState extends State<Setup> {
  Store get store => widget.store;

  _Spec? spec;
  bool busy = false;
  int pageKey = 0;
  Completer<String>? _answer;
  String? focused;

  @override
  void initState() {
    super.initState();
    run();
  }

  /// Shows a page and waits for a row (or Back).
  Future<String> show(_Spec s) {
    _answer = Completer<String>();
    setState(() {
      spec = s;
      busy = false;
      focused = null;
      pageKey++;
    });
    return _answer!.future;
  }

  /// Shows the page greyed out while [work] runs, so a slow add-on is visible.
  Future<T> working<T>(Future<T> work) async {
    setState(() => busy = true);
    try {
      return await work;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _choose(String id) {
    final a = _answer;
    if (a != null && !a.isCompleted) a.complete(id);
  }

  Future<void> run() async {
    var step = 0;
    while (mounted) {
      final r = switch (step) {
        0 => await welcome(),
        1 => await korieProfile(),
        2 => await wherePage(),
        3 => await lookPage(),
        4 => await homeScreenPage(),
        5 => await locationPage(),
        6 => await setHomePage(),
        _ => await donePage(),
      };
      if (!mounted) return;
      focused = null; // each page starts on its first row
      if (r == _back) {
        if (step == 0) {
          if (widget.again) Navigator.of(context).pop();
          continue;
        }
        step--;
        continue;
      }
      if (step == 7) return finish();
      step++;
    }
  }

  void finish() {
    store.setSetupDone();
    if (widget.again) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pushReplacement(
      fadeRoute(store.profiles.length > 1 ? Profiles(store: store, atStart: true) : Home(key: Home.homeKey, store: store)),
    );
  }

  // ------------------------------------------------------------------ 1 welcome

  Future<String> welcome() => show(_Spec(0, '', const [SetupRow('go', 'Get Started')], message: 'Let’s set up Korie.', titleWidget: const _Welcome()));

  // ------------------------------------------------------------------ 2 profile

  /// Korie profiles only: name and PIN of this profile.
  Future<String> korieProfile() async {
    focused = null;
    final p = store.current;
    while (true) {
      final rows = [
        SetupRow('name', 'Name', sub: p.name, value: 'Edit'),
        SetupRow('pin', 'PIN', sub: 'Asked when this profile is picked', value: p.pin == null ? 'Off' : 'On'),
        if (store.profiles.length > 1) SetupRow('others', 'Other Profiles', sub: store.profiles.where((x) => x != p).map((x) => x.name).join(', '), value: 'In Settings'),
        const SetupRow('next', 'Continue'),
      ];
      final r = await show(_Spec(1, 'Create Your Profile', rows, message: 'Your name, and a PIN if you want one. Up to ${Store.maxProfiles} people can have a profile.', focusId: focused));
      if (r == _back || r == 'next') return r;
      focused = r;
      if (!mounted) return _back;
      if (r == 'name') {
        final n = await askText(context, title: 'Your Name', value: p.name, maxLength: 20);
        if (n != null) store.renameProfile(p, n);
      } else if (r == 'pin') {
        if (p.pin != null) {
          store.setPin(p, null);
        } else {
          final pin = await Navigator.of(context).push<String>(fadeRoute(PinPad(profile: p)));
          if (pin != null) store.setPin(p, pin);
        }
      }
    }
  }

  // ------------------------------------------------------------------ 3 where

  /// A TV or a car: picked by itself (a car has GPS), changeable here and in Settings › Car.
  Future<String> wherePage() async {
    final car = Car.instance;
    await car.start();
    while (true) {
      if (!mounted) return _back;
      final inCar = car.isCar(store);
      final h = MediaQuery.sizeOf(context).height;
      final rows = [
        SetupRow('car', 'In a Car', sub: 'Map behind your apps, navigation, made for touch', check: inCar, leading: Icon(Icons.directions_car_outlined, size: h * 26 / 720)),
        SetupRow('tv', 'On a TV', sub: 'For a remote, with what you are watching behind your apps', check: !inCar, leading: Icon(Icons.tv_rounded, size: h * 26 / 720)),
        const SetupRow('next', 'Continue'),
      ];
      final why = car.gps
          ? 'This device has GPS, so In a Car is picked.'
          : (car.drove ? 'This device has been driven, so In a Car is picked.' : 'This device has no GPS, so On a TV is picked.');
      final r = await show(_Spec(2, 'Where Is Korie?', rows, message: '$why You can change it later in Settings.', focusId: focused ?? (inCar ? 'car' : 'tv')));
      if (r == _back || r == 'next') return r;
      focused = r;
      // What Korie picked by itself stays automatic; the other one is the person's choice.
      final auto = car.gps || car.drove;
      store.setLayout(r == 'car' ? (auto ? 'auto' : 'car') : (auto ? 'tv' : 'auto'));
      if (r == 'car' && Android.on && await Android.askPreciseLocation()) store.setLocation({'mode': 'device'});
    }
  }

  // ------------------------------------------------------------------ 4 look

  Future<String> lookPage() async {
    String? showing = store.wallpaper;
    while (true) {
      final rows = [for (final w in Store.wallpapers) SetupRow('w:$w', w, check: store.wallpaper == w), const SetupRow('next', 'Continue')];
      final completer = show(
        _Spec(
          3,
          'Choose a Look',
          rows,
          message: 'The background behind your apps when nothing is playing.',
          background: wallpaperGradient(showing ?? store.wallpaper),
          focusId: focused ?? 'w:${store.wallpaper}',
        ),
      );
      _onFocusRow = (id) {
        if (id.startsWith('w:') && id.substring(2) != showing) {
          showing = id.substring(2);
          setState(() => spec = _Spec(3, spec!.title, spec!.rows, message: spec!.message, background: wallpaperGradient(showing!), focusId: id));
        }
      };
      final r = await completer;
      _onFocusRow = null;
      if (r == _back || r == 'next') return r;
      focused = r;
      store.setWallpaper(r.substring(2));
    }
  }

  ValueChanged<String>? _onFocusRow;

  // ------------------------------------------------------------------ 5 home screen

  Future<String> homeScreenPage() async {
    while (true) {
      final supported = await Android.listingsSupported();
      final listings = await Android.listingsGranted();
      final corner = await Android.notifAccess();
      final rows = [
        if (supported)
          SetupRow('cw', 'Continue Watching', sub: 'What you are in the middle of, from your apps', value: listings ? null : 'Allow ›', check: listings && store.showContinue),
        if (supported) SetupRow('rows', 'From Your Apps', sub: 'Rows your apps publish for the home screen', check: store.showAppRows),
        if (Android.on) SetupRow('corner', 'Now Playing in the Corner', sub: 'Music, radio and videos playing in other apps', value: corner ? null : 'Allow ›', check: corner),
        const SetupRow('next', 'Continue'),
      ];
      final r = await show(_Spec(4, 'Your Home Screen', rows, message: 'What shows behind your apps and in the top-right corner.', focusId: focused));
      if (r == _back || r == 'next') return r;
      focused = r;
      switch (r) {
        case 'cw':
          if (!listings) {
            await Android.askListings();
            store.setShowContinue(true);
          } else {
            store.setShowContinue(!store.showContinue);
          }
        case 'rows':
          store.setShowAppRows(!store.showAppRows);
        case 'corner':
          if (!corner && mounted) await askNowPlayingAccess(context);
      }
    }
  }

  // ------------------------------------------------------------------ 6 location

  Future<String> locationPage() async {
    while (true) {
      final loc = store.location;
      final mode = loc['mode'];
      final rows = [
        if (Android.on)
          SetupRow('device', 'Use My Location', sub: 'Android asks once. A TV finds it from Wi-Fi; a car box uses GPS', value: mode == 'device' ? null : 'Allow ›', check: mode == 'device'),
        SetupRow('city', mode == 'city' ? '${loc['name']}' : 'Choose a City…', sub: mode == 'city' ? '${loc['detail']}' : 'Search by name', check: mode == 'city'),
        SetupRow('ip', 'Not Now', sub: 'Korie uses the rough area from your internet address', check: mode == 'ip'),
        const SetupRow('next', 'Continue'),
      ];
      final r = await show(_Spec(5, 'Your Location', rows, message: 'Used for the weather, the map and local radio stations. It stays on this device.', focusId: focused));
      if (r == _back || r == 'next') return r;
      focused = r;
      if (!mounted) return _back;
      switch (r) {
        case 'device':
          if (await Android.askLocation()) store.setLocation({'mode': 'device'});
        case 'city':
          final t = await askText(context, title: 'Choose a City', hint: 'City name', done: 'Search');
          if (t == null || t.trim().isEmpty || !mounted) continue;
          List<Place> found;
          try {
            found = await working(searchCities(t));
          } catch (_) {
            found = const [];
          }
          if (!mounted) continue;
          if (found.isEmpty) {
            await askChoice(context, title: 'Choose a City', message: 'No city called “$t” was found, or there is no internet connection.', choices: const ['OK']);
            continue;
          }
          final i = await askChoice(context, title: 'Which $t?', choices: [for (final p in found) '${p.name} · ${p.detail}']);
          if (i != null) store.setLocation(found[i].toJson('city'));
        case 'ip':
          store.setLocation({'mode': 'ip'});
      }
    }
  }

  // ------------------------------------------------------------------ 7 home button

  Future<String> setHomePage() async {
    if (!Android.on) return 'next';
    while (true) {
      final isHome = await Android.isDefaultHome();
      final rows = [
        SetupRow('home', 'Set Korie as Home', value: isHome ? null : 'Set Up ›', check: isHome),
        const SetupRow('next', 'Continue'),
      ];
      final r = await show(_Spec(6, 'Use Korie for Home', rows, message: 'So the Home button on your remote opens Korie.', focusId: focused));
      if (r == _back || r == 'next') return r;
      focused = r;
      if (!isHome) await Android.askDefaultHome();
    }
  }

  // ------------------------------------------------------------------ 8 done

  Future<String> donePage() => show(
    _Spec(7, 'You’re All Set', [SetupRow('go', widget.again ? 'Back to Settings' : 'Go to Home')], message: 'Korie is ready. Hold OK on any app for options.'),
  );

  @override
  Widget build(BuildContext context) {
    final s = spec;
    if (s == null) return const Material(color: Colors.black);
    return SetupPage(
      key: ValueKey(pageKey),
      title: s.title,
      titleWidget: s.titleWidget,
      message: s.message,
      rows: s.rows,
      dot: s.dot,
      dots: _dots,
      background: s.background,
      busy: busy,
      focusId: s.focusId,
      onChoose: _choose,
      onFocusRow: (id) => _onFocusRow?.call(id),
      onBack: () => _choose(_back),
    );
  }
}

/// "Welcome" fading through languages.
class _Welcome extends StatefulWidget {
  const _Welcome();
  @override
  State<_Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<_Welcome> {
  static const words = ['Welcome', 'Velkommen', 'Bienvenue', 'Willkommen', 'Bienvenido', 'ようこそ', '欢迎', 'Benvenuto', 'Välkommen', 'स्वागत है'];
  int i = 0;
  Timer? t;

  @override
  void initState() {
    super.initState();
    t = Timer.periodic(const Duration(milliseconds: 2200), (_) => setState(() => i = (i + 1) % words.length));
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 600),
      child: Text(words[i], key: ValueKey(i), style: tx(h * 72 / 720, w: FontWeight.w800, spacing: -1.5)),
    );
  }
}

/// Notification access, which Now Playing needs. Android's own screen for it when the TV has one;
/// when it has none, or Korie is not on it (the Shield), how to allow it from a computer.
Future<bool> askNowPlayingAccess(BuildContext context) async {
  final opened = await Android.askNotifAccess();
  if (opened) await Android.untilBack();
  if (await Android.notifAccess()) return true;
  if (context.mounted) {
    await askChoice(
      context,
      title: 'Now Playing in the Corner',
      message:
          "This TV doesn't let you allow it here${opened ? ' (Korie is not on that screen)' : ''}. Allow it once from a computer on the same network, with adb:\n\n"
          'adb shell cmd notification allow_listener io.github.mightyx3n.korie/io.github.mightyx3n.korie.KorieNotifications\n\n'
          'It stays allowed after that, also when Korie is updated.',
      choices: const ['OK'],
    );
  }
  return Android.notifAccess();
}
