import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../android.dart';
import '../geo.dart';
import '../store.dart';
import '../ui/ask.dart';
import '../ui/common.dart';
import 'settings.dart';

/// Control Center, from the gear in the top-right corner (as in Hume): a panel of glass tiles under
/// the corner. Power Off | Memory, Wi-Fi | Do Not Disturb, Audio | Sleep Timer, Motion | Sounds,
/// then round buttons for controllers, accessibility, Korie's Settings and search.
///
/// Opened as its own page over Home, so the remote stays inside it; Back closes it.
class ControlCenter extends StatefulWidget {
  const ControlCenter({super.key, required this.store});
  final Store store;

  static Future<void> open(BuildContext context, Store store) => Navigator.of(context).push(
    PageRouteBuilder(
      opaque: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => ControlCenter(store: store),
    ),
  );

  @override
  State<ControlCenter> createState() => _ControlCenterState();
}

class _ControlCenterState extends State<ControlCenter> with SingleTickerProviderStateMixin {
  Store get store => widget.store;
  Map<String, Object?> state = const {};
  Timer? _timer;
  late final AppLifecycleListener _life;

  /// The panel coming in: the backdrop fades, the panel drops a little, the tiles follow one after
  /// another (as tvOS does).
  late final AnimationController _in = AnimationController(vsync: this, duration: Motion.d(const Duration(milliseconds: 520)));

  @override
  void initState() {
    super.initState();
    _in.forward();
    _load();
    // The memory in use and the timer's minutes change while it is open.
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _load());
    // Back from one of Android's settings screens (Wi-Fi, access): show what changed.
    _life = AppLifecycleListener(onResume: _load);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _life.dispose();
    _in.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final s = await Android.controls();
    if (mounted) setState(() => state = s);
  }

  bool get canSleep => state['canSleep'] == true;
  void _close() => Navigator.of(context).pop();

  void _say(String text) {
    final o = Overlay.maybeOf(context, rootOverlay: true);
    if (o != null) showToast(o, text);
  }

  /// Power Off and the Sleep Timer need Korie to be allowed to turn the screen off, asked once.
  Future<void> _askSleep() async {
    switch (state['sleepWay']) {
      case 'admin':
        final ok = await askChoice(
          context,
          title: 'Turn On Power Off',
          message: 'Android asks you to let Korie turn the screen off, for Power Off and the Sleep Timer. It can\'t do anything else.',
          choices: const ['Continue', 'Cancel'],
        );
        if (ok == 0) await Android.askSleep();
      case 'accessibility':
        final ok = await askChoice(
          context,
          title: 'Turn On Power Off',
          message: 'In the next screen, choose "Korie" and turn it on. It only lets Korie put the TV to sleep, for Power Off and the Sleep Timer.',
          choices: const ['Open Accessibility', 'Cancel'],
        );
        if (ok == 0) await Android.askSleep();
      default:
        await askChoice(
          context,
          title: 'Not Available on This TV',
          message: 'This TV doesn\'t let apps turn the screen off, so Power Off and the Sleep Timer can\'t work here. Use the power button on the remote.',
          choices: const ['OK'],
        );
    }
  }

  Future<void> _powerOff() async {
    if (!canSleep) return _askSleep();
    _close();
    if (!await Android.sleepNow()) _say('Korie couldn\'t turn the TV off');
  }

  Future<void> _clean() async {
    final r = await Android.cleanMemory();
    final apps = (r['apps'] as int?) ?? 0;
    final freed = (r['freed'] as int?) ?? 0;
    _say(apps == 0 ? 'No apps to close' : 'Closed $apps ${apps == 1 ? 'app' : 'apps'}${freed > 0 ? ' · freed $freed MB' : ''}');
    _load();
  }

  Future<void> _wifi() async {
    // Android only tells apps the network's name with precise location: asked the first time.
    if (state['precise'] != true) {
      await Android.askPreciseLocation();
      _load();
      return;
    }
    Android.openSetting('android.settings.WIFI_SETTINGS');
  }

  Future<void> _dnd() async {
    if (await Android.toggleDnd()) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      _load();
      return;
    }
    if (!mounted) return;
    final ok = await askChoice(
      context,
      title: 'Turn On Do Not Disturb',
      message: 'Android lets Korie switch Do Not Disturb once it has notification access. In the next screen, turn on Korie.',
      choices: const ['Open Settings', 'Cancel'],
    );
    if (ok == 0) await Android.askNotifAccess();
  }

  Future<void> _sleepTimer() async {
    if (!canSleep) return _askSleep();
    // Off → 15 → 30 → 60 → 90 minutes → Off.
    final left = (state['sleepLeft'] as int?) ?? 0;
    const steps = [15, 30, 60, 90];
    final next = left == 0 ? steps.first : steps.firstWhere((s) => s > left + 1, orElse: () => 0);
    await Android.sleepTimer(next);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final g = Geo(MediaQuery.sizeOf(context).width, MediaQuery.sizeOf(context).height);
    final col = g.dp(141), gap = g.dp(13), cap = (col - gap) / 2;
    final w = 2 * col + gap;
    final small = (w - 3 * gap) / 4;
    final memory = (state['memory'] as num?)?.toDouble();
    final left = (state['sleepLeft'] as int?) ?? 0;
    final network = (state['network'] as String?) ?? '';

    final tiles = <Widget>[
      _Tile(g: g, w: col, h: cap, icon: Icons.power_settings_new_rounded, title: 'Power Off', autofocus: true, onTap: _powerOff),
      _Tile(
        g: g,
        w: col,
        h: cap,
        icon: Icons.memory_rounded,
        title: 'Memory',
        status: memory == null ? '' : '${(memory * 100).round()}% · Clean',
        bar: memory,
        onTap: _clean,
      ),
      _Tile(
        g: g,
        w: col,
        h: cap,
        icon: Icons.wifi_rounded,
        iconColor: const Color(0xFF0A84FF),
        title: 'Wi-Fi',
        status: network,
        onTap: _wifi,
      ),
      _Tile(
        g: g,
        w: col,
        h: cap,
        icon: Icons.bedtime_rounded,
        title: 'Do Not Disturb',
        status: state.isEmpty ? '' : (state['dnd'] == true ? 'On' : 'Off'),
        onTap: _dnd,
      ),
      _Tile(
        g: g,
        w: col,
        h: cap,
        icon: Icons.speaker_rounded,
        title: 'Audio',
        status: (state['audio'] as String?) ?? '',
        onTap: () => Android.openSetting('android.settings.SOUND_SETTINGS'),
      ),
      _Tile(g: g, w: col, h: cap, icon: Icons.timer_rounded, title: 'Sleep Timer', status: left > 0 ? '$left min left' : 'Off', onTap: _sleepTimer),
      _Tile(
        g: g,
        w: col,
        h: cap,
        icon: Icons.animation_rounded,
        title: 'Motion',
        status: Motion.names[store.motion.clamp(0, 2)],
        onTap: () => setState(() => store.setMotion((store.motion + 1) % 3)),
      ),
      _Tile(
        g: g,
        w: col,
        h: cap,
        icon: store.sounds ? Icons.volume_up_rounded : Icons.volume_off_rounded,
        title: 'Sounds',
        status: store.sounds ? 'On' : 'Off',
        onTap: () => setState(() => store.setSounds(!store.sounds)),
      ),
    ];
    final rounds = <Widget>[
      _Tile(g: g, w: small, h: small, icon: Icons.sports_esports_rounded, onTap: () => Android.openSetting('android.settings.BLUETOOTH_SETTINGS')),
      _Tile(g: g, w: small, h: small, icon: Icons.accessibility_new_rounded, onTap: () => Android.openSetting('android.settings.ACCESSIBILITY_SETTINGS')),
      _Tile(
        g: g,
        w: small,
        h: small,
        icon: Icons.settings_rounded,
        onTap: () {
          final nav = Navigator.of(context);
          nav.pop();
          nav.push(PageRouteBuilder(pageBuilder: (_, _, _) => Settings(store: store), transitionDuration: Duration.zero, reverseTransitionDuration: Duration.zero));
        },
      ),
      _Tile(
        g: g,
        w: small,
        h: small,
        icon: Icons.search_rounded,
        onTap: () {
          _close();
          Android.search();
        },
      ),
    ];

    // Each tile comes in a little after the one before it.
    Widget enter(int i, Widget child) {
      final start = (i * 0.045).clamp(0.0, 0.6);
      final a = CurvedAnimation(parent: _in, curve: Interval(start, (start + 0.45).clamp(0.0, 1.0), curve: Curves.easeOutCubic));
      return AnimatedBuilder(
        animation: a,
        child: child,
        builder: (context, child) => Opacity(
          opacity: a.value,
          child: Transform.translate(offset: Offset(0, -Motion.dist(g.dp(8)) * (1 - a.value)), child: child),
        ),
      );
    }

    final rows = <Widget>[
      for (var r = 0; r < 4; r++) ...[
        if (r > 0) SizedBox(height: gap),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [enter(2 * r, tiles[2 * r]), SizedBox(width: gap), enter(2 * r + 1, tiles[2 * r + 1])],
        ),
      ],
      SizedBox(height: gap),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < rounds.length; i++) ...[if (i > 0) SizedBox(width: gap), enter(8 + i, rounds[i])],
        ],
      ),
    ];

    final fade = CurvedAnimation(parent: _in, curve: const Interval(0, 0.4));
    final drop = CurvedAnimation(parent: _in, curve: const Interval(0, 0.5, curve: Curves.easeOutCubic));
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // OK or a tap outside the panel closes it, as does Back.
          Positioned.fill(
            child: GestureDetector(
              onTap: _close,
              child: FadeTransition(opacity: fade, child: const ColoredBox(color: Color(0x8C000000))),
            ),
          ),
          Positioned(
            top: g.dp(72),
            right: g.dockOuter,
            width: w,
            child: AnimatedBuilder(
              animation: drop,
              builder: (context, child) => Transform.translate(offset: Offset(0, -Motion.dist(g.dp(10)) * (1 - drop.value)), child: child),
              child: FocusScope(
                autofocus: true,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: rows),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One Control Center tile: a capsule with its glyph, name and state, or a round glyph-only
/// button. Focused, it turns white with dark glyph and text, and lifts.
class _Tile extends StatelessWidget {
  const _Tile({
    required this.g,
    required this.w,
    required this.h,
    required this.icon,
    required this.onTap,
    this.title,
    this.status,
    this.bar,
    this.iconColor,
    this.autofocus = false,
  });
  final Geo g;
  final double w, h;
  final IconData icon;
  final Color? iconColor;
  final String? title, status;

  /// A thin bar under the state (Memory: how much is used, 0 to 1).
  final double? bar;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final round = title == null;
    const dark = Color(0xFF111114);
    return Focusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, f) {
        final ink = f ? dark : Colors.white;
        final glyph = Icon(icon, size: g.dp(round ? 30 : 28), color: iconColor ?? ink);
        return Lift(
          scale: f ? 1.06 : 1,
          duration: const Duration(milliseconds: 200),
          child: AnimatedContainer(
            duration: Motion.d(const Duration(milliseconds: 200)),
            curve: Curves.easeOutCubic,
            width: w,
            height: h,
            padding: round ? null : EdgeInsets.only(left: g.dp(16), right: g.dp(14)),
            alignment: round ? Alignment.center : Alignment.centerLeft,
            decoration: BoxDecoration(
              color: f ? const Color(0xF7FFFFFF) : const Color(0x24FFFFFF),
              borderRadius: BorderRadius.circular(h / 2),
              border: Border.all(color: f ? const Color(0x00FFFFFF) : const Color(0x1FFFFFFF)),
              boxShadow: [
                BoxShadow(color: Color(f ? 0x66000000 : 0x00000000), blurRadius: g.dp(18), offset: Offset(0, g.dp(8))),
              ],
            ),
            child: round
                ? glyph
                : Row(
                    children: [
                      glyph,
                      SizedBox(width: g.dp(10)),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // A long name takes two lines ("Do Not / Disturb"), as in Hume.
                            Text(title!, maxLines: 2, overflow: TextOverflow.ellipsis, style: tx(g.dp(13), w: FontWeight.w600, color: ink, height: 1.15)),
                            if (status != null && status!.isNotEmpty)
                              Text(status!, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(11.5), color: f ? const Color(0xB3111114) : const Color(0xD9FFFFFF))),
                            if (bar != null)
                              Container(
                                width: g.dp(78),
                                height: g.dp(4),
                                margin: EdgeInsets.only(top: g.dp(4)),
                                alignment: Alignment.centerLeft,
                                decoration: BoxDecoration(
                                  color: f ? const Color(0x33111114) : const Color(0x40FFFFFF),
                                  borderRadius: BorderRadius.circular(g.dp(2)),
                                ),
                                child: FractionallySizedBox(
                                  widthFactor: bar!.clamp(0.0, 1.0),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: f ? dark : (bar! > 0.85 ? const Color(0xFFFF9F0A) : Colors.white),
                                      borderRadius: BorderRadius.circular(g.dp(2)),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}
