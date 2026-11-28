// The Korie Store with the remote only: its lists (an app with its update.json, the add-on list)
// load, and the arrow keys and OK go everywhere: the tabs, the featured app, the rows, an app's
// page and back, the Add-ons, Updates and Search tabs.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/addons/host.dart';
import 'package:korie/screens/store.dart';
import 'package:korie/store/catalog.dart';
import 'package:material_ui/material_ui.dart';

const apps = '''
{"apps": [{"id": "io.github.mightyx3n.korietv", "name": "Korie TV", "kind": "Movies & TV", "author": "Korie",
  "description": "Your Jellyfin films and series.", "licence": "GPL-2.0", "icon": "tv", "colors": ["#3D2277", "#21123F"],
  "update": "https://example.test/korietv/update.json", "featured": true}]}
''';
const update = '{"version": "1.0.0", "code": 1000099, "apk": "https://example.test/korie-tv.apk"}';
const index = '''
{"addons": [
  {"id": "radio", "name": "Radio", "version": "1.1", "author": "Korie", "description": "Internet radio.", "uses": ["internet"], "file": "dist/radio.korie", "icon": "radio", "colors": ["#E0533D", "#9A2A1E"]},
  {"id": "zeroplay", "name": "ZeroPlay", "version": "1.3", "author": "MightyX3N", "description": "Your Xbox.", "uses": ["internet", "apps"], "file": "dist/zeroplay.korie", "icon": "game"}
]}
''';

Future<List<int>> fake(String url) async {
  if (url == StoreCatalog.url) return utf8.encode(apps);
  if (url.endsWith('korietv/update.json')) return utf8.encode(update);
  if (url == AddonHost.indexUrl) return utf8.encode(index);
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
  setUpAll(() async {
    await AddonHost.instance.init(Directory.systemTemp.createTempSync('korie-store'));
  });
  tearDownAll(() async => AddonHost.instance.shutdown());

  test('the lists load: the app with its newest release, the add-ons with their looks', () async {
    final c = StoreCatalog.instance;
    await c.load(fetch: fake);
    expect(c.reached, isTrue);
    expect(c.apps.single.name, 'Korie TV');
    expect([c.apps.single.version, c.apps.single.code, c.apps.single.apk], ['1.0.0', 1000099, 'https://example.test/korie-tv.apk']);
    expect(c.apps.single.colors.first, 0xFF3D2277);
    expect(c.apps.single.canGet, isTrue, reason: 'not installed here');
    expect(c.addons.map((e) => e.id), ['radio', 'zeroplay']);
    expect(c.addons.first.url, 'https://raw.githubusercontent.com/MightyX3N/Korie-Home/main/addons/dist/radio.korie');
    expect(c.addons.first.icon, 'radio');
    expect(c.featured?.name, 'Korie TV');
    expect(c.updateCount, 0);
    expect(c.stale, isFalse);
  });

  test('an app with a newer release is an update; the same one is not', () {
    final a = StoreCatalog.instance.apps.single;
    a.installed = (code: 1000000, name: '0.9');
    expect([a.hasUpdate, a.canGet, StoreItem.app(a).action], [true, false, 'Update']);
    a.installed = (code: 1000099, name: '1.0.0');
    expect([a.hasUpdate, StoreItem.app(a).action, StoreItem.app(a).status], [false, 'Open', 'Installed']);
    a.installed = null;
    expect(StoreItem.app(a).action, 'Get');
    expect(StoreItem.addon(StoreCatalog.instance.addons.first).action, 'Install');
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

    const tabs = ['Discover', 'Apps', 'Add-ons', 'Updates', '[search]'];
    bool onTab() => tabs.contains(focusedText());

    // Starts on the featured card (Korie TV); Down: the one row; Right along it and no further.
    expect(focusedText(), startsWith('FEATURED / Korie TV'));
    await key(t, LogicalKeyboardKey.arrowDown);
    expect(focusedText(), anyOf(startsWith('Korie TV'), startsWith('Radio'), startsWith('ZeroPlay')), reason: 'into the row below');
    for (var i = 0; i < 4; i++) {
      await key(t, LogicalKeyboardKey.arrowLeft);
    }
    expect(focusedText(), startsWith('Korie TV'), reason: 'Left stops at the start of the row');
    for (final name in ['Radio', 'ZeroPlay', 'ZeroPlay']) {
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
      'Apps': startsWith('Korie TV / Korie TV'),
      'Add-ons': anyOf(startsWith('Radio'), startsWith('ZeroPlay')),
      'Updates': equals('Check Again'),
      '[search]': contains('Search Apps and Add-ons'),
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

    // The Add-ons page: Down from the row reaches From the Download Folder only on Android; the
    // Updates page says there is nothing to update.
    await toTab('Updates');
    await key(t, LogicalKeyboardKey.select);
    expect(find.text('Everything is up to date.'), findsOneWidget);
  });
}
