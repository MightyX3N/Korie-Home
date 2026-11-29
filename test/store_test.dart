// The Korie Store with the remote only: its list (apps with their update.json) loads, and the
// arrow keys and OK go everywhere: the tabs, the featured app, the row, an app's page and back,
// the Apps, Updates and Search tabs.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/screens/store.dart';
import 'package:korie/store/catalog.dart';
import 'package:material_ui/material_ui.dart';

const apps = '''
{"apps": [
  {"id": "io.github.mightyx3n.korietv", "name": "Korie TV", "kind": "Movies & TV", "author": "Korie",
   "description": "Your Jellyfin films and series.", "licence": "GPL-2.0", "icon": "tv", "colors": ["#3D2277", "#21123F"],
   "update": "https://example.test/korietv/update.json", "featured": true},
  {"id": "test.notes", "name": "Notes", "kind": "Tools", "update": "https://example.test/notes/update.json", "icon": "book"},
  {"id": "test.weather", "name": "Weather", "kind": "Weather", "update": "https://example.test/weather/update.json", "icon": "star"}
]}
''';
const update = '{"version": "1.0.0", "code": 1000099, "apk": "https://example.test/korie-tv.apk"}';

Future<List<int>> fake(String url) async {
  if (url == StoreCatalog.url) return utf8.encode(apps);
  if (url.endsWith('/update.json')) return utf8.encode(update);
  throw Exception('not here: $url');
}

/// The words on what has the focus.
String focusedText() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  final out = <String>[];
  void walk(Element e) {
    final w = e.widget;
    if (w is Text && w.data != null) out.add(w.data!);
    if (w is Icon && w.icon == Icons.search_rounded) out.add('[search]');
    e.visitChildElements(walk);
  }

  if (ctx is Element) walk(ctx);
  return out.join(' / ');
}

void main() {
  test('the list loads: each app with its newest release', () async {
    final c = StoreCatalog.instance;
    await c.load(fetch: fake);
    expect(c.reached, isTrue);
    expect(c.apps.map((a) => a.name), ['Korie TV', 'Notes', 'Weather']);
    final k = c.apps.first;
    expect([k.version, k.code, k.apk], ['1.0.0', 1000099, 'https://example.test/korie-tv.apk']);
    expect(k.colors.first, 0xFF3D2277);
    expect(k.canGet, isTrue, reason: 'not installed here');
    expect(c.featured?.name, 'Korie TV');
    expect(c.updateCount, 0);
    expect(c.stale, isFalse);
  });

  test('an app with a newer release is an update; the same one is not', () {
    final a = StoreCatalog.instance.apps.first;
    a.installed = (code: 1000000, name: '0.9');
    expect([a.hasUpdate, a.canGet, StoreItem.app(a).action], [true, false, 'Update']);
    a.installed = (code: 1000099, name: '1.0.0');
    expect([a.hasUpdate, StoreItem.app(a).action, StoreItem.app(a).status], [false, 'Open', 'Installed']);
    a.installed = null;
    expect(StoreItem.app(a).action, 'Get');
  });

  Future<void> settle(WidgetTester t, [int ms = 300]) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms ~/ 4)));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pump(const Duration(milliseconds: 400));
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyEvent(k);
    await settle(t);
  }

  testWidgets('the Store with the remote', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    await t.runAsync(() => StoreCatalog.instance.load(fetch: fake));
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(navigatorKey: nav, home: const KorieStore()));
    await settle(t, 800);

    const tabs = ['Discover', 'Apps', 'Updates', '[search]'];
    bool onTab() => tabs.contains(focusedText());

    // Starts on the featured card (Korie TV); Down: the one row; Right along it and no further.
    expect(focusedText(), startsWith('FEATURED / Korie TV'));
    await key(t, LogicalKeyboardKey.arrowDown);
    expect(focusedText(), anyOf(startsWith('Korie TV'), startsWith('Notes'), startsWith('Weather')), reason: 'into the row below');
    for (var i = 0; i < 4; i++) {
      await key(t, LogicalKeyboardKey.arrowLeft);
    }
    expect(focusedText(), startsWith('Korie TV'), reason: 'Left stops at the start of the row');
    for (final name in ['Notes', 'Weather', 'Weather']) {
      await key(t, LogicalKeyboardKey.arrowRight);
      expect(focusedText(), startsWith(name));
    }
    // Up from the end of the row: the featured card (no row is skipped); Up again: a tab.
    await key(t, LogicalKeyboardKey.arrowUp);
    expect(focusedText(), startsWith('FEATURED'));
    await key(t, LogicalKeyboardKey.arrowUp);
    expect(onTab(), isTrue, reason: focusedText());

    // OK on the featured card opens Korie TV's page on Get; the Store capsule goes back.
    await key(t, LogicalKeyboardKey.arrowDown);
    await key(t, LogicalKeyboardKey.select);
    await settle(t, 600);
    expect(find.byType(StorePage), findsOneWidget);
    expect(focusedText(), 'Get');
    await key(t, LogicalKeyboardKey.arrowUp);
    expect(focusedText(), 'Store');
    await key(t, LogicalKeyboardKey.select);
    await settle(t, 600);
    expect(find.byType(StorePage), findsNothing);
    expect(focusedText(), startsWith('FEATURED'), reason: 'back where it was');

    // What Down from the tabs must reach on each page: its first thing, never one further down.
    final first = <String, Matcher>{
      'Discover': startsWith('FEATURED'),
      'Apps': anyOf(startsWith('Korie TV / Korie TV'), startsWith('Notes / Notes'), startsWith('Weather / Weather')),
      'Updates': equals('Check Again'),
      '[search]': contains('Search Apps'),
    };

    Future<void> toTab(String name) async {
      for (var i = 0; i < 6 && !onTab(); i++) {
        await key(t, LogicalKeyboardKey.arrowUp);
      }
      expect(onTab(), isTrue, reason: focusedText());
      for (var i = 0; i < 5; i++) {
        await key(t, LogicalKeyboardKey.arrowLeft);
      }
      expect(focusedText(), 'Discover', reason: 'Left stops at the first tab');
      for (var i = 0; i < tabs.indexOf(name); i++) {
        await key(t, LogicalKeyboardKey.arrowRight);
      }
      expect(focusedText(), name);
    }

    for (final page in tabs) {
      await toTab(page);
      await key(t, LogicalKeyboardKey.select);
      for (final from in tabs) {
        await toTab(from);
        await key(t, LogicalKeyboardKey.arrowDown);
        expect(focusedText(), first[page], reason: 'Down from $from on $page');
        await key(t, LogicalKeyboardKey.arrowUp);
        expect(onTab(), isTrue, reason: 'Up again on $page from $from: ${focusedText()}');
      }
    }

    // The Updates page says there is nothing to update.
    await toTab('Updates');
    await key(t, LogicalKeyboardKey.select);
    expect(find.text('Everything is up to date.'), findsOneWidget);
  });
}
