import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings › Look: Full, or Light for a slow TV (no soft shadows under the tiles, smaller
/// artwork, one less shading layer). Chosen by hand; Full unless changed. About shows how Korie
/// draws and the TV's memory, to help decide.
class Perf {
  static const names = ['Full', 'Light'];

  /// Total memory (bytes) and Android's "low memory device" flag, from the TV (for About).
  static int totalMemory = 0;
  static bool lowRamDevice = false;

  /// The look in use; widgets that draw heavy things read it.
  static final light = ValueNotifier<bool>(false);

  static const _key = 'look.light';
  static SharedPreferences? _p;

  /// Below this a TV counts as low on memory (the Google TV Streamer has 4 GB, budget projectors 1–2).
  static const lowMemory = 3 * 1024 * 1024 * 1024 - 256 * 1024 * 1024;

  static bool get lowMemoryTv => lowRamDevice || (totalMemory > 0 && totalMemory < lowMemory);

  static Future<void> start({required int totalMemory, required bool lowRamDevice}) async {
    Perf.totalMemory = totalMemory;
    Perf.lowRamDevice = lowRamDevice;
    _p = await SharedPreferences.getInstance();
    light.value = _p!.getBool(_key) ?? false;
    SchedulerBinding.instance.addTimingsCallback(stats.add);
  }

  static void setLight(bool v) {
    light.value = v;
    _p?.setBool(_key, v);
  }

  static final stats = FrameStats();
}

/// The last frames Korie drew: how long they took, how many were a little late for a 60 Hz screen
/// and how many took twice as long (the ones that show as stutter).
class FrameStats {
  FrameStats({DateTime Function()? clock}) : _clock = clock ?? DateTime.now, _from = (clock ?? DateTime.now)();
  final DateTime Function() _clock;
  final DateTime _from;

  /// The first minute after Korie starts (loading artwork and icons, building Home) isn't counted.
  static const settle = Duration(minutes: 1);
  static const keep = 600;
  static const budget = 1000 / 60;
  final _ms = <double>[];

  void add(List<FrameTiming> timings) {
    if (_clock().difference(_from) < settle) return;
    for (final t in timings) {
      // Whichever half of the frame took longer decides whether it made the screen in time.
      final build = t.buildDuration.inMicroseconds / 1000, raster = t.rasterDuration.inMicroseconds / 1000;
      _ms.add(build > raster ? build : raster);
      if (_ms.length > keep) _ms.removeAt(0);
    }
  }

  int get count => _ms.length;
  double get average => _ms.isEmpty ? 0 : _ms.reduce((a, b) => a + b) / _ms.length;
  double get slowShare => _ms.isEmpty ? 0 : _ms.where((m) => m > budget).length / _ms.length;
  double get veryLateShare => _ms.isEmpty ? 0 : _ms.where((m) => m > 2 * budget).length / _ms.length;

  void clear() => _ms.clear();
}
