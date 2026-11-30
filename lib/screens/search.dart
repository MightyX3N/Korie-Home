import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../android.dart';
import '../browser/browser.dart';
import '../geo.dart';
import '../home_cache.dart';
import '../radio/radio.dart';
import '../radio/radio_page.dart';
import '../store.dart';
import '../store/catalog.dart';
import '../ui/ask.dart';
import '../ui/common.dart';
import 'home.dart';
import 'store.dart';

const _row = Color(0xFF1F1E24);
const _muted = Color(0xFFA8A6B3);
const _ink = Color(0xFF111014);
const _white = Color(0xFFF2F1F4);

/// Search (the Control Center's search button): typed with the TV's keyboard (the same box as the
/// Store's search); the apps on this TV, apps in Korie's Store, radio stations, and the web in
/// Korie's Browser.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.store, this.radioSearch, this.apps, this.storeApps, this.ask});
  final Store store;

  /// Stand-ins for tests.
  final Future<List<Station>> Function(String)? radioSearch;
  final List<App>? apps;
  final List<StoreApp>? storeApps;
  final Future<String?> Function(String value)? ask;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  String q = '';
  final _results = ScrollController();
  List<Station> stations = const [];
  bool searchingRadio = false;
  Timer? _wait;

  List<App> get _apps => widget.apps ?? HomeCache.instance.apps;
  List<StoreApp> get _storeApps => widget.storeApps ?? StoreCatalog.instance.apps;

  @override
  void initState() {
    super.initState();
    if (widget.storeApps == null && StoreCatalog.instance.apps.isEmpty) {
      StoreCatalog.instance
          .load()
          .then((_) {
            if (mounted) setState(() {});
          })
          .catchError((_) {});
    }
    // The keyboard comes up at once: Search is for typing.
    WidgetsBinding.instance.addPostFrameCallback((_) => _type());
  }

  @override
  void dispose() {
    _wait?.cancel();
    _results.dispose();
    super.dispose();
  }

  Future<void> _type() async {
    if (!mounted) return;
    final v = await (widget.ask ?? (value) => askText(context, title: 'Search', value: value, hint: 'Apps, Store, radio stations or the web', done: 'Search'))(
      q,
    );
    if (v != null && mounted) _changed(v);
  }

  void _changed(String v) {
    setState(() => q = v.trim());
    _wait?.cancel();
    if (q.length < 2) {
      setState(() => stations = const []);
      return;
    }
    _wait = Timer(Duration.zero, () async {
      final asked = q;
      setState(() => searchingRadio = true);
      try {
        final found = await (widget.radioSearch ?? KorieRadio.instance.searchByName)(asked);
        if (mounted && asked == q) setState(() => stations = found.take(8).toList());
      } catch (_) {
        if (mounted && asked == q) setState(() => stations = const []);
      } finally {
        if (mounted && asked == q) setState(() => searchingRadio = false);
      }
    });
  }

  /// Names starting with what was typed come first, then those containing it.
  List<T> _match<T>(List<T> all, String Function(T) name, int max) {
    final l = q.toLowerCase();
    final starts = [
      for (final a in all)
        if (name(a).toLowerCase().startsWith(l)) a,
    ];
    final has = [
      for (final a in all)
        if (!name(a).toLowerCase().startsWith(l) && name(a).toLowerCase().contains(l)) a,
    ];
    return [...starts, ...has].take(max).toList();
  }

  @override
  Widget build(BuildContext context) {
    final apps = q.isEmpty ? const <App>[] : _match(_apps, (a) => a.label, 8);
    final storeApps = q.isEmpty ? const <StoreApp>[] : _match(_storeApps, (a) => a.name, 6);
    return Material(
      color: const Color(0xFF0B0A10),
      child: LayoutBuilder(
        builder: (context, c) {
          final g = Geo(c.maxWidth, c.maxHeight);
          Widget section(String title) => Padding(
            padding: EdgeInsets.fromLTRB(g.dp(4), g.dp(16), 0, g.dp(7.5)),
            child: Text(
              title,
              style: tx(g.dp(12), w: FontWeight.w600, color: _muted),
            ),
          );
          final side = (g.w - g.dp(600)) / 2;
          // The title and the field stay put; the results scroll under them.
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(side, g.dp(45), side, g.dp(15)),
                child: Text('Search', style: tx(g.dp(33), w: FontWeight.w800, spacing: -0.5)),
              ),
              // What was searched for; OK types again. Back up here, the results are shown from
              // their start again.
              Padding(
                padding: EdgeInsets.symmetric(horizontal: side),
                child: Focusable(
                  autofocus: true,
                  onTap: _type,
                  onFocus: (f) {
                    if (f && _results.hasClients) _results.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
                  },
                  builder: (context, f) => Lift(
                    scale: f ? 1.02 : 1,
                    child: Container(
                      height: g.dp(48),
                      padding: EdgeInsets.symmetric(horizontal: g.dp(15)),
                      decoration: BoxDecoration(color: f ? _white : _row, borderRadius: BorderRadius.circular(g.dp(10.5))),
                      child: Row(
                        children: [
                          Icon(Icons.search_rounded, size: g.dp(21), color: f ? _ink : _muted),
                          SizedBox(width: g.dp(12)),
                          Expanded(
                            child: Text(
                              q.isEmpty ? 'Apps, Store, radio stations or the web' : q,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tx(
                                g.dp(16.5),
                                w: FontWeight.w600,
                                color: q.isEmpty ? (f ? const Color(0xFF55535E) : const Color(0xFF6B6975)) : (f ? _ink : Colors.white),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  controller: _results,
                  padding: EdgeInsets.fromLTRB(side, 0, side, g.dp(45)),
                  children: [
                    if (q.isNotEmpty) ...[
                      if (apps.isNotEmpty) ...[
                        section('Your apps'),
                        for (final a in apps)
                          _Result(
                            g: g,
                            title: a.label,
                            icon: a.icon != null ? Image.memory(a.icon!, width: g.dp(24), height: g.dp(24)) : const Icon(Icons.apps_rounded),
                            action: 'Open',
                            onTap: () => Android.launch(a.id),
                          ),
                      ],
                      if (storeApps.isNotEmpty) ...[
                        section('Store'),
                        for (final a in storeApps)
                          _Result(
                            g: g,
                            title: a.name,
                            detail: a.installed != null ? 'Installed' : a.kind,
                            icon: const Icon(Icons.storefront_rounded),
                            action: a.installed != null ? 'In the Store' : 'Get',
                            onTap: () => Navigator.of(context).push(fadeRoute(StorePage(item: StoreItem.app(a)))),
                          ),
                      ],
                      if (stations.isNotEmpty || searchingRadio) ...[
                        section(searchingRadio && stations.isEmpty ? 'Radio · searching…' : 'Radio'),
                        for (final s in stations)
                          _Result(
                            g: g,
                            title: s.name,
                            detail: [if (s.country.isNotEmpty) s.country, ...s.tags.take(2)].join(' · '),
                            icon: const Icon(Icons.radio_rounded),
                            action: 'Play',
                            onTap: () {
                              KorieRadio.instance.play(s);
                              Navigator.of(context).push(fadeRoute(const RadioPage()));
                            },
                          ),
                      ],
                      section('Web'),
                      _Result(
                        g: g,
                        title: 'Search the web for “$q”',
                        icon: const Icon(Icons.public_rounded),
                        action: 'Browser',
                        onTap: () => Navigator.of(context).push(fadeRoute(KorieBrowser(store: widget.store, open: addressFor(q)))),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({required this.g, required this.title, required this.icon, required this.action, required this.onTap, this.detail});
  final Geo g;
  final String title, action;
  final String? detail;
  final Widget icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: g.dp(6)),
    child: Focusable(
      onTap: onTap,
      builder: (context, f) => Lift(
        scale: f ? 1.02 : 1,
        child: AnimatedContainer(
          duration: Motion.d(const Duration(milliseconds: 160)),
          height: g.dp(48),
          padding: EdgeInsets.symmetric(horizontal: g.dp(15)),
          decoration: BoxDecoration(color: f ? _white : _row, borderRadius: BorderRadius.circular(g.dp(9))),
          child: Row(
            children: [
              IconTheme(
                data: IconThemeData(size: g.dp(21), color: f ? _ink : Colors.white),
                child: SizedBox(
                  width: g.dp(24),
                  child: Center(child: icon),
                ),
              ),
              SizedBox(width: g.dp(12)),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tx(g.dp(13.5), w: FontWeight.w600, color: f ? _ink : Colors.white),
                    ),
                    if (detail != null && detail!.isNotEmpty)
                      Text(
                        detail!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tx(g.dp(10.5), color: f ? const Color(0xFF55535E) : _muted),
                      ),
                  ],
                ),
              ),
              Text(
                action,
                style: tx(g.dp(11.25), w: FontWeight.w600, color: f ? _ink : _muted),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
