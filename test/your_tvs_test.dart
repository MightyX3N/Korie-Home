// Settings › Your TVs on a TV (mockup 6) with the remote: another TV waiting to pair is set up all
// the way (pair with the keypad, install Korie, allow everything), against a stand-in for that TV.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/desktop/helper.dart';
import 'package:korie/desktop/tvs.dart';
import 'package:korie/screens/your_tvs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The other TV: not paired, no Korie, until Korie does each step.
class FakeTv implements TvLink {
  bool paired = false, installed = false, allowed = false;
  final calls = <String>[];
  int shells = 0;

  @override
  Future<List<Map<String, Object?>>> discover({int seconds = 4}) async => [
        {'kind': 'pairing', 'host': '192.168.1.40', 'port': 37000},
        {'kind': 'connect', 'host': '192.168.1.40', 'port': 41000},
        {'kind': 'connect', 'host': '192.168.1.9', 'port': 40000, 'self': true},
      ];

  @override
  Future<void> pair(String target, String code) async {
    calls.add('pair $target $code');
    if (code != '481902') throw HelperError('pair: wrong code');
    paired = true;
  }

  @override
  Future<String> shell(String target, String command) async {
    shells++;
    if (!paired) throw HelperError('device does not trust this key over TLS; authorise it over USB or run `adb pair`');
    if (command.contains('echo "model=')) {
      final k = 'io.github.mightyx3n.korie';
      return 'model=Google TV Streamer\nname=Living Room\nsdk=34\n'
          '${installed ? 'version=2.16\ncode=40\n' : 'version=\ncode=\n'}'
          'perms=${allowed ? 'android.permission.ACCESS_FINE_LOCATION:granted=true android.permission.READ_TV_LISTINGS:granted=true android.permission.WRITE_SECURE_SETTINGS:granted=true' : ''}\n'
          'acc=${allowed ? '$k/$k.KoriePower' : 'null'}\n'
          'lis=${allowed ? '$k/$k.KorieNotifications' : 'null'}\n'
          'home=${allowed ? '$k/.MainActivity' : 'com.google.android.apps.tv.launcherx/.MainActivity'}\n'
          'install=REQUEST_INSTALL_PACKAGES: ${allowed ? 'allow' : 'default'}\n'
          'restricted=ACCESS_RESTRICTED_SETTINGS: ${allowed ? 'allow' : 'errored'}\n';
    }
    calls.add(command);
    if (command.contains('REQUEST_INSTALL_PACKAGES allow')) allowed = true;
    return '';
  }

  @override
  Future<Map<String, Object?>> installApp(String target, List<String> files) async => const {};

  @override
  Future<void> install(String target, String apk) async {
    calls.add('install $target $apk');
    installed = true;
  }
}

void main() {
  testWidgets('another TV set up with the remote, all the way', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final tv = FakeTv();
    final tvs = Tvs(link: tv)
      ..prefsKey = 'tv.tvs'
      ..fetchLatest = false
      ..latest = {'version': '2.16', 'code': 40, 'apk': 'self'};
    await t.runAsync(tvs.start);
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await t.pumpWidget(MaterialApp(home: YourTvsPage(tvs: tvs)));
    await t.pumpAndSettle();
    addTearDown(tvs.dispose);

    String focused() {
      final texts = <String>[];
      void walk(Element e) {
        if (e.widget is Text) texts.add((e.widget as Text).data ?? '');
        e.visitChildren(walk);
      }
      (FocusManager.instance.primaryFocus!.context! as Element).visitChildren(walk);
      return texts.isEmpty ? '' : texts.first;
    }

    Future<String> press(LogicalKeyboardKey k) async {
      await t.sendKeyEvent(k);
      await t.pumpAndSettle();
      return focused();
    }

    // This TV's own announcement is not listed as another TV.
    expect(tvs.list.map((x) => x.host), ['192.168.1.40']);
    // Found, not connected: nothing has been asked of that TV yet.
    expect(tv.calls, isEmpty);
    expect(tv.shells, 0);
    expect(find.text('Not connected'), findsOneWidget);
    expect(find.text('192.168.1.40 · On this network'), findsOneWidget);
    expect(find.text('Connect: that TV asks to allow debugging once'), findsOneWidget);
    expect(focused(), '192.168.1.40');
    expect(await press(LogicalKeyboardKey.arrowDown), 'This TV');
    expect(await press(LogicalKeyboardKey.arrowDown), 'Add a TV by its address');
    expect(await press(LogicalKeyboardKey.arrowUp), 'This TV');
    expect(await press(LogicalKeyboardKey.arrowUp), '192.168.1.40');

    // OK: Korie connects; that TV needs pairing, so the keypad opens for its code.
    expect(await press(LogicalKeyboardKey.select), '1');
    expect(find.text('Type the code the other TV shows'), findsOneWidget);
    Future<void> type(String digit) async {
      const grid = ['123', '456', '789', '⌫0P'];
      int row(String d) => grid.indexWhere((r) => r.contains(d));
      int col(String d) => grid[row(d)].indexOf(d);
      final now = switch (focused()) { 'Pair' => 'P', '' => '⌫', final x => x };
      for (var i = row(now); i < row(digit); i++) {
        await press(LogicalKeyboardKey.arrowDown);
      }
      for (var i = row(now); i > row(digit); i--) {
        await press(LogicalKeyboardKey.arrowUp);
      }
      for (var i = col(now); i < col(digit); i++) {
        await press(LogicalKeyboardKey.arrowRight);
      }
      for (var i = col(now); i > col(digit); i--) {
        await press(LogicalKeyboardKey.arrowLeft);
      }
      await press(LogicalKeyboardKey.select);
    }

    for (final d in '481902'.split('')) {
      await type(d);
    }
    await type('P');
    await t.pumpAndSettle();

    // Paired, Korie installed from this TV, everything allowed: back on Your TVs.
    expect(tv.calls.first, 'pair 192.168.1.40:37000 481902');
    expect(tv.calls, contains('install 192.168.1.40:41000 self'));
    expect(tv.calls.where((c) => c.contains('pm grant')), isNotEmpty);
    expect(find.text('Living Room'), findsOneWidget);
    expect(find.text('Google TV Streamer · Korie 2.16'), findsOneWidget);
    expect(find.text('All allowed'), findsOneWidget);
    expect(focused(), 'Living Room');
  });
}
