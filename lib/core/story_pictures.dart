import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as hp;

import 'page_browser.dart' show alcoveAgent;

final _sized = RegExp(r'-(\d{2,4})x(\d{2,4})(?=\.(?:jpe?g|png|webp)(?:$|\?))', caseSensitive: false);

/// No picture, or one too small to show large (WordPress puts the size in the name).
bool smallPicture(String u) {
  if (u.isEmpty) return true;
  final m = _sized.firstMatch(u);
  return m != null && int.parse(m[1]!) < 480;
}

/// Addresses that only need another number to be the big version.
String largerPicture(String u) => u.replaceFirst(RegExp(r'(?<=ichef\.bbci\.co\.uk/ace/standard/)(?:1\d\d|2\d\d|3\d\d|4\d\d)(?=/)'), '976');

/// The picture a page names as its own. [stop]: this site shouldn't be asked again now ([refused]: at all).
Future<({String url, bool stop, bool refused})> pictureOf(String page, {String have = ''}) async {
  const none = (url: '', stop: false, refused: false);
  final c = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = alcoveAgent;
  try {
    final q = await c.getUrl(Uri.parse(page));
    q.headers.set(HttpHeaders.acceptHeader, 'text/html');
    final r = await q.close().timeout(const Duration(seconds: 12));
    if (r.statusCode == 429 || r.statusCode == 503) return (url: '', stop: true, refused: false);
    if (r.statusCode == 403 || r.statusCode == 401) return (url: '', stop: true, refused: true);
    if (r.statusCode != 200 || !(r.headers.contentType?.mimeType ?? '').contains('html')) return none;
    // Only the top of the page is needed.
    final b = StringBuffer();
    await for (final x in r.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).timeout(const Duration(seconds: 12))) {
      b.write(x);
      if (x.contains('</head') || x.contains('<body') || b.length > 900000) break;
    }
    final at = r.redirects.isEmpty ? Uri.parse(page) : Uri.parse(page).resolveUri(r.redirects.last.location);
    final u = pictureIn(b.toString(), at);
    if (u.isNotEmpty && !smallPicture(u)) return (url: u, stop: false, refused: false);
    // None named: the same picture without a size in its name is the one it was made from.
    final whole = have.replaceFirst(_sized, '');
    if (have.isNotEmpty && whole != have) {
      final w = await (await c.getUrl(Uri.parse(whole))).close().timeout(const Duration(seconds: 12));
      if (w.statusCode == 200 && (w.headers.contentType?.primaryType ?? '') == 'image') return (url: whole, stop: false, refused: false);
    }
    return none;
  } catch (_) {
    return none;
  } finally {
    c.close(force: true);
  }
}

/// `og:image` or `twitter:image`, unless it's plainly the site's logo.
String pictureIn(String html, Uri at) {
  final d = hp.parse(html);
  for (final n in ['og:image', 'og:image:url', 'twitter:image', 'twitter:image:src']) {
    for (final m in d.querySelectorAll('meta')) {
      if ((m.attributes['property'] ?? m.attributes['name'] ?? '').toLowerCase() != n) continue;
      final v = Uri.tryParse((m.attributes['content'] ?? '').trim());
      if (v == null || '$v'.isEmpty) continue;
      final u = at.resolveUri(v);
      if (u.scheme.startsWith('http') && !RegExp(r'favicon|[/_-]logo|default[_-]?(image|share|og)|placeholder|\.svg($|\?)', caseSensitive: false).hasMatch(u.path)) return '$u';
    }
  }
  return '';
}
