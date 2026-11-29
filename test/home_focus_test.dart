// Moving the focus on Home: the remote reaches the next row, and the page does not build every app
// again on each frame of the scroll (that is what made the highlight choppy on a TV).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/android.dart';
import 'package:korie/home_cache.dart';
import 'package:korie/screens/home.dart';
import 'package:korie/store.dart';
import 'package:korie/ui/tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Down to the next row scrolls without building the apps again every frame', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'setup.done': true});
    final store = await Store.open();
    HomeCache.instance.apps = [for (var i = 0; i < 20; i++) App(id: 'test.app$i', label: 'App $i')];

    await t.pumpWidget(MaterialApp(home: Home(store: store)));
    await t.pump(const Duration(seconds: 1));

    var cardBuilds = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      if (e.widget is AppCard) cardBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    // Down twice: from the dock to the first row of apps below it, then the next one (scrolls).
    var frames = 0;
    for (var press = 0; press < 2; press++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 16));
        frames++;
      }
    }
    final focused = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<AppCard>();
    expect(focused, isNotNull, reason: 'an app has the focus');
    // ignore: avoid_print
    print('frames $frames, app cards built $cardBuilds');
    // Each press builds the cards whose focus changed (and the page once); not ~20 cards x 16 frames.
    expect(cardBuilds, lessThan(80));
  });
}
