import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../android.dart';
import '../geo.dart';
import '../home_cache.dart';
import '../island.dart';
import '../store.dart';
import '../browser/browser.dart';
import '../car/car.dart';
import '../car/map.dart';
import '../car/maps_page.dart';
import '../car/widgets.dart';
import '../radio/radio_page.dart';
import 'store.dart';
import '../ui/common.dart';
import '../ui/menu.dart';
import '../ui/tile.dart';
import '../ui/perf.dart';
import 'folder.dart';
import 'profiles.dart';
import 'signin.dart';
import 'control_center.dart';
import 'settings.dart';
import 'permissions.dart';

/// Home: the carousel at the top, the dock (the first row of apps) on glass, every other app
/// below it, as in Hume. More Apps (hidden apps) is the last card.
class Home extends StatefulWidget {
  const Home({super.key, required this.store});
  final Store store;
  static final homeKey = GlobalKey<HomeState>();

  /// Korie started as the Who's Watching profile: ask its PIN (if any) once Home is there.
  static bool unlockAtStart = false;

  /// Setup is waiting for you to come back from the TV's settings: the Home button returns to
  /// it instead of the first app.
  static bool keepOnHome = false;
  @override
  State<Home> createState() => HomeState();
}

class HomeState extends State<Home> with TickerProviderStateMixin {
  Store get store => widget.store;
  List<App> apps = [];

  /// The apps Android has, and Korie's own cards that sit among them: Korie TV and add-ons' tiles.
  List<App> _android = [], _extra = [];
  final Map<String, FocusNode> nodes = {};
  final carouselNode = FocusNode(debugLabel: 'carousel');

  List<ShelfItem> shelf = [];
  bool shelfGranted = false;
  int heroIndex = 0;
  final Map<String, ui.Image?> tiny = {};

  int focusedIndex = 0;
  bool carouselFocused = false;
  String? movingId;

  late final AnimationController scrollAnim = AnimationController(vsync: this, duration: Motion.d(const Duration(milliseconds: 260)));
  double scrollFrom = 0, scrollTo = 0;
  double get scroll => ui.lerpDouble(scrollFrom, scrollTo, Curves.easeOutCubic.transform(scrollAnim.value))!;

  Timer? shelfTimer;
  late final AppLifecycleListener life;

  /// In a car: the map behind Home (see [Car]).
  bool get inCar => Car.instance.isCar(store);
  final mapControl = MapControl();

  /// Maps is open over Home: Home's own map is put away meanwhile (one map at a time).
  bool _mapsOpen = false;

  /// The screen's geometry as last built.
  Geo? _geo;

  Future<void> _openMaps({required bool island}) {
    setState(() => _mapsOpen = true);
    return openMaps(context, store, capsule: (g) => _capsule(g, island: island)).then((_) {
      if (mounted) setState(() => _mapsOpen = false);
    });
  }
  bool _watching = false;

  @override
  void initState() {
    super.initState();
    store.addListener(_changed);
    Car.instance.addListener(_carChanged);
    Island.instance.addListener(_islandChanged);
    mapControl.addListener(_islandChanged);
    LastInput.byKeys.addListener(_keysBack);
    Car.instance.start().then((_) => _carChanged());
    Android.onAppsChanged(_loadApps);
    // What was loaded at start (or last time) is on screen at once; fresh lists follow.
    final cache = HomeCache.instance;
    _android = cache.apps;
    _extra = cache.extra;
    apps = [..._android, ..._extra];
    _show(cache.deviceGranted, cache.device);
    if (apps.isNotEmpty) _focusFirstApp();
    _ready = true;
    _loadApps();
    // Android restarted Korie while setup waited in the TV's settings: go back to that step.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) SetupPending.resume(Navigator.of(context));
    });
    _loadShelf();
    shelfTimer = Timer.periodic(const Duration(minutes: 2), (_) => _loadShelf());
    _loadExtras();
    WidgetsBinding.instance.addPostFrameCallback((_) => _keepHomeRole());
    if (Home.unlockAtStart) {
      Home.unlockAtStart = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => startAs(store.current));
    }
    life = AppLifecycleListener(
      onResume: () async {
        _loadApps();
        _loadShelf();
        // The TV woke up with Korie open: Who's Watching, or the profile Korie starts as.
        if (await Android.wokeUp() && mounted) {
          Island.instance.woke();
          final start = store.startProfile;
          if (start != null) {
            Navigator.of(context).popUntil((r) => r.isFirst);
            startAs(start);
          } else if (store.pickOnWake) {
            final nav = Navigator.of(context);
            nav.popUntil((r) => r.isFirst);
            nav.push(_fade(Profiles(store: store, atStart: true, overHome: true)));
          }
        }
      },
    );
  }

  @override
  void dispose() {
    store.removeListener(_changed);
    Car.instance.removeListener(_carChanged);
    Island.instance.removeListener(_islandChanged);
    mapControl.removeListener(_islandChanged);
    LastInput.byKeys.removeListener(_keysBack);
    if (_watching) Car.instance.unwatch();
    shelfTimer?.cancel();
    life.dispose();
    scrollAnim.dispose();
    carouselNode.dispose();
    for (final n in nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
    _loadShelf();
    _carChanged();
  }

  /// Car or TV may have changed (Settings › Car, or Korie seeing GPS): Maps among the apps, the
  /// map's positions, and Android's navigation bar.
  void _carChanged() {
    if (!mounted) return;
    final car = inCar;
    final firstBefore = shown.isEmpty ? null : shown.first;
    _loadExtras();
    if (car && !_watching) {
      _watching = true;
      Car.instance.watch();
    } else if (!car && _watching) {
      _watching = false;
      Car.instance.unwatch();
    }
    // Bars shown: Korie sits between them (manual), not under them (edge to edge).
    final mode = car && !store.hideNavBar ? SystemUiMode.manual : SystemUiMode.immersiveSticky;
    if (mode != _uiMode) {
      _uiMode = mode;
      mode == SystemUiMode.manual
          ? SystemChrome.setEnabledSystemUIMode(mode, overlays: SystemUiOverlay.values)
          : SystemChrome.setEnabledSystemUIMode(mode);
    }
    setState(() {});
    // In a car Maps and Radio move to the front of the dock: stay on the first app, not the one
    // that was first a moment ago.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ids = shown;
      if (!mounted || ids.isEmpty || firstBefore == null || ids.first == firstBefore) return;
      if (nodeFor(firstBefore).hasPrimaryFocus) nodeFor(ids.first).requestFocus();
    });
  }

  SystemUiMode _uiMode = SystemUiMode.immersiveSticky;

  void _islandChanged() {
    if (mounted && inCar) setState(() {});
  }

  bool _firstFocus = true;

  /// Past initState: changes go through setState from here on.
  bool _ready = false;

  Future<void> _loadApps() async {
    final a = await HomeCache.instance.refreshApps();
    if (!mounted) return;
    if (a.isEmpty && _android.isNotEmpty) return; // keep what we had rather than an empty dock
    _android = a;
    setState(() => apps = [...a, ..._extra]);
    _focusFirstApp();
  }

  /// Start on the first app in the dock once the apps are there.
  void _focusFirstApp() {
    if (!_firstFocus) return;
    _firstFocus = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ids = shown;
      if (ids.isNotEmpty && mounted) nodeFor(ids.first).requestFocus();
    });
  }

  /// Korie's own cards among the apps: the Store, the Browser and Radio.
  void _loadExtras() {
    final extra = <App>[
      if (inCar) App(id: Store.mapsId, label: 'Maps', system: true),
      App(id: Store.storeId, label: 'Store', system: true),
      App(id: Store.browserId, label: 'Browser', system: true),
      App(id: Store.radioId, label: 'Radio', system: true),
    ];
    final same = extra.length == _extra.length && [for (var i = 0; i < extra.length; i++) extra[i].id == _extra[i].id].every((x) => x);
    if (same) return;
    _extra = extra;
    HomeCache.instance.setExtra(extra);
    if (_ready) {
      setState(() => apps = [..._android, ...extra]);
    } else {
      apps = [..._android, ...extra];
    }
  }

  /// Korie's own cards among the apps: no App Info or Uninstall for these.
  static bool isOwn(String id) =>
      id == Store.settingsId || id == Store.folderId || id == Store.browserId || id == Store.storeId || id == Store.radioId || id == Store.mapsId;

  Future<void> _loadShelf() async {
    final r = await HomeCache.instance.refreshDevice();
    if (mounted) _show(r.granted, r.items);
  }

  /// The carousel: what apps give Android (Continue Watching first, then their rows).
  void _show(bool granted, List<ShelfItem> device) {
    final removed = store.removed;
    final fromApps = device.where((i) => !removed.contains(i.key)).where((i) => i.isContinue ? store.showContinue : store.showAppRows).toList();
    final items = [...fromApps.where((i) => i.isContinue), ...fromApps.where((i) => !i.isContinue)];
    void apply() {
      shelfGranted = granted;
      shelf = items;
      if (heroIndex >= shelf.length) heroIndex = 0;
    }

    _ready ? setState(apply) : apply();
    // The blurred picture behind the dock, made in the background for items that have none yet.
    () async {
      var any = false;
      for (final i in items) {
        if (tiny.containsKey(i.key)) continue;
        tiny[i.key] = await tinyImage(i.art);
        any = true;
      }
      if (any && mounted) setState(() {});
    }();
  }

  /// OK on a carousel item: it opens in its app.
  Future<void> _openShelf(ShelfItem it) => Android.openItem(it);

  // ------------------------------------------------------------- the grid

  /// Ids in Home order, hidden apps left out; More Apps last when anything is hidden.
  List<String> get shown {
    final hidden = store.hidden;
    final byId = {for (final a in apps) a.id: a};
    final ids = store.order(apps).where((id) => byId.containsKey(id) && !hidden.contains(id)).toList();
    if (hidden.any(byId.containsKey)) ids.add(Store.folderId);
    return ids;
  }

  FocusNode nodeFor(String id) => nodes.putIfAbsent(id, () => FocusNode(debugLabel: id));

  CardLook lookFor(String id) {
    if (id == Store.settingsId) {
      return const CardLook(label: 'Korie Settings', icon: Icons.tune_rounded, colors: [Color(0xFF7A6BFF), Color(0xFF3F33C9)]);
    }
    if (id == Store.folderId) {
      return const CardLook(label: 'More Apps', icon: Icons.apps_rounded, colors: [Color(0xFF6B70F0), Color(0xFF4A4FD0)]);
    }
    if (id == Store.storeId) {
      return const CardLook(label: 'Store', icon: Icons.storefront_rounded, colors: [Color(0xFF8B5CF6), Color(0xFF4C1D95)], caption: 'Store');
    }
    if (id == Store.browserId) {
      return const CardLook(label: 'Browser', icon: Icons.explore_outlined, colors: [Color(0xFF4C8DF6), Color(0xFF1D4ED8)], caption: 'Browser');
    }
    if (id == Store.radioId) {
      return const CardLook(label: 'Radio', icon: Icons.radio_rounded, colors: [Color(0xFFE0533D), Color(0xFF8E2418)], caption: 'Radio');
    }
    if (id == Store.mapsId) {
      return const CardLook(label: 'Maps', icon: Icons.map_outlined, colors: [Color(0xFF3FC383), Color(0xFF16955A)], caption: 'Maps');
    }
    final a = apps.firstWhere((x) => x.id == id);
    return CardLook(label: a.label, app: a);
  }

  /// A remote is used again after a finger scrolled the page: bring the focused app back into view.
  void _keysBack() {
    final g = _geo, ids = shown;
    if (!LastInput.byKeys.value || g == null || !mounted || focusedIndex >= ids.length) return;
    if (nodeFor(ids[focusedIndex]).hasPrimaryFocus) _focused(focusedIndex, g);
  }

  void _focused(int i, Geo g) {
    final row = i ~/ g.cols;
    setState(() {
      focusedIndex = i;
      carouselFocused = false;
    });
    _scrollTo(g.scrollFor(row));
  }

  void _scrollTo(double target) {
    if ((target - scrollTo).abs() < 0.5) return;
    scrollFrom = scroll;
    scrollTo = target;
    scrollAnim.duration = Motion.d(const Duration(milliseconds: 260));
    scrollAnim.forward(from: 0);
  }

  /// After a flick: the page keeps moving the way it was thrown and slows to a stop.
  void _fling(double velocity, double max) {
    final from = scroll;
    final target = (from - velocity * 0.3).clamp(0.0, max);
    if ((target - from).abs() < 1) return;
    scrollFrom = from;
    scrollTo = target;
    scrollAnim.duration = Motion.d(Duration(milliseconds: (250 + (target - from).abs() * 0.6).clamp(250, 900).round()));
    scrollAnim.forward(from: 0);
  }

  void open(String id) {
    Future<void>? page;
    if (id == Store.settingsId) {
      page = Navigator.of(context).push(_fade(Settings(store: store)));
    } else if (id == Store.folderId) {
      page = Navigator.of(context).push(_fade(Folder(store: store, apps: apps)));
    } else if (id == Store.browserId) {
      page = Navigator.of(context).push(_fade(KorieBrowser(store: store)));
    } else if (id == Store.storeId) {
      page = Navigator.of(context).push(_fade(const KorieStore()));
    } else if (id == Store.radioId) {
      page = Navigator.of(context).push(_fade(const RadioPage()));
    } else if (id == Store.mapsId) {
      page = _openMaps(island: true);
    } else {
      Android.launch(id);
    }
    // Back on the card that opened it (the page scrolls to it), not wherever focus went before.
    page?.then((_) {
      final i = shown.indexOf(id);
      if (!mounted || i < 0) return;
      nodeFor(id).requestFocus();
      if (_geo != null) _focused(i, _geo!);
    });
  }

  Future<void> options(String id, Geo g, int index) async {
    final look = lookFor(id);
    final own = id == Store.settingsId || id == Store.folderId;
    final app = isOwn(id) ? null : apps.firstWhere((a) => a.id == id);
    final rect = _cardRect(index, g);
    await showOptions(
      context,
      geo: g,
      anchor: rect,
      title: look.label,
      items: [
        MenuItem('Open', () => open(id)),
        if (id != Store.folderId) MenuItem('Move', () => setState(() => movingId = id)),
        if (!own) MenuItem('Hide', () => store.setHidden(id, true)),
        if (!isOwn(id)) MenuItem('App Info', () => Android.appInfo(id)),
        if (app != null && !app.system) MenuItem('Uninstall', () => Android.uninstall(id)),
        MenuItem('Reset Layout', store.resetLayout),
      ],
    );
    // Back on the card that was held (or the first app if it was hidden).
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ids = shown;
      final target = ids.contains(id) ? id : (ids.isEmpty ? null : ids[(index).clamp(0, ids.length - 1)]);
      if (target != null) nodeFor(target).requestFocus();
    });
  }

  Rect _cardRect(int i, Geo g) {
    final r = i ~/ g.cols, c = i % g.cols;
    return Rect.fromLTWH(g.colLeft(c), g.rowTop(r) - scroll, g.tileW, g.tileH);
  }

  void move(TraversalDirection d, Geo g) {
    final ids = shown.where((x) => x != Store.folderId).toList();
    final from = ids.indexOf(movingId!);
    var to = switch (d) {
      TraversalDirection.left => from - 1,
      TraversalDirection.right => from + 1,
      TraversalDirection.up => from - g.cols,
      TraversalDirection.down => from + g.cols,
    };
    if (to > ids.length - 1 && from ~/ g.cols < (ids.length - 1) ~/ g.cols) to = ids.length - 1;
    if (to < 0 || to > ids.length - 1 || to == from) return;
    ids.insert(to, ids.removeAt(from));
    final hidden = store.order(apps).where(store.hidden.contains);
    store.saveOrder([...ids, ...hidden]);
    _focused(to, g);
  }

  /// Back on Home: stop moving, or go back to the first app in the dock.
  void back() {
    if (movingId != null) {
      setState(() => movingId = null);
      return;
    }
    final ids = shown;
    if (ids.isNotEmpty) nodeFor(ids.first).requestFocus();
  }

  /// The Home button while Korie is open: close what is open and go to the first dock app.
  /// Into the profile Who's Watching starts as: its PIN (and add-on passwords) if it has them;
  /// without them, Who's Watching to pick someone else.
  /// Used as the TV's home screen but only by "Always" in Android's "which launcher?" chooser, which
  /// Android forgets with every update (the Shield then asks again): ask once for the home app role,
  /// which updates keep. Once per Korie version, so a TV that refuses is not asked over and over.
  Future<void> _keepHomeRole() async {
    if (await Android.homeRole() != false || !await Android.openedAsHome()) return;
    final prefs = await SharedPreferences.getInstance();
    final v = Android.version;
    if (prefs.getString('home.roleAsked') == v) return;
    await prefs.setString('home.roleAsked', v);
    await Android.askDefaultHome();
  }

  Future<void> startAs(Profile p) async {
    if (p.id != store.current.id) store.choose(p);
    if (p.pin == null) return;
    if (await unlockProfile(context, store, p) || !mounted) return;
    Navigator.of(context).push(_fade(Profiles(store: store, atStart: true, overHome: true)));
  }

  void homePressed() {
    if (Home.keepOnHome) return;
    // Setup left half-way (Android may have restarted Korie meanwhile): back to that step.
    SetupPending.resume(Navigator.of(context)).then((resumed) {
      if (!resumed && mounted) _goHome();
    });
  }

  void _goHome() {
    Navigator.of(context).popUntil((r) => r.isFirst);
    setState(() => movingId = null);
    back();
  }

  // ------------------------------------------------------------- carousel keys

  bool _carouselPressed = false, _carouselHeld = false;

  /// Left/Right browse the carousel and Down returns to the dock app you came from (as in Hume);
  /// OK opens the item, holding OK (or Menu) offers its options.
  KeyEventResult _carouselKey(FocusNode n, KeyEvent e, Geo g) {
    final k = e.logicalKey;
    if (shelf.isEmpty) return KeyEventResult.ignored;
    if (e is! KeyUpEvent && (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight)) {
      setState(() => heroIndex = (heroIndex + (k == LogicalKeyboardKey.arrowRight ? 1 : -1)) % shelf.length);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown && e is KeyDownEvent) {
      final ids = shown;
      if (ids.isNotEmpty) nodeFor(ids[focusedIndex.clamp(0, g.cols - 1).clamp(0, ids.length - 1)]).requestFocus();
      return KeyEventResult.handled;
    }
    final ok = k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter || k == LogicalKeyboardKey.gameButtonA;
    if (ok) {
      if (e is KeyDownEvent) {
        _carouselPressed = true;
        _carouselHeld = false;
      } else if (e is KeyRepeatEvent && _carouselPressed && !_carouselHeld) {
        _carouselHeld = true;
        _itemOptions(g);
      } else if (e is KeyUpEvent) {
        if (_carouselPressed && !_carouselHeld) _openShelf(shelf[heroIndex]);
        _carouselPressed = false;
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.contextMenu && e is KeyDownEvent) {
      _itemOptions(g);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _itemOptions(Geo g) async {
    final it = shelf[heroIndex];
    await showOptions(
      context,
      geo: g,
      anchor: Rect.fromLTWH(g.side, g.h - g.dp(120), g.dp(200), g.dp(32)),
      title: it.title,
      items: [
        MenuItem(it.button, () => _openShelf(it)),
        MenuItem('Remove', () => store.removeItem(it.key)),
      ],
    );
    // Back on the carousel, unless what was chosen opened over it (the player).
    if (mounted) WidgetsBinding.instance.addPostFrameCallback((_) => (ModalRoute.of(context)?.isCurrent ?? true) ? carouselNode.requestFocus() : null);
  }

  // ------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) => back(),
      child: Material(
        color: Colors.black,
        child: LayoutBuilder(
          builder: (context, c) {
            final g = _geo = Geo(c.maxWidth, c.maxHeight);
            // Built again only when something changes; the scroll itself just moves what is built
            // (see the grid below), so a row change does not rebuild every app 60 times a second.
            return _page(context, g);
          },
        ),
      ),
    );
  }

  /// The status capsule; [island] false leaves out what plays (Home in a car shows it big).
  Widget _capsule(Geo g, {bool island = true}) => _Capsule(
    store: store,
    g: g,
    media: island,
    // The gear opens Control Center (Korie's Settings are its gear button).
    onSettings: () => ControlCenter.open(context, store),
    onProfile: () => Navigator.of(context).push(_fade(Profiles(store: store))),
  );

  /// The map behind Home in a car (C1–C3), darkening as the apps below the dock scroll over it.
  List<Widget> _carMap(Geo g, NavState? nav) {
    final m = mockScale(g.h);
    return [
      Positioned.fill(
        child: KorieMap(
          style: mapStyleFor(store.mapColours, Car.instance.position.value),
          control: mapControl,
          scale: m,
          zoom: 16,
          route: nav?.line ?? const [],
          destination: nav == null || nav.line.isEmpty ? null : nav.line.last,
          // The car sits right of what plays and above the dock (as in the mockups).
          insets: EdgeInsets.only(top: 60 * m, left: g.w * 0.33, bottom: 260 * m),
        ),
      ),
      Positioned.fill(
        child: IgnorePointer(
          child: AnimatedBuilder(
            animation: scrollAnim,
            builder: (context, _) => ColoredBox(color: Colors.black.withValues(alpha: (scroll / (g.dockTop * 0.6)).clamp(0.0, 1.0) * 0.6)),
          ),
        ),
      ),
    ];
  }

  /// Over the map in a car: the next turn and arrival (C2), what plays, Re-center (C3), the credit.
  List<Widget> _carOverlays(Geo g, NavState? nav, IslandItem? playing, bool showMap) {
    Widget fading(Widget w) => AnimatedBuilder(
      animation: scrollAnim,
      child: w,
      builder: (context, w) => Opacity(opacity: (1 - scroll / (g.dockTop * 0.4)).clamp(0.0, 1.0), child: w),
    );
    return [
      if (nav != null) ...[
        Positioned(
          left: g.side,
          top: g.dp(20),
          width: g.dp(300),
          child: fading(TurnCard(nav: nav, g: g, onTap: () => _openMaps(island: true))),
        ),
        if (!nav.arrived) Positioned(left: g.side, top: g.dp(20) + g.dp(126), child: fading(EtaChip(nav: nav, g: g))),
      ],
      if (playing != null) Positioned(left: g.side, bottom: g.h - g.dockTop + g.dp(18), child: fading(NowPlayingBig(item: playing, g: g))),
      if (showMap && !mapControl.following) Positioned(right: g.dockOuter + g.dp(2), top: g.dockTop - g.dp(58), child: fading(recenterPill(g, mapControl.recenter))),
      if (showMap) Positioned(right: g.dockOuter + g.dp(4), bottom: g.h - g.dockTop + g.dp(6), child: fading(mapCredit(g))),
    ];
  }

  Widget _page(BuildContext context, Geo g) {
    final ids = shown;
    final row = focusedIndex ~/ g.cols;
    // In a car: the map instead of the carousel, what plays big on the left, the next turn.
    final car = inCar;
    final nav = car ? Car.instance.nav : null;
    final showMap = car && (store.mapAlways || nav != null) && !_mapsOpen;
    final playing = car ? Island.instance.items.where((i) => i.playing != null).firstOrNull : null;
    final hasItem = !car && shelf.isNotEmpty;
    final item = hasItem ? shelf[heroIndex.clamp(0, shelf.length - 1)] : null;
    // Where the scroll is going (not where it is this frame): the page is not built every frame.
    final heroShown = hasItem && scrollTo < 1 && (carouselFocused || row == 0);
    final screen = Size(g.w, g.h);
    final wall = wallpaperGradient(store.wallpaper);
    final blurred = heroShown && item != null ? tiny[item.key] : null;
    final slide = carouselFocused ? g.h - g.dockTop + g.dp(40) : 0.0;

    return Stack(
      children: [
        // Background: the item's artwork while the dock or carousel has the focus, otherwise the wallpaper.
        Positioned.fill(
          child: DecoratedBox(decoration: BoxDecoration(gradient: wall)),
        ),
        if (showMap) ..._carMap(g, nav),
        Positioned.fill(
          child: AnimatedSwitcher(
            duration: Motion.d(const Duration(milliseconds: 300)),
            child: heroShown && item?.art != null
                ? _Artwork(key: ValueKey(item!.key), bytes: item.art!, width: g.w)
                : const SizedBox.expand(key: ValueKey('none')),
          ),
        ),

        // The carousel's focus target: the whole band above the dock, so Up from any dock app lands here.
        Positioned(
          left: 0,
          right: 0,
          top: g.dp(60),
          height: g.dockTop - g.dp(64),
          child: Focus(
            focusNode: carouselNode,
            // Only reachable from the dock (as in Hume): on the rows below, the grid has slid up
            // under this band, and Left/Right would otherwise find it as the nearest thing.
            canRequestFocus: hasItem && (row == 0 || carouselFocused),
            skipTraversal: !(hasItem && (row == 0 || carouselFocused)),
            onKeyEvent: (n, e) => _carouselKey(n, e, g),
            onFocusChange: (v) {
              setState(() => carouselFocused = v);
              if (v) _scrollTo(0);
            },
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: item == null ? null : () => _openShelf(item),
              onHorizontalDragEnd: (d) {
                if (shelf.isEmpty) return;
                final v = d.primaryVelocity ?? 0;
                if (v.abs() > 200) setState(() => heroIndex = (heroIndex + (v < 0 ? 1 : -1)) % shelf.length);
              },
              child: const SizedBox.expand(),
            ),
          ),
        ),

        // Title, app and time left; overview and button only while the carousel itself is focused.
        if (item != null)
          AnimatedPositioned(
            duration: Motion.d(const Duration(milliseconds: 260)),
            curve: Curves.easeOutCubic,
            left: g.side,
            bottom: carouselFocused ? g.dp(40) : g.h - (g.dockTop - g.dp(36)),
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: heroShown ? 1 : 0,
                duration: Motion.d(const Duration(milliseconds: 200)),
                child: _HeroInfo(item: item, g: g, open: carouselFocused),
              ),
            ),
          ),
        if (item != null && shelf.length > 1)
          AnimatedPositioned(
            duration: Motion.d(const Duration(milliseconds: 260)),
            left: 0,
            right: 0,
            bottom: carouselFocused ? g.dp(22) : g.h - (g.dockTop - g.dp(12)),
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: heroShown ? 1 : 0,
                duration: Motion.d(const Duration(milliseconds: 200)),
                child: _Dots(n: shelf.length, at: heroIndex, g: g),
              ),
            ),
          ),

        // Over the map: the map is moved by a finger above the dock; from the dock down a finger
        // moves the apps (this keeps the map from taking those touches).
        if (showMap)
          AnimatedBuilder(
            animation: scrollAnim,
            // Once the apps are scrolled up over the map, a finger anywhere moves the apps.
            builder: (context, _) => Positioned(left: 0, right: 0, bottom: 0, top: scroll > 1 ? 0 : g.dockTop, child: const ColoredBox(color: Color(0x00000000))),
          ),
        if (car) ..._carOverlays(g, nav, playing, showMap),

        // Dock and app grid. Scrolls by itself (no scroll view), so focus never jumps the page;
        // slides away while the carousel has the focus.
        TweenAnimationBuilder<double>(
          tween: Tween(end: slide),
          duration: Motion.d(const Duration(milliseconds: 280)),
          curve: Curves.easeOutCubic,
          // The apps are built once here and only moved while the page scrolls or slides.
          child: RepaintBoundary(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                    for (final (i, id) in ids.indexed)
                  Positioned(
                    key: ValueKey(id),
                    left: g.colLeft(i % g.cols),
                    top: g.rowTop(i ~/ g.cols),
                    child: AppCard(
                      look: lookFor(id),
                      geo: g,
                      focusNode: nodeFor(id),
                      showLabel: i >= g.cols,
                      firstInRow: i % g.cols == 0,
                      lastInRow: i % g.cols == g.cols - 1 || i == ids.length - 1,
                      moving: movingId == id,
                      touchHidesFocus: car,
                      onFocused: () => _focused(i, g),
                      onOpen: () => open(id),
                      onHold: () => options(id, g, i),
                      onMove: (d) => move(d, g),
                      onMoveDone: () => setState(() => movingId = null),
                    ),
                  ),
              ],
            ),
          ),
          // A swipe anywhere on the screen moves the page with the finger and keeps going after a
          // flick. (The swipe area used to move up with the apps, so a swipe soon ran off it.)
          builder: (context, v, cards) => Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragDown: (_) => scrollAnim.stop(),
              onVerticalDragUpdate: (d) {
                final max = g.scrollFor((ids.length - 1) ~/ g.cols);
                scrollFrom = (scroll - d.delta.dy).clamp(0, max);
                scrollTo = scrollFrom;
                scrollAnim.value = 1;
                setState(() {});
              },
              onVerticalDragEnd: (d) => _fling(d.primaryVelocity ?? 0, g.scrollFor((ids.length - 1) ~/ g.cols)),
              child: AnimatedBuilder(
              animation: scrollAnim,
              child: cards,
              builder: (context, cards) {
                final s = scroll;
                return Transform.translate(
                  offset: Offset(0, v - s),
                  child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        if (s > 1)
                          Positioned(
                            left: 0,
                            right: 0,
                            top: g.dockTop - g.dp(26),
                            child: Icon(Icons.keyboard_arrow_up_rounded, size: g.dp(26), color: Colors.white70),
                          ),
                        Positioned(
                          left: g.dockOuter,
                          top: g.dockTop,
                          width: g.w - 2 * g.dockOuter,
                          height: g.dockH,
                          child: showMap
                              ? DecoratedBox(decoration: mapGlass(g.radius * 2.2))
                              : GlassPanel(
                                  rect: Rect.fromLTWH(g.dockOuter, g.dockTop - s + v, g.w - 2 * g.dockOuter, g.dockH),
                                  screen: screen,
                                  radius: g.radius * 2.2,
                                  blurred: blurred,
                                  wallpaper: wall,
                                ),
                        ),
                        Positioned.fill(child: cards!),
                      ],
                    ),
                );
              },
            ),
            ),
          ),
        ),

        // Status capsule: time and profile, fading as the page scrolls down (as in Hume).
        Positioned(
          right: g.dockOuter + g.dp(2),
          top: g.dp(20),
          child: AnimatedBuilder(
            animation: scrollAnim,
            child: _capsule(g, island: !car || playing == null),
            builder: (context, capsule) => Opacity(opacity: (1 - scroll / (g.dockTop * 0.4)).clamp(0.0, 1.0), child: capsule),
          ),
        ),

        if (movingId != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: g.dp(30),
            child: Center(
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: g.dp(16), vertical: g.dp(9)),
                decoration: BoxDecoration(
                  color: const Color(0xCC1A1A20),
                  borderRadius: BorderRadius.circular(g.dp(18)),
                  border: Border.all(color: const Color(0x33FFFFFF)),
                ),
                child: Text('Use arrows to move  ·  OK when done', style: tx(g.dp(12))),
              ),
            ),
          ),
      ],
    );
  }
}

/// Screens open at once: no full-screen fade (an extra off-screen layer every frame on a TV GPU).
PageRoute<T> _fade<T>(Widget page) =>
    PageRouteBuilder<T>(pageBuilder: (_, _, _) => page, transitionDuration: Duration.zero, reverseTransitionDuration: Duration.zero);

PageRoute<T> fadeRoute<T>(Widget page) => _fade(page);

/// The item's artwork with Hume's shading baked in front: left reading shade, bottom shade for
/// the dock, top shade for the clock.
class _Artwork extends StatelessWidget {
  const _Artwork({super.key, required this.bytes, required this.width});
  final Uint8List bytes;
  final double width;
  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final light = Perf.light.value;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Light look: the artwork at half the screen's size (behind the shading it looks the same).
        Image.memory(bytes, fit: BoxFit.cover, cacheWidth: (width * dpr / (light ? 2 : 1)).round(), gaplessPlayback: true),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [Color(0xCC000000), Color(0x66000000), Color(0x00000000)], stops: [0, 0.375, 0.75]),
          ),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x14000000), Color(0x40000000), Color(0xB3000000)],
            ),
          ),
        ),
        // The top shade (under the corner) is its own full-screen layer: left out in the Light look.
        if (!light)
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x66000000), Color(0x00000000)], stops: [0, 0.2]),
            ),
          ),
      ],
    );
  }
}

class _HeroInfo extends StatelessWidget {
  const _HeroInfo({required this.item, required this.g, required this.open});
  final ShelfItem item;
  final Geo g;
  final bool open;
  @override
  Widget build(BuildContext context) {
    final icon = item.appIcon == null
        ? SizedBox(width: g.dp(30), height: g.dp(30))
        : ClipRRect(
            borderRadius: BorderRadius.circular(g.dp(7)),
            child: Image.memory(item.appIcon!, width: g.dp(30), height: g.dp(30), gaplessPlayback: true),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        SizedBox(height: g.dp(12)),
        SizedBox(
          width: g.dp(420),
          child: Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: tx(g.dp(36), w: FontWeight.w800, height: 1.05, spacing: -g.dp(36) * 0.02),
          ),
        ),
        SizedBox(height: g.dp(10)),
        Text(item.meta, style: tx(g.dp(12.5), opacity: 0.8)),
        if (open && item.overview.isNotEmpty) ...[
          SizedBox(height: g.dp(6)),
          SizedBox(
            width: g.dp(380),
            child: Text(
              item.overview,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: tx(g.dp(12.5), w: FontWeight.w400, opacity: 0.8, height: 1.3),
            ),
          ),
        ],
        if (open) ...[
          SizedBox(height: g.dp(14)),
          Container(
            height: g.dp(32),
            padding: EdgeInsets.only(left: g.dp(18), right: g.dp(20)),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(g.dp(16))),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '▶  ${item.button}',
                  style: tx(g.dp(13), w: FontWeight.w600, color: const Color(0xFF111114)),
                ),
                if (item.appIcon != null) ...[
                  SizedBox(width: g.dp(9)),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(g.dp(5)),
                    child: Image.memory(item.appIcon!, width: g.dp(22), height: g.dp(22), gaplessPlayback: true),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.n, required this.at, required this.g});
  final int n, at;
  final Geo g;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      for (var i = 0; i < n; i++)
        Container(
          width: g.dp(4),
          height: g.dp(4),
          margin: EdgeInsets.symmetric(horizontal: g.dp(2.5)),
          decoration: BoxDecoration(shape: BoxShape.circle, color: i == at ? Colors.white : Colors.white38),
        ),
    ],
  );
}

/// Time and profile picture on a faint glass capsule, top right.
class _Capsule extends StatefulWidget {
  const _Capsule({required this.store, required this.g, required this.onProfile, required this.onSettings, this.media = true});
  final Store store;
  final Geo g;

  /// Show what plays (false on Home in a car, which shows it big on the left).
  final bool media;
  final VoidCallback onProfile, onSettings;
  @override
  State<_Capsule> createState() => _CapsuleState();
}

/// The top-right island: time, Settings and the profile, and in front of them what is playing
/// (another app's music, Korie's radio, a paused video), an add-on's news, or updates.
class _CapsuleState extends State<_Capsule> {
  Island get island => Island.instance;

  /// The item shown in full (OK on another's small icon picks it); the most important by default.
  String? _shown;
  final _main = FocusNode(debugLabel: 'island.main');
  final _gear = FocusNode(debugLabel: 'island.settings');
  final _small = <String, FocusNode>{};

  @override
  void initState() {
    super.initState();
    island.addListener(_changed);
  }

  @override
  void dispose() {
    island.removeListener(_changed);
    _main.dispose();
    _gear.dispose();
    for (final n in _small.values) {
      n.dispose();
    }
    super.dispose();
  }

  /// When what had focus in the island goes away (the radio is stopped, an update is done), focus
  /// moves to what is shown there now, or to Settings, so it is never left on nothing.
  void _changed() {
    if (!mounted) return;
    final focused = _main.hasFocus || _small.values.any((n) => n.hasFocus);
    final keys = {for (final i in island.items) i.key};
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final k in [..._small.keys]) {
        if (!keys.contains(k)) _small.remove(k)?.dispose();
      }
      if (!mounted || !focused || _main.hasFocus || _small.values.any((n) => n.hasFocus)) return;
      (island.items.isEmpty ? _gear : _main).requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.g;
    final all = [for (final i in island.items) if (widget.media || i.playing == null) i];
    final item = all.where((i) => i.key == _shown).firstOrNull ?? (all.isEmpty ? null : all.first);
    // The others as small icons after it (an update while music plays, say).
    final others = [for (final i in all) if (i.key != item?.key) i].take(3).toList();
    const dark = Color(0xFF111114);
    // Everything inside sits on one line of the same height, with the same room on every side
    // ([pad]), and nothing grows past it when focused: focus is shown by turning white.
    final pad = g.dp(4);
    final inner = g.dp(24);
    Widget round(IconData icon, bool f) => Container(
      width: inner,
      height: inner,
      decoration: BoxDecoration(shape: BoxShape.circle, color: f ? Colors.white : Colors.transparent),
      child: Icon(icon, size: g.dp(15), color: f ? dark : Colors.white),
    );
    final pic = g.dp(18);
    Widget picture(IslandItem it) {
      final r = BorderRadius.circular(g.dp(5));
      final plain = Container(
        width: pic,
        height: pic,
        decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF2E6FE0)),
        child: Icon(it.icon ?? Icons.music_note_rounded, size: g.dp(12), color: Colors.white),
      );
      if (it.art != null) return ClipRRect(borderRadius: r, child: Image.memory(it.art!, width: pic, height: pic, fit: BoxFit.cover, gaplessPlayback: true));
      if (it.image != null && it.image!.startsWith('http')) {
        // A logo that can't be shown (many radio logos are .ico files) falls back to the icon.
        return ClipRRect(borderRadius: r, child: Image.network(it.image!, width: pic, height: pic, fit: BoxFit.cover, errorBuilder: (_, _, _) => plain));
      }
      return plain;
    }

    // As wide as what it shows (a short title, a short island); long text is cut off at a limit.
    return AnimatedSize(
      duration: Motion.d(const Duration(milliseconds: 250)),
      curve: Curves.easeOut,
      alignment: Alignment.centerRight,
      child: Container(
      height: inner + 2 * pad,
      padding: EdgeInsets.fromLTRB(item == null ? g.dp(12) : pad, pad, pad, pad),
      decoration: BoxDecoration(
        color: const Color(0x61141620),
        borderRadius: BorderRadius.circular((inner + 2 * pad) / 2),
        border: Border.all(color: const Color(0x47FFFFFF)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item != null) ...[
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: g.dp(240)),
              child: HoldFocusable(
                focusNode: _main,
                onTap: () => item.onOk?.call(),
                onHold: item.onHold == null ? null : () => item.onHold!.call(),
                builder: (context, f) => Container(
                  height: inner,
                  padding: EdgeInsets.only(left: (inner - pic) / 2, right: g.dp(8)),
                  decoration: BoxDecoration(color: f ? Colors.white : Colors.transparent, borderRadius: BorderRadius.circular(inner / 2)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      picture(item),
                      SizedBox(width: g.dp(7)),
                      Flexible(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(10), w: FontWeight.w700, color: f ? dark : Colors.white, height: 1.1)),
                            if (item.sub.isNotEmpty)
                              Text(item.sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(8.5), opacity: 0.7, color: f ? dark : Colors.white, height: 1.1)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (item.playing != null) ...[
              SizedBox(width: g.dp(2)),
              item.onToggle == null
                  ? SizedBox(width: inner, child: Icon(item.playing! ? Icons.equalizer_rounded : Icons.pause_rounded, size: g.dp(15)))
                  : Focusable(
                      onTap: () => item.onToggle!.call(),
                      builder: (context, f) => round(
                        f ? (item.playing! ? Icons.pause_rounded : Icons.play_arrow_rounded) : (item.playing! ? Icons.equalizer_rounded : Icons.pause_rounded),
                        f,
                      ),
                    ),
            ],
            for (final o in others) ...[
              SizedBox(width: g.dp(2)),
              Focusable(
                key: ValueKey('small:${o.key}'),
                focusNode: _small.putIfAbsent(o.key, () => FocusNode(debugLabel: 'island.${o.key}')),
                onTap: () {
                  setState(() => _shown = o.key);
                  WidgetsBinding.instance.addPostFrameCallback((_) => _main.requestFocus());
                },
                builder: (context, f) => Container(
                  width: inner,
                  height: inner,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: f ? Colors.white : const Color(0x1FFFFFFF)),
                  child: picture(o),
                ),
              ),
            ],
            SizedBox(width: g.dp(8)),
          ],
          Clock(style: tx(g.dp(13))),
          SizedBox(width: g.dp(6)),
          Focusable(focusNode: _gear, onTap: widget.onSettings, builder: (context, f) => round(Icons.settings_rounded, f)),
          SizedBox(width: g.dp(2)),
          Focusable(
            onTap: widget.onProfile,
            builder: (context, f) => Container(
              width: inner,
              height: inner,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: f ? Colors.white : Colors.transparent),
              child: Avatar(profile: widget.store.current, size: g.dp(f ? 19 : 22)),
            ),
          ),
        ],
      ),
      ),
    );
  }
}
