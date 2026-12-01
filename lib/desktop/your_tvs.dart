import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_ask.dart';
import 'tvs.dart';

// Mockup 7 (Korie desktop › Your TVs).
const _bg = Color(0xFF0B0A10);
const _nav = Color(0xFF131219);
const _navLine = Color(0xFF24232B);
const _card = Color(0xFF1A1920);
const _cardLine = Color(0xFF2A2933);
const _line = Color(0xFF3A3944);
const _muted = Color(0xFFA8A6B3);
const _faint = Color(0xFF8D8B98);
const _ok = Color(0xFF8FD6AD);
const _warn = Color(0xFFFFB27A);
const _ink = Color(0xFF111014);
const _white = Color(0xFFF2F1F4);
const _green = Color(0xFF2F9D6A);

TextStyle _t(double size, {FontWeight w = FontWeight.w400, Color color = Colors.white, double? spacing}) =>
    TextStyle(fontFamily: 'Inter', fontSize: size, fontWeight: w, color: color, letterSpacing: spacing, height: 1.25);

/// Korie desktop: its window, with the side bar and Your TVs.
class KorieDesktop extends StatefulWidget {
  const KorieDesktop({super.key, this.tvs});
  final Tvs? tvs;
  @override
  State<KorieDesktop> createState() => _KorieDesktopState();
}

class _KorieDesktopState extends State<KorieDesktop> {
  late final Tvs tvs = widget.tvs ?? Tvs();
  final _navKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    tvs.ask = _ask;
    if (widget.tvs == null) tvs.start();
  }

  /// After Install App: which permissions to give the app, and whether to make it Home.
  Future<bool> _ask(Tv tv, AppAsk ask) async {
    final c = _navKey.currentContext;
    if (c == null) return false;
    return await showDialog<bool>(
          context: c,
          barrierDismissible: false,
          builder: (_) => _AskDialog(tv: tv, ask: ask),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navKey,
      title: 'Korie',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Inter', scaffoldBackgroundColor: _bg),
      home: Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 240,
              padding: const EdgeInsets.fromLTRB(16, 28, 16, 28),
              decoration: const BoxDecoration(
                color: _nav,
                border: Border(right: BorderSide(color: _navLine)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 24),
                    child: Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            gradient: const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0xFF7C6CF6), Color(0xFF3F2FC4)],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text('Korie', style: _t(20, w: FontWeight.w800)),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    decoration: BoxDecoration(color: _cardLine, borderRadius: BorderRadius.circular(10)),
                    child: Row(
                      children: [
                        const Icon(Icons.tv_outlined, size: 18, color: Colors.white),
                        const SizedBox(width: 10),
                        Text('Your TVs', style: _t(15, w: FontWeight.w600)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: YourTvs(tvs: tvs)),
          ],
        ),
      ),
    );
  }
}

class YourTvs extends StatelessWidget {
  const YourTvs({super.key, required this.tvs});
  final Tvs tvs;

  Future<void> _add(BuildContext context) async {
    final field = TextEditingController();
    final address = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: _cardLine),
        ),
        title: Text('Add by Address', style: _t(19, w: FontWeight.w700)),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'The TV\'s address, from Developer options › Wireless debugging, or its network address for USB or Network debugging.',
                style: _t(13, color: _muted),
              ),
              const SizedBox(height: 14),
              _Field(controller: field, hint: '192.168.1.40', autofocus: true, onSubmitted: (v) => Navigator.of(context).pop(v)),
            ],
          ),
        ),
        actions: [
          _Button('Cancel', bg: Colors.transparent, fg: Colors.white, border: _line, onTap: () => Navigator.of(context).pop()),
          _Button('Add', bg: _white, fg: _ink, onTap: () => Navigator.of(context).pop(field.text)),
        ],
      ),
    );
    if (address != null && address.trim().isNotEmpty) tvs.add(address);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tvs,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(44, 36, 44, 36),
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Your TVs', style: _t(30, w: FontWeight.w800)),
              ),
              _Button('Add by Address', bg: Colors.transparent, fg: Colors.white, border: _line, onTap: () => _add(context)),
            ],
          ),
          const SizedBox(height: 22),
          for (final t in [...tvs.list.where((t) => t.connected), ...tvs.list.where((t) => !t.connected)]) ...[
            _TvCard(tvs: tvs, tv: t, key: ValueKey(t.host)),
            const SizedBox(height: 22),
          ],
          Text(
            'Korie looks for TVs on this network that have Wireless debugging, USB debugging or Network debugging turned on.',
            style: _t(13, color: _faint),
          ),
        ],
      ),
    );
  }
}

class _TvCard extends StatefulWidget {
  const _TvCard({super.key, required this.tvs, required this.tv});
  final Tvs tvs;
  final Tv tv;
  @override
  State<_TvCard> createState() => _TvCardState();
}

class _TvCardState extends State<_TvCard> {
  final code = TextEditingController();
  String? pairProblem;

  /// Files are being dragged over this card.
  bool dropping = false;

  /// Install App and dropping apps: for any TV Korie can reach (Korie on it or not) and isn't busy with.
  bool get canInstall => (tv.state == TvState.ready || tv.state == TvState.noKorie) && tv.doing == null;

  Future<void> _pickApps() async {
    final files = await FileSelectorPlatform.instance.openFiles(
      acceptedTypeGroups: const [XTypeGroup(label: 'Apps', extensions: Tvs.appFiles)],
    );
    if (files.isEmpty) return;
    await widget.tvs.installApps(tv, [for (final f in files) f.path]);
  }

  Tv get tv => widget.tv;

  Future<void> _pair() async {
    final p = await widget.tvs.pair(tv, code.text.replaceAll(RegExp(r'\D'), ''));
    if (!mounted) return;
    setState(() => pairProblem = p);
    if (p == null) code.clear();
  }

  /// What the card says on the right, and its colour.
  (String, Color) get _state => switch (tv.state) {
    TvState.found => ('Not connected', _muted),
    TvState.checking => ('Checking…', _muted),
    TvState.busy => (tv.doing ?? 'Working…', _muted),
    _ when tv.doing != null => (tv.doing!, _muted),
    TvState.unreachable => ('Can\'t reach this TV', _warn),
    TvState.needsPairing => ('Needs pairing', _warn),
    TvState.waitingForAllow => ('Press Allow on the TV', _warn),
    TvState.noKorie => ('Korie not installed', _warn),
    TvState.ready => tv.missing == 0 ? ('All allowed', _ok) : ('${tv.missing} need setup', _warn),
  };

  /// The button: the next thing this TV needs.
  (String, VoidCallback?, bool)? get _action {
    final tvs = widget.tvs;
    if (tv.doing != null) return null;
    return switch (tv.state) {
      TvState.found => ('Connect', () => tvs.connect(tv), true),
      TvState.noKorie => ('Install Korie', () => tvs.installKorie(tv), true),
      // An older Korie can't take everything (2.14 doesn't ask for Protected settings): update first,
      // which then allows everything.
      TvState.ready when tvs.outdated(tv) => ('Update Korie', () => tvs.installKorie(tv), tv.missing > 0),
      TvState.ready when tv.missing > 0 => ('Allow Everything', () => tvs.allowEverything(tv), true),
      TvState.unreachable || TvState.waitingForAllow => ('Try Again', () => tvs.refresh(tv), false),
      TvState.checking || TvState.needsPairing || TvState.busy || TvState.ready => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final (state, stateColor) = _state;
    final action = _action;
    final detail = [
      if (tv.state == TvState.found) 'Found on the network' else tv.model ?? (tv.state == TvState.needsPairing ? 'Android TV' : 'TV'),
      tv.host,
      if (tv.version != null) 'Korie ${tv.version}',
    ].join(' · ');
    // Apps dropped on the card (.apk, .apks, .xapk, .apkm) are installed on this TV.
    return DropTarget(
      enable: canInstall,
      onDragEntered: (_) => setState(() => dropping = true),
      onDragExited: (_) => setState(() => dropping = false),
      onDragDone: (d) {
        setState(() => dropping = false);
        widget.tvs.installApps(tv, [for (final f in d.files) f.path]);
      },
      child: _cardBody(stateColor, state, action, detail),
    );
  }

  Widget _cardBody(Color stateColor, String state, (String, VoidCallback?, bool)? action, String detail) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: dropping ? _green : _cardLine, width: dropping ? 2 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 96,
                height: 58,
                decoration: BoxDecoration(color: _cardLine, borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.tv_outlined, size: 30, color: _muted),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tv.name ?? tv.model ?? tv.host,
                      style: _t(19, w: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      detail,
                      style: _t(14, color: _muted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              Text(
                state,
                style: _t(14, w: FontWeight.w600, color: stateColor),
              ),
              if (tv.state == TvState.ready || tv.state == TvState.noKorie || tv.state == TvState.busy) ...[
                const SizedBox(width: 18),
                _Button('Install App', bg: _cardLine, fg: Colors.white, w: FontWeight.w700, onTap: canInstall ? _pickApps : null),
              ],
              if (action != null) ...[
                const SizedBox(width: 18),
                _Button(
                  action.$1,
                  bg: action.$3 ? _white : _cardLine,
                  fg: action.$3 ? _ink : Colors.white,
                  w: FontWeight.w700,
                  onTap: action.$2,
                ),
              ],
            ],
          ),
          if (tv.state == TvState.needsPairing) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
              decoration: BoxDecoration(color: _nav, borderRadius: BorderRadius.circular(12)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'On the TV: Developer options › Wireless debugging › Pair device with pairing code. Korie finds the address itself.',
                          style: _t(13, color: _muted),
                        ),
                        if (pairProblem != null) ...[const SizedBox(height: 6), Text(pairProblem!, style: _t(13, color: _warn))],
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Pairing code', style: _t(13, color: _muted)),
                      const SizedBox(height: 6),
                      SizedBox(
                        width: 150,
                        child: _Field(
                          controller: code,
                          numbers: true,
                          style: _t(18, w: FontWeight.w600, spacing: 3),
                          onSubmitted: (_) => _pair(),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 14),
                  _Button('Pair', bg: _green, fg: Colors.white, w: FontWeight.w700, hPad: 22, onTap: tv.doing == null ? _pair : null),
                ],
              ),
            ),
          ],
          if (tv.status.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (key, name) in desktopPermissions)
                  if (key == 'home' && tv.otherHome != null)
                    // Another app made Home on purpose: grey, not a problem. Updating Korie makes Korie Home again.
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(color: _cardLine, borderRadius: BorderRadius.circular(999)),
                      child: Text(
                        'Home: ${tv.otherHome}',
                        style: _t(13, w: FontWeight.w500, color: _muted),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: tv.status[key] == true ? const Color(0xFF173528) : const Color(0xFF3A2613),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        name,
                        style: _t(13, w: FontWeight.w500, color: tv.status[key] == true ? _ok : const Color(0xFFFFCF9E)),
                      ),
                    ),
              ],
            ),
          ],
          if (tv.stockOff.isNotEmpty && tv.state == TvState.ready) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'The TV\'s own home screen is off, so Home opens Korie. Restore turns it back on; Korie stays installed.',
                    style: _t(13, color: _faint),
                  ),
                ),
                const SizedBox(width: 14),
                _Button(
                  'Restore TV\'s Home',
                  bg: _cardLine,
                  fg: Colors.white,
                  w: FontWeight.w700,
                  onTap: tv.doing == null ? () => widget.tvs.restoreHome(tv) : null,
                ),
              ],
            ),
          ],
          if (tv.installNote != null || dropping) ...[
            const SizedBox(height: 12),
            Text(
              dropping ? 'Drop to install on ${tv.name ?? tv.model ?? tv.host}' : tv.installNote!,
              style: _t(
                13,
                w: dropping ? FontWeight.w600 : FontWeight.w400,
                color: dropping ? Colors.white : (tv.installFailed ? _warn : _ok),
              ),
            ),
          ],
          if (tv.state == TvState.found) ...[
            const SizedBox(height: 12),
            Text('Connect asks this TV to allow debugging from this PC once.', style: _t(13, color: _faint)),
          ],
          if (tv.problem != null && tv.state != TvState.needsPairing && (tv.state != TvState.ready || tv.missing > 0)) ...[
            const SizedBox(height: 12),
            Text(_explain(tv), style: _t(13, color: _faint)),
          ],
        ],
      ),
    );
  }

  String _explain(Tv tv) => switch (tv.state) {
    TvState.waitingForAllow =>
      'The TV asks to allow debugging from a computer. That is Korie: tick Always allow, then Allow, then press Try Again.',
    TvState.unreachable =>
      'Is the TV on, on this network, with Wireless debugging, USB debugging or Network debugging turned on? (${tv.problem})',
    _ => tv.problem ?? '',
  };
}

/// After Install App: what the app asks for. Ordinary permissions start ticked, special ones
/// unticked with a warning; a home screen app is asked about separately.
class _AskDialog extends StatefulWidget {
  const _AskDialog({required this.tv, required this.ask});
  final Tv tv;
  final AppAsk ask;
  @override
  State<_AskDialog> createState() => _AskDialogState();
}

class _AskDialogState extends State<_AskDialog> {
  AppAsk get ask => widget.ask;

  Widget _check(bool value, ValueChanged<bool> onChanged, String label, String? warning) => InkWell(
    borderRadius: BorderRadius.circular(8),
    onTap: () => setState(() => onChanged(!value)),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(value: value, onChanged: (v) => setState(() => onChanged(v ?? false)), activeColor: _green),
          const SizedBox(width: 6),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: _t(14, w: FontWeight.w600)),
                  if (warning != null) ...[const SizedBox(height: 3), Text(warning, style: _t(13, color: _warn))],
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ordinary = [
      for (final p in ask.permissions)
        if (!p.special) p,
    ];
    final special = [
      for (final p in ask.permissions)
        if (p.special) p,
    ];
    final tvName = widget.tv.name ?? widget.tv.model ?? widget.tv.host;
    final notes = [
      if (ask.accessibility) 'It will ask for accessibility on the TV: it could read the screen and press buttons for you. Some apps use it to take over the Home button.',
      if (ask.notificationAccess) 'It will ask for notification access on the TV: it could read all notifications.',
      if (ask.deviceAdmin) 'It will ask to be a device administrator on the TV: it could stop itself being uninstalled.',
    ];
    return Dialog(
      backgroundColor: _card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: _cardLine),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 26, 28, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Installed ${ask.package}', style: _t(20, w: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('On $tvName. Nothing is allowed yet: choose what it may use.', style: _t(14, color: _muted)),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (ask.homeActivity != null) ...[
                        Container(
                          padding: const EdgeInsets.fromLTRB(8, 4, 12, 8),
                          decoration: BoxDecoration(color: const Color(0xFF3A2613), borderRadius: BorderRadius.circular(12)),
                          child: _check(
                            ask.makeHome,
                            (v) => ask.makeHome = v,
                            'Set it as Home',
                            'This is a home screen app. Korie will no longer be Home on this TV. Updating Korie from here makes Korie Home again.',
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      for (final p in ordinary) _check(p.allow, (v) => p.allow = v, p.label, null),
                      if (special.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Special access',
                          style: _t(13, w: FontWeight.w600, color: _muted),
                        ),
                        for (final p in special) _check(p.allow, (v) => p.allow = v, p.label, p.warning),
                      ],
                      for (final n in notes) ...[const SizedBox(height: 8), Text(n, style: _t(13, color: _warn))],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  _Button(
                    'Allow Nothing',
                    bg: _cardLine,
                    fg: Colors.white,
                    onTap: () {
                      for (final p in ask.permissions) {
                        p.allow = false;
                      }
                      ask.makeHome = false;
                      Navigator.of(context).pop(true);
                    },
                  ),
                  const SizedBox(width: 12),
                  _Button('Allow', bg: _white, fg: _ink, w: FontWeight.w700, onTap: () => Navigator.of(context).pop(true)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button(this.label, {required this.bg, required this.fg, this.border, this.onTap, this.w = FontWeight.w600, this.hPad = 20});
  final String label;
  final Color bg, fg;
  final Color? border;
  final VoidCallback? onTap;
  final FontWeight w;
  final double hPad;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap == null ? 0.6 : 1,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: border == null ? BorderSide.none : BorderSide(color: border!),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 11),
            child: Text(
              label,
              style: _t(14, w: w, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.controller, this.hint, this.autofocus = false, this.numbers = false, this.style, this.onSubmitted});
  final TextEditingController controller;
  final String? hint;
  final bool autofocus, numbers;
  final TextStyle? style;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final edge = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: const BorderSide(color: _line),
    );
    return TextField(
      controller: controller,
      autofocus: autofocus,
      style: style ?? _t(15),
      keyboardType: numbers ? TextInputType.number : TextInputType.url,
      inputFormatters: numbers ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')), LengthLimitingTextInputFormatter(7)] : null,
      onSubmitted: onSubmitted,
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: _t(15, color: _faint),
        filled: true,
        fillColor: _bg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: edge,
        enabledBorder: edge,
        focusedBorder: edge.copyWith(borderSide: const BorderSide(color: _muted)),
      ),
    );
  }
}
