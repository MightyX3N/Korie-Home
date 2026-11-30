import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../android.dart';
import '../desktop/helper.dart';
import '../desktop/tvs.dart';
import '../geo.dart';
import '../ui/common.dart';
import 'home.dart';
import 'permissions.dart';

/// Korie on a TV reaching other TVs: the same as korie-adb on a PC, through Korie's own adb code.
class AndroidLink implements TvLink {
  static const _ch = MethodChannel('korie/android');

  Map<String, Object?> _check(Object? r) {
    final m = (r as Map?)?.cast<String, Object?>() ?? const {'error': 'no answer'};
    if (m['error'] != null) throw HelperError(m['error'] as String);
    return m;
  }

  @override
  Future<List<Map<String, Object?>>> discover({int seconds = 4}) async =>
      [for (final m in (await _ch.invokeListMethod<Map>('tvsDiscover', seconds)) ?? const []) m.cast<String, Object?>()];

  @override
  Future<void> pair(String target, String code) async {
    final i = target.lastIndexOf(':');
    _check(await _ch.invokeMethod('tvPair', {'host': target.substring(0, i), 'port': int.parse(target.substring(i + 1)), 'code': code}));
  }

  @override
  Future<String> shell(String target, String command) async =>
      _check(await _ch.invokeMethod('tvShell', {'target': target, 'cmd': command}))['out'] as String? ?? '';

  @override
  Future<void> install(String target, String apk) async => _check(await _ch.invokeMethod('tvInstall', {'target': target}));

  /// Not on a TV: installing apps from files is Korie desktop's.
  @override
  Future<Map<String, Object?>> installApp(String target, List<String> files) => throw HelperError('Install apps from Korie on a PC.');
}

const _row = Color(0xFF1F1E24);
const _muted = Color(0xFFA8A6B3);
const _ok = Color(0xFF8FD6AD);
const _warn = Color(0xFFFFB27A);
const _ink = Color(0xFF111014);
const _white = Color(0xFFF2F1F4);

/// Settings › Your TVs (mockup 6): the other TVs on this network, set up from here with the remote,
/// and this TV.
class YourTvsPage extends StatefulWidget {
  const YourTvsPage({super.key, this.tvs});
  final Tvs? tvs;
  @override
  State<YourTvsPage> createState() => _YourTvsPageState();
}

class _YourTvsPageState extends State<YourTvsPage> {
  late final Tvs tvs;
  Map<String, Object?> me = const {};

  @override
  void initState() {
    super.initState();
    tvs = widget.tvs ??
        (Tvs(link: AndroidLink())
          ..prefsKey = 'tv.tvs'
          ..fetchLatest = false);
    if (widget.tvs == null) {
      tvs.start();
      _self();
    }
  }

  Future<void> _self() async {
    final info = await Android.setupInfo();
    final code = await Android.versionCode();
    if (!mounted) return;
    setState(() => me = info);
    // This TV's own Korie is what other TVs get.
    tvs.latest = {'version': Android.version, 'code': code, 'apk': 'self'};
  }

  @override
  void dispose() {
    if (widget.tvs == null) tvs.dispose();
    super.dispose();
  }

  /// What OK on a TV does: whatever it needs next, all the way to "All allowed".
  Future<void> _setUp(Tv t) async {
    if (t.state == TvState.found) await tvs.connect(t);
    if (t.state == TvState.needsPairing) {
      if (t.pairingPort == null || !mounted) return;
      final paired = await Navigator.of(context).push<bool>(fadeRoute(SetupCode(pairWith: (code) => tvs.pair(t, code))));
      if (paired != true) return;
    }
    if (t.state == TvState.unreachable || t.state == TvState.waitingForAllow) await tvs.refresh(t);
    // Installing or updating goes straight on to allowing everything.
    if (t.state == TvState.noKorie || (t.state == TvState.ready && tvs.outdated(t))) {
      await tvs.installKorie(t);
    } else if (t.state == TvState.ready && t.missing > 0) {
      await tvs.allowEverything(t);
    }
  }

  Future<void> _add() async {
    final field = TextEditingController();
    final address = await Navigator.of(context).push<String>(fadeRoute(_AddressPage(field: field)));
    if (address != null && address.trim().isNotEmpty) tvs.add(address);
  }

  (String, Color, String?) _describe(Tv t) => switch (t.state) {
      _ when t.doing != null => (t.doing!, _muted, null),
      TvState.found => ('Not connected', _muted, 'Connect: that TV asks to allow debugging once'),
      TvState.checking => ('Checking…', _muted, null),
      TvState.busy => ('Working…', _muted, null),
      TvState.needsPairing when t.pairingPort != null => ('Waiting to pair', _warn, 'Set Up: pair, then install Korie and allow everything'),
      TvState.needsPairing => ('Needs pairing', _warn, 'On that TV, open Wireless debugging › Pair device with pairing code'),
      TvState.unreachable => ('Can\'t reach', _warn, 'Try Again'),
      TvState.waitingForAllow => ('Press Allow on that TV', _warn, 'Try Again after pressing Allow on that TV'),
      TvState.noKorie => ('Korie not installed', _warn, 'Set Up: install Korie, then allow everything'),
      TvState.ready when tvs.outdated(t) => t.missing > 0
          ? ('${t.missing} need setup', _warn, 'Set Up: update Korie to ${Android.version}, then allow everything')
          : ('All allowed', _ok, 'Update Korie to ${Android.version}'),
      TvState.ready when t.missing > 0 => ('${t.missing} need setup', _warn, t.problem ?? 'Set Up: allow everything'),
      TvState.ready => ('All allowed', _ok, null),
    };

  String _detail(Tv t) => [
        if (t.state == TvState.found) t.host else t.model ?? t.host,
        if (t.state == TvState.found)
          'On this network'
        else if (t.state == TvState.noKorie) 'Korie not installed' else if (t.version != null) 'Korie ${t.version}' else if (t.state == TvState.needsPairing) 'Not paired yet',
      ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final status = me['status'];
    final missing = status is Map ? status.values.where((v) => v != true).length : 0;
    return Material(
      color: const Color(0xFF0B0A10),
      child: LayoutBuilder(
        builder: (context, c) {
          final g = Geo(c.maxWidth, c.maxHeight);
          return ListenableBuilder(
            listenable: tvs,
            builder: (context, _) => Row(
              children: [
                SizedBox(
                  width: g.dp(438),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: g.dp(150),
                        height: g.dp(90),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(g.dp(16.5)),
                          gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF4B8DF5), Color(0xFF1F4FB8)]),
                        ),
                        child: Icon(Icons.devices_other_rounded, size: g.dp(43.5), color: Colors.white),
                      ),
                      SizedBox(height: g.dp(36)),
                      Text('Your TVs', style: tx(g.dp(33), w: FontWeight.w800, spacing: -0.5)),
                      SizedBox(height: g.dp(10.5)),
                      Text('On this network', style: tx(g.dp(13.5), color: _muted)),
                      SizedBox(height: g.dp(18)),
                      SizedBox(
                        width: g.dp(315),
                        child: Text(
                          'On the other TV, open Wireless debugging › Pair device with pairing code. It shows up here; type its code with this remote.',
                          textAlign: TextAlign.center,
                          style: tx(g.dp(11.25), color: _muted, height: 1.45),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(g.dp(8), g.dp(60), g.dp(36), g.dp(60)),
                    children: [
                      for (final (i, t) in [...tvs.list.where((t) => t.connected), ...tvs.list.where((t) => !t.connected)].indexed) ...[
                        _Row(
                          g: g,
                          autofocus: i == 0,
                          key: ValueKey(t.host),
                          name: t.name ?? t.model ?? t.host,
                          detail: _detail(t),
                          state: _describe(t),
                          onTap: () => _setUp(t),
                        ),
                        SizedBox(height: g.dp(7.5)),
                        // The way back for that TV: its own home screen, turned off by Korie's Home step.
                        if (t.stockOff.isNotEmpty && t.state == TvState.ready && t.doing == null) ...[
                          _Row(
                            g: g,
                            key: ValueKey('${t.host} restore'),
                            name: 'Restore ${t.name ?? t.model ?? t.host}\'s own Home',
                            detail: 'Turns its own home screen back on · Korie stays installed',
                            state: ('', _muted, 'OK: Home on that TV opens its own home screen again'),
                            onTap: () => tvs.restoreHome(t),
                          ),
                          SizedBox(height: g.dp(7.5)),
                        ],
                      ],
                      _Row(
                        g: g,
                        autofocus: tvs.list.isEmpty,
                        name: 'This TV',
                        detail: [if ((me['model'] as String? ?? '').isNotEmpty) me['model'], if (Android.version.isNotEmpty) 'Korie ${Android.version}'].join(' · '),
                        state: status is! Map
                            ? ('', _muted, null)
                            : (missing == 0 ? ('All allowed', _ok, null) : ('$missing need setup', _warn, 'Open Permissions')),
                        onTap: () async {
                          await Navigator.of(context).push(fadeRoute(const PermissionsPage()));
                          _self();
                        },
                      ),
                      SizedBox(height: g.dp(12)),
                      Focusable(
                        onTap: _add,
                        builder: (context, f) => Lift(
                          scale: f ? 1.02 : 1,
                          child: AnimatedContainer(
                            duration: Motion.d(const Duration(milliseconds: 160)),
                            height: g.dp(40.5),
                            padding: EdgeInsets.symmetric(horizontal: g.dp(16.5)),
                            decoration: BoxDecoration(color: f ? _white : _row, borderRadius: BorderRadius.circular(g.dp(9))),
                            child: Row(
                              children: [
                                Icon(Icons.add_rounded, size: g.dp(15), color: f ? _ink : Colors.white),
                                SizedBox(width: g.dp(9)),
                                Text('Add a TV by its address', style: tx(g.dp(13.5), w: FontWeight.w500, color: f ? _ink : Colors.white)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.g, required this.name, required this.detail, required this.state, required this.onTap, this.autofocus = false});
  final Geo g;
  final String name, detail;
  final (String, Color, String?) state;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final (label, color, action) = state;
    return Focusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, f) => Lift(
        scale: f ? 1.02 : 1,
        child: AnimatedContainer(
          duration: Motion.d(const Duration(milliseconds: 160)),
          padding: EdgeInsets.symmetric(horizontal: g.dp(16.5), vertical: g.dp(f ? 13.5 : 12)),
          decoration: BoxDecoration(color: f ? _white : _row, borderRadius: BorderRadius.circular(g.dp(f ? 10.5 : 9))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tx(g.dp(f ? 15 : 14.25), w: f ? FontWeight.w700 : FontWeight.w600, color: f ? _ink : Colors.white)),
                  ),
                  SizedBox(width: g.dp(9)),
                  Text(label, style: tx(g.dp(11.25), w: FontWeight.w600, color: f ? (color == _ok ? const Color(0xFF1F7A4D) : const Color(0xFFA33A00)) : color)),
                ],
              ),
              SizedBox(height: g.dp(4)),
              Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(11.25), color: f ? const Color(0xFF55535E) : _muted)),
              if (f && action != null) ...[
                SizedBox(height: g.dp(4.5)),
                Text(action, style: tx(g.dp(12), w: FontWeight.w600, color: _ink)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Add a TV by its address": typed with the TV's own keyboard.
class _AddressPage extends StatelessWidget {
  const _AddressPage({required this.field});
  final TextEditingController field;

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xFF0B0A10),
        child: LayoutBuilder(
          builder: (context, c) {
            final g = Geo(c.maxWidth, c.maxHeight);
            return Center(
              child: SizedBox(
                width: g.dp(420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Add a TV by its address', style: tx(g.dp(24), w: FontWeight.w800)),
                    SizedBox(height: g.dp(9)),
                    Text('Its address from Wireless debugging (with the port), or its network address for USB or Network debugging.',
                        textAlign: TextAlign.center, style: tx(g.dp(12), color: _muted, height: 1.4)),
                    SizedBox(height: g.dp(18)),
                    TextField(
                      controller: field,
                      autofocus: true,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.done,
                      style: tx(g.dp(16.5), w: FontWeight.w600),
                      onSubmitted: (v) => Navigator.of(context).pop(v),
                      decoration: InputDecoration(
                        hintText: '192.168.1.40',
                        hintStyle: tx(g.dp(16.5), color: const Color(0xFF6B6975)),
                        filled: true,
                        fillColor: _row,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(g.dp(9)), borderSide: BorderSide.none),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
}
