import 'package:material_ui/material_ui.dart';

import '../geo.dart';
import '../island.dart';
import '../ui/common.dart';
import 'car.dart';
import 'map.dart';

/// The car mockups' dark glass: panels, the turn card, the bars.
BoxDecoration darkGlass(double radius) => BoxDecoration(
  color: const Color(0xC712141C),
  borderRadius: BorderRadius.circular(radius),
  border: Border.all(color: const Color(0x29FFFFFF)),
);

/// The lighter glass of the dock over the map.
BoxDecoration mapGlass(double radius) => BoxDecoration(
  color: const Color(0x8C1E2230),
  borderRadius: BorderRadius.circular(radius),
  border: Border.all(color: const Color(0x33FFFFFF)),
);

const green = Color(0xFF7CF2A6);
const _blue = Color(0xFF2F7BFF);
const _dark = Color(0xFF111114);

/// The arrow for a turn (Ferrostar's maneuver type and modifier).
IconData turnIcon(Turn t) {
  switch (t.type) {
    case 'ARRIVE':
      return Icons.flag_rounded;
    case 'ROUNDABOUT' || 'ROTARY' || 'ROUNDABOUT_TURN' || 'EXIT_ROUNDABOUT' || 'EXIT_ROTARY':
      return t.modifier.contains('LEFT') ? Icons.roundabout_left_rounded : Icons.roundabout_right_rounded;
    case 'MERGE':
      return Icons.merge_rounded;
    case 'FORK':
      return t.modifier.contains('LEFT') ? Icons.fork_left_rounded : Icons.fork_right_rounded;
    case 'ON_RAMP' || 'OFF_RAMP':
      return t.modifier.contains('LEFT') ? Icons.ramp_left_rounded : Icons.ramp_right_rounded;
  }
  return switch (t.modifier) {
    'U_TURN' => Icons.u_turn_left_rounded,
    'SHARP_RIGHT' => Icons.turn_sharp_right_rounded,
    'RIGHT' => Icons.turn_right_rounded,
    'SLIGHT_RIGHT' => Icons.turn_slight_right_rounded,
    'SLIGHT_LEFT' => Icons.turn_slight_left_rounded,
    'LEFT' => Icons.turn_left_rounded,
    'SHARP_LEFT' => Icons.turn_sharp_left_rounded,
    _ => Icons.straight_rounded,
  };
}

/// The next turn: its arrow, how far, what to do; under it the turn after. [big] on Maps.
class TurnCard extends StatelessWidget {
  const TurnCard({super.key, required this.nav, required this.g, this.big = false, this.onTap});
  final NavState nav;
  final Geo g;
  final bool big;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = big ? 1.35 : 1.0;
    final arrived = nav.arrived;
    final card = Container(
      padding: EdgeInsets.symmetric(vertical: g.dp(14 * s), horizontal: g.dp(16 * s)),
      decoration: darkGlass(g.dp(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: g.dp(52 * s),
                height: g.dp(52 * s),
                decoration: BoxDecoration(color: arrived ? const Color(0xFF33C26B) : _blue, borderRadius: BorderRadius.circular(g.dp(13 * s))),
                child: Icon(arrived ? Icons.flag_rounded : turnIcon(nav.nextTurn), size: g.dp(36 * s), color: Colors.white),
              ),
              SizedBox(width: g.dp(14 * s)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(arrived ? 'You’re there' : (nav.rerouting ? 'New route…' : distanceText(nav.nextIn)), maxLines: 1, style: tx(g.dp(28 * s), w: FontWeight.w800, height: 1)),
                    ),
                    SizedBox(height: g.dp(3)),
                    Text(
                      arrived ? nav.destination : nav.next,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: tx(g.dp(15 * s), w: FontWeight.w600, opacity: 0.9, height: 1.15),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!arrived && nav.hasThen) ...[
            SizedBox(height: g.dp(10 * s)),
            Container(height: 1, color: const Color(0x24FFFFFF)),
            SizedBox(height: g.dp(10 * s)),
            Opacity(
              opacity: 0.75,
              child: Row(
                children: [
                  Text('Then', style: tx(g.dp(12 * s), w: FontWeight.w600)),
                  SizedBox(width: g.dp(8)),
                  Icon(turnIcon(nav.thenTurn), size: g.dp(15 * s), color: Colors.white),
                  SizedBox(width: g.dp(8)),
                  Text('in ${distanceText(nav.thenIn)}', style: tx(g.dp(12 * s), w: FontWeight.w600)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
    if (onTap == null) return card;
    return Focusable(onTap: onTap, builder: (context, f) => AnimatedScale(scale: f ? 1.03 : 1, duration: const Duration(milliseconds: 120), child: card));
  }
}

/// Arrival time · time left · distance left.
class EtaChip extends StatelessWidget {
  const EtaChip({super.key, required this.nav, required this.g});
  final NavState nav;
  final Geo g;
  @override
  Widget build(BuildContext context) {
    final f = g.dp(13);
    final dot = Text('·', style: tx(f, w: FontWeight.w700, opacity: 0.5));
    final gap = SizedBox(width: g.dp(10));
    return Container(
      height: g.dp(32),
      padding: EdgeInsets.symmetric(horizontal: g.dp(14)),
      decoration: darkGlass(g.dp(16)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(clockText(nav.arrival), style: tx(f, w: FontWeight.w700, color: green)),
          gap,
          dot,
          gap,
          Text(durationText(nav.timeLeft), style: tx(f, w: FontWeight.w700)),
          gap,
          dot,
          gap,
          Text(distanceText(nav.distanceLeft), style: tx(f, w: FontWeight.w700)),
        ],
      ),
    );
  }
}

/// A round button: white (the main one) or glass.
Widget roundButton(Geo g, IconData icon, double size, VoidCallback? onTap, {bool white = false, FocusNode? focusNode}) => Focusable(
  onTap: onTap,
  focusNode: focusNode,
  builder: (context, f) => Container(
    width: size,
    height: size,
    decoration: white || f
        ? BoxDecoration(shape: BoxShape.circle, color: f && !white ? Colors.white : const Color(0xFFF2F2F4), boxShadow: f ? [BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: g.dp(10))] : null)
        : BoxDecoration(shape: BoxShape.circle, color: const Color(0x8C1E2230), border: Border.all(color: const Color(0x33FFFFFF))),
    child: Icon(icon, size: size * 0.46, color: white || f ? _dark : Colors.white),
  ),
);

/// What is playing, big, on the left of Home over the map: its picture, title, kind, and pause
/// and next. Nothing when nothing plays.
class NowPlayingBig extends StatelessWidget {
  const NowPlayingBig({super.key, required this.item, required this.g});
  final IslandItem item;
  final Geo g;

  @override
  Widget build(BuildContext context) {
    final shadow = [Shadow(color: Colors.black.withValues(alpha: 0.6), blurRadius: g.dp(12), offset: Offset(0, g.dp(2)))];
    final pic = g.dp(30);
    Widget picture;
    if (item.art != null) {
      picture = Image.memory(item.art!, width: pic, height: pic, fit: BoxFit.cover, gaplessPlayback: true);
    } else if (item.image != null && item.image!.startsWith('http')) {
      picture = Image.network(item.image!, width: pic, height: pic, fit: BoxFit.cover, errorBuilder: (_, _, _) => _plain(pic));
    } else {
      picture = _plain(pic);
    }
    final radio = item.key == 'player' && item.icon == Icons.radio_rounded;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(borderRadius: BorderRadius.circular(g.dp(8)), child: picture),
        SizedBox(height: g.dp(8)),
        SizedBox(
          width: g.dp(320),
          child: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: tx(g.dp(40), w: FontWeight.w800, height: 1, spacing: -g.dp(40) * 0.02).copyWith(shadows: shadow)),
        ),
        SizedBox(height: g.dp(8)),
        Text(radio ? 'Radio · Live' : item.sub, maxLines: 1, style: tx(g.dp(12), opacity: 0.85).copyWith(shadows: shadow)),
        SizedBox(height: g.dp(14)),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            roundButton(g, item.playing == true ? Icons.pause_rounded : Icons.play_arrow_rounded, g.dp(44), item.onToggle == null ? null : () => item.onToggle!(), white: true),
            if (item.onNext != null) ...[SizedBox(width: g.dp(10)), roundButton(g, Icons.skip_next_rounded, g.dp(44), () => item.onNext!())],
          ],
        ),
      ],
    );
  }

  Widget _plain(double size) => Container(width: size, height: size, color: const Color(0xFF2E6FE0), child: Icon(item.icon ?? Icons.music_note_rounded, size: size * 0.6, color: Colors.white));
}

/// "Re-center": back to following the car.
Widget recenterPill(Geo g, VoidCallback onTap) => Focusable(
  onTap: onTap,
  builder: (context, f) => Container(
    height: g.dp(40),
    padding: EdgeInsets.only(left: g.dp(12), right: g.dp(16)),
    decoration: f ? BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(g.dp(20))) : darkGlass(g.dp(20)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.my_location_rounded, size: g.dp(18), color: f ? _dark : Colors.white),
        SizedBox(width: g.dp(8)),
        Text('Re-center', style: tx(g.dp(13), w: FontWeight.w700, color: f ? _dark : Colors.white)),
      ],
    ),
  ),
);

/// The map's required credit.
Widget mapCredit(Geo g) => IgnorePointer(
  child: Text(
    mapAttribution,
    style: tx(g.dp(7.5), opacity: 0.7).copyWith(shadows: [const Shadow(color: Colors.black, blurRadius: 2, offset: Offset(0, 1))]),
  ),
);
