// Radio with the remote only: its page (what plays, rows of stations, its settings in the top bar)
// and the rows made from the station list.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/radio/radio.dart';
import 'package:korie/radio/radio_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Station st(int i, List<String> tags) => Station(id: 's$i', name: 'Station $i', url: 'https://example.test/$i', tags: tags, country: 'DK');

String focusedText() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  final out = <String>[];
  void walk(Element e) {
    final w = e.widget;
    if (w is Text && w.data != null) out.add(w.data!);
    e.visitChildElements(walk);
  }

  if (ctx is Element) walk(ctx);
  return out.join(' / ');
}

void main() {
  final radio = KorieRadio.instance;

  setUp(() {
    radio.nearby = [st(100, ['news']), st(101, ['pop'])];
    radio.stations = [
      for (var i = 0; i < 12; i++) st(i, i.isEven ? ['pop', 'rock'] : ['jazz']),
    ];
  });

  test('rows: near you, the most listened, then kinds of music with 4 or more stations', () {
    final rows = radio.rows;
    expect(rows.map((r) => r.title), ['Near You', 'Most Listened in ${radio.countryName(radio.country)}', 'Pop', 'Rock', 'Jazz']);
    expect(rows[1].stations.length, 12);
    expect(rows[2].stations.map((s) => s.id), ['s0', 's2', 's4', 's6', 's8', 's10']);
  });

  test('a station keeps its name, address and logo when saved', () {
    final s = Station.fromJson(st(3, ['pop']).toJson())!;
    expect([s.id, s.name, s.url, s.tags], ['s3', 'Station 3', 'https://example.test/3', ['pop']]);
    expect(Station.fromApi({'stationuuid': 'u', 'name': ' DR P3 ', 'url_resolved': 'https://x', 'tags': 'Pop,Rock', 'countrycode': 'DK'})?.tags, ['pop', 'rock']);
    expect(Station.fromApi({'stationuuid': 'u', 'name': '', 'url_resolved': 'https://x'}), isNull, reason: 'no name: left out');
  });

  test('the country of the TV\'s time zone', () {
    expect(KorieRadio.countryOfZone('Europe/Copenhagen'), 'DK');
    expect(KorieRadio.countryOfZone('America/Los_Angeles'), 'US');
    expect(KorieRadio.countryOfZone('America/Toronto'), 'CA');
    expect(KorieRadio.countryOfZone('Australia/Sydney'), 'AU');
    expect(KorieRadio.countryOfZone('Asia/Ulaanbaatar'), isNull);
  });

  test('the Radio add-on\'s country, autostart and last station are taken over', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('korie-addon-data');
    Directory('${dir.path}/radio').createSync();
    File('${dir.path}/radio/settings.json').writeAsStringSync('{"country": "SE", "autostart": true}');
    File('${dir.path}/radio/store.json').writeAsStringSync('{"last": {"id": "x", "title": "P4 Stockholm", "url": "https://example.test/p4"}}');
    final r = KorieRadio.forTest();
    await r.adoptAddon(dir);
    final p = await SharedPreferences.getInstance();
    expect(p.getString('radio.country'), 'SE');
    expect(p.getBool('radio.autostart'), true);
    expect(Station.fromJson(jsonDecode(p.getString('radio.last')!))?.name, 'P4 Stockholm');
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pump(const Duration(milliseconds: 400));
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyEvent(k);
    await settle(t);
  }

  testWidgets('the Radio page with the remote', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(const MaterialApp(home: RadioPage()));
    await settle(t);

    // Starts on the card at the top (nothing played yet); the settings are in the top bar.
    expect(focusedText(), startsWith('RADIO / Radio'));
    expect(find.text('Near You'), findsOneWidget);
    expect(find.text('Country'), findsOneWidget);

    // Down: the Near You row; Right along it and no further; Down: the next row.
    await key(t, LogicalKeyboardKey.arrowDown);
    expect(focusedText(), anyOf(contains('Station 100'), contains('Station 101')), reason: 'into Near You');
    await key(t, LogicalKeyboardKey.arrowLeft);
    await key(t, LogicalKeyboardKey.arrowLeft);
    expect(focusedText(), contains('Station 100'), reason: 'Left stops at the start of the row');
    await key(t, LogicalKeyboardKey.arrowRight);
    expect(focusedText(), contains('Station 101'));
    await key(t, LogicalKeyboardKey.arrowRight);
    expect(focusedText(), contains('Station 101'), reason: 'the end of a row stays there');
    await key(t, LogicalKeyboardKey.arrowDown);
    expect(focusedText(), contains('Station '), reason: 'into Most Listened');
    expect(focusedText(), isNot(contains('Station 10')), reason: 'not still in Near You');

    // Up twice: back to the card; Up again: the top bar; Down from anything in it: the card.
    await key(t, LogicalKeyboardKey.arrowUp);
    await key(t, LogicalKeyboardKey.arrowUp);
    expect(focusedText(), startsWith('RADIO'));
    await key(t, LogicalKeyboardKey.arrowUp);
    final top = focusedText();
    expect(top, anyOf('Radio', startsWith('Country'), startsWith('Start Last Station')));
    for (final step in [LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight]) {
      await key(t, step);
      final here = focusedText();
      await key(t, LogicalKeyboardKey.arrowDown);
      expect(focusedText(), startsWith('RADIO'), reason: 'Down from $here');
      await key(t, LogicalKeyboardKey.arrowUp);
    }
  });
}
