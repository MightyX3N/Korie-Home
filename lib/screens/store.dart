import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../addons/host.dart';
import '../addons/manifest.dart';
import '../android.dart';
import '../island.dart';
import '../store/catalog.dart';
import '../tv/widgets.dart';
import '../ui/ask.dart';
import '../ui/common.dart';
import 'addons.dart';
import 'home.dart' show fadeRoute;

/// The Korie Store's tabs, along the top as in Apple TV's App Store.
enum StoreTab { discover, apps, addons, updates, search }

const _bg = Color(0xFF120D1F);
const _tabNames = {StoreTab.discover: 'Discover', StoreTab.apps: 'Apps', StoreTab.addons: 'Add-ons', StoreTab.updates: 'Updates'};

StoreCatalog get _cat => StoreCatalog.instance;
AddonHost get _host => AddonHost.instance;

/// One thing in the store, an app or an add-on, as tiles and its page show it.
class StoreItem {
  StoreItem.app(StoreApp this.app) : addon = null;
  StoreItem.addon(IndexEntry this.addon) : app = null;
  final StoreApp? app;
  final IndexEntry? addon;

  bool get isAddon => addon != null;
  String get id => app?.id ?? addon!.id;
  String get name => app?.name ?? addon!.name;
  String get kind => app?.kind ?? 'Add-on';
  String get author => app?.author ?? addon!.author;
  String get description => app?.description ?? addon!.description;
  String get version => app?.version ?? addon!.version;
  String get icon => app?.icon ?? addon!.icon;
  List<int> get colors => app?.colors ?? addon!.colors;

  InstalledAddon? get _installedAddon => addon == null ? null : _host.installed[addon!.id];

  /// The installed version, or '' when it is not installed.
  String get installed => app != null ? (app!.installed?.name ?? '') : (_installedAddon?.manifest.version ?? '');

  bool get hasUpdate => app != null ? app!.hasUpdate : (_installedAddon != null && compareVersions(addon!.version, _installedAddon!.manifest.version) > 0);

  /// Under its tile: whether it is there, or what kind it is.
  String get status => hasUpdate ? 'Update' : (installed.isNotEmpty ? 'Installed' : kind);

  /// The main button: Get, Update or Open (an add-on: Install, Update or Settings).
  String get action => hasUpdate ? 'Update' : (installed.isNotEmpty ? (isAddon ? 'Settings' : 'Open') : (isAddon ? 'Install' : 'Get'));

  Gradient get gradient {
    final c = colors;
    final a = c.isEmpty ? const Color(0xFF3A3450) : Color(c.first), b = c.length > 1 ? Color(c[1]) : a;
    return LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [a, b]);
  }

  bool matches(String q) {
    final s = q.toLowerCase();
    return name.toLowerCase().contains(s) || kind.toLowerCase().contains(s) || description.toLowerCase().contains(s);
  }

  /// Does the main button's job. Apps go through Android's installer; add-ons ask first (what
  /// they may use), as everywhere else in Korie.
  Future<void> act(BuildContext context) async {
    final a = app;
    if (a != null) {
      if (action == 'Open') return Android.launch(a.id);
      await Island.instance.installApp(a.name, a.version, a.apk);
      await _cat.refreshInstalled();
      return;
    }
    final e = addon!;
    if (action == 'Settings') {
      await Navigator.of(context).push(fadeRoute(AddonPage(id: e.id)));
    } else {
      await installFromList(context, e);
    }
    _cat.refreshInstalled();
  }
}

List<StoreItem> get _appItems => [for (final a in _cat.apps) StoreItem.app(a)];
List<StoreItem> get _addonItems => [for (final e in _cat.addons) StoreItem.addon(e)];

/// The Korie Store: Korie's own apps and add-ons, to get and keep up to date.
class KorieStore extends StatefulWidget {
  const KorieStore({super.key, this.tab = StoreTab.discover});
  final StoreTab tab;
  @override
  State<KorieStore> createState() => _KorieStoreState();
}

class _KorieStoreState extends State<KorieStore> {
  late StoreTab tab = widget.tab;
  String query = '';
  final _tabNodes = {for (final t in StoreTab.values) t: FocusNode(debugLabel: 'store.tab.${t.name}')};

  @override
  void initState() {
    super.initState();
    _cat.addListener(_changed);
    _host.addListener(_changed);
    Island.instance.addListener(_changed);
    Android.also('appsChanged', _appsChanged);
    if (_cat.stale) _cat.load();
    if (Android.on) unawaited(Island.instance.checkUpdates());
  }

  @override
  void dispose() {
    _cat.removeListener(_changed);
    _host.removeListener(_changed);
    Island.instance.removeListener(_changed);
    Android.unlisten('appsChanged', _appsChanged);
    for (final n in _tabNodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    // When what had the focus is gone (an updated app leaves the Updates list), the tab gets it,
    // so the remote always has something to move from.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      final f = FocusManager.instance.primaryFocus;
      if (f == null || f is FocusScopeNode || f.context == null) _tabNodes[tab]!.requestFocus();
    });
  }

  void _appsChanged() => _cat.refreshInstalled();

  void _open(StoreItem it) => Navigator.of(context).push(fadeRoute(StorePage(item: it)));

  Future<void> _search() async {
    final q = await askText(context, title: 'Search the Store', value: query, done: 'Search');
    if (q != null && mounted) setState(() => query = q.trim());
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _bg,
      child: LayoutBuilder(
        builder: (context, c) {
          final g = TvGeo(c.maxWidth, c.maxHeight);
          return FocusTraversalGroup(
            policy: tvTraversal,
            child: Stack(
              children: [
                Positioned.fill(child: KeyedSubtree(key: ValueKey(tab), child: _body(g))),
                Positioned(left: 0, right: 0, top: g.dp(26), child: Center(child: _tabs(g))),
              ],
            ),
          );
        },
      ),
    );
  }

  /// The tabs: OK on one shows it (moving over them does not, so Up from a row never switches).
  Widget _tabs(TvGeo g) {
    final n = _cat.updateCount;
    return Container(
      padding: EdgeInsets.all(g.dp(5)),
      decoration: BoxDecoration(
        color: const Color(0x1FFFFFFF),
        borderRadius: BorderRadius.circular(g.dp(30)),
        border: Border.all(color: const Color(0x2EFFFFFF)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final t in StoreTab.values)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: g.dp(2)),
              child: _TabPill(
                g: g,
                label: t == StoreTab.search ? null : (t == StoreTab.updates && n > 0 ? 'Updates  $n' : _tabNames[t]!),
                icon: t == StoreTab.search ? Icons.search_rounded : null,
                selected: t == tab,
                focusNode: _tabNodes[t],
                autofocus: t == tab && widget.tab != StoreTab.discover,
                onTap: () => setState(() => tab = t),
              ),
            ),
        ],
      ),
    );
  }

  Widget _body(TvGeo g) {
    if (_cat.reached == null && _cat.apps.isEmpty && _cat.addons.isEmpty) {
      return Center(child: Text('Loading the Store…', style: tx(g.dp(20), opacity: 0.7)));
    }
    final parts = switch (tab) {
      StoreTab.discover => _discover(g),
      StoreTab.apps => _list(g, 'Apps', _appItems, empty: 'No apps here yet'),
      StoreTab.addons => [
          ..._list(g, 'Add-ons', _addonItems, empty: 'The add-on list could not be reached'),
          if (Android.on) _pills(g, [TvPill(g: g, label: 'From the Download Folder', icon: Icons.folder_outlined, onTap: () => installFromDownloads(context))]),
        ],
      StoreTab.updates => _updates(g),
      StoreTab.search => _searchParts(g),
    };
    return TvColumn(g: g, free: tab == StoreTab.discover ? 2 : parts.length + 1, bottom: g.dp(24), children: [SizedBox(height: g.dp(96)), ...parts]);
  }

  List<Widget> _notReached(TvGeo g) => [
    if (_cat.reached == false)
      Padding(
        padding: EdgeInsets.fromLTRB(g.side, g.dp(8), g.side, 0),
        child: Row(
          children: [
            Text('Part of the Store could not be reached.', style: tx(g.dp(17), opacity: 0.7)),
            SizedBox(width: g.dp(18)),
            TvPill(g: g, label: 'Try Again', onTap: _cat.load),
          ],
        ),
      ),
  ];

  List<Widget> _discover(TvGeo g) {
    final f = _cat.featured;
    return [
      if (f != null) _Hero(g: g, item: StoreItem.app(f), onTap: () => _open(StoreItem.app(f))),
      ..._notReached(g),
      // One row, so Up and Down never jump past a row.
      if (_appItems.isNotEmpty || _addonItems.isNotEmpty) _row(g, 'Made for Korie', [..._appItems, ..._addonItems]),
    ];
  }

  List<Widget> _list(TvGeo g, String title, List<StoreItem> items, {required String empty}) => [
    ..._notReached(g),
    if (items.isEmpty) Padding(padding: EdgeInsets.fromLTRB(g.side, g.dp(20), g.side, 0), child: Text(empty, style: tx(g.dp(19), opacity: 0.7))),
    if (items.isNotEmpty) _row(g, title, items),
  ];

  Widget _row(TvGeo g, String title, List<StoreItem> items) => TvRowView(
    g: g,
    title: title,
    count: items.length,
    itemW: _StoreTile.width(g),
    itemH: _StoreTile.height(g),
    builder: (context, i, onFocus) => _StoreTile(g: g, item: items[i], onTap: () => _open(items[i]), onFocus: onFocus),
  );

  Widget _pills(TvGeo g, List<Widget> pills) => Padding(
    padding: EdgeInsets.fromLTRB(g.side, g.dp(14), g.side, g.dp(14)),
    child: Row(children: [for (final (i, p) in pills.indexed) ...[if (i > 0) SizedBox(width: g.dp(16)), p]]),
  );

  List<Widget> _updates(TvGeo g) {
    final rows = <Widget>[];
    final k = _cat.korieUpdate;
    if (k != null) {
      rows.add(_UpdateRow(
        g: g,
        name: 'Korie',
        line: 'Version ${k.version}',
        gradient: const LinearGradient(colors: [Color(0xFF8B5CF6), Color(0xFF5B21B6)]),
        icon: Icons.home_rounded,
        onTap: () => Island.instance.installApp('Korie', k.version, k.apk),
      ));
    }
    for (final a in _cat.appUpdates) {
      final it = StoreItem.app(a);
      rows.add(_UpdateRow(g: g, name: a.name, line: '${a.installed?.name ?? ''} → ${a.version}', gradient: it.gradient, icon: tvIcon(a.icon), onTap: () => it.act(context)));
    }
    for (final e in _cat.addonUpdates) {
      final it = StoreItem.addon(e);
      rows.add(_UpdateRow(g: g, name: '${e.name} add-on', line: '${it.installed} → ${e.version}', gradient: it.gradient, icon: tvIcon(e.icon), onTap: () => it.act(context)));
    }
    final busy = Island.instance.updating;
    return [
      Padding(
        padding: EdgeInsets.fromLTRB(g.side, 0, g.side, g.dp(10)),
        child: Row(
          children: [
            Text('Updates', style: tx(g.dp(34), w: FontWeight.w800)),
            SizedBox(width: g.dp(24)),
            if (rows.length > 1) TvPill(g: g, label: 'Update All', onTap: _updateAll),
            if (rows.isEmpty) TvPill(g: g, label: 'Check Again', onTap: () async {
              await _cat.load();
              await Island.instance.checkUpdates();
            }),
            // What is being installed, beside the title (a line of its own would move the rows).
            if (busy != null) ...[SizedBox(width: g.dp(24)), Flexible(child: Text(busy, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(17), opacity: 0.8)))],
          ],
        ),
      ),
      ..._notReached(g),
      if (rows.isEmpty) Padding(padding: EdgeInsets.fromLTRB(g.side, g.dp(6), g.side, 0), child: Text('Everything is up to date.', style: tx(g.dp(19), opacity: 0.7))),
      ...rows,
    ];
  }

  /// Apps first, then add-ons and Korie itself (which closes Korie while it updates).
  Future<void> _updateAll() async {
    for (final a in _cat.appUpdates) {
      if (!mounted) return;
      await Island.instance.installApp(a.name, a.version, a.apk);
    }
    await Island.instance.installUpdates();
    await _cat.refreshInstalled();
  }

  List<Widget> _searchParts(TvGeo g) {
    final all = [..._appItems, ..._addonItems];
    final found = query.isEmpty ? <StoreItem>[] : all.where((i) => i.matches(query)).toList();
    return [
      _pills(g, [TvPill(g: g, label: query.isEmpty ? 'Search Apps and Add-ons' : query, icon: Icons.search_rounded, onTap: _search)]),
      if (query.isNotEmpty && found.isEmpty) Padding(padding: EdgeInsets.fromLTRB(g.side, g.dp(6), g.side, 0), child: Text('Nothing found for "$query".', style: tx(g.dp(19), opacity: 0.7))),
      if (found.isNotEmpty) _row(g, 'Results', found),
    ];
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({required this.g, required this.label, required this.icon, required this.selected, required this.onTap, this.autofocus = false, this.focusNode});
  final TvGeo g;
  final FocusNode? focusNode;
  final String? label;
  final IconData? icon;
  final bool selected, autofocus;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Focusable(
    onTap: onTap,
    autofocus: autofocus,
    focusNode: focusNode,
    builder: (context, f) {
      final dark = f;
      return AnimatedScale(
        scale: f ? 1.06 : 1,
        duration: const Duration(milliseconds: 150),
        child: Container(
          height: g.dp(42),
          padding: EdgeInsets.symmetric(horizontal: g.dp(icon == null ? 20 : 14)),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: f ? Colors.white : (selected ? const Color(0x38FFFFFF) : Colors.transparent),
            borderRadius: BorderRadius.circular(g.dp(21)),
          ),
          child: icon != null
              ? Icon(icon, size: g.dp(20), color: dark ? _bg : Colors.white)
              : Text(label!, style: tx(g.dp(16), w: selected || f ? FontWeight.w700 : FontWeight.w600, color: dark ? _bg : Colors.white, opacity: selected || f ? 1 : 0.8)),
        ),
      );
    },
  );
}

/// An app's tile: its colours and icon, the name under it and whether it is installed.
class _StoreTile extends StatelessWidget {
  const _StoreTile({required this.g, required this.item, required this.onTap, this.onFocus});
  final TvGeo g;
  final StoreItem item;
  final VoidCallback onTap;
  final ValueChanged<bool>? onFocus;

  static double width(TvGeo g) => g.dp(214);
  static double height(TvGeo g) => g.dp(128) + g.dp(58);

  @override
  Widget build(BuildContext context) {
    final w = width(g), h = g.dp(128), r = g.dp(18);
    return Focusable(
      onTap: onTap,
      onFocus: onFocus,
      builder: (context, f) => SizedBox(
        width: w,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedScale(
              scale: f ? 1.07 : 1,
              duration: const Duration(milliseconds: 160),
              child: Container(
                width: w,
                height: h,
                decoration: BoxDecoration(
                  gradient: item.gradient,
                  borderRadius: BorderRadius.circular(r),
                  boxShadow: f ? [BoxShadow(color: const Color(0x99000000), blurRadius: g.dp(30), offset: Offset(0, g.dp(14)))] : null,
                ),
                foregroundDecoration: f ? BoxDecoration(borderRadius: BorderRadius.circular(r), border: Border.all(color: const Color(0xE6FFFFFF), width: g.dp(2))) : null,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(tvIcon(item.icon), size: g.dp(34), color: Colors.white),
                    SizedBox(width: g.dp(10)),
                    Flexible(child: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(21), w: FontWeight.w800, spacing: -g.dp(0.2)))),
                  ],
                ),
              ),
            ),
            SizedBox(height: g.dp(10)),
            Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(16), w: FontWeight.w600, opacity: f ? 1 : 0.9)),
            SizedBox(height: g.dp(2)),
            Text(item.status, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(14), opacity: 0.62)),
          ],
        ),
      ),
    );
  }
}

/// Discover's top: the featured app as one wide card, as Apple TV's App Store has it. It spans
/// the page, so Down from any tab lands on it; OK opens the app's page, where Get is.
class _Hero extends StatelessWidget {
  const _Hero({required this.g, required this.item, required this.onTap});
  final TvGeo g;
  final StoreItem item;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final busy = Island.instance.updating;
    final r = g.dp(28);
    final artH = g.dp(200), artW = artH * 1.6;
    return Padding(
      padding: EdgeInsets.fromLTRB(g.side, g.dp(10), g.side, g.dp(16)),
      child: Focusable(
        onTap: onTap,
        autofocus: true,
        builder: (context, f) => AnimatedScale(
          scale: f ? 1.015 : 1,
          duration: const Duration(milliseconds: 160),
          child: Container(
            height: g.dp(280),
            padding: EdgeInsets.symmetric(horizontal: g.dp(36)),
            decoration: BoxDecoration(
              color: const Color(0xFF1E1633),
              borderRadius: BorderRadius.circular(r),
              boxShadow: f ? [BoxShadow(color: const Color(0x99000000), blurRadius: g.dp(30), offset: Offset(0, g.dp(14)))] : null,
            ),
            foregroundDecoration: f ? BoxDecoration(borderRadius: BorderRadius.circular(r), border: Border.all(color: const Color(0xE6FFFFFF), width: g.dp(2))) : null,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('FEATURED', style: tx(g.dp(14), w: FontWeight.w700, spacing: g.dp(1.2), color: const Color(0xFFC7B3FF))),
                      SizedBox(height: g.dp(8)),
                      Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(48), w: FontWeight.w800, spacing: -g.dp(1))),
                      SizedBox(height: g.dp(8)),
                      Text(item.description, maxLines: 3, overflow: TextOverflow.ellipsis, style: tx(g.dp(17), opacity: 0.8, height: 1.4)),
                      SizedBox(height: g.dp(16)),
                      Row(
                        children: [
                          Container(
                            padding: EdgeInsets.symmetric(horizontal: g.dp(22), vertical: g.dp(9)),
                            decoration: BoxDecoration(color: f ? Colors.white : const Color(0x29FFFFFF), borderRadius: BorderRadius.circular(g.dp(20))),
                            child: Text(item.action, style: tx(g.dp(17), w: FontWeight.w700, color: f ? _bg : Colors.white)),
                          ),
                          SizedBox(width: g.dp(16)),
                          Flexible(child: Text(busy ?? ['Free', if (item.kind.isNotEmpty) item.kind].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(15), opacity: 0.7))),
                        ],
                      ),
                    ],
                  ),
                ),
                SizedBox(width: g.dp(36)),
                Container(
                  width: artW,
                  height: artH,
                  decoration: BoxDecoration(gradient: item.gradient, borderRadius: BorderRadius.circular(g.dp(22))),
                  child: Icon(tvIcon(item.icon), size: artH * 0.42, color: const Color(0xFFE9DDFF)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One line of the Updates tab: OK updates it.
class _UpdateRow extends StatelessWidget {
  const _UpdateRow({required this.g, required this.name, required this.line, required this.gradient, required this.icon, required this.onTap});
  final TvGeo g;
  final String name, line;
  final Gradient gradient;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(g.side, g.dp(6), g.side, g.dp(6)),
    child: Focusable(
      onTap: onTap,
      builder: (context, f) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: EdgeInsets.all(g.dp(14)),
        decoration: BoxDecoration(
          color: f ? const Color(0x33FFFFFF) : const Color(0x12FFFFFF),
          borderRadius: BorderRadius.circular(g.dp(18)),
          border: Border.all(color: f ? const Color(0xE6FFFFFF) : Colors.transparent, width: g.dp(2)),
        ),
        child: Row(
          children: [
            Container(
              width: g.dp(120),
              height: g.dp(72),
              decoration: BoxDecoration(gradient: gradient, borderRadius: BorderRadius.circular(g.dp(12))),
              child: Icon(icon, size: g.dp(30), color: Colors.white),
            ),
            SizedBox(width: g.dp(20)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(19), w: FontWeight.w700)),
                  SizedBox(height: g.dp(4)),
                  Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(15), opacity: 0.65)),
                ],
              ),
            ),
            Container(
              padding: EdgeInsets.symmetric(horizontal: g.dp(24), vertical: g.dp(10)),
              decoration: BoxDecoration(color: f ? Colors.white : const Color(0x29FFFFFF), borderRadius: BorderRadius.circular(g.dp(12))),
              child: Text('Update', style: tx(g.dp(16), w: FontWeight.w700, color: f ? _bg : Colors.white)),
            ),
          ],
        ),
      ),
    ),
  );
}

/// An app's or add-on's own page: what it is, its button, and the facts about it.
class StorePage extends StatefulWidget {
  const StorePage({super.key, required this.item});
  final StoreItem item;
  @override
  State<StorePage> createState() => _StorePageState();
}

class _StorePageState extends State<StorePage> {
  @override
  void initState() {
    super.initState();
    _cat.addListener(_changed);
    _host.addListener(_changed);
    Island.instance.addListener(_changed);
  }

  @override
  void dispose() {
    _cat.removeListener(_changed);
    _host.removeListener(_changed);
    Island.instance.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Widget _fact(TvGeo g, String label, String value) => Expanded(
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: g.dp(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: tx(g.dp(13), w: FontWeight.w600, opacity: 0.6, spacing: g.dp(0.6))),
          SizedBox(height: g.dp(4)),
          Text(value, maxLines: 2, overflow: TextOverflow.ellipsis, style: tx(g.dp(17), w: FontWeight.w700)),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final busy = Island.instance.updating;
    return Material(
      color: _bg,
      child: LayoutBuilder(
        builder: (context, c) {
          final g = TvGeo(c.maxWidth, c.maxHeight);
          final uses = it.addon?.uses ?? const <String>[];
          return FocusTraversalGroup(
            policy: tvTraversal,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(g.side, g.dp(30), g.side, g.dp(40)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TvCapsule(g: g, icon: Icons.storefront_rounded, label: 'Store', onTap: () => Navigator.of(context).maybePop()),
                  SizedBox(height: g.dp(36)),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Container(
                        width: g.dp(300),
                        height: g.dp(180),
                        decoration: BoxDecoration(
                          gradient: it.gradient,
                          borderRadius: BorderRadius.circular(g.dp(26)),
                          boxShadow: [BoxShadow(color: const Color(0x73000000), blurRadius: g.dp(40), offset: Offset(0, g.dp(18)))],
                        ),
                        child: Icon(tvIcon(it.icon), size: g.dp(84), color: const Color(0xFFE9DDFF)),
                      ),
                      SizedBox(width: g.dp(36)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(46), w: FontWeight.w800, spacing: -g.dp(0.8))),
                            SizedBox(height: g.dp(6)),
                            Text([if (it.author.isNotEmpty) it.author, it.kind].join(' · '), style: tx(g.dp(17), opacity: 0.7)),
                            SizedBox(height: g.dp(18)),
                            Row(
                              children: [
                                TvPill(g: g, label: it.action, autofocus: true, onTap: () => it.act(context)),
                                if (!it.isAddon && it.installed.isNotEmpty) ...[
                                  SizedBox(width: g.dp(14)),
                                  TvPill(g: g, label: 'Uninstall', onTap: () => Android.uninstall(it.id)),
                                ],
                                if (busy != null) ...[SizedBox(width: g.dp(18)), Flexible(child: Text(busy, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(16), opacity: 0.75)))],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: g.dp(34)),
                  Container(
                    decoration: const BoxDecoration(border: Border.symmetric(horizontal: BorderSide(color: Color(0x24FFFFFF)))),
                    child: Row(
                      children: [
                        _fact(g, 'Version', it.version.isEmpty ? '–' : it.version),
                        _fact(g, 'Installed', it.installed.isEmpty ? 'No' : it.installed),
                        if (it.app != null) _fact(g, 'Licence', it.app!.licence.isEmpty ? '–' : it.app!.licence),
                        if (it.isAddon) _fact(g, 'It can', uses.isEmpty ? 'Nothing outside Korie' : uses.map(AddonManifest.explain).join(', ')),
                      ],
                    ),
                  ),
                  SizedBox(height: g.dp(24)),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: g.dp(860)),
                    child: Text(it.description, style: tx(g.dp(18), opacity: 0.85, height: 1.5)),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
