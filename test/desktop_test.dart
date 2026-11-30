// Korie desktop › Your TVs (mockup 7): each state of a TV card, and pairing.
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/desktop/helper.dart';
import 'package:korie/desktop/tvs.dart';
import 'package:korie/desktop/your_tvs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<Tvs> open(WidgetTester t, List<Tv> list) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final tvs = Tvs()..list.addAll(list);
    await t.pumpWidget(KorieDesktop(tvs: tvs));
    await t.pumpAndSettle();
    return tvs;
  }

  Tv ready(String host, Map<String, bool> status, {String? version = '2.16', int code = 40}) => Tv(host)
    ..port = 5555
    ..name = 'Living Room'
    ..model = 'Google TV Streamer'
    ..version = version
    ..code = code
    ..status = status
    ..state = TvState.ready;

  const all = {'restricted': true, 'secure': true, 'accessibility': true, 'home': true, 'notifications': true, 'location': true, 'listings': true, 'install': true};

  testWidgets('a TV that needs setup and one that is done', (t) async {
    final tvs = await open(t, [
      ready('192.168.1.40', {...all, 'restricted': false, 'secure': false, 'accessibility': false, 'home': false}),
      ready('192.168.1.52', all)..name = 'Shield',
    ]);
    expect(find.text('Your TVs'), findsNWidgets(2));
    expect(find.text('Add by Address'), findsOneWidget);
    expect(find.text('Living Room'), findsOneWidget);
    expect(find.text('Google TV Streamer · 192.168.1.40 · Korie 2.16'), findsOneWidget);
    expect(find.text('4 need setup'), findsOneWidget);
    expect(find.text('Allow Everything'), findsOneWidget);
    expect(find.text('All allowed'), findsOneWidget);
    expect(find.text('Restricted settings'), findsNWidgets(2));
    // A newer Korie: the done TV offers the update.
    tvs.latest = {'version': '2.17', 'code': 41};
    tvs.notifyListeners();
    await t.pumpAndSettle();
    // An older Korie is updated first (then everything is allowed), on both TVs.
    expect(find.text('Update Korie'), findsNWidgets(2));
    expect(find.text('Allow Everything'), findsNothing);
  });

  testWidgets('a TV whose own home screen Korie turned off offers Restore', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final link = _HomeLink()..stockOff = true;
    final tvs = Tvs(link: link)
      ..fetchLatest = false
      ..list.add(ready('192.168.1.40', all)..stockOff = ['com.google.android.apps.tv.launcherx']);
    await t.pumpWidget(KorieDesktop(tvs: tvs));
    await t.pumpAndSettle();
    expect(find.text('Restore TV\'s Home'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.text('Restore TV\'s Home'));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await t.pumpAndSettle();
    expect(link.commands, contains(restoreHomeCommand));
    expect(find.text('Restore TV\'s Home'), findsNothing);
    expect(find.text('1 need setup'), findsOneWidget);
    expect(find.text('Allow Everything'), findsOneWidget);
  });

  test('a TV that keeps Google TV setup on: not Home yet, and says so', () async {
    final link = _HomeLink()..keeps = 'com.google.android.tungsten.setupwraith';
    final tvs = Tvs(link: link)..fetchLatest = false;
    final tv = Tv('192.168.1.89')..port = 5555;
    tvs.list.add(tv);
    await tvs.connect(tv);
    await tvs.allowEverything(tv);
    expect(tv.status['home'], false);
    expect(tv.problem, contains('Still on: Google TV setup.'));
  });

  test('the TV\'s own home apps are checked for the main user only (other profiles keep theirs on)', () {
    expect(Tvs.statusCommand, contains('pm list packages -e --user 0'));
    expect(Tvs.statusCommand, contains('pm list packages -d --user 0'));
    expect(homeCommand, contains('pm list packages -e --user 0'));
    expect(restoreHomeCommand, contains('pm enable --user 0'));
  });

  test('the Home step turns the setup app off before the launcher, and only after Korie is Home', () {
    expect(homeCommand.startsWith('cmd package set-home-activity $korie/.MainActivity && {'), true);
    expect(homeCommand.indexOf('setupwraith'), lessThan(homeCommand.indexOf('launcherx')));
    expect(restoreHomeCommand.indexOf('launcherx'), lessThan(restoreHomeCommand.indexOf('setupwraith')));
  });

  test('a TV that keeps its launcher on: says which, and all Android said', () async {
    final link = _HomeLink()..keeps = 'com.google.android.apps.tv.launcherx';
    final tvs = Tvs(link: link)..fetchLatest = false;
    final tv = Tv('192.168.1.89')..port = 5555;
    tvs.list.add(tv);
    await tvs.connect(tv);
    await tvs.allowEverything(tv);
    expect(tv.status['home'], false);
    expect(tv.problem, contains('Android said no to Korie as Home. Still on: Google TV Home.'));
    expect(tv.problem, contains('Cannot disable a protected package: com.google.android.apps.tv.launcherx'));
  });

  testWidgets('a TV that needs pairing: the code panel, and Pair before the TV is found', (t) async {
    await open(t, [Tv('192.168.1.40')..state = TvState.needsPairing]);
    expect(find.text('Needs pairing'), findsOneWidget);
    expect(find.textContaining('Pair device with pairing code. Korie finds the address itself.'), findsOneWidget);
    expect(find.text('Pairing code'), findsOneWidget);
    await t.enterText(find.byType(TextField), '481 902');
    await t.tap(find.text('Pair'));
    await t.pumpAndSettle();
    expect(find.text('Open Pair device with pairing code on the TV first. Korie finds it by itself.'), findsOneWidget);
  });

  testWidgets('no Korie yet, unreachable, and waiting for Allow', (t) async {
    await open(t, [
      Tv('192.168.1.40')..state = TvState.noKorie..model = 'Chromecast',
      Tv('192.168.1.41')..state = TvState.unreachable..problem = 'the TV did not answer',
      Tv('192.168.1.42')..state = TvState.waitingForAllow..problem = 'the TV did not allow debugging in time',
    ]);
    expect(find.text('Install Korie'), findsOneWidget);
    expect(find.text('Can\'t reach this TV'), findsOneWidget);
    expect(find.text('Press Allow on the TV'), findsOneWidget);
    expect(find.text('Try Again'), findsNWidgets(2));
    expect(find.textContaining('That is Korie: tick Always allow'), findsOneWidget);
  });

  test('reads what the TV reports', () {
    final v = Tvs.parse('model=Shield\nname=Living Room\nsdk=30\nversion=2.16\nacc=null\n');
    expect(v['model'], 'Shield');
    expect(v['name'], 'Living Room');
    expect(v['sdk'], '30');
  });

  testWidgets('TVs found on the network are not contacted until Connect', (t) async {
    final link = _Link();
    SharedPreferences.setMockInitialValues({});
    final tvs = Tvs(link: link)
      ..fetchLatest = false
      ..scanNetwork = false;
    await t.runAsync(tvs.start);
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 400)));
    addTearDown(tvs.dispose);
    expect(tvs.list.single.state, TvState.found);
    expect(link.shells, 0);
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(KorieDesktop(tvs: tvs));
    await t.pumpAndSettle();
    expect(find.text('Not connected'), findsOneWidget);
    expect(find.text('Found on the network · 192.168.1.89'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.text('Connect'));
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await t.pumpAndSettle();
    expect(link.shells, 1);
    expect(find.text('Living Room'), findsOneWidget);
    // Discovery again: a working TV is not checked again by itself.
    await t.runAsync(() => tvs.connect(tvs.list.single));
    final before = link.shells;
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 400)));
    expect(link.shells, before);
  });

  test('Allow Everything says what Android refused, and why', () async {
    final link = _Link()..refuse = true;
    final tvs = Tvs(link: link)..fetchLatest = false;
    final tv = Tv('192.168.1.89')..port = 5555;
    tvs.list.add(tv);
    await tvs.connect(tv);
    await tvs.allowEverything(tv);
    expect(tv.missing, 1);
    expect(tv.problem, contains('Android said no to Protected settings.'));
    expect(tv.problem, contains('has not requested permission'));
  });

  test('Korie as Home turns the TV\'s own home apps off, and Restore turns them back on', () async {
    final link = _HomeLink();
    final tvs = Tvs(link: link)..fetchLatest = false;
    final tv = Tv('192.168.1.89')..port = 5555;
    tvs.list.add(tv);
    await tvs.connect(tv);
    // Korie is Home by set-home-activity, but Google TV's launcher still takes the Home button.
    expect(tv.status['home'], false);
    expect(tv.stockOff, isEmpty);
    await tvs.allowEverything(tv);
    expect(link.commands.where((c) => c.contains('set-home-activity')).single, homeCommand);
    expect(tv.status['home'], true);
    expect(tv.stockOff, ['com.google.android.apps.tv.launcherx', 'com.google.android.tungsten.setupwraith']);
    await tvs.restoreHome(tv);
    expect(link.commands.last.contains('echo "model='), true);
    expect(link.commands.contains(restoreHomeCommand), true);
    expect(tv.stockOff, isEmpty);
    expect(tv.status['home'], false);
  });
}

class _Link implements TvLink {
  int shells = 0;
  bool refuse = false;
  @override
  Future<List<Map<String, Object?>>> discover({int seconds = 4}) async => [
        {'kind': 'connect', 'host': '192.168.1.89', 'port': 41000},
      ];
  @override
  Future<void> pair(String target, String code) async {}
  @override
  Future<String> shell(String target, String command) async {
    shells++;
    const k = 'io.github.mightyx3n.korie';
    if (command.contains('pm grant $k android.permission.WRITE_SECURE_SETTINGS')) {
      return 'Exception occurred: java.lang.SecurityException: Package $k has not requested permission android.permission.WRITE_SECURE_SETTINGS';
    }
    if (!command.contains('echo "model=')) return '';
    return 'model=SHIELD Android TV\nname=Living Room\nsdk=30\nversion=2.14\ncode=33\n'
        'perms=android.permission.ACCESS_FINE_LOCATION:granted=true android.permission.READ_TV_LISTINGS:granted=true${refuse ? '' : ' android.permission.WRITE_SECURE_SETTINGS:granted=true'}\n'
        'acc=$k/$k.KoriePower\nlis=$k/$k.KorieNotifications\nhome=$k/.MainActivity\n'
        'install=REQUEST_INSTALL_PACKAGES: allow\nrestricted=ACCESS_RESTRICTED_SETTINGS: allow\n';
  }
  @override
  Future<void> install(String target, String apk) async {}
}

/// A Google TV: its launcher and setup app on until Korie's Home step turns them off.
class _HomeLink implements TvLink {
  final commands = <String>[];
  bool stockOff = false;

  /// Android won't turn this one off.
  String? keeps;
  @override
  Future<List<Map<String, Object?>>> discover({int seconds = 4}) async => const [];
  @override
  Future<void> pair(String target, String code) async {}
  @override
  Future<String> shell(String target, String command) async {
    commands.add(command);
    const k = 'io.github.mightyx3n.korie';
    if (command == homeCommand) {
      stockOff = true;
      if (keeps != null) {
        return 'Success\nPackage com.google.android.apps.tv.launcherx new state: disabled-user\n'
            'Error: java.lang.SecurityException: Cannot disable a protected package: $keeps';
      }
    }
    if (command == restoreHomeCommand) stockOff = false;
    if (!command.contains('echo "model=')) return '';
    const both = ['com.google.android.apps.tv.launcherx', 'com.google.android.tungsten.setupwraith'];
    final on = stockOff ? [?keeps] : both;
    final off = stockOff ? both.where((p) => p != keeps).toList() : <String>[];
    return 'model=Google TV Streamer\nname=Living Room\nsdk=34\nversion=2.23.0\ncode=77\n'
        'perms=android.permission.ACCESS_FINE_LOCATION:granted=true android.permission.READ_TV_LISTINGS:granted=true android.permission.WRITE_SECURE_SETTINGS:granted=true\n'
        'acc=$k/$k.KoriePower\nlis=$k/$k.KorieNotifications\nhome=$k/.MainActivity\n'
        'install=REQUEST_INSTALL_PACKAGES: allow\nrestricted=ACCESS_RESTRICTED_SETTINGS: allow\n'
        'stockon=${on.join(' ')}\nstockoff=${off.join(' ')}\n';
  }
  @override
  Future<void> install(String target, String apk) async {}
}
