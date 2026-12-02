import 'dart:convert';
import 'dart:io';

/// A place Maps can go to.
class MapPlace {
  MapPlace({required this.name, required this.address, this.kind = '', required this.lat, required this.lon});
  final String name, address, kind;
  final double lat, lon;

  Map<String, Object?> toJson() => {'name': name, 'detail': address, 'kind': kind, 'lat': lat, 'lon': lon};
  static MapPlace fromJson(Map<String, Object?> m) => MapPlace(
    name: '${m['name'] ?? ''}',
    address: '${m['detail'] ?? ''}',
    kind: '${m['kind'] ?? ''}',
    lat: (m['lat'] as num).toDouble(),
    lon: (m['lon'] as num).toDouble(),
  );
}

/// Searches places and addresses with Photon (komoot's OpenStreetMap search, made for search as
/// you type; its public server is free for fair use). Places near [lat],[lon] first.
/// KORIE_PHOTON is only for testing against a local server.
const photonUrl = String.fromEnvironment('KORIE_PHOTON', defaultValue: 'https://photon.komoot.io');

Future<List<MapPlace>> searchPlaces(String text, {double? lat, double? lon, int limit = 8}) async {
  final q = text.trim();
  if (q.isEmpty) return const [];
  final c = HttpClient()
    ..findProxy = HttpClient.findProxyFromEnvironment
    ..userAgent = 'Korie (github.com/MightyX3N/Korie-Home)';
  try {
    final uri = Uri.parse('$photonUrl/api/').replace(queryParameters: {'q': q, 'limit': '$limit', 'lang': 'en', if (lat != null && lon != null) ...{'lat': '$lat', 'lon': '$lon'}});
    final rq = await c.getUrl(uri).timeout(const Duration(seconds: 10));
    final rs = await rq.close().timeout(const Duration(seconds: 10));
    final j = jsonDecode(await rs.transform(utf8.decoder).join()) as Map;
    return [for (final f in (j['features'] as List? ?? const [])) ?placeOf(f)];
  } finally {
    c.close();
  }
}

/// One Photon result as a place, or null when it has no position.
MapPlace? placeOf(Object? f) {
  if (f is! Map) return null;
  final g = f['geometry'];
  final p = (f['properties'] as Map?) ?? const {};
  final c = g is Map ? g['coordinates'] : null;
  if (c is! List || c.length < 2) return null;
  final street = [p['street'], p['housenumber']].whereType<String>().join(' ');
  final town = '${p['city'] ?? p['town'] ?? p['village'] ?? p['county'] ?? p['state'] ?? ''}';
  final name = '${p['name'] ?? (street.isNotEmpty ? street : town)}';
  final address = [if (street.isNotEmpty && street != name) street, if (town.isNotEmpty && town != name) town, if (street.isEmpty && town.isEmpty) '${p['country'] ?? ''}']
      .where((x) => x.isNotEmpty)
      .join(', ');
  return MapPlace(name: name, address: address, kind: kindOf('${p['osm_key'] ?? ''}', '${p['osm_value'] ?? ''}'), lat: (c[1] as num).toDouble(), lon: (c[0] as num).toDouble());
}

/// "Amusement park" from OpenStreetMap's tourism=theme_park, and so on.
String kindOf(String key, String value) {
  const names = {
    'theme_park': 'Amusement park',
    'hotel': 'Hotel',
    'food_court': 'Food court',
    'restaurant': 'Restaurant',
    'cafe': 'Café',
    'fuel': 'Petrol station',
    'charging_station': 'Charging station',
    'parking': 'Parking',
    'supermarket': 'Supermarket',
    'station': 'Station',
    'house': 'Address',
    'residential': 'Street',
    'city': 'City',
    'town': 'Town',
    'village': 'Village',
  };
  if (key == 'place' && value == 'house') return 'Address';
  if (key == 'highway') return 'Street';
  final n = names[value];
  if (n != null) return n;
  if (value.isEmpty || value == 'yes') return '';
  final v = value.replaceAll('_', ' ');
  return v[0].toUpperCase() + v.substring(1);
}
