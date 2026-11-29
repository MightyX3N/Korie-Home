// Setup pages with the remote: a question asked while the page waits keeps the focus (typing
// goes into it, Down reaches its buttons), and PINs work with the number keys.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/screens/setup_page.dart';
import 'package:korie/screens/signin.dart';
import 'package:korie/store.dart';
import 'package:korie/ui/ask.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a text question over a busy setup page keeps the focus', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    final busy = ValueNotifier(false);
    final chosen = <String>[];
    late BuildContext ctx;
    await t.pumpWidget(MaterialApp(
      home: ValueListenableBuilder(
        valueListenable: busy,
        builder: (c, b, _) {
          ctx = c;
          return SetupPage(
            title: 'Connect to Jellyfin',
            rows: const [SetupRow('type', 'Type an Address…'), SetupRow('skip', 'Skip')],
            busy: b,
            onChoose: chosen.add,
          );
        },
      ),
    ));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(chosen, ['type']);
    // Korie works, then asks; in the same frame, before the page is drawn greyed out.
    busy.value = true;
    final answer = askText(ctx, title: 'Server Address');
    await t.pumpAndSettle();
    busy.value = true; // rebuilt while the question is open
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TextField>(), isNotNull,
        reason: 'focus is on ${FocusManager.instance.primaryFocus}');
    await t.enterText(find.byType(TextField), '10.0.2.2:8096');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    // Down went to the question's buttons, not to the page behind it.
    final focusedText = find.descendant(of: find.byElementPredicate((e) => e == FocusManager.instance.primaryFocus!.context), matching: find.byType(Text));
    expect(t.widgetList<Text>(focusedText).map((w) => w.data).toList(), anyOf(contains('Save'), contains('Cancel')));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(await answer, '10.0.2.2:8096');
    expect(chosen, ['type'], reason: 'the page behind got no key');
  });

  testWidgets('PIN pad: number keys and the on-screen keys', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    final p = Profile('p1', 'Anna', 1, pin: '2580');
    late BuildContext ctx;
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })));
    final r = Navigator.of(ctx).push<bool>(MaterialPageRoute(builder: (_) => PinPad(profile: p, check: p.pin)));
    await t.pumpAndSettle();
    expect(find.text('Enter Anna’s PIN'), findsOneWidget);
    for (final k in [LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit1]) {
      await t.sendKeyEvent(k);
    }
    await t.pumpAndSettle();
    expect(find.text('Wrong PIN'), findsOneWidget);
    // 2 with the remote's arrows: focus starts on 1, Right goes to 2.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    for (final k in [LogicalKeyboardKey.digit5, LogicalKeyboardKey.numpad8, LogicalKeyboardKey.digit0]) {
      await t.sendKeyEvent(k);
    }
    await t.pumpAndSettle();
    expect(await r, true);
  });
}
