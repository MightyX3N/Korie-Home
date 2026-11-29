import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../store.dart';
import '../ui/ask.dart';
import '../ui/common.dart';
import '../ui/menu.dart';
import 'home.dart' show fadeRoute;

const _bg = Color(0xFF0B0A10);

/// Picking a profile: its PIN if it has one. True when the profile may be used.
Future<bool> unlockProfile(BuildContext context, Store store, Profile p) async {
  if (p.pin == null) return true;
  final ok = await Navigator.of(context).push<bool>(fadeRoute(PinPad(profile: p, check: p.pin)));
  return ok == true;
}

/// Four digits, asked when a profile with a PIN is picked, or chosen in Settings.
/// [check]: the PIN to match (pops true when it does). Without it, the page asks for a new PIN
/// twice and pops it.
class PinPad extends StatefulWidget {
  const PinPad({super.key, required this.profile, this.check});
  final Profile profile;
  final String? check;
  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String typed = '';
  String? first;
  String? error;

  String get title {
    final n = widget.profile.name;
    if (widget.check != null) return 'Enter $n’s PIN';
    return first == null ? 'Choose a PIN for $n' : 'Enter It Again';
  }

  void key(String k) {
    setState(() {
      error = null;
      if (k == '<') {
        if (typed.isNotEmpty) typed = typed.substring(0, typed.length - 1);
        return;
      }
      if (typed.length < 4) typed += k;
    });
    if (typed.length == 4) Future<void>.delayed(const Duration(milliseconds: 120), done);
  }

  void done() {
    if (!mounted) return;
    final t = typed;
    if (widget.check != null) {
      if (t == widget.check) return Navigator.of(context).pop(true);
      setState(() {
        typed = '';
        error = 'Wrong PIN';
      });
      return;
    }
    if (first == null) {
      setState(() {
        first = t;
        typed = '';
      });
    } else if (first == t) {
      Navigator.of(context).pop(t);
    } else {
      setState(() {
        first = null;
        typed = '';
        error = 'The PINs were not the same. Try again.';
      });
    }
  }

  static final _digits = {
    for (var i = 0; i <= 9; i++) ...{
      LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + i): '$i',
      LogicalKeyboardKey(LogicalKeyboardKey.numpad0.keyId + i): '$i',
    },
  };

  @override
  Widget build(BuildContext context) {
    final g = geoOf(context);
    double m(double px) => px * g.h / 720;
    Widget pad(String k, {bool autofocus = false}) => Padding(
      padding: EdgeInsets.all(m(6)),
      child: Focusable(
        autofocus: autofocus,
        onTap: () => key(k),
        builder: (context, f) => Lift(
          scale: f ? 1.08 : 1,
          duration: const Duration(milliseconds: 100),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            width: m(74),
            height: m(58),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: f ? const Color(0xFFF2F2F4) : const Color(0xFF2C2C30), borderRadius: BorderRadius.circular(m(12))),
            child: k == '<'
                ? Icon(Icons.backspace_outlined, size: m(22), color: f ? const Color(0xFF111114) : Colors.white)
                : Text(k, style: tx(m(24), w: FontWeight.w600, color: f ? const Color(0xFF111114) : Colors.white)),
          ),
        ),
      ),
    );
    return Material(
      color: _bg,
      // The remote's number keys type the PIN too.
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (n, e) {
          final d = _digits[e.logicalKey];
          if (d == null || e is! KeyDownEvent) return KeyEventResult.ignored;
          key(d);
          return KeyEventResult.handled;
        },
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Avatar(profile: widget.profile, size: m(96)),
                SizedBox(height: m(20)),
                Text(title, style: tx(m(28), w: FontWeight.w700)),
                SizedBox(height: m(16)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 4; i++)
                      Container(
                        width: m(16),
                        height: m(16),
                        margin: EdgeInsets.symmetric(horizontal: m(7)),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < typed.length ? Colors.white : Colors.transparent,
                          border: Border.all(color: Colors.white.withValues(alpha: i < typed.length ? 1 : 0.55), width: m(2)),
                        ),
                      ),
                  ],
                ),
                Container(height: m(26), alignment: Alignment.center, child: error == null ? null : Text(error!, style: tx(m(14), color: const Color(0xFFFF8A80)))),
                SizedBox(height: m(10)),
                FreshPress(
                  child: FocusScope(
                    autofocus: true,
                    child: Column(
                      children: [
                        for (final row in const [
                          ['1', '2', '3'],
                          ['4', '5', '6'],
                          ['7', '8', '9'],
                        ])
                          Row(mainAxisSize: MainAxisSize.min, children: [for (final k in row) pad(k, autofocus: k == '1')]),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [SizedBox(width: m(86)), pad('0'), pad('<')],
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: m(14)),
                Text('Number keys on the remote work too', style: tx(m(13), opacity: 0.5)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
