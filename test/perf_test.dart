// The Light look: Auto picks it on a TV with little memory or one whose frames keep coming too
// slowly; Full and Light override it.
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

  test('a slow TV: frames twice as long as they should be, often', () {
    var slow = false;
    final f = FrameStats(onSlow: () => slow = true, clock: later());
    f.add([for (var i = 0; i < 200; i++) frame(12)]);
    f.add([for (var i = 0; i < 100; i++) frame(40)]);
    expect(f.count, 300);
    expect(f.veryLateShare, closeTo(1 / 3, 0.01));
    expect(slow, isFalse, reason: 'exactly a third is not yet "slow"');
    f.add([for (var i = 0; i < 20; i++) frame(40)]);
    expect(slow, isTrue);
  });

  test('a TV just about keeping up (the Streamer: 16 ms, many frames a little late) stays Full', () {
    var slow = false, fast = false;
    final f = FrameStats(onSlow: () => slow = true, onFast: () => fast = true, clock: later());
    f.add([for (var i = 0; i < 600; i++) frame(i % 10 < 4 ? 18 : 14)]);
    expect(f.slowShare, greaterThan(0.35));
    expect(slow, isFalse);
    expect(fast, isTrue, reason: 'a TV marked slow earlier goes back to Full');
  });

  test('the first minute after starting is neither judged nor kept', () {
    var slow = false;
    final f = FrameStats(onSlow: () => slow = true);
    f.add([for (var i = 0; i < 400; i++) frame(40)]);
    expect(slow, isFalse);
    expect(f.count, 0);
  });

  test('Auto: Light with little memory, Full with plenty; Full and Light override', () async {
    SharedPreferences.setMockInitialValues({});
    await Perf.start(totalMemory: 2 * 1024 * 1024 * 1024, lowRamDevice: false);
    expect(Perf.light.value, isTrue);
    expect(Perf.reason, 'little memory');
    Perf.setLook(1);
    expect(Perf.light.value, isFalse);
    Perf.setLook(2);
    expect(Perf.light.value, isTrue);
    SharedPreferences.setMockInitialValues({});
    await Perf.start(totalMemory: 4 * 1024 * 1024 * 1024, lowRamDevice: false);
    expect(Perf.look, 0);
    expect(Perf.light.value, isFalse);
  });
}
