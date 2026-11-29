import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How heavy Korie may look on this TV. Light leaves out what costs a slow chip the most (the soft
/// shadows under every tile, full-size artwork, layered shading); Auto picks Light on a TV with
/// little memory or one that keeps drawing frames too slowly.
class Perf {
  static const names = ['Auto', 'Full', 'Light'];

  /// 0 Auto, 1 Full, 2 Light.
  static int look = 0;

  /// Total memory (bytes) and Android's "low memory device" flag, from the TV.
  static int totalMemory = 0;
  static bool lowRamDevice = false;

  /// Frames were too slow for long enough on this TV (remembered).
  static bool slowSeen = false;

  /// The look in use; widgets that draw heavy things listen to it.
  static final light = ValueNotifier<bool>(false);

  static const _lookKey = 'perf.look', _slowKey = 'perf.slow';
  static SharedPreferences? _p;

  /// Below this a TV counts as low on memory (the Google TV Streamer has 4 GB, budget projectors 1–2).
  static const lowMemory = 3 * 1024 * 1024 * 1024 - 256 * 1024 * 1024;

  static bool get lowMemoryTv => lowRamDevice || (totalMemory > 0 && totalMemory < lowMemory);

  /// Why Auto chose what it chose, for Settings.
  static String get reason => lowMemoryTv ? 'little memory' : (slowSeen ? 'slow frames' : 'fast enough');

  static Future<void> start({required int totalMemory, required bool lowRamDevice}) async {
    Perf.totalMemory = totalMemory;
    Perf.lowRamDevice = lowRamDevice;
    _p = await SharedPreferences.getInstance();
    look = _p!.getInt(_lookKey) ?? 0;
    slowSeen = _p!.getBool(_slowKey) ?? false;
    _apply();
    SchedulerBinding.instance.addTimingsCallback(stats.add);
  }

  static void setLook(int v) {
    look = v;
    _p?.setInt(_lookKey, v);
    _apply();
  }

  static void _apply() => light.value = switch (look) {
    1 => false,
    2 => true,
    _ => lowMemoryTv || slowSeen,
  };

  static final stats = FrameStats(
    onSlow: () => _slow(true),
    // A TV that was slow once (busy just after starting, say) but now draws well goes back to Full.
    onFast: () => _slow(false),
  );

  static void _slow(bool v) {
    if (slowSeen == v) return;
    slowSeen = v;
    _p?.setBool(_slowKey, v);
    _apply();
  }
}

/// The last frames Korie drew: how long they took and how many were too slow for a 60 Hz screen.
class FrameStats {
  FrameStats({this.onSlow, this.onFast, DateTime Function()? clock}) : _clock = clock ?? DateTime.now, _from = (clock ?? DateTime.now)();
  final VoidCallback? onSlow, onFast;
  final DateTime Function() _clock;
  final DateTime _from;

  /// The first minute after Korie starts is not judged: the TV is often busy with other things.
  static const settle = Duration(minutes: 1);

  static const keep = 600;
  static const budget = 1000 / 60;
  final _ms = <double>[];
  int _seen = 0;

  void add(List<FrameTiming> timings) {
    // The first minute after Korie starts (loading artwork and icons, building Home) is neither
    // judged nor kept: those frames would count against any TV.
    if (_clock().difference(_from) < settle) return;
    for (final t in timings) {
      // Whichever half of the frame took longer decides whether it made the screen in time.
      final build = t.buildDuration.inMicroseconds / 1000, raster = t.rasterDuration.inMicroseconds / 1000;
      _ms.add(build > raster ? build : raster);
      if (_ms.length > keep) _ms.removeAt(0);
      _seen++;
    }
    // Judged once enough has been drawn (Korie draws only while something moves, so these are
    // frames of scrolling and opening things). A frame a little over 16.7 ms goes unnoticed; a
    // slow TV is one whose frames take twice that or more, often enough to stutter.
    if (_seen < 300) return;
    if (average > 25 || veryLateShare > 1 / 3) {
      onSlow?.call();
    } else if (average < 18 && veryLateShare < 0.1) {
      onFast?.call();
    }
  }

  int get count => _ms.length;
  double get average => _ms.isEmpty ? 0 : _ms.reduce((a, b) => a + b) / _ms.length;
  double get slowShare => _ms.isEmpty ? 0 : _ms.where((m) => m > budget).length / _ms.length;

  /// Frames that took more than twice as long as they should: the ones that show as stutter.
  double get veryLateShare => _ms.isEmpty ? 0 : _ms.where((m) => m > 2 * budget).length / _ms.length;

  void clear() {
    _ms.clear();
    _seen = 0;
  }
}
