// Korie in a car: whether it is one, Maps' search results, distances, the turn card, Settings ›
// Car, Home's order of apps, and Home following a finger (all screen sizes as the mockups).
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/android.dart';
import 'package:korie/car/car.dart';
import 'package:korie/car/car_settings.dart';
import 'package:korie/car/map.dart';
import 'package:korie/car/search.dart';
import 'package:korie/car/widgets.dart';
import 'package:korie/geo.dart';
import 'package:korie/home_cache.dart';
import 'package:korie/island.dart';
import 'package:korie/screens/home.dart';
import 'package:korie/store.dart';
import 'package:korie/ui/tile.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('a device with GPS is a car, one without is a TV, Settings can say otherwise', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.open();
    final car = Car.instance;
    car.gps = true;
    expect(car.isCar(store), isTrue);
    car.gps = false;
    car.drove = false;
    expect(car.isCar(store), isFalse);
    car.drove = true;
    expect(car.isCar(store), isTrue, reason: 'seen driving');
    store.setLayout('tv');
    expect(car.isCar(store), isFalse);
    car.drove = false;
    store.setLayout('car');
    expect(car.isCar(store), isTrue);
    store.setLayout('auto');
  });

  test('a Photon result becomes a place with its kind and address', () {
    final p = placeOf({
      'type': 'Feature',
      'geometry': {
        'type': 'Point',
        'coordinates': [12.5681, 55.6737],
      },
      'properties': {
        'osm_key': 'leisure',
        'osm_value': 'theme_park',
        'name': 'Tivoli Gardens',
        'street': 'Vesterbrogade',
        'housenumber': '3',
        'city': 'Copenhagen',
        'country': 'Denmark',
      },
    })!;
    expect(p.name, 'Tivoli Gardens');
    expect(p.address, 'Vesterbrogade 3, Copenhagen');
    expect(p.kind, 'Amusement park');
    expect(p.lat, 55.6737);
    expect(p.lon, 12.5681);
    // An address without a name is called by its street.
    final a = placeOf({
      'geometry': {
        'coordinates': [12.5, 55.6],
      },
      'properties': {'osm_key': 'place', 'osm_value': 'house', 'street': 'Nørrebrogade', 'housenumber': '12', 'city': 'Copenhagen'},
    })!;
    expect(a.name, 'Nørrebrogade 12');
    expect(a.address, 'Copenhagen');
    expect(a.kind, 'Address');
    expect(placeOf({'properties': {}}), isNull);
  });

  test('distances, times and the sun', () {
    expect(distanceText(181), '180 m');
    expect(distanceText(1743), '1.7 km');
    expect(distanceText(12400), '12 km');
    expect(durationText(455), '8 min');
    expect(durationText(3900), '1 h 5 min');
    expect(metresBetween(55.6886, 12.5450, 55.6728, 12.5653), closeTo(2170, 30));
    // Copenhagen: light at noon in June, dark at midnight in December (UTC times).
    expect(sunIsUp(55.68, 12.57, DateTime.utc(2026, 6, 21, 11)), isTrue);
    expect(sunIsUp(55.68, 12.57, DateTime.utc(2026, 12, 1, 23)), isFalse);
    expect(mapStyleFor('dark', null), endsWith('fiord'));
    expect(mapStyleFor('light', null), endsWith('liberty'));
  });

  testWidgets('the turn card and arrival chip show what Android sends', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final g = Geo(1280, 720);
    final nav = NavState({
      'active': true,
      'destination': 'Tivoli Gardens',
      'next': 'Bear left onto Åboulevard',
      'nextType': 'TURN',
      'nextModifier': 'SLIGHT_LEFT',
      'nextIn': 181.2,
      'hasThen': true,
      'thenType': 'TURN',
      'thenModifier': 'RIGHT',
      'thenIn': 1400.0,
      'distanceLeft': 1743.0,
      'timeLeft': 360.0,
    });
    await t.pumpWidget(MaterialApp(
      home: Material(
        child: Stack(children: [
          Positioned(left: 60, top: 27, width: g.dp(300), child: TurnCard(nav: nav, g: g)),
          Positioned(left: 60, top: 200, child: EtaChip(nav: nav, g: g)),
        ]),
      ),
    ));
    expect(find.text('180 m'), findsOneWidget);
    expect(find.text('Bear left onto Åboulevard'), findsOneWidget);
    expect(find.text('in 1.4 km'), findsOneWidget);
    expect(find.byIcon(Icons.turn_slight_left_rounded), findsOneWidget);
    expect(find.byIcon(Icons.turn_right_rounded), findsOneWidget);
    expect(find.text('6 min'), findsOneWidget);
    expect(find.text('1.7 km'), findsOneWidget);
  });

  testWidgets('Settings › Car: OK goes through each row’s choices', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = await Store.open();
    Car.instance
      ..gps = true
      ..drove = false;
    await t.pumpWidget(MaterialApp(home: CarSettings(store: store)));
    await t.pump();
    expect(find.text('Car (automatic) ›'), findsOneWidget);
    expect(find.text('Car was chosen because this device has GPS'), findsOneWidget);
    await t.tap(find.text('Map on Home'));
    await t.pump();
    expect(store.mapAlways, isFalse);
    expect(find.text('During a Route ›'), findsOneWidget);
    await t.tap(find.text('Map Colours'));
    await t.pump();
    expect(store.mapColours, 'dark');
    await t.tap(find.text('Layout'));
    await t.pump();
    expect(store.layout, 'car');
    expect(find.text('Chosen by you'), findsOneWidget);
    Car.instance.gps = false;
  });

  test('in a car Maps and Radio start first in the dock', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.open();
    final apps = [
      App(id: 'b.youtube', label: 'YouTube Music'),
      App(id: Store.storeId, label: 'Store'),
      App(id: Store.radioId, label: 'Radio'),
      App(id: Store.browserId, label: 'Browser'),
    ];
    expect(store.order(apps).first, Store.storeId, reason: 'on a TV the Store is first');
    expect(store.order([...apps, App(id: Store.mapsId, label: 'Maps')]).take(2), [Store.mapsId, Store.radioId]);
  });

  testWidgets('Home follows a finger all the way down the apps and keeps going after a flick', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'setup.done': true});
    final store = await Store.open();
    HomeCache.instance.apps = [for (var i = 0; i < 40; i++) App(id: 'test.app$i', label: 'App $i')];
    await t.pumpWidget(MaterialApp(home: Home(store: store)));
    await t.pump(const Duration(seconds: 1));
    final home = t.state<HomeState>(find.byType(Home));
    final g = Geo(1280, 720);

    // Three slow swipes up from near the bottom of the screen: the page moves the whole way each
    // time (before, the swipe area moved up with the apps and the second swipe did nothing).
    for (var i = 0; i < 3; i++) {
      final before = home.scroll;
      final gesture = await t.startGesture(const Offset(640, 690));
      for (var s = 0; s < 20; s++) {
        await gesture.moveBy(const Offset(0, -15));
        await t.pump(const Duration(milliseconds: 40));
      }
      await gesture.up();
      await t.pumpAndSettle();
      expect(home.scroll - before, greaterThan(250), reason: 'swipe ${i + 1} moved the page');
    }

    // A quick flick keeps the page moving after the finger lifts.
    final start = home.scroll;
    await t.flingFrom(const Offset(640, 600), const Offset(0, 150), 1500);
    await t.pumpAndSettle();
    expect(home.scroll, lessThan(start - 150 - 100), reason: 'flung further than the finger moved');
    expect(home.scroll, greaterThanOrEqualTo(0));
    expect(g.dockTop, greaterThan(0));
  });

  testWidgets('a remote used after a finger scrolled away brings the focused app back into view', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'setup.done': true});
    final store = await Store.open();
    HomeCache.instance.apps = [for (var i = 0; i < 40; i++) App(id: 'test.app$i', label: 'App $i')];
    await t.pumpWidget(MaterialApp(home: Home(store: store)));
    await t.pump(const Duration(seconds: 1));
    final home = t.state<HomeState>(find.byType(Home));

    for (var i = 0; i < 3; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pumpAndSettle();
    }
    final there = home.scroll;
    expect(there, greaterThan(100));

    // A finger drags the page back to the top; the focused app is now off screen.
    final gesture = await t.startGesture(const Offset(640, 200));
    for (var s = 0; s < 30; s++) {
      await gesture.moveBy(const Offset(0, 15));
      await t.pump(const Duration(milliseconds: 40));
    }
    await t.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await t.pumpAndSettle();
    expect(home.scroll, lessThan(there - 100));

    // The next remote press brings it back. On a touchscreen Android keeps that press for itself
    // and only says 'keysUsed', which sets this.
    LastInput.byKeys.value = true;
    await t.pumpAndSettle();
    expect((home.scroll - there).abs(), lessThan(1));
  });

  testWidgets('what plays shows big on the left with pause and next', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final g = Geo(1280, 720);
    var toggled = 0, next = 0;
    final item = IslandItem(
      key: 'player',
      title: 'DR P3',
      sub: 'Radio',
      icon: Icons.radio_rounded,
      playing: true,
      onToggle: () async => toggled++,
      onNext: () async => next++,
    );
    await t.pumpWidget(MaterialApp(home: Material(child: Stack(children: [Positioned(left: 60, bottom: 200, child: NowPlayingBig(item: item, g: g))]))));
    expect(find.text('DR P3'), findsOneWidget);
    expect(find.text('Radio · Live'), findsOneWidget);
    await t.tap(find.byIcon(Icons.pause_rounded));
    await t.tap(find.byIcon(Icons.skip_next_rounded));
    expect((toggled, next), (1, 1));
  });
}
