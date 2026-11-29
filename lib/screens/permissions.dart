import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../android.dart';
import '../geo.dart';
import '../ui/common.dart';
import 'home.dart';

/// The eight things Korie needs from Android, in the Permissions page's order: what each is for.
const permissionList = [
  ('accessibility', 'Accessibility switch', 'Power Off, Sleep Timer'),
  ('home', 'Korie as Home', 'Home button'),
  ('notifications', 'Notification access', 'Corner, Do Not Disturb'),
  ('location', 'Precise location', 'Wi-Fi name, Radio'),
  ('listings', 'TV listings', 'Continue Watching'),
  ('install', 'Install apps', 'Updates, Store'),
  ('secure', 'Protected settings', 'Repairs switches itself'),
  ('restricted', 'Restricted settings', 'Stops switches flipping off'),
];

/// The order setup gives them in (restricted settings first: Android needs it for the others).
const _grantOrder = ['restricted', 'secure', 'accessibility', 'home', 'notifications', 'location', 'listings', 'install'];
final _names = {for (final p in permissionList) p.$1: p.$2};

const _ink = Color(0xFF111014);
const _row = Color(0xFF1F1E24);
const _muted = Color(0xFFA8A6B3);
const _ok = Color(0xFF8FD6AD);
const _warn = Color(0xFFFFB27A);

/// How many of the eight are missing (the Settings row's "4 need setup").
Future<int> permissionsMissing() async {
  final s = (await Android.setupInfo())['status'];
  if (s is! Map) return 0;
  return s.values.where((v) => v != true).length;
}

/// The backup when the TV's own debugging port can't be used: pairing needs the TV's code window to
/// stay open, so the code is typed on another device.
const otherDevice = 'Didn\'t work? Set it up from Korie on your PC or another TV (Your TVs): turn on Wireless debugging here, open Pair device with pairing code, and type the code there.';

/// Setup in progress, kept across Android restarting Korie while you are in the TV's settings:
/// Home (or opening Korie) brings you back to the step you were on instead of Korie's Home.
class SetupPending {
  static const _key = 'setup.pending';

  /// 'usb' (waiting for USB debugging) or 'code' (waiting for the pairing code); null when done.
  static Future<void> set(String? step) async {
    final p = await SharedPreferences.getInstance();
    step == null ? await p.remove(_key) : await p.setString(_key, '$step|${DateTime.now().millisecondsSinceEpoch}');
  }

  /// The step, if setup was left less than 15 minutes ago.
  static Future<String?> get() async {
    final v = (await SharedPreferences.getInstance()).getString(_key)?.split('|');
    if (v == null || v.length != 2) return null;
    final at = DateTime.fromMillisecondsSinceEpoch(int.tryParse(v[1]) ?? 0);
    return DateTime.now().difference(at) < const Duration(minutes: 15) ? v[0] : null;
  }

  /// The screen to go back to for [step].
  static Widget screen(String step) => step == 'code' ? const SetupCode() : const SetupGranting(network: true);

  /// Opens Permissions and the pending step over Home. True when there was one.
  static Future<bool> resume(NavigatorState nav) async {
    final step = await get();
    if (step == null) return false;
    Home.keepOnHome = true;
    nav.popUntil((r) => r.isFirst);
    nav.push(fadeRoute(const PermissionsPage()));
    nav.push(fadeRoute(screen(step)));
    return true;
  }
}

// ------------------------------------------------------------------ Permissions

/// Settings › Permissions: each permission, what it is for and whether Android allows it, and
/// "Allow Everything", which sets them all up through the TV's own debugging connection.
class PermissionsPage extends StatefulWidget {
  const PermissionsPage({super.key});
  @override
  State<PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<PermissionsPage> {
  Map status = const {};
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _load();
    _life = AppLifecycleListener(onResume: _load);
    // Setup runs on top of this page: show each permission as it gets allowed.
    Android.also('setupProgress', _load);
  }

  @override
  void dispose() {
    Android.unlisten('setupProgress', _load);
    _life.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final s = (await Android.setupInfo())['status'];
    if (mounted && s is Map) setState(() => status = s);
  }

  @override
  Widget build(BuildContext context) {
    final allowed = permissionList.where((p) => status[p.$1] == true).length;
    return Material(
      color: const Color(0xFF0B0A10),
      child: LayoutBuilder(
        builder: (context, c) {
          final g = Geo(c.maxWidth, c.maxHeight);
          final listLeft = (g.w * 0.456).clamp(g.dp(260), g.w - g.dp(300));
          return Stack(
            children: [
              Positioned(
                left: 0,
                width: listLeft,
                top: 0,
                bottom: 0,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: g.dp(150),
                      height: g.dp(90),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(g.dp(16)),
                        gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF2F9D6A), Color(0xFF146145)]),
                      ),
                      child: Icon(Icons.verified_user_outlined, size: g.dp(42), color: Colors.white),
                    ),
                    SizedBox(height: g.dp(30)),
                    Text('Permissions', style: tx(g.dp(33), w: FontWeight.w800, spacing: -0.5)),
                    SizedBox(height: g.dp(6)),
                    Text(status.isEmpty ? '' : '$allowed of ${permissionList.length} allowed', style: tx(g.dp(13.5), color: _muted)),
                    SizedBox(height: g.dp(12)),
                    SizedBox(
                      width: g.dp(300),
                      child: Text(
                        "Android blocks some of these for apps not installed from the Play Store. Setup uses the TV's own debugging connection once to turn them on.",
                        textAlign: TextAlign.center,
                        style: tx(g.dp(11.25), color: _muted, height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: listLeft,
                right: g.dp(36),
                top: 0,
                bottom: 0,
                child: ListView(
                  padding: EdgeInsets.symmetric(vertical: g.dp(60), horizontal: g.dp(8)),
                  children: [
                    Focusable(
                      autofocus: true,
                      onTap: () async {
                        final step = await SetupPending.get();
                        if (!context.mounted) return;
                        await Navigator.of(context).push(fadeRoute(step == null ? const SetupSteps() : SetupPending.screen(step)));
                        _load();
                      },
                      builder: (context, f) => Lift(
                        scale: f ? 1.02 : 1,
                        child: AnimatedContainer(
                          duration: Motion.d(const Duration(milliseconds: 160)),
                          height: g.dp(46.5),
                          padding: EdgeInsets.symmetric(horizontal: g.dp(16.5)),
                          decoration: BoxDecoration(color: f ? const Color(0xFFF2F1F4) : _row, borderRadius: BorderRadius.circular(g.dp(9))),
                          child: Row(
                            children: [
                              Icon(Icons.check_rounded, size: g.dp(16.5), color: f ? _ink : Colors.white),
                              SizedBox(width: g.dp(10.5)),
                              Expanded(child: Text('Allow Everything', style: tx(g.dp(15), w: FontWeight.w700, color: f ? _ink : Colors.white))),
                              Text('About 2 minutes', style: tx(g.dp(12), color: f ? const Color(0xFF55535E) : _muted)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: g.dp(12.75)),
                    for (final p in permissionList)
                      Padding(
                        padding: EdgeInsets.only(bottom: g.dp(5.25)),
                        child: Container(
                          height: g.dp(37.5),
                          padding: EdgeInsets.symmetric(horizontal: g.dp(16.5)),
                          decoration: BoxDecoration(color: _row, borderRadius: BorderRadius.circular(g.dp(7.5))),
                          child: Row(
                            children: [
                              Expanded(child: Text(p.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(13.5), w: FontWeight.w500))),
                              Text(p.$3, style: tx(g.dp(11.25), color: const Color(0xFF8D8B98))),
                              SizedBox(
                                width: g.dp(127.5),
                                child: Text(
                                  status.isEmpty ? '' : (status[p.$1] == true ? 'Allowed' : 'Needs setup'),
                                  textAlign: TextAlign.right,
                                  style: tx(g.dp(12), w: FontWeight.w600, color: status[p.$1] == true ? _ok : _warn),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ------------------------------------------------------------------ the three setup steps

/// One setup screen: three dots (which step), a title and a line under it, then its content.
class _StepFrame extends StatelessWidget {
  const _StepFrame({required this.step, required this.title, required this.line, required this.children, this.lineColor});
  final int step;
  final String title, line;
  final Color? lineColor;
  final List<Widget> Function(Geo g) children;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xFF0B0A10),
    child: LayoutBuilder(
      builder: (context, c) {
        final g = Geo(c.maxWidth, c.maxHeight);
        return SingleChildScrollView(
          padding: EdgeInsets.only(top: g.dp(52.5), bottom: g.dp(30)),
          child: SizedBox(
            width: g.w,
            child: Column(
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Container(
                        width: g.dp(i == step ? 19.5 : 4.5),
                        height: g.dp(4.5),
                        margin: EdgeInsets.symmetric(horizontal: g.dp(3)),
                        decoration: BoxDecoration(color: i == step ? Colors.white : const Color(0xFF4A4855), borderRadius: BorderRadius.circular(g.dp(2.25))),
                      ),
                  ],
                ),
                SizedBox(height: g.dp(22.5)),
                Text(title, style: tx(g.dp(30), w: FontWeight.w800, spacing: -0.5)),
                SizedBox(height: g.dp(9)),
                lineColor == null
                    ? Text(line, textAlign: TextAlign.center, style: tx(g.dp(13.5), color: _muted))
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(width: g.dp(6.75), height: g.dp(6.75), decoration: BoxDecoration(color: lineColor, shape: BoxShape.circle)),
                          SizedBox(width: g.dp(7.5)),
                          Text(line, style: tx(g.dp(12.75), color: lineColor!)),
                        ],
                      ),
                ...children(g),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// A round button of the setup screens (white when focused).
Widget _pill(Geo g, String label, VoidCallback onTap, {bool autofocus = false}) => Focusable(
  autofocus: autofocus,
  onTap: onTap,
  builder: (context, f) => Lift(
    scale: f ? 1.04 : 1,
    child: AnimatedContainer(
      duration: Motion.d(const Duration(milliseconds: 160)),
      padding: EdgeInsets.symmetric(horizontal: g.dp(25.5), vertical: g.dp(11.25)),
      decoration: BoxDecoration(color: f ? const Color(0xFFF2F1F4) : _row, borderRadius: BorderRadius.circular(g.dp(40))),
      child: Text(label, style: tx(g.dp(13.5), w: f ? FontWeight.w700 : FontWeight.w600, color: f ? _ink : Colors.white)),
    ),
  ),
);

/// Step 1: turn on Wireless debugging (Android TV 13 and later), or Network debugging (older TVs).
class SetupSteps extends StatefulWidget {
  const SetupSteps({super.key, this.code = false});

  /// The backup way: Wireless debugging and a pairing code, for TVs where USB debugging doesn't work.
  final bool code;
  @override
  State<SetupSteps> createState() => _SetupStepsState();
}

class _SetupStepsState extends State<SetupSteps> {
  Map<String, Object?> info = const {};

  @override
  void initState() {
    super.initState();
    Android.setupInfo().then((i) {
      if (mounted) setState(() => info = i);
    });
  }

  bool get wireless => widget.code;

  /// adb is already on (port 5555): nothing to turn on.
  bool get ready => !wireless && info['ready'] == true;

  /// The pairing code needs Android 11 or later.
  bool get codeOk => info['codeOk'] != false;

  Future<void> _open() async {
    // The Home button brings you back to the next step, not to Home.
    Home.keepOnHome = true;
    final nav = Navigator.of(context);
    if (!ready) await SetupPending.set(wireless ? 'code' : 'usb');
    if (!ready) await Android.openDeveloper();
    if (!mounted) return;
    nav.pushReplacement(fadeRoute(wireless ? const SetupCode() : const SetupGranting(network: true)));
  }

  @override
  Widget build(BuildContext context) {
    final steps = wireless
        ? const [
            ('Turn on Developer options', 'Settings › System › About › press Android TV OS build 7 times. Korie checks this for you.'),
            ('Turn on Wireless debugging', 'Developer options › Wireless debugging › Allow on this network.'),
            ('Choose “Pair device with pairing code”', 'Note the 6-digit code and leave it on screen, then press Home: Korie opens the code screen.'),
          ]
        : ready
        ? const [
            ('Debugging is already on', 'This TV already accepts debugging on its network port, so there is nothing to turn on.'),
            ('Press Continue', 'Korie connects to this TV.'),
            ('Press Allow on the TV', 'The TV asks to allow debugging from a computer. That is Korie: tick Always allow, then Allow.'),
          ]
        : const [
            ('Turn on Developer options', 'Settings › System (or Device Preferences) › About › press the build number 7 times.'),
            ('Turn on USB debugging', 'Developer options › USB debugging. On a Shield: Network debugging.'),
            ('Come back and press Allow', 'Press Home to come back. The TV asks to allow debugging from a computer. That is Korie: tick Always allow, then Allow.'),
          ];
    return _StepFrame(
      step: 0,
      title: wireless ? 'Turn On Wireless Debugging' : (ready ? 'Allow Debugging' : 'Turn On USB Debugging'),
      line: 'Korie uses it once to give itself what Android blocks. You can turn it off afterwards.',
      children: (g) => [
        SizedBox(height: g.dp(30)),
        SizedBox(
          width: g.dp(570),
          child: Column(
            children: [
              for (final (i, s) in steps.indexed)
                Container(
                  margin: EdgeInsets.only(bottom: g.dp(9)),
                  padding: EdgeInsets.symmetric(horizontal: g.dp(16.5), vertical: g.dp(12)),
                  decoration: BoxDecoration(color: _row, borderRadius: BorderRadius.circular(g.dp(10.5))),
                  child: Row(
                    children: [
                      Container(
                        width: g.dp(25.5),
                        height: g.dp(25.5),
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(color: Color(0xFF33313C), shape: BoxShape.circle),
                        child: Text('${i + 1}', style: tx(g.dp(12), w: FontWeight.w700)),
                      ),
                      SizedBox(width: g.dp(13.5)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s.$1, style: tx(g.dp(13.5), w: FontWeight.w600)),
                            SizedBox(height: g.dp(2.25)),
                            Text(s.$2, style: tx(g.dp(11.25), color: _muted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              if (wireless && info['cable'] == true)
                Container(
                  padding: EdgeInsets.symmetric(horizontal: g.dp(16.5), vertical: g.dp(9)),
                  decoration: BoxDecoration(color: const Color(0xFF3A2613), borderRadius: BorderRadius.circular(g.dp(9))),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, size: g.dp(15), color: const Color(0xFFFFCF9E)),
                      SizedBox(width: g.dp(9)),
                      Expanded(
                        child: Text(
                          'This TV is on a network cable. Android only allows Wireless debugging on Wi-Fi, so connect Wi-Fi for these minutes.',
                          style: tx(g.dp(11.25), color: const Color(0xFFFFCF9E)),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: g.dp(22.5)),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _pill(g, ready ? 'Continue' : 'Open Developer Options', _open, autofocus: true),
            SizedBox(width: g.dp(10.5)),
            _pill(g, 'Not Now', () {
              SetupPending.set(null);
              Navigator.of(context).pop();
            }),
          ],
        ),
        if (!wireless && codeOk) ...[
          SizedBox(height: g.dp(16.5)),
          SizedBox(width: g.dp(570), child: Text(otherDevice, textAlign: TextAlign.center, style: tx(g.dp(11.25), color: _muted, height: 1.4))),
        ],
      ],
    );
  }
}

/// Step 2: the pairing code this TV shows, typed with the remote. Korie finds the port itself.
class SetupCode extends StatefulWidget {
  const SetupCode({super.key, this.pairWith});

  /// Pairing another TV ("Your TVs"): pairs with the typed code; gives a problem, or null when paired.
  final Future<String?> Function(String code)? pairWith;
  @override
  State<SetupCode> createState() => _SetupCodeState();
}

class _SetupCodeState extends State<SetupCode> {
  String code = '';
  Map<String, Object?>? pairing;
  String? error;
  bool busy = false;
  Timer? _look;

  @override
  void initState() {
    super.initState();
    if (widget.pairWith != null) {
      pairing = const {};
      return;
    }
    _find();
    _look = Timer.periodic(const Duration(seconds: 5), (_) => _find());
  }

  @override
  void dispose() {
    _look?.cancel();
    if (widget.pairWith == null) SetupPending.set(null);
    super.dispose();
  }

  Future<void> _find() async {
    if (busy) return;
    final p = await Android.findPairing();
    if (mounted && p != null) setState(() => pairing = p);
  }

  void _key(String k) {
    setState(() {
      error = null;
      if (k == '⌫') {
        if (code.isNotEmpty) code = code.substring(0, code.length - 1);
      } else if (k == 'Pair') {
        _pair();
      } else if (code.length < 6) {
        code += k;
      }
    });
  }

  Future<void> _pair() async {
    final p = pairing;
    if (code.length < 6 || busy) return;
    final other = widget.pairWith;
    if (other != null) {
      setState(() => busy = true);
      final problem = await other(code);
      if (!mounted) return;
      if (problem == null) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          busy = false;
          code = '';
          error = problem;
        });
      }
      return;
    }
    if (p == null) {
      setState(() => error = 'Open Pair device with pairing code on this TV first.');
      return;
    }
    setState(() => busy = true);
    final r = await Android.pairHere(p['host'] as String, p['port'] as int, code);
    if (!mounted) return;
    if (r == 'ok') {
      Navigator.of(context).pushReplacement(fadeRoute(const SetupGranting()));
    } else {
      setState(() {
        busy = false;
        code = '';
        error = 'That code didn\'t work. The code expired? Open Pair device with pairing code again and use the new one.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final found = pairing != null;
    return _StepFrame(
      step: 1,
      title: 'Enter the Pairing Code',
      line: busy
          ? 'Pairing…'
          : (widget.pairWith != null ? 'Type the code the other TV shows' : (found ? 'Found this TV waiting to pair' : 'Looking for this TV\'s pairing screen…')),
      lineColor: found ? _ok : _warn,
      children: (g) => [
        SizedBox(height: g.dp(25.5)),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 6; i++)
              Container(
                width: g.dp(46.5),
                height: g.dp(57),
                margin: EdgeInsets.symmetric(horizontal: g.dp(4.5)),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _row,
                  borderRadius: BorderRadius.circular(g.dp(10.5)),
                  border: i == code.length ? Border.all(color: Colors.white, width: g.dp(2.25)) : null,
                ),
                child: Text(i < code.length ? code[i] : '', style: tx(g.dp(27), w: FontWeight.w700)),
              ),
          ],
        ),
        SizedBox(height: g.dp(21)),
        SizedBox(
          width: g.dp(247.5),
          child: GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: g.dp(7.5),
            crossAxisSpacing: g.dp(7.5),
            childAspectRatio: (g.dp(247.5) - 2 * g.dp(7.5)) / 3 / g.dp(42),
            children: [
              for (final k in const ['1', '2', '3', '4', '5', '6', '7', '8', '9', '⌫', '0', 'Pair'])
                Focusable(
                  autofocus: k == '1',
                  onTap: () => _key(k),
                  builder: (context, f) => Lift(
                    scale: f ? 1.06 : 1,
                    child: AnimatedContainer(
                      duration: Motion.d(const Duration(milliseconds: 160)),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: f ? const Color(0xFFF2F1F4) : (k == 'Pair' ? const Color(0xFF2F9D6A) : _row),
                        borderRadius: BorderRadius.circular(g.dp(10.5)),
                      ),
                      child: k == '⌫'
                          ? Icon(Icons.backspace_outlined, size: g.dp(16.5), color: f ? _ink : Colors.white, semanticLabel: 'Delete')
                          : Text(k, style: tx(g.dp(16.5), w: FontWeight.w600, color: f ? _ink : Colors.white)),
                    ),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: g.dp(18)),
        SizedBox(
          width: g.dp(600),
          child: Text(
            error ?? 'The code expired? Open Pair device with pairing code again and use the new one.',
            textAlign: TextAlign.center,
            style: tx(g.dp(11.25), color: error == null ? const Color(0xFF8D8B98) : _warn),
          ),
        ),
      ],
    );
  }
}

/// Step 3: connected, Korie gives itself each permission, ticking them off.
class SetupGranting extends StatefulWidget {
  const SetupGranting({super.key, this.network = false});

  /// Older TVs: no code; the TV asks "Allow debugging?" when Korie connects.
  final bool network;
  @override
  State<SetupGranting> createState() => _SetupGrantingState();
}

class _SetupGrantingState extends State<SetupGranting> {
  final done = <String, bool>{};
  String? running;
  bool connected = false;
  String? problem;
  bool finished = false;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    Home.keepOnHome = true;
    Android.also('setupProgress', _progress);
    // Older TVs: connect once Korie is back on screen (the TV then asks to allow debugging).
    _life = AppLifecycleListener(onResume: () {
      if (problem != null && !finished) _run();
    });
    _run();
  }

  @override
  void dispose() {
    Android.unlisten('setupProgress', _progress);
    _life.dispose();
    Home.keepOnHome = false;
    SetupPending.set(null);
    super.dispose();
  }

  void _progress() {
    final a = Android.lastArgs['setupProgress'];
    if (a is! Map || !mounted) return;
    setState(() {
      done[a['key'] as String] = a['ok'] == true;
      final next = _grantOrder.indexOf(a['key'] as String) + 1;
      running = next < _grantOrder.length ? _grantOrder[next] : null;
    });
  }

  Future<void> _run() async {
    setState(() {
      problem = null;
      running = _grantOrder.first;
    });
    var c = await Android.connectHere();
    if (!mounted) return;
    // Older TVs can answer the first try just as Allow is pressed; the second one goes through.
    if (c != 'ok' && c != 'pair' && widget.network) {
      await Future.delayed(const Duration(seconds: 1));
      c = await Android.connectHere();
      if (!mounted) return;
    }
    if (c != 'ok') debugPrint('korie: setup connect: $c');
    if (c != 'ok') {
      setState(() {
        running = null;
        problem = c == 'pair'
            ? 'This TV needs pairing first. Go back and enter its pairing code.'
            : (widget.network
                  ? 'Couldn\'t connect yet. Turn on USB debugging, come back, and choose Allow when the TV asks.'
                  : 'Couldn\'t connect. Check that Wireless debugging is still on.');
      });
      return;
    }
    setState(() => connected = true);
    final s = await Android.allowEverything();
    if (!mounted) return;
    setState(() {
      for (final k in _grantOrder) {
        done[k] = s[k] == true;
      }
      running = null;
      finished = true;
      Home.keepOnHome = false;
      SetupPending.set(null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final missing = _grantOrder.where((k) => done[k] != true).toList();
    return _StepFrame(
      step: 2,
      title: 'Allowing Everything',
      line: problem ??
          (finished
              ? (missing.isEmpty ? 'Done. Korie has everything it needs.' : 'Done, but Android said no to ${missing.length}: ${missing.map((k) => _names[k]).join(', ')}.')
              : (widget.network && !connected
                    ? 'Connecting to this TV. Choose Allow when it asks.'
                    : 'Paired with this TV. This takes a few seconds.')),
      children: (g) => [
        SizedBox(height: g.dp(25.5)),
        SizedBox(
          width: g.dp(480),
          child: GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: g.dp(7.5),
            crossAxisSpacing: g.dp(7.5),
            childAspectRatio: (g.dp(480) - g.dp(7.5)) / 2 / g.dp(39),
            children: [
              for (final k in _grantOrder)
                Container(
                  padding: EdgeInsets.symmetric(horizontal: g.dp(13.5)),
                  decoration: BoxDecoration(color: _row, borderRadius: BorderRadius.circular(g.dp(9))),
                  child: Row(
                    children: [
                      Container(
                        width: g.dp(18),
                        height: g.dp(18),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: done[k] == true
                              ? _ok
                              : (done[k] == false ? _warn : (running == k ? const Color(0xFFF2F1F4) : const Color(0xFF33313C))),
                        ),
                        child: done[k] == true
                            ? Icon(Icons.check_rounded, size: g.dp(12), color: const Color(0xFF0B0A10))
                            : (done[k] == false ? Icon(Icons.close_rounded, size: g.dp(12), color: const Color(0xFF0B0A10)) : null),
                      ),
                      SizedBox(width: g.dp(9)),
                      Flexible(
                        child: Text(
                          _names[k]!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tx(g.dp(12.75), w: FontWeight.w500, color: done.containsKey(k) || running == k ? Colors.white : const Color(0xFF8D8B98)),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: g.dp(19.5)),
        SizedBox(
          width: g.dp(480),
          child: Text(
            "When it's done you can turn ${widget.network ? 'USB' : 'Wireless'} debugging off again. Korie keeps everything, through restarts and updates.",
            textAlign: TextAlign.center,
            style: tx(g.dp(11.25), color: const Color(0xFF8D8B98), height: 1.45),
          ),
        ),
        SizedBox(height: g.dp(19.5)),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _pill(g, problem != null ? 'Try Again' : 'Done', problem != null ? _run : () => Navigator.of(context).pop(), autofocus: true),
            SizedBox(width: g.dp(10.5)),
            _pill(g, 'Turn Off ${widget.network ? 'USB' : 'Wireless'} Debugging', () async {
              await Android.debuggingOff();
              if (context.mounted) Navigator.of(context).pop();
            }),
          ],
        ),
        if (problem != null && widget.network) ...[
          SizedBox(height: g.dp(16.5)),
          SizedBox(width: g.dp(570), child: Text(otherDevice, textAlign: TextAlign.center, style: tx(g.dp(11.25), color: _muted, height: 1.4))),
        ],
      ],
    );
  }
}
