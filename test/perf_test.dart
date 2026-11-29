// Settings › Look (Full or Light, by hand) and About's drawing readout.
import 'dart:ui' show FrameTiming;

import 'package:flutter_test/flutter_test.dart';
import 'package:korie/ui/perf.dart';
import 'package:shared_preferences/shared_preferences.dart';

FrameTiming frame(int ms) => FrameTiming(
      vsyncStart: 0,
      buildStart: 0,
      buildFinish: ms * 1000,
      rasterStart: ms * 1000,
      rasterFinish: ms * 1000 + 1000,
      rasterFinishWallTime: ms * 1000 + 1000,
    );

/// A clock for one FrameStats: started now, every later look two minutes on.
DateTime Function() later() {
  final t = DateTime(2026);
  var n = 0;
  return () => n++ == 0 ? t : t.add(const Duration(minutes: 2));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('readout: average, a little late, stutter', () {
    final f = FrameStats(clock: later());
    f.add([for (var i = 0; i < 60; i++) frame(10)]);
    f.add([for (var i = 0; i < 30; i++) frame(20)]);
    f.add([for (var i = 0; i < 10; i++) frame(40)]);
    expect(f.count, 100);
    expect(f.slowShare, closeTo(0.4, 0.001));
    expect(f.veryLateShare, closeTo(0.1, 0.001));
    f.clear();
    expect(f.count, 0);
  });

  test('the first minute after starting is not counted', () {
    final f = FrameStats();
    f.add([for (var i = 0; i < 100; i++) frame(40)]);
    expect(f.count, 0);
  });

  test('Look: Full unless chosen, Light remembered, nothing changes it by itself', () async {
    SharedPreferences.setMockInitialValues({'perf.look': 0, 'perf.slow': true});
    await Perf.start(totalMemory: 1024 * 1024 * 1024, lowRamDevice: true);
    expect(Perf.light.value, isFalse, reason: 'little memory and 2.20 calling it slow change nothing');
    Perf.setLight(true);
    expect(Perf.light.value, isTrue);
    await Perf.start(totalMemory: 4 * 1024 * 1024 * 1024, lowRamDevice: false);
    expect(Perf.light.value, isTrue);
  });
}
