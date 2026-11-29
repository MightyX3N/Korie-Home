// Permissions and the setup steps with the remote: arrows and OK reach every button, the keypad
// works, and the whole "Allow Everything" path runs with a stand-in for Korie's Android side.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/android.dart';
import 'package:korie/screens/permissions.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const keys = ['accessibility', 'home', 'notifications', 'location', 'listings', 'install', 'secure', 'restricted'];
  late Map<String, Object?> status;
  late String way;
  late bool ready;
  final calls = <String>[];

  setUp(() {
    status = {for (final k in keys) k: k == 'home'};
    way = 'network';
    ready = true;
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    Android.testOn = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('korie/android'),
      (c) async {
        calls.add(c.method);
        switch (c.method) {
          case 'setupInfo':
            return {'way': way, 'ready': ready, 'codeOk': true, 'developer': true, 'debugging': ready, 'cable': false, 'status': status};
          case 'connectHere':
            return 'ok';
          case 'allowEverything':
            // Like Korie's Android side: one setupProgress event per permission, then the status.
            for (final k in ['restricted', 'secure', 'accessibility', 'home', 'notifications', 'location', 'listings', 'install']) {
              status = {...status, k: true};
              await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
                'korie/android',
                const StandardMethodCodec().encodeMethodCall(MethodCall('setupProgress', {'key': k, 'ok': true})),
                (_) {},
              );
            }
            return status;
          case 'findPairing':
            return {'host': '192.168.1.20', 'port': 37000};
          case 'pairHere':
            return 'ok';
          case 'openDeveloper':
            return true;
        }
        return null;
      },
    );
  });

  tearDown(() {
    Android.testOn = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('korie/android'), null);
  });

  Future<void> open(WidgetTester t, Widget page) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: page));
    await t.pumpAndSettle();
  }

  /// The first text inside the focused button.
  String focused() {
    final ctx = FocusManager.instance.primaryFocus!.context!;
    final texts = <String>[];
    void walk(Element e) {
      if (e.widget is Text) texts.add((e.widget as Text).data ?? '');
      if (e.widget is Icon && (e.widget as Icon).semanticLabel != null) texts.add((e.widget as Icon).semanticLabel!);
      e.visitChildren(walk);
    }
    (ctx as Element).visitChildren(walk);
    return texts.isEmpty ? '' : texts.first;
  }

  Future<String> press(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyEvent(k);
    await t.pumpAndSettle();
    return focused();
  }

  testWidgets('Allow Everything with the remote, network debugging already on (Shield)', (t) async {
    await open(t, const PermissionsPage());
    expect(find.text('1 of 8 allowed'), findsOneWidget);
    expect(find.text('Needs setup'), findsNWidgets(7));
    expect(focused(), 'Allow Everything');

    // Step 1: the TV already accepts debugging.
    expect(await press(t, LogicalKeyboardKey.select), 'Continue');
    expect(find.text('Allow Debugging'), findsOneWidget);
    expect(await press(t, LogicalKeyboardKey.arrowRight), 'Not Now');
    expect(await press(t, LogicalKeyboardKey.arrowLeft), 'Continue');

    // Step 3: connects, gives itself everything.
    expect(await press(t, LogicalKeyboardKey.select), 'Done');
    expect(calls, containsAllInOrder(['connectHere', 'allowEverything']));
    expect(find.text('Done. Korie has everything it needs.'), findsOneWidget);
    expect(await press(t, LogicalKeyboardKey.arrowRight), 'Turn Off USB Debugging');
    expect(await press(t, LogicalKeyboardKey.arrowLeft), 'Done');

    // Back on Permissions, which now shows all eight.
    expect(await press(t, LogicalKeyboardKey.select), 'Allow Everything');
    expect(find.text('8 of 8 allowed'), findsOneWidget);
    expect(find.text('Needs setup'), findsNothing);
  });

  testWidgets('Not Now goes back to Permissions', (t) async {
    await open(t, const PermissionsPage());
    await press(t, LogicalKeyboardKey.select);
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(await press(t, LogicalKeyboardKey.select), 'Allow Everything');
    expect(find.text('Permissions'), findsOneWidget);
    expect(calls, isNot(contains('connectHere')));
  });

  testWidgets('Wireless debugging: the pairing code typed on the keypad with the remote (Google TV)', (t) async {
    way = 'wireless';
    ready = false;
    await open(t, const SetupCode());
    expect(focused(), '1');
    // 1 2 3 / 4 5 6 / 7 8 9 / ⌫ 0 Pair
    expect(await press(t, LogicalKeyboardKey.arrowRight), '2');
    expect(await press(t, LogicalKeyboardKey.arrowDown), '5');
    expect(await press(t, LogicalKeyboardKey.arrowDown), '8');
    expect(await press(t, LogicalKeyboardKey.arrowDown), '0');
    expect(await press(t, LogicalKeyboardKey.arrowLeft), 'Delete');
    expect(await press(t, LogicalKeyboardKey.arrowRight), '0');
    expect(await press(t, LogicalKeyboardKey.arrowRight), 'Pair');

    // Type 482 913 with the arrows and OK.
    Future<void> type(String digit) async {
      const grid = ['123', '456', '789', '⌫0P'];
      int row(String d) => grid.indexWhere((r) => r.contains(d));
      int col(String d) => grid[row(d)].indexOf(d);
      final now = focused() == 'Pair' ? 'P' : (focused() == 'Delete' ? '⌫' : focused());
      for (var i = row(now); i < row(digit); i++) {
        await press(t, LogicalKeyboardKey.arrowDown);
      }
      for (var i = row(now); i > row(digit); i--) {
        await press(t, LogicalKeyboardKey.arrowUp);
      }
      for (var i = col(now); i < col(digit); i++) {
        await press(t, LogicalKeyboardKey.arrowRight);
      }
      for (var i = col(now); i > col(digit); i--) {
        await press(t, LogicalKeyboardKey.arrowLeft);
      }
      expect(focused(), digit);
      await press(t, LogicalKeyboardKey.select);
    }

    for (final d in '482913'.split('')) {
      await type(d);
    }
    for (final d in '482913'.split('')) {
      expect(find.text(d), findsWidgets);
    }
    // Down from 3 twice lands on 9 then Pair.
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(await press(t, LogicalKeyboardKey.arrowDown), 'Pair');
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(calls, containsAllInOrder(['pairHere', 'connectHere', 'allowEverything']));
    expect(find.text('Done. Korie has everything it needs.'), findsOneWidget);
    expect(focused(), 'Done');
  });

  testWidgets('USB debugging first, a pairing code as the backup', (t) async {
    ready = false;
    way = 'wireless';
    await open(t, const PermissionsPage());
    expect(await press(t, LogicalKeyboardKey.select), 'Open Developer Options');
    expect(find.text('Turn On USB Debugging'), findsOneWidget);
    expect(await press(t, LogicalKeyboardKey.arrowRight), 'Use a Pairing Code');
    expect(await press(t, LogicalKeyboardKey.arrowRight), 'Not Now');
    expect(await press(t, LogicalKeyboardKey.arrowLeft), 'Use a Pairing Code');
    expect(await press(t, LogicalKeyboardKey.select), 'Open Developer Options');
    expect(find.text('Turn On Wireless Debugging'), findsOneWidget);
    expect(await press(t, LogicalKeyboardKey.arrowRight), 'Not Now');
    expect(await press(t, LogicalKeyboardKey.select), 'Allow Everything');
  });

  testWidgets('back from the TV settings: Allow Everything goes straight to the code screen', (t) async {
    ready = false;
    way = 'wireless';
    await open(t, const PermissionsPage());
    await press(t, LogicalKeyboardKey.select); // Open Developer Options
    await press(t, LogicalKeyboardKey.arrowRight); // Use a Pairing Code
    await press(t, LogicalKeyboardKey.select);
    await press(t, LogicalKeyboardKey.select); // Open Developer Options: the TV's settings open
    expect(focused(), '1');
    expect(await SetupPending.get(), 'code');
    // Korie restarted: Permissions › Allow Everything opens the code screen, not the steps.
    await t.pumpWidget(const SizedBox());
    await SetupPending.set('code');
    await open(t, const PermissionsPage());
    expect(await press(t, LogicalKeyboardKey.select), '1');
    expect(find.text('Enter the Pairing Code'), findsOneWidget);
  });

  testWidgets('USB debugging not on yet: connecting fails and offers the pairing code', (t) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('korie/android'),
      (c) async => c.method == 'connectHere' ? 'failed' : (c.method == 'setupInfo' ? {'status': status, 'codeOk': true} : null),
    );
    await open(t, const SetupGranting(network: true));
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(focused(), 'Try Again');
    expect(await press(t, LogicalKeyboardKey.arrowRight), 'Use a Pairing Code');
    expect(await press(t, LogicalKeyboardKey.arrowRight), 'Turn Off USB Debugging');
    await press(t, LogicalKeyboardKey.arrowLeft);
    expect(await press(t, LogicalKeyboardKey.select), 'Open Developer Options');
    expect(find.text('Turn On Wireless Debugging'), findsOneWidget);
  });
}
