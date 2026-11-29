import 'package:material_ui/material_ui.dart';

import '../player/now_playing.dart';
import '../player/player.dart';
import '../tv/widgets.dart';
import '../ui/ask.dart';
import '../ui/common.dart';
import 'radio.dart';

const _bg = Color(0xFF1A0E0B);

KorieRadio get _radio => KorieRadio.instance;
AudioPlayback get _audio => KoriePlayer.instance.audio;

/// Radio's own page: the station playing (or the one played last) as a wide card, rows of
/// stations below, and Radio's settings in the top bar.
class RadioPage extends StatefulWidget {
  const RadioPage({super.key});
  @override
  State<RadioPage> createState() => _RadioPageState();
}

class _RadioPageState extends State<RadioPage> {
  @override
  void initState() {
    super.initState();
    _radio.addListener(_changed);
    _audio.addListener(_changed);
    if (_radio.stations.isEmpty && !_radio.loading) _radio.refresh();
  }

  @override
  void dispose() {
    _radio.removeListener(_changed);
    _audio.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _pickCountry() async {
    final choices = ['Automatic', for (final c in KorieRadio.countries) c.$2];
    final now = _radio.countryChoice;
    final i = await askChoice(
      context,
      title: 'Country',
      choices: choices,
      selected: now.isEmpty ? 0 : KorieRadio.countries.indexWhere((c) => c.$1 == now) + 1,
    );
    if (i == null) return;
    await _radio.setCountry(i == 0 ? '' : KorieRadio.countries[i - 1].$1);
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _bg,
      child: LayoutBuilder(
        builder: (context, c) {
          final g = TvGeo(c.maxWidth, c.maxHeight);
          final rows = _radio.rows;
          final parts = <Widget>[
            SizedBox(height: g.dp(96)),
            _NowCard(g: g),
            if (rows.isEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(g.side, g.dp(20), g.side, 0),
                child: Row(
                  children: [
                    Text(_radio.loading ? 'Finding stations…' : (_radio.error ?? 'No stations found'), style: tx(g.dp(19), opacity: 0.75)),
                    if (!_radio.loading) ...[SizedBox(width: g.dp(18)), TvPill(g: g, label: 'Try Again', onTap: _radio.refresh)],
                  ],
                ),
              ),
            for (final r in rows)
              TvRowView(
                g: g,
                title: r.title,
                count: r.stations.length,
                itemW: _StationCard.width(g),
                itemH: _StationCard.height(g),
                builder: (context, i, onFocus) => _StationCard(g: g, station: r.stations[i], onFocus: onFocus),
              ),
          ];
          return FocusTraversalGroup(
            policy: tvTraversal,
            child: Stack(
              children: [
                Positioned.fill(child: TvColumn(g: g, free: 2, bottom: g.dp(24), children: parts)),
                Positioned(
                  left: g.dp(22),
                  right: g.side,
                  top: g.dp(30),
                  child: Row(
                    children: [
                      TvCapsule(g: g, icon: Icons.radio_rounded, label: 'Radio', onTap: () => Navigator.of(context).maybePop()),
                      const Spacer(),
                      TvPill(g: g, label: 'Country', sub: _radio.countryChoice.isEmpty ? 'Automatic · ${_radio.countryName(_radio.country)}' : _radio.countryName(_radio.country), onTap: _pickCountry),
                      SizedBox(width: g.dp(14)),
                      TvPill(g: g, label: 'Start Last Station', sub: _radio.autostart ? 'On' : 'Off', onTap: () => _radio.setAutostart(!_radio.autostart)),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

const _colors = [Color(0xFF95E34C), Color(0xFFE8564F), Color(0xFFE6C24E), Color(0xFF4FE07E), Color(0xFF4FD3E6), Color(0xFF5562E6), Color(0xFFD46BE0)];

Color _colorOf(String name) => _colors[name.hashCode.abs() % _colors.length];

/// A station's logo on white when it loads; its letters on a colour when it has none or the
/// logo can't be shown (many are .ico files).
Widget _art(TvGeo g, Station s, double size) {
  final letters = Container(
    width: size,
    height: size,
    color: _colorOf(s.name),
    alignment: Alignment.center,
    child: Text(NowPlayingLetters.of(s.name), style: tx(size * 0.36, w: FontWeight.w800, color: const Color(0xFF111111))),
  );
  if (!s.favicon.startsWith('http')) return letters;
  final dpr = MediaQueryData.fromView(WidgetsBinding.instance.platformDispatcher.views.first).devicePixelRatio;
  return Stack(
    children: [
      letters,
      Image.network(
        s.favicon,
        width: size * 0.76,
        height: size * 0.76,
        fit: BoxFit.contain,
        cacheWidth: (size * dpr).round(),
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
        frameBuilder: (_, child, frame, sync) => frame == null && !sync
            ? const SizedBox.shrink()
            : Container(width: size, height: size, color: const Color(0xFFF4F1EC), padding: EdgeInsets.all(size * 0.12), child: child),
      ),
    ],
  );
}

/// The top of the page: what plays now, or the station played last. OK plays or pauses it;
/// it spans the page, so Down from anything in the top bar lands on it.
class _NowCard extends StatelessWidget {
  const _NowCard({required this.g});
  final TvGeo g;
  @override
  Widget build(BuildContext context) {
    final now = _audio.now;
    final playingRadio = now != null && now.source == 'Radio';
    final last = _radio.last;
    final station = playingRadio ? Station(id: '', name: now.title, url: now.url, favicon: now.image) : last;
    final r = g.dp(28), art = g.dp(176);
    final String label, line, action;
    if (playingRadio) {
      label = _audio.buffering ? 'LOADING' : (_audio.playing ? 'PLAYING' : 'PAUSED');
      line = 'OK ${_audio.playing ? 'pauses' : 'plays'} · hold OK on the corner to stop';
      action = _audio.playing ? 'Pause' : 'Play';
    } else if (last != null) {
      label = 'PLAYED LAST';
      line = 'OK plays it again';
      action = 'Play';
    } else {
      label = 'RADIO';
      line = 'Pick a station below. It keeps playing while you use other apps.';
      action = '';
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(g.side, g.dp(10), g.side, g.dp(16)),
      child: Focusable(
        autofocus: true,
        onTap: () {
          if (playingRadio) {
            _audio.toggle();
          } else if (last != null) {
            _radio.play(last);
          }
        },
        builder: (context, f) => Lift(
          scale: f ? 1.015 : 1,
          duration: const Duration(milliseconds: 160),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            height: g.dp(230),
            padding: EdgeInsets.all(g.dp(27)),
            decoration: BoxDecoration(
              color: const Color(0xFF2B1712),
              borderRadius: BorderRadius.circular(r),
              boxShadow: f ? [BoxShadow(color: const Color(0x99000000), blurRadius: g.dp(30), offset: Offset(0, g.dp(14)))] : null,
            ),
            foregroundDecoration: f ? BoxDecoration(borderRadius: BorderRadius.circular(r), border: Border.all(color: const Color(0xE6FFFFFF), width: g.dp(2))) : null,
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(g.dp(22)),
                  child: station == null
                      ? Container(width: art, height: art, color: const Color(0xFFE0533D), child: Icon(Icons.radio_rounded, size: art * 0.45, color: Colors.white))
                      : _art(g, station, art),
                ),
                SizedBox(width: g.dp(32)),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: tx(g.dp(14), w: FontWeight.w700, spacing: g.dp(1.2), color: const Color(0xFFFFB4A3))),
                      SizedBox(height: g.dp(8)),
                      Text(station?.name ?? 'Radio', maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(44), w: FontWeight.w800, spacing: -g.dp(1))),
                      SizedBox(height: g.dp(8)),
                      Text(line, maxLines: 2, overflow: TextOverflow.ellipsis, style: tx(g.dp(17), opacity: 0.75)),
                      if (action.isNotEmpty) ...[
                        SizedBox(height: g.dp(14)),
                        Container(
                          padding: EdgeInsets.symmetric(horizontal: g.dp(22), vertical: g.dp(9)),
                          decoration: BoxDecoration(color: f ? Colors.white : const Color(0x29FFFFFF), borderRadius: BorderRadius.circular(g.dp(20))),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(action == 'Pause' ? Icons.pause_rounded : Icons.play_arrow_rounded, size: g.dp(20), color: f ? _bg : Colors.white),
                              SizedBox(width: g.dp(6)),
                              Text(action, style: tx(g.dp(17), w: FontWeight.w700, color: f ? _bg : Colors.white)),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A station in a row: its logo on a square, the name under it. OK plays it.
class _StationCard extends StatelessWidget {
  const _StationCard({required this.g, required this.station, this.onFocus});
  final TvGeo g;
  final Station station;
  final ValueChanged<bool>? onFocus;

  static double width(TvGeo g) => g.dp(150);
  static double height(TvGeo g) => g.dp(150) + g.dp(44);

  @override
  Widget build(BuildContext context) {
    final w = width(g), r = g.dp(18);
    final on = _radio.isPlaying(station);
    return Focusable(
      onTap: () => _radio.play(station),
      onFocus: onFocus,
      builder: (context, f) => SizedBox(
        width: w,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Lift(
              scale: f ? 1.08 : 1,
              duration: const Duration(milliseconds: 160),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                width: w,
                height: w,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(r),
                  boxShadow: f ? [BoxShadow(color: const Color(0x99000000), blurRadius: g.dp(26), offset: Offset(0, g.dp(12)))] : null,
                ),
                foregroundDecoration: f || on
                    ? BoxDecoration(borderRadius: BorderRadius.circular(r), border: Border.all(color: f ? const Color(0xE6FFFFFF) : const Color(0xFFE0533D), width: g.dp(f ? 2 : 3)))
                    : null,
                child: ClipRRect(borderRadius: BorderRadius.circular(r), child: _art(g, station, w)),
              ),
            ),
            SizedBox(height: g.dp(10)),
            Row(
              children: [
                if (on) ...[Icon(Icons.graphic_eq_rounded, size: g.dp(16), color: const Color(0xFFFF8A73)), SizedBox(width: g.dp(4))],
                Expanded(child: Text(station.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(g.dp(15), w: FontWeight.w600, opacity: f ? 1 : 0.85))),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
