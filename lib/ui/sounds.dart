import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../android.dart';
import '../store.dart';

/// Android's navigation sounds (Control Center › Sounds): a click in the direction the focus moved,
/// and one for OK. This only listens: which key was pressed, and whether the focus then moved.
/// Moving the focus stays Flutter's own.
class NavSounds {
  static Store? _store;
  static String? _dir;
  static DateTime _at = DateTime(0);
  static FocusNode? _last;

  static final _dirs = {
    LogicalKeyboardKey.arrowUp: 'up',
    LogicalKeyboardKey.arrowDown: 'down',
    LogicalKeyboardKey.arrowLeft: 'left',
    LogicalKeyboardKey.arrowRight: 'right',
  };
  static final _ok = {LogicalKeyboardKey.select, LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter, LogicalKeyboardKey.gameButtonA};

  static void start(Store store) {
    if (_store != null) return;
    _store = store;
    _last = FocusManager.instance.primaryFocus;
    HardwareKeyboard.instance.addHandler(_key);
    FocusManager.instance.addListener(_focus);
  }

  static bool _key(KeyEvent e) {
    if (e is KeyUpEvent) return false;
    final d = _dirs[e.logicalKey];
    if (d != null) {
      _dir = d;
      _at = DateTime.now();
    } else if (e is KeyDownEvent && _ok.contains(e.logicalKey) && (_store?.sounds ?? false)) {
      Android.sound('select');
    }
    return false; // never takes the key
  }

  static void _focus() {
    final f = FocusManager.instance.primaryFocus;
    if (f == _last) return;
    _last = f;
    final d = _dir;
    _dir = null;
    if (d != null && DateTime.now().difference(_at) < const Duration(milliseconds: 400) && (_store?.sounds ?? false)) {
      Android.sound(d);
    }
  }
}
