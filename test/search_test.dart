// Search from the Control Center with the remote: type, then Down into the results (apps on this
// TV, Store, radio, web) and OK.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/android.dart';
import 'package:korie/radio/radio.dart';
import 'package:korie/screens/search.dart';
import 'package:korie/store.dart';
import 'package:korie/store/catalog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('type, Down to the results, OK opens the app', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'setup.done': true});
    final store = await Store.open();
    final launched = <String>[];
    // What is typed each time the keyboard box opens: at once, then after OK on the field.
    final typed = <String?>['korie', 'netf'];
    Android.testOn = true;
    addTearDown(() => Android.testOn = null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('korie/android'), (c) async {
      if (c.method == 'launch') launched.add(c.arguments as String);
      return null;
    });
    final storeApp = StoreApp.fromJson({
      'id': 'korietv', 'name': 'Korie TV', 'kind': 'Films and series', 'author': 'Korie', 'description': 'Jellyfin', 'licence': 'GPL',
      'icon': '', 'colors': [0, 0], 'update': '', 'featured': false,
    });
    await t.pumpWidget(MaterialApp(
      home: SearchPage(
        store: store,
        apps: [App(id: 'com.netflix', label: 'Netflix'), App(id: 'tv.korie', label: 'Korie TV'), App(id: 'com.yt', label: 'YouTube')],
        storeApps: [?storeApp],
        radioSearch: (q) async => [const Station(id: 'dr', name: 'DR P3 Korie', url: 'http://x', country: 'DK')],
        ask: (value) async => typed.removeAt(0),
      ),
    ));
    await t.pumpAndSettle();
    String focused() {
      final texts = <String>[];
      void walk(Element e) {
        if (e.widget is Text) texts.add((e.widget as Text).data ?? '');
        e.visitChildren(walk);
      }
      (FocusManager.instance.primaryFocus!.context! as Element).visitChildren(walk);
      return texts.isEmpty ? '' : texts.first;
    }

    expect(find.text('Your apps'), findsOneWidget);
    expect(find.text('Store'), findsOneWidget);
    expect(find.text('Radio'), findsOneWidget);
    expect(find.text('DR P3 Korie'), findsOneWidget);
    expect(find.text('Search the web for “korie”'), findsOneWidget);
    expect(find.text('Netflix'), findsNothing);

    expect(focused(), 'korie', reason: 'the field shows what was searched for');
    // Down from the field into the results, and through them.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(focused(), 'Korie TV');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(focused(), 'Korie TV', reason: 'the Store\'s Korie TV');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(focused(), 'DR P3 Korie');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(focused(), 'Search the web for “korie”');
    for (var i = 0; i < 3; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pumpAndSettle();
    }
    expect(focused(), 'Korie TV');
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(launched, ['tv.korie']);
    // Up to the field, OK: type again.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pumpAndSettle();
    expect(focused(), 'korie');
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(find.text('Netflix'), findsOneWidget);
    expect(find.text('Store'), findsNothing);
  });
}
