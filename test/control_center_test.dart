// Control Center with the remote: every tile and round button is reached with the arrows, and the
// gear opens Korie's Settings.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/screens/control_center.dart';
import 'package:korie/store.dart';
import 'package:korie/ui/motion.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Store store;

  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'setup.done': true});
    store = await Store.open();
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(child: TextButton(autofocus: true, onPressed: () => ControlCenter.open(context, store), child: const Text('gear'))),
        ),
      ),
    ));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
  }

  /// The title (or for round buttons the icon) of the focused tile.
  String focused(WidgetTester t) {
    final ctx = FocusManager.instance.primaryFocus!.context!;
    final texts = <String>[];
    void walk(Element e) {
      if (e.widget is Text) texts.add((e.widget as Text).data ?? '');
      if (e.widget is Icon && texts.isEmpty) texts.add('icon:${(e.widget as Icon).icon!.codePoint}');
      e.visitChildren(walk);
    }
    (ctx as Element).visitChildren(walk);
    return texts.firstWhere((s) => !s.startsWith('icon:'), orElse: () => texts.first);
  }

  Future<String> press(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyEvent(k);
    await t.pumpAndSettle();
    return focused(t);
  }

  testWidgets('every tile is reached with the arrows', (t) async {
    await open(t);
    expect(focused(t), 'Power Off');
    expect(await press(t, LogicalKeyboardKey.arrowRight), 'Memory');
    expect(await press(t, LogicalKeyboardKey.arrowDown), 'Do Not Disturb');
    expect(await press(t, LogicalKeyboardKey.arrowLeft), 'Wi-Fi');
    expect(await press(t, LogicalKeyboardKey.arrowDown), 'Audio');
    expect(await press(t, LogicalKeyboardKey.arrowRight), 'Sleep Timer');
    expect(await press(t, LogicalKeyboardKey.arrowDown), 'Sounds');
    expect(await press(t, LogicalKeyboardKey.arrowLeft), 'Motion');
    // Down to the round buttons, then across all four.
    final first = await press(t, LogicalKeyboardKey.arrowDown);
    expect(first, startsWith('icon:'));
    final seen = {first};
    for (var i = 0; i < 3; i++) {
      seen.add(await press(t, LogicalKeyboardKey.arrowRight));
    }
    expect(seen.length, 4, reason: 'all four round buttons');
    // And back up into the tiles.
    expect(await press(t, LogicalKeyboardKey.arrowUp), anyOf('Motion', 'Sounds'));
    // Up from the top row stays in the panel.
    for (var i = 0; i < 4; i++) {
      await press(t, LogicalKeyboardKey.arrowUp);
    }
    expect(focused(t), anyOf('Power Off', 'Memory'));
  });

  testWidgets('Motion and Sounds change with OK; Back closes', (t) async {
    await open(t);
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(await press(t, LogicalKeyboardKey.arrowDown), 'Motion');
    await press(t, LogicalKeyboardKey.select);
    expect(store.motion, 1);
    expect(Motion.level, 1);
    expect(find.text('Reduced'), findsOneWidget);
    await press(t, LogicalKeyboardKey.select);
    await press(t, LogicalKeyboardKey.select);
    expect(store.motion, 0);
    expect(await press(t, LogicalKeyboardKey.arrowRight), 'Sounds');
    await press(t, LogicalKeyboardKey.select);
    expect(store.sounds, false);
    await t.binding.handlePopRoute(); // the remote's Back
    await t.pumpAndSettle();
    expect(find.text('Power Off'), findsNothing);
  });

  testWidgets('the gear opens Settings', (t) async {
    await open(t);
    for (var i = 0; i < 4; i++) {
      await press(t, LogicalKeyboardKey.arrowDown);
    }
    // The round buttons: controllers, accessibility, Settings, search.
    await press(t, LogicalKeyboardKey.arrowLeft);
    await press(t, LogicalKeyboardKey.arrowLeft);
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.arrowRight);
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(find.text('Power Off'), findsNothing);
    expect(find.text('Settings'), findsWidgets);
  });
}
