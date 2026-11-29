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

  test('frames: average, share too slow, and a slow TV is noticed', () {
    var slow = false;
    final f = FrameStats(onSlow: () => slow = true, clock: later());
    f.add([for (var i = 0; i < 200; i++) frame(8)]);
    f.add([for (var i = 0; i < 100; i++) frame(30)]);
    expect(f.count, 300);
    expect(f.slowShare, closeTo(1 / 3, 0.01));
    expect(slow, isFalse, reason: 'exactly a third is not yet "slow"');
    f.add([for (var i = 0; i < 20; i++) frame(30)]);
    expect(slow, isTrue);
  });

  test('a fast TV stays Full', () {
    var slow = false, fast = false;
    final f = FrameStats(onSlow: () => slow = true, onFast: () => fast = true, clock: later());
    f.add([for (var i = 0; i < 400; i++) frame(i % 20 == 0 ? 20 : 9)]);
    expect(slow, isFalse);
    expect(fast, isTrue, reason: 'a TV marked slow earlier goes back to Full');
    expect(f.average, lessThan(16.7));
  });

  test('the first minute after starting is not judged', () {
    var slow = false;
    final f = FrameStats(onSlow: () => slow = true);
    f.add([for (var i = 0; i < 400; i++) frame(40)]);
    expect(slow, isFalse);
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
