// Korie desktop › Your TVs (mockup 7): each state of a TV card, and pairing.
import 'package:flutter_test/flutter_test.dart';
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
    expect(find.text('Update Korie'), findsOneWidget); // the TV needing setup shows Allow Everything first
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
}
