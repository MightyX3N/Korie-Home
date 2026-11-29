import 'dart:io';
import 'dart:typed_data';

final _cache = <String, Uint8List?>{};

/// A picture (poster, backdrop) from the web, kept for the session. Null when it can't be had.
Future<Uint8List?> fetchBytes(String url) async {
  if (_cache.containsKey(url)) return _cache[url];
  final c = HttpClient()
    ..findProxy = HttpClient.findProxyFromEnvironment
    ..connectionTimeout = const Duration(seconds: 8);
  try {
    final rq = await c.getUrl(Uri.parse(url));
    final rs = await rq.close().timeout(const Duration(seconds: 15));
    if (rs.statusCode != 200) return _cache[url] = null;
    final b = BytesBuilder(copy: false);
    await for (final chunk in rs.timeout(const Duration(seconds: 20))) {
      b.add(chunk);
      if (b.length > 8 << 20) return _cache[url] = null;
    }
    return _cache[url] = b.takeBytes();
  } catch (_) {
    return null;
  } finally {
    c.close();
  }
}

/// Downloads [url] (the update list, the Store's list, Radio's stations). Throws when it can't.
Future<Uint8List> download(String url, {Duration timeout = const Duration(seconds: 20)}) async {
  final c = HttpClient()
    ..findProxy = HttpClient.findProxyFromEnvironment
    ..connectionTimeout = timeout;
  try {
    final rq = await c.getUrl(Uri.parse(url)).timeout(timeout);
    final rs = await rq.close().timeout(timeout);
    if (rs.statusCode != 200) throw HttpException('$url answered ${rs.statusCode}');
    final b = BytesBuilder(copy: false);
    await for (final chunk in rs.timeout(const Duration(seconds: 30))) {
      b.add(chunk);
    }
    return b.takeBytes();
  } finally {
    c.close();
  }
}

/// "2.10" > "2.9": compares version numbers part by part.
int compareVersions(String a, String b) {
  final pa = a.split('.'), pb = b.split('.');
  for (var i = 0; i < pa.length || i < pb.length; i++) {
    final x = i < pa.length ? int.tryParse(pa[i]) ?? 0 : 0;
    final y = i < pb.length ? int.tryParse(pb[i]) ?? 0 : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}
