// Install App › what a new app asks for: read from Android's own description of the installed app.
import 'package:flutter_test/flutter_test.dart';
import 'package:korie/desktop/app_ask.dart';

const dump = '''
Packages:
  Package [t.perm] (abc):
    userId=10120
    requested permissions:
      android.permission.CAMERA
      android.permission.RECORD_AUDIO
      android.permission.ACCESS_FINE_LOCATION
      android.permission.INTERNET
      android.permission.SYSTEM_ALERT_WINDOW
      android.permission.REQUEST_INSTALL_PACKAGES
    install permissions:
      android.permission.INTERNET: granted=true
    User 0: ceDataInode=1 installed=true
      runtime permissions:
        android.permission.ACCESS_FINE_LOCATION: granted=false, flags=[ USER_SENSITIVE_WHEN_GRANTED ]
        android.permission.CAMERA: granted=false, flags=[ ]
        android.permission.RECORD_AUDIO: granted=false, flags=[ ]
Service Resolver Table:
  Non-Data Actions:
      android.accessibilityservice.AccessibilityService:
        1 t.perm/.Acc filter 2
@@home
2 activities found:
  Activity #0:
    priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=true
    t.perm/.Main
  Activity #1:
    io.github.mightyx3n.korie/.MainActivity
''';

void main() {
  test('ordinary permissions ticked, special ones unticked with a warning, home and accessibility found', () {
    final a = AppAsk.parse('t.perm', dump);
    expect([for (final p in a.permissions) (p.label, p.allow, p.special)], [
      ('Precise location', true, false),
      ('Camera', true, false),
      ('Microphone', true, false),
      ('Draw over other apps', false, true),
      ('Install other apps', false, true),
    ]);
    expect(a.permissions[3].warning, isNotNull);
    expect(a.homeActivity, 't.perm/.Main');
    expect(a.accessibility, true);
    expect(a.notificationAccess, false);
    expect(a.makeHome, false);
  });

  test('gives exactly what is ticked, and makes it Home only when chosen', () {
    final a = AppAsk.parse('t.perm', dump);
    a.permissions[1].allow = false; // no camera
    a.permissions[3].allow = true; // draw over apps
    expect(a.grantCommand(), 'pm grant t.perm android.permission.ACCESS_FINE_LOCATION 2>&1; '
        'pm grant t.perm android.permission.RECORD_AUDIO 2>&1; appops set t.perm SYSTEM_ALERT_WINDOW allow 2>&1');
    a.makeHome = true;
    expect(a.grantCommand(), endsWith('; cmd package set-home-activity t.perm/.Main 2>&1'));
  });

  test('an app that asks for nothing skips the dialog', () {
    expect(AppAsk.parse('t.home', 'Packages:\n  requested permissions:\n    android.permission.INTERNET\n@@home\n').empty, true);
  });
}
