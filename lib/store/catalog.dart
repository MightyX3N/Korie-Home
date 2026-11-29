import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../android.dart';
import '../island.dart';
import '../net.dart';

/// An app the Korie Store offers (store/apps.json), with its newest release (its update.json)
/// and what is installed on this TV.
class StoreApp {
  StoreApp({
    required this.id,
    required this.name,
    required this.kind,
    required this.author,
    required this.description,
    required this.licence,
    required this.icon,
    required this.colors,
    required this.updateUrl,
    required this.featured,
  });
  final String id, name, kind, author, description, licence, icon, updateUrl;
  final List<int> colors;
  final bool featured;

  /// The newest release: from its update.json ({version, code, apk}).
  String version = '';
  int code = 0;
  String apk = '';

  /// What this TV has, or null when it is not installed.
  ({int code, String name})? installed;

  bool get canGet => installed == null && apk.isNotEmpty;
  bool get hasUpdate => installed != null && apk.isNotEmpty && code > installed!.code;

  static StoreApp? fromJson(Object? e) {
    if (e is! Map || e['id'] is! String || e['update'] is! String) return null;
    return StoreApp(
      id: e['id'] as String,
      name: '${e['name'] ?? e['id']}',
      kind: '${e['kind'] ?? ''}',
      author: '${e['author'] ?? ''}',
      description: '${e['description'] ?? ''}',
      licence: '${e['licence'] ?? ''}',
      icon: '${e['icon'] ?? ''}',
      colors: parseColors(e['colors']),
      updateUrl: e['update'] as String,
      featured: e['featured'] == true,
    );
  }
}

/// "#3D2277" → 0xFF3D2277.
List<int> parseColors(Object? list) => [
  for (final c in (list is List ? list : const [])) if (c is String) int.tryParse(c.replaceFirst('#', 'FF'), radix: 16) ?? 0,
];

/// What the Korie Store shows: its apps, what is installed, what can be updated.
class StoreCatalog extends ChangeNotifier {
  StoreCatalog._();
  static final instance = StoreCatalog._();

  /// KORIE_STORE_URL is only for testing against a local server.
  static const url = String.fromEnvironment('KORIE_STORE_URL', defaultValue: 'https://raw.githubusercontent.com/MightyX3N/Korie-Home/main/store/apps.json');

  List<StoreApp> apps = const [];

  /// Null while loading the first time; then whether the store's lists could be reached.
  bool? reached;
  bool _loading = false;
  DateTime? loadedAt;

  /// Opening the Store reloads its lists when they are older than a few minutes or failed.
  bool get stale => reached != true || loadedAt == null || DateTime.now().difference(loadedAt!) > const Duration(minutes: 5);

  /// Reads the store's list and each app's newest release.
  Future<void> load({Future<List<int>> Function(String url)? fetch}) async {
    if (_loading) return;
    _loading = true;
    final get = fetch ?? download;
    var ok = true;
    try {
      final j = jsonDecode(utf8.decode(await get(url))) as Map;
      final list = [for (final e in (j['apps'] as List? ?? const [])) ?StoreApp.fromJson(e)];
      await Future.wait([
        for (final a in list)
          () async {
            try {
              final u = jsonDecode(utf8.decode(await get(a.updateUrl))) as Map;
              a
                ..version = '${u['version'] ?? ''}'
                ..code = (u['code'] as num?)?.toInt() ?? 0
                ..apk = u['apk'] is String ? u['apk'] as String : '';
            } catch (_) {}
          }(),
      ]);
      apps = list;
    } catch (e) {
      debugPrint('korie: store list not reached: $e');
      ok = false;
    }
    reached = ok;
    loadedAt = DateTime.now();
    _loading = false;
    await refreshInstalled();
  }

  /// What is installed changed (an app was installed or removed, an add-on updated).
  Future<void> refreshInstalled() async {
    for (final a in apps) {
      a.installed = await Android.packageInfo(a.id);
    }
    notifyListeners();
  }

  List<StoreApp> get appUpdates => [for (final a in apps) if (a.hasUpdate) a];

  /// Korie itself, when the island's last check found a newer one.
  ({String version, String apk})? get korieUpdate => Island.instance.newApp;

  int get updateCount => appUpdates.length + (korieUpdate == null ? 0 : 1);

  StoreApp? get featured => apps.where((a) => a.featured).firstOrNull ?? apps.firstOrNull;
}
