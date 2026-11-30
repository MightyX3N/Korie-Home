import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// How Korie reaches TVs over Android's debugging protocol: the korie-adb helper on a PC, Korie's
/// own adb connection on a TV. Errors are [HelperError]s with korie-adb's words.
abstract class TvLink {
  /// What the network announces: {kind: connect|pairing|network, host, port, name, self?}.
  Future<List<Map<String, Object?>>> discover({int seconds = 4});
  Future<void> pair(String target, String code);
  Future<String> shell(String target, String command);

  /// Installs [apk] on the TV ('self': this TV's own Korie).
  Future<void> install(String target, String apk);

  /// Installs one app from files on this PC: an .apk, a split app's .apk files, or a bundle (.apks,
  /// .xapk, .apkm). Gives {installed: package or null (an update), apks: N, obbs: N}.
  Future<Map<String, Object?>> installApp(String target, List<String> files);
}

/// Korie desktop's way to TVs: the korie-adb helper next to Korie's program (built from
/// tools/korie-adb with libadb, MIT). Each call starts it once and reads its JSON lines.
class Helper implements TvLink {
  Helper._(this.program, this.keys);
  final String program;

  /// Korie's own key, so each TV remembers this PC after the first "Allow debugging?".
  final String keys;

  static Helper? _one;
  static Future<Helper> get() async {
    if (_one != null) return _one!;
    final exe = Platform.isWindows ? 'korie-adb.exe' : 'korie-adb';
    final here = File(Platform.resolvedExecutable).parent.path;
    final program = Platform.environment['KORIE_ADB'] ?? [here, exe].join(Platform.pathSeparator);
    final keys = [(await getApplicationSupportDirectory()).path, 'adb'].join(Platform.pathSeparator);
    return _one = Helper._(program, keys);
  }

  Future<List<Map<String, Object?>>> _run(List<String> args, {Duration timeout = const Duration(seconds: 90)}) async {
    final r = await Process.run(program, args, stdoutEncoding: utf8).timeout(timeout);
    final lines = <Map<String, Object?>>[];
    for (final l in (r.stdout as String).split('\n')) {
      if (l.trim().isEmpty) continue;
      try {
        lines.add((jsonDecode(l) as Map).cast<String, Object?>());
      } catch (_) {}
    }
    final err = lines.where((l) => l.containsKey('error')).firstOrNull;
    if (err != null) throw HelperError(err['error'] as String);
    if (r.exitCode != 0) throw HelperError('korie-adb stopped (${r.exitCode})');
    return lines;
  }

  @override
  Future<List<Map<String, Object?>>> discover({int seconds = 4}) => _run(['discover', '$seconds'], timeout: Duration(seconds: seconds + 10));

  @override
  Future<void> pair(String target, String code) => _run(['pair', keys, target, code]);

  @override
  Future<String> shell(String target, String command) async => (await _run(['shell', keys, target, command])).first['out'] as String? ?? '';

  @override
  Future<void> install(String target, String apk) => _run(['install', keys, target, apk], timeout: const Duration(minutes: 10));

  @override
  Future<Map<String, Object?>> installApp(String target, List<String> files) async =>
      (await _run(['install', keys, target, ...files], timeout: const Duration(minutes: 30))).first;
}

class HelperError implements Exception {
  HelperError(this.message);
  final String message;

  /// The TV doesn't know this PC's key yet: it needs pairing (Wireless debugging).
  bool get needsPairing => message.contains('does not trust this key') || message.contains('adb pair');

  /// Someone has to press Allow on the TV.
  bool get notAllowed => message.contains('did not allow debugging');

  bool get unreachable => message.contains('did not answer') || message.contains('refused') || message.contains('unreachable');

  @override
  String toString() => message;
}
