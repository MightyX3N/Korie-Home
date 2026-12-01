/// What a newly installed app asks for, read from the TV after installing it (nothing is granted
/// by the install itself), and what Korie desktop gives it once you've chosen.
library;

/// One permission an app asks for.
class AppPermission {
  AppPermission(this.name, this.label, {this.warning, this.special = false}) : allow = !special;
  final String name, label;

  /// Why to think twice (special ones).
  final String? warning;

  /// Kept behind its own settings page by Android (draw over apps, install apps…): starts unticked.
  final bool special;

  /// Ticked in the dialog.
  bool allow;
}

class AppAsk {
  AppAsk(this.package);
  final String package;
  final permissions = <AppPermission>[];

  /// It can be the TV's home screen: its home activity (PACKAGE/ACTIVITY).
  String? homeActivity;

  /// Asked in the dialog: make it Home (Korie stops being Home until it is updated or allowed again).
  bool makeHome = false;

  /// Things the app asks for on the TV by itself; Korie only warns.
  bool accessibility = false, notificationAccess = false, deviceAdmin = false;

  bool get empty => permissions.isEmpty && homeActivity == null && !accessibility && !notificationAccess && !deviceAdmin;

  /// What to run on the TV to read it.
  static String command(String package) =>
      'dumpsys package $package; echo "@@home"; '
      'cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME';

  /// Ordinary permissions Android asks about with a pop-up: Google lets any app ask, so they start ticked.
  static const labels = {
    'android.permission.CAMERA': 'Camera',
    'android.permission.RECORD_AUDIO': 'Microphone',
    'android.permission.ACCESS_FINE_LOCATION': 'Precise location',
    'android.permission.ACCESS_COARSE_LOCATION': 'Approximate location',
    'android.permission.ACCESS_BACKGROUND_LOCATION': 'Location while not in use',
    'android.permission.READ_EXTERNAL_STORAGE': 'Files and media',
    'android.permission.WRITE_EXTERNAL_STORAGE': 'Files and media (change)',
    'android.permission.READ_MEDIA_IMAGES': 'Photos',
    'android.permission.READ_MEDIA_VIDEO': 'Videos',
    'android.permission.READ_MEDIA_AUDIO': 'Music and audio',
    'android.permission.BLUETOOTH_CONNECT': 'Nearby devices (connect)',
    'android.permission.BLUETOOTH_SCAN': 'Nearby devices (find)',
    'android.permission.BLUETOOTH_ADVERTISE': 'Nearby devices (be found)',
    'android.permission.NEARBY_WIFI_DEVICES': 'Nearby Wi-Fi devices',
    'android.permission.POST_NOTIFICATIONS': 'Notifications',
    'android.permission.READ_CONTACTS': 'Contacts',
    'android.permission.GET_ACCOUNTS': 'Accounts on the TV',
    'android.permission.READ_PHONE_STATE': 'Phone status',
    'android.permission.READ_CALENDAR': 'Calendar',
    'com.android.providers.tv.permission.READ_EPG_DATA': 'TV listings',
    'android.permission.READ_TV_LISTINGS': 'TV listings',
  };

  /// Special permissions: Android keeps each behind its own settings page; they start unticked.
  /// Name → (label, warning, how to give it).
  static const specials = {
    'android.permission.SYSTEM_ALERT_WINDOW': (
      'Draw over other apps',
      'It can show things on top of anything you watch.',
      'appops set {p} SYSTEM_ALERT_WINDOW allow',
    ),
    'android.permission.REQUEST_INSTALL_PACKAGES': (
      'Install other apps',
      'It can download and install apps.',
      'appops set {p} REQUEST_INSTALL_PACKAGES allow',
    ),
    'android.permission.PACKAGE_USAGE_STATS': (
      'Usage access',
      'It sees which apps you use and for how long.',
      'appops set {p} GET_USAGE_STATS allow',
    ),
    'android.permission.WRITE_SETTINGS': (
      'Change system settings',
      'It can change settings like brightness and sound.',
      'appops set {p} WRITE_SETTINGS allow',
    ),
    'android.permission.MANAGE_EXTERNAL_STORAGE': (
      'All files',
      'It can read and change every file on the TV.',
      'appops set {p} MANAGE_EXTERNAL_STORAGE allow',
    ),
  };

  /// Reads [command]'s output.
  static AppAsk parse(String package, String out) {
    final ask = AppAsk(package);
    final parts = out.split('@@home');
    final dump = parts.first;
    final lines = dump.split('\n');
    // Runtime permissions not yet granted, for the main user.
    final runtime = <String>[];
    final requested = <String>[];
    String? block;
    var indent = 0;
    for (final raw in lines) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) continue;
      final pad = line.length - line.trimLeft().length;
      final t = line.trim();
      if (t == 'requested permissions:' || t == 'runtime permissions:') {
        block = t;
        indent = pad;
        continue;
      }
      if (block != null && pad <= indent) block = null;
      if (block == 'requested permissions:') {
        requested.add(t.split(':').first.split(',').first.trim());
      } else if (block == 'runtime permissions:') {
        final m = RegExp(r'^(\S+): granted=(true|false)').firstMatch(t);
        if (m != null && m.group(2) == 'false') runtime.add(m.group(1)!);
      }
    }
    final seen = <String>{};
    for (final p in runtime) {
      if (!seen.add(p)) continue;
      ask.permissions.add(AppPermission(p, labels[p] ?? _pretty(p)));
    }
    for (final p in requested) {
      final s = specials[p];
      if (s == null || !seen.add(p)) continue;
      ask.permissions.add(AppPermission(p, s.$1, warning: s.$2, special: true));
    }
    ask.accessibility = dump.contains('android.accessibilityservice.AccessibilityService');
    ask.notificationAccess = dump.contains('android.service.notification.NotificationListenerService');
    ask.deviceAdmin = dump.contains('android.app.action.DEVICE_ADMIN_ENABLED');
    if (parts.length > 1) {
      for (final l in parts[1].split('\n')) {
        final s = l.trim();
        if (s.startsWith('$package/')) ask.homeActivity = s;
      }
    }
    return ask;
  }

  /// "android.permission.READ_SMS" → "Read sms".
  static String _pretty(String p) {
    final w = p.split('.').last.replaceAll('_', ' ').toLowerCase();
    return w.isEmpty ? p : w[0].toUpperCase() + w.substring(1);
  }

  /// What to run on the TV for what was chosen.
  String grantCommand() => [
    for (final p in permissions)
      if (p.allow) p.special ? specials[p.name]!.$3.replaceAll('{p}', package) : 'pm grant $package ${p.name}',
    if (makeHome && homeActivity != null) 'cmd package set-home-activity $homeActivity',
  ].map((c) => '$c 2>&1').join('; ');
}
