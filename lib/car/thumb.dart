
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../android.dart';

/// Small pictures of a place's surroundings for Maps' results: MapLibre draws them off screen with
/// the big map's own style (one native snapshot each, no map view per row).
class MapThumbs {
  MapThumbs._();
  static final instance = MapThumbs._();
  static const _ch = MethodChannel('korie/car');
  final _cache = <String, Future<Uint8List?>>{};

  Future<Uint8List?> of(double lat, double lon, {required int width, required int height, required String style}) {
    final key = '$lat,$lon,$width,$height,$style';
    return _cache.putIfAbsent(key, () async {
      if (!Android.on) return null;
      try {
        final b = await _ch.invokeMethod<Uint8List>('snapshot', {'lat': lat, 'lon': lon, 'width': width, 'height': height, 'zoom': 14.8, 'style': style});
        if (b == null) _cache.remove(key);
        return b;
      } catch (e) {
        debugPrint('korie: thumb: $e');
        _cache.remove(key);
        return null;
      }
    });
  }
}

/// A result's picture: the map around the place, the red pin in the middle.
class MapThumb extends StatelessWidget {
  const MapThumb({super.key, required this.lat, required this.lon, required this.width, required this.height, required this.radius, required this.style});
  final double lat, lon, width, height, radius;
  final String style;

  @override
  Widget build(BuildContext context) {
    final dot = height * 0.075;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          children: [
            Positioned.fill(
              child: FutureBuilder<Uint8List?>(
                future: MapThumbs.instance.of(lat, lon, width: width.round(), height: height.round(), style: style),
                builder: (context, s) => s.data == null
                    ? const ColoredBox(color: Color(0xFF3B4660))
                    : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true),
              ),
            ),
            Positioned(
              left: width / 2 - dot,
              top: height / 2 - dot,
              child: Container(
                width: dot * 2,
                height: dot * 2,
                decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFFFF4D4D), border: Border.all(color: Colors.white, width: dot * 0.45)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

