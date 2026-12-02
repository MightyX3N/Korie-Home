import 'package:material_ui/material_ui.dart';

import '../screens/setup_page.dart';
import '../store.dart';
import '../ui/common.dart';
import 'car.dart';

/// Settings › Car (C10): TV or car, the map on Home, spoken directions, the navigation bar and
/// the map's colours. OK on a row goes to its next choice.
class CarSettings extends StatefulWidget {
  const CarSettings({super.key, required this.store});
  final Store store;
  @override
  State<CarSettings> createState() => _CarSettingsState();
}

class _CarSettingsState extends State<CarSettings> {
  Store get store => widget.store;
  Car get car => Car.instance;
  String? focused;

  @override
  void initState() {
    super.initState();
    store.addListener(_changed);
    car.addListener(_changed);
  }

  @override
  void dispose() {
    store.removeListener(_changed);
    car.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  String get _layoutValue {
    final inCar = car.isCar(store);
    return switch (store.layout) {
      'car' => 'Car ›',
      'tv' => 'TV ›',
      _ => '${inCar ? 'Car' : 'TV'} (automatic) ›',
    };
  }

  String get _layoutWhy {
    if (store.layout != 'auto') return 'Chosen by you';
    if (car.gps) return 'Car was chosen because this device has GPS';
    if (car.drove) return 'Car was chosen because this device has been driven';
    return 'TV was chosen because this device has no GPS';
  }

  void _choose(String id) {
    setState(() => focused = id);
    switch (id) {
      case 'layout':
        const order = ['auto', 'car', 'tv'];
        store.setLayout(order[(order.indexOf(store.layout) + 1) % order.length]);
      case 'map':
        store.setMapAlways(!store.mapAlways);
      case 'voice':
        store.setVoice(!store.voice);
        car.setVoice(store.voice);
      case 'bar':
        store.setHideNavBar(!store.hideNavBar);
      case 'colours':
        const order = ['auto', 'dark', 'light'];
        store.setMapColours(order[(order.indexOf(store.mapColours) + 1) % order.length]);
    }
  }

  @override
  Widget build(BuildContext context) => SetupPage(
    title: 'Car',
    message: 'How Korie works in a car. In Settings › Car.',
    background: wallpaperGradient(store.wallpaper),
    focusId: focused ?? 'layout',
    rows: [
      SetupRow('layout', 'Layout', sub: _layoutWhy, value: _layoutValue),
      SetupRow('map', 'Map on Home', sub: 'Behind the apps on Home', value: store.mapAlways ? 'Always ›' : 'During a Route ›'),
      SetupRow('voice', 'Spoken Directions', sub: 'Read out by Android’s voice', value: store.voice ? 'On ›' : 'Off ›'),
      SetupRow('bar', 'Hide Navigation Bar', sub: 'Swipe up from the bottom edge to show it', value: store.hideNavBar ? 'On ›' : 'Off ›'),
      SetupRow(
        'colours',
        'Map Colours',
        sub: 'Dark map after sunset, light in the day',
        value: switch (store.mapColours) {
          'dark' => 'Dark ›',
          'light' => 'Light ›',
          _ => 'Automatic ›',
        },
      ),
    ],
    onChoose: _choose,
    onBack: () => Navigator.of(context).pop(),
  );
}
